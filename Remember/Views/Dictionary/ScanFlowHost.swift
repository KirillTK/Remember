import SwiftUI

struct ScannedText: Identifiable {
    let id = UUID()
    let text: String
}

/// Owns the scan flow at the root so it opens from either tab and from the Home Screen quick action:
/// the scan gate (the scanner, or the paywall when today's free scans are used), the scan result sheet,
/// the hand-off between them and the UI-test prefill.
private struct ScanFlowHost: ViewModifier {
    /// Set to true by every scan entry point; the host resets it and decides what opens.
    @Binding var request: Bool
    @State private var showsScanner = false
    @State private var showsPaywall = false
    @State private var showsManualAdd = false
    @State private var wantsManualAdd = false
    @State private var scannedResult: ScannedText?
    @State private var didHandleTestPrefill = false
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(QuickActionStore.self) private var quickActions
    @Environment(PremiumStore.self) private var premium

    private func open() {
        if premium.canStartScan(now: .now) { showsScanner = true } else { showsPaywall = true }
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $scannedResult) { scanned in
                // Presented from the TabView, which tints with appAccentStrong; keep the text actions ochre.
                ScanResultView(scannedText: scanned.text, pair: workspaces.pair)
                    .tint(.appAccentText)
            }
            .sheet(isPresented: $showsPaywall, onDismiss: {
                if wantsManualAdd { wantsManualAdd = false; showsManualAdd = true }
            }) {
                PaywallView(context: .feature(.scan), onManualAdd: {
                    wantsManualAdd = true
                    showsPaywall = false
                })
            }
            .sheet(isPresented: $showsManualAdd) {
                AddWordView(pair: workspaces.pair, inputSide: workspaces.activeInputSide)
            }
            .fullScreenCover(isPresented: $showsScanner) {
                ScannerScreen(pair: workspaces.pair) { text in
                    premium.recordScan(now: .now)
                    showsScanner = false
                    // A short delay so the fullScreenCover finishes closing before the sheet opens.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        scannedResult = ScannedText(text: text)
                    }
                }
                .tint(.appAccentText)
            }
            .onChange(of: request) {
                if request {
                    request = false
                    open()
                }
            }
            .onChange(of: quickActions.pending, initial: true) {
                if quickActions.takeScanRequest(isPresenting: PresentationProbe.isPresenting) {
                    open()
                }
            }
            .onChange(of: workspaces.activeID) {
                // The scan screens were built for the previous workspace's language pair.
                showsScanner = false
                showsPaywall = false
                showsManualAdd = false
                scannedResult = nil
            }
            .onAppear {
                // UI-test entry point: simulates the scanner prefill (typing Cyrillic
                // from the test keyboard is unreliable).
                #if DEBUG
                if !didHandleTestPrefill,
                   let prefill = UITestLaunchConfiguration.current?.prefill {
                    didHandleTestPrefill = true
                    scannedResult = ScannedText(text: prefill)
                }
                #endif
            }
    }
}

extension View {
    /// Scanner, scan result and quick-action handling for the whole tab view.
    func scanFlow(request: Binding<Bool>) -> some View {
        modifier(ScanFlowHost(request: request))
    }
}

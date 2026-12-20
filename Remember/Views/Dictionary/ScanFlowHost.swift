import SwiftUI

struct ScannedText: Identifiable {
    let id = UUID()
    let text: String
}

/// Owns the scan flow at the root so it opens from either tab and from the Home Screen quick action:
/// the scanner cover, the scan result sheet, the hand-off between them and the UI-test prefill.
private struct ScanFlowHost: ViewModifier {
    @Binding var isPresented: Bool
    @State private var scannedResult: ScannedText?
    @State private var didHandleTestPrefill = false
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(QuickActionStore.self) private var quickActions

    func body(content: Content) -> some View {
        content
            .sheet(item: $scannedResult) { scanned in
                // Presented from the TabView, which tints with appAccentStrong; keep the text actions ochre.
                ScanResultView(scannedText: scanned.text, pair: workspaces.pair)
                    .tint(.appAccentText)
                    .reportsModal()
            }
            .fullScreenCover(isPresented: $isPresented) {
                ScannerScreen(pair: workspaces.pair) { text in
                    isPresented = false
                    // A short delay so the fullScreenCover finishes closing before the sheet opens.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        scannedResult = ScannedText(text: text)
                    }
                }
                .tint(.appAccentText)
                .reportsModal()
            }
            .onChange(of: quickActions.pending, initial: true) {
                if quickActions.takeScanRequest(isPresenting: PresentationProbe.isPresenting) {
                    isPresented = true
                }
            }
            .onChange(of: workspaces.activeID) {
                // The scan screens were built for the previous workspace's language pair.
                isPresented = false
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
    func scanFlow(isPresented: Binding<Bool>) -> some View {
        modifier(ScanFlowHost(isPresented: isPresented))
    }
}

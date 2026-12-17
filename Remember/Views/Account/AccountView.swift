import SwiftUI
import Translation

/// Account sheet: sign in with Apple or Google (supabase-swift OAuth), or the signed-in account
/// with sign-out. A successful sign-in closes the sheet. Signing out never touches local words.
struct AccountView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(SyncStore.self) private var sync
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(CatalogStore.self) private var catalog
    @Environment(ReminderStore.self) private var reminders
    @Environment(AnalyticsConsentStore.self) private var analyticsConsent
    @Environment(PremiumStore.self) var premium
    @State var showingPaywall = false
    @State var showingManage = false
    @State private var confirmingDeletion = false
    @State private var showingFeedback = false
    /// Set by the manual button; the next terminal status is announced to VoiceOver.
    @State private var announceNextResult = false
    @State private var offlinePack: OfflinePackState = .hidden
    @State private var packConfiguration: TranslationSession.Configuration?
    @ObservedObject private var downloads = OfflinePackDownloads.shared
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .largeTitle) private var tileSize: CGFloat = 64

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.m) {
                    switch auth.state {
                    case .unknown:
                        ProgressView()
                            .padding(.top, AppSpacing.xxl)
                    case .signedOut:
                        signedOut
                    case .signedIn(let account):
                        signedIn(account)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppSpacing.l)
                .padding(.vertical, AppSpacing.m)
            }
            .onChange(of: sync.status) { _, status in announceIfManual(status) }
            .onChange(of: auth.showsAccountDeletedNotice) { _, shown in
                if shown { AccessibilityNotification.Announcement(String(localized: "Account deleted.")).post() }
            }
            // The request cannot be interrupted: keep the sheet until it ends.
            .interactiveDismissDisabled(auth.isDeletingAccount)
            .background(Color.appBackground.ignoresSafeArea())
            .logsScreen(.account)
            // Outside the signed-in/out switch so it survives the auth state change.
            .sheet(isPresented: $showingFeedback) { FeedbackView() }
            .modifier(PremiumAccountSheets(showsPaywall: $showingPaywall, showsManage: $showingManage))
            .onDisappear { auth.dismissError() }
            // A successful sign-in closes the sheet; opening it while signed in shows the account.
            .onChange(of: auth.state) { previous, state in
                // Signing in from the Feedback sheet keeps both sheets open: the form replaces the sign-in state.
                if state.completesSignIn(from: previous), !showingFeedback { dismiss() }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(Color.appAccentText)
                        .disabled(auth.isDeletingAccount)
                }
            }
        }
    }

    private var signedOut: some View {
        VStack(spacing: AppSpacing.m) {
            IconTile("person.crop.circle", size: tileSize, font: .largeTitle, radius: AppRadius.card)
                .padding(.top, AppSpacing.s)

            Text("Account")
                .font(.title3.bold())
                .foregroundStyle(Color.appInk)
                .padding(.bottom, AppSpacing.xs)

            SignInButtons()

            AuthErrorLine()

            if auth.showsAccountDeletedNotice {
                calmNote(String(localized: "Account deleted."))
                    .accessibilityIdentifier("accountDeletedNotice")
            }

            premiumHero

            StreakSection()
                .padding(.top, AppSpacing.l)

            studyPlanSection

            remindersSection

            supportSection

            subscriptionSection
        }
    }

    private func signedIn(_ account: AuthAccount) -> some View {
        VStack(spacing: AppSpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.s) {
                Text(account.email ?? String(localized: "No email"))
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: AppSpacing.xs)
                if let provider = account.provider {
                    Text(provider.displayName)
                        .font(.subheadline)
                        .foregroundStyle(Color.subtleText)
                }
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("accountCard")

            premiumHero

            StreakSection()

            studyPlanSection

            remindersSection

            syncCard

            supportSection

            subscriptionSection

            Button {
                Task { await auth.signOut() }
            } label: {
                if auth.isSigningOut {
                    ProgressView()
                } else {
                    Text("Sign out").font(.body.weight(.semibold))
                }
            }
            .tint(Color.appAccentText)
            .frame(minHeight: 44)
            .disabled(auth.isBusy)
            .accessibilityIdentifier("signOutButton")

            Button {
                confirmingDeletion = true
            } label: {
                if auth.isDeletingAccount {
                    ProgressView()
                        .accessibilityLabel(String(localized: "Deleting account"))
                } else {
                    Text("Delete account").font(.body.weight(.semibold))
                }
            }
            .foregroundStyle(Color.appError)
            .frame(minHeight: 44)
            .disabled(auth.isBusy)
            .accessibilityIdentifier("deleteAccountButton")
            .confirmationDialog("Delete account?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                Button("Delete permanently", role: .destructive) { Task { await auth.deleteAccount() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your account and all data synced to it will be permanently deleted from the server. Your words stay on this iPhone, and the app keeps working without an account.")
            }

            AuthErrorLine()
        }
    }
}

extension AccountView {
    /// "Study plan · 🇵🇱 ← 🇷🇺" for the active pair, with one "Per day" row.
    @ViewBuilder fileprivate var studyPlanSection: some View {
        if let active = workspaces.active {
            let pair = active.pair
            let minutes = active.goalMinutes
            let value = "\(String(localized: "\(minutes) min")) · \(WorkspaceLabels.wordCount(DailyPlan.newWordGoal(minutes: minutes) ?? minutes))"
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("Study plan · \(pair.term.flag) ← \(pair.translation.flag)")
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Color.subtleText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(String(localized: "Study plan: \(pair.term.names.inline) – \(pair.translation.names.inline)"))
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    studyPlanRow(destination: { StudyPlanPerDayView() }, title: "Per day", value: value,
                                 identifier: "studyPlanPerDay")
                    if catalog.hasCatalog(pair) {
                        rowDivider
                        studyPlanRow(destination: { StudyPlanTopicsView() }, title: "Topics",
                                     value: WorkspaceLabels.topicsValue(active.catalogTopics),
                                     identifier: "studyPlanTopics")
                    }
                    if offlinePack != .hidden {
                        rowDivider
                        offlinePackRow(pair)
                    }
                }
                .cardStyle()
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("Each language pair has its own plan.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(Color.subtleText)
            }
            .task(id: active.id) {
                offlinePack = .hidden
                offlinePack = await AppleTranslationAvailability.packState(from: pair.term, to: pair.translation)
            }
            .task(id: packUI(pair)) {
                guard packUI(pair) == .downloading else { return }
                offlinePack = await AppleTranslationAvailability.waitUntilInstalled(from: pair.term, to: pair.translation)
            }
            // The system dialog must be presented from this sheet, not the root host.
            .translationTask(packConfiguration) { session in
                offlinePack = await AppleTranslationAvailability.download(with: session, from: pair.term, to: pair.translation)
                packConfiguration = nil
            }
        }
    }

    private func packUI(_ pair: LanguagePair) -> OfflinePackUI {
        AppleTranslationAvailability.ui(offlinePack, requested: downloads.isRequested(from: pair.term, to: pair.translation))
    }

    /// "Offline translation": the Apple language pack status of the active pair, with a download button.
    private func offlinePackRow(_ pair: LanguagePair) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(spacing: AppSpacing.xs))
        return layout {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text("Offline translation")
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                Text(offlinePack == .downloaded ? "Works without internet" : "Not downloaded")
                    .font(.subheadline)
                    .foregroundStyle(Color.subtleText)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
            if offlinePack == .downloaded {
                Label("Downloaded", systemImage: "checkmark")
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, AppSpacing.xs)
                    .padding(.vertical, AppSpacing.xxs)
                    .background(Color.appMastery, in: Capsule())
                    .foregroundStyle(Color.appMasterySurface)
            } else if packUI(pair) == .downloading {
                Label { Text("Downloading…") } icon: { ProgressView() }
                    .font(.footnote)
                    .foregroundStyle(Color.subtleText)
            } else {
                Button("Download") {
                    guard let configuration = AppleTranslationAvailability.downloadConfiguration(from: pair.term, to: pair.translation) else { return }
                    downloads.markRequested(from: pair.term, to: pair.translation)
                    packConfiguration = configuration
                }
                .buttonStyle(.bordered)
                .tint(Color.appAccentText)
                .controlSize(.small)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("offlinePackDownload")
            }
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("offlineTranslationRow")
    }

    /// "Reminders": the daily study reminder, written through `ReminderStore`.
    fileprivate var remindersSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Reminders")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            ReminderSettingsForm(
                enabled: Binding(get: { reminders.settings.enabled },
                                 set: { new in change { $0.enabled = new } }),
                minutes: Binding(get: { reminders.settings.minutes },
                                 set: { new in change { $0.minutes = new } }),
                denied: reminders.isDenied)
        }
    }

    private func change(_ edit: (inout ReminderSettings) -> Void) {
        var settings = reminders.settings
        edit(&settings)
        Task { await reminders.update(settings) }
    }

    /// "Support": Feedback (opens the form sheet), the usage statistics switch and Privacy policy (opens the hosted page in the browser).
    @ViewBuilder fileprivate var supportSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Support")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                supportRow(icon: "bubble.left.and.text.bubble.right", title: "Feedback",
                           subtitle: Text("Bug, idea or wrong translation"), subtitleHiddenFromVoiceOver: false, trailing: "chevron.right",
                           isLink: false, identifier: "supportFeedbackRow") {
                    showingFeedback = true
                }
                rowDivider
                analyticsRow
                rowDivider
                supportRow(icon: "hand.raised", title: "Privacy policy", subtitle: Text(verbatim: "kirilltk.github.io/Remember"), subtitleHiddenFromVoiceOver: true,
                           trailing: "arrow.up.right", isLink: true, identifier: "supportPrivacyRow") {
                    openURL(SupportLinks.privacyPolicy(preferredLocalization: Bundle.main.preferredLocalizations.first))
                }
            }
            .cardStyle()
        }
    }

    /// The hairline between rows of an Account card.
    var rowDivider: some View {
        Rectangle()
            .fill(Color.appBorder)
            .frame(height: 1)
            .padding(.leading, AppSpacing.m)
            .accessibilityHidden(true)
    }

    /// The anonymous usage statistics switch (on by default). At accessibility sizes the icon sits above the texts.
    private var analyticsRow: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(spacing: AppSpacing.s))
        return Toggle(isOn: Bindable(analyticsConsent).isEnabled) {
            layout {
                if !dynamicTypeSize.isAccessibilitySize { IconTile("chart.bar", size: 36, font: .body) }
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text("Share anonymous usage statistics")
                        .font(.body)
                        .foregroundStyle(Color.appInk)
                    Text("Which features you use. Not linked to your account, never your words.")
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                }
            }
        }
        .tint(Color.appAccentStrong)
        .padding(AppSpacing.m)
        .frame(minHeight: 44)
        .accessibilityIdentifier("analyticsToggle")
    }

    func supportRow(icon: String, title: LocalizedStringKey, subtitle: Text, subtitleHiddenFromVoiceOver: Bool,
                                trailing: String, isLink: Bool, identifier: String,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.s) {
                IconTile(icon, size: 36, font: .body)
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(Color.appInk)
                    subtitle
                        .accessibilityHidden(subtitleHiddenFromVoiceOver)
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: AppSpacing.xs)
                Image(systemName: trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.subtleText)
                    .accessibilityHidden(true)
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isLink ? .isLink : .isButton)
        .accessibilityHint(isLink ? Text("Opens in Safari") : Text(verbatim: ""))
        .accessibilityIdentifier(identifier)
    }

    /// One row of the Study plan card: title, value and a chevron.
    fileprivate func studyPlanRow<Destination: View>(destination: () -> Destination, title: LocalizedStringKey,
                                                     value: String, identifier: String) -> some View {
        NavigationLink {
            destination()
        } label: {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xxs))
                : AnyLayout(HStackLayout(spacing: AppSpacing.xs))
            HStack(spacing: AppSpacing.xs) {
              layout {
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
                Text(value)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
              }
                if dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.subtleText)
                    .accessibilityHidden(true)
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }

    /// Sync status and manual sync; the mismatch block when this iPhone is linked to another
    /// account. Hidden when the build has no sync transport.
    @ViewBuilder fileprivate var syncCard: some View {
        if sync.status != .unavailable {
            VStack(alignment: .leading, spacing: AppSpacing.s) {
                if sync.status == .accountMismatch {
                    syncTitle
                    mismatchBlock
                } else {
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.s))
                        : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.xs))
                    layout {
                        VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                            syncTitle
                            statusRow
                        }
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
                        Button {
                            announceNextResult = true
                            sync.syncNow()
                        } label: {
                            Text("Sync now")
                                .font(.body.weight(.semibold))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .tint(Color.appAccentText)
                        .disabled(!sync.canSyncNow)
                        .accessibilityIdentifier("syncNowButton")
                    }
                }
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    private var syncTitle: some View {
        Text("Sync")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.appInk)
            // A single long word: shrink a little at the largest sizes instead of
            // breaking mid-word.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var statusRow: some View {
        if sync.status == .failed {
            // Calm recoverable-error pattern (DESIGN.md): no red, the next trigger retries.
            calmNote(sync.statusText)
                .accessibilityIdentifier("syncStatus")
        } else {
            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
                if sync.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(sync.statusText)
                    .font(.footnote)
                    .foregroundStyle(Color.subtleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(sync.isSyncing ? String(localized: "Sync in progress") : sync.statusText)
            .accessibilityIdentifier("syncStatus")
        }
    }

    private func calmNote(_ text: String) -> some View {
        CalmNote(text: text)
    }

    private func announceIfManual(_ status: SyncStore.Status) {
        guard announceNextResult else { return }
        switch status {
        case .synced, .failed:
            announceNextResult = false
            AccessibilityNotification.Announcement(sync.statusText).post()
        default:
            break
        }
    }

    private var mismatchBlock: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            calmNote(sync.statusText)
                .accessibilityIdentifier("syncMismatch")
        }
    }
}

extension AuthProvider {
    var displayName: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        }
    }
}

#Preview("Signed out") {
    let auth = AuthStore(backend: StaticAuthBackend())
    auth.start()
    return AccountView().environment(auth).environment(AppResources.preview.sync)
        .environment(AppResources.preview.studyHistory).environment(AppResources.preview.achievements)
        .environment(AppResources.preview.workspaces)
        .environment(AppResources.preview.catalog).environment(AppResources.preview.analyticsConsent)
        .environment(AppResources.preview.premium)
}

#Preview("Signed in") {
    let auth = AuthStore(backend: StaticAuthBackend(account: StaticAuthBackend.testAccount))
    auth.start()
    return AccountView().environment(auth).environment(AppResources.preview.sync)
        .environment(AppResources.preview.studyHistory).environment(AppResources.preview.achievements)
        .environment(AppResources.preview.workspaces)
        .environment(AppResources.preview.catalog).environment(AppResources.preview.analyticsConsent)
        .environment(AppResources.preview.premium)
}

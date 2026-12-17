import SwiftUI
import SwiftData
import Translation

/// Language wizard: sign-in (first launch while signed out), the studied language, the translation
/// language, the topics (only for a pair with a word catalog), then the daily load. Shown full screen on the first launch (no cancel) and as a sheet from
/// “New language…” (with “Cancel”).
struct WorkspaceWizardView: View {
    enum Presentation { case firstLaunch, sheet }

    let presentation: Presentation
    private let offersSignIn: Bool

    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(CatalogStore.self) private var catalog
    @Environment(AuthStore.self) private var auth
    @Environment(ReminderStore.self) private var reminders
    @Environment(PremiumStore.self) private var premium
    @Environment(\.dismiss) private var dismiss
    @Query private var storedWorkspaces: [Workspace]
    @State private var path: [WizardStep] = []
    @State private var studied: Language = .polish
    @State private var translation: Language? = .russian
    @State private var minutes: Int? = DailyPlan.defaultMinutes
    @State private var topics: Set<WordCategory> = []
    @State private var errorMessage: String?
    @State private var reminderEnabled = true
    @State private var reminderMinutes = 20 * 60
    @State private var reminderDenied = false
    @State private var isFinishing = false
    /// Sheet presentation: the paywall shown instead of creating a brand-new pair.
    @State private var paywall: PremiumFeature?
    @State private var offlinePack: OfflinePackState = .hidden
    @State private var packConfiguration: TranslationSession.Configuration?
    @ObservedObject private var downloads = OfflinePackDownloads.shared
    @ScaledMetric(relativeTo: .largeTitle) private var tileSize: CGFloat = 64

    init(presentation: Presentation, offersSignIn: Bool = false) {
        self.presentation = presentation
        self.offersSignIn = presentation == .firstLaunch && offersSignIn
    }

    /// The chosen pair has a word catalog, so the wizard asks for topics.
    private var hasCatalog: Bool {
        translation.map { catalog.hasCatalog(LanguagePair(term: studied, translation: $0)) } ?? false
    }

    private var packUI: OfflinePackUI {
        guard let translation else { return .offer }
        return AppleTranslationAvailability.ui(offlinePack, requested: downloads.isRequested(from: studied, to: translation))
    }

    private var steps: [WizardStep] {
        WorkspaceWizardSteps.steps(
            offersSignIn: offersSignIn,
            includesOfflinePack: WorkspaceWizardSteps.includesOfflinePack(offlinePack, onStep: path.contains(.offlinePack)),
            includesTopics: hasCatalog,
            includesPaywall: WorkspaceGate.includesPaywall(
                firstLaunch: presentation == .firstLaunch, isPremium: !premium.isFree,
                hasPlans: premium.hasPlans, onStep: path.contains(.paywall)))
    }

    private var choices: WorkspaceWizardChoices {
        let deleted = storedWorkspaces.filter { !$0.isActive }
        return WorkspaceWizardChoices(
            activeIDs: Set(storedWorkspaces.filter(\.isActive).map(\.id)),
            deletedIDs: Set(deleted.map(\.id)),
            deletedPairs: deleted.compactMap { LanguagePair(termCode: $0.termLanguageCode, translationCode: $0.translationLanguageCode) })
    }

    var body: some View {
        NavigationStack(path: $path) {
            stepView(steps[0], pushed: false)
                .navigationDestination(for: WizardStep.self) { step in
                    stepView(step, pushed: true)
                        .accessibilityAction(.escape) { goBack() }
                }
        }
        .tint(.appAccentText)
        .task(id: "\(studied.code)-\(translation?.code ?? "")") {
            // Reset first: a stale status of the previous pair must not show or skip the step.
            offlinePack = .hidden
            guard let translation else { return }
            offlinePack = await AppleTranslationAvailability.packState(from: studied, to: translation)
        }
        .task(id: packUI == .downloading) {
            // Survives leaving the step: the spinner ends when the pack is installed.
            guard packUI == .downloading, let translation else { return }
            offlinePack = await AppleTranslationAvailability.waitUntilInstalled(from: studied, to: translation)
        }
        .interactiveDismissDisabled(presentation == .firstLaunch)
        .errorAlert(title: "Couldn’t add the language", error: $errorMessage)
        .sheet(item: $paywall) { PaywallView(context: .feature($0)) }
    }

    private func goBack() {
        if !path.isEmpty { path.removeLast() }
    }

    @ViewBuilder
    private func stepView(_ step: WizardStep, pushed: Bool) -> some View {
        let position = WorkspaceWizardSteps.position(of: step, in: steps)
        switch step {
        case .signIn:
            signInStep(position)
        case .studied:
            studiedStep(position)
                .toolbar {
                    if presentation == .sheet {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                                .tint(Color.appAccentText)
                        }
                    }
                }
        case .translation:
            translationStep(position)
        case .offlinePack:
            offlinePackStep(position)
        case .topics:
            topicsStep(position)
        case .dailyLoad:
            dailyLoadStep(position)
        case .paywall:
            PaywallView(context: .onboarding(step: position.index, total: position.total), startLabel: startText,
                        onFinish: start)
        }
    }

    // MARK: Steps

    private func signInStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "Save your progress",
                   message: "With an account, your words, folders and study plan sync across devices and aren’t lost when you change iPhones.",
                   tile: {
            IconTile("person.crop.circle", size: tileSize, font: .largeTitle, radius: AppRadius.card)
        }, content: { EmptyView() }, action: {
            VStack(spacing: AppSpacing.m) {
                SignInButtons()
                Button {
                    auth.dismissError()
                    path.append(.studied)
                } label: {
                    Text("Continue without an account")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .tint(Color.appAccentText)
                .disabled(auth.isBusy)
                .accessibilityIdentifier("wizardContinueWithoutAccount")
                AuthErrorLine()
            }
        })
        .onDisappear { auth.dismissError() }
    }

    private func studiedStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "Which language are you learning?",
                   message: "Each language gets its own dictionary, folders and practice.",
                   content: {
            LanguageChoiceCard(languages: choices.studyLanguages, selection: studied, identifierPrefix: "wizardLanguage",
                               subtitle: { $0.endonym == $0.localizedName ? "" : $0.endonym },
                               isDisabled: { _ in false }, select: selectStudied)
        }, action: {
            Button("Next") { path.append(.translation) }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("wizardNextButton")
        })
        .sensoryFeedback(.selection, trigger: studied)
    }

    private func translationStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "Translate into which language?",
                   message: "Usually your native language. The app interface follows your iPhone’s language.",
                   footnote: "You can add a pair later: “New language…” in the dictionary title.",
                   content: {
            LanguageChoiceCard(languages: choices.translationLanguages(for: studied), selection: translation,
                               identifierPrefix: "wizardTranslation", subtitle: translationSubtitle,
                               isDisabled: { $0 == studied }, select: { translation = $0 })
        }, action: {
            Button("Next") { offlinePack == .notDownloaded ? path.append(.offlinePack) : continueAfterTranslation() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(translation == nil)
                .accessibilityIdentifier("wizardTranslationNextButton")
        })
        .sensoryFeedback(.selection, trigger: translation)
    }

    private func offlinePackStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "Download the official Apple translation?",
                   content: {
            offlinePackCard
        }, action: {
            VStack(spacing: AppSpacing.m) {
                if packUI == .downloading {
                    // iOS keeps downloading in the background; the wizard need not wait.
                    Button("Next") { continueAfterTranslation() }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("wizardOfflinePackNext")
                } else {
                    Button("Download") { downloadPack() }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("wizardOfflinePackDownload")
                    Button {
                        continueAfterTranslation()
                    } label: {
                        Text("Skip")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .tint(Color.appAccentText)
                    .accessibilityIdentifier("wizardOfflinePackSkip")
                }
            }
        })
        // The system dialog must be presented from the wizard itself, not the root host.
        .translationTask(packConfiguration) { session in
            defer { packConfiguration = nil }
            guard let translation else { return }
            offlinePack = await AppleTranslationAvailability.download(with: session, from: studied, to: translation)
            guard path.last == .offlinePack else { return }
            continueAfterTranslation()
        }
    }

    private var offlinePackCard: some View {
        VStack(spacing: 0) {
            Label("Recommended", systemImage: "checkmark")
                .font(.footnote.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.xs)
                .background(Color.appMastery)
                .foregroundStyle(Color.appMasterySurface)
            VStack(alignment: .center, spacing: AppSpacing.s) {
                if let translation {
                    Text(verbatim: "\(studied.flag) \(studied.localizedName) ← \(translation.flag) \(translation.localizedName)")
                        .font(.body.weight(.semibold))
                        .accessibilityLabel("Pack: \(studied.names.inline) – \(translation.names.inline)")
                }
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    packCheck("Better translation quality")
                    packCheck("Works offline")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                if packUI == .downloading {
                    Label { Text("Downloading…") } icon: { ProgressView() }
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                } else {
                    Text("About 100–200 MB. iOS will show the download dialog.")
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                }
            }
            .multilineTextAlignment(.center)
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity)
        }
        .cardStyle(cornerRadius: AppRadius.card)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
    }

    private func packCheck(_ text: LocalizedStringKey) -> some View {
        Label {
            Text(text).foregroundStyle(Color.appInk)
        } icon: {
            Image(systemName: "checkmark").foregroundStyle(Color.appMastery)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func topicsStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "Which topics interest you?",
                   message: "We’ll start new words with them. The rest come after.",
                   footnote: "No selection — all topics. Change it in Account › Topics.",
                   content: {
            CatalogTopicList(mode: .wizard, summaries: wizardSummaries, selection: topics) { topic in
                guard let topic else { return }
                if topics.contains(topic) { topics.remove(topic) } else { topics.insert(topic) }
            }
        }, action: {
            Button("Next") { showDailyLoad() }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("wizardTopicsNextButton")
        })
    }

    private var wizardSummaries: [CatalogStore.TopicSummary] {
        guard let translation,
              let pairCatalog = catalog.catalog(term: studied.code, translation: translation.code) else { return [] }
        return pairCatalog.topics.map {
            CatalogStore.TopicSummary(topic: $0, met: 0, total: pairCatalog.entries(topic: $0).count)
        }
    }

    private func dailyLoadStep(_ position: (index: Int, total: Int)) -> some View {
        WizardPage(step: position.index, total: position.total, title: "How much time per day?",
                   message: "Sets your daily goal for new words.",
                   content: {
            DailyLoadPicker(selection: minutes,
                            footnote: "This is a goal, not a limit: you can always learn more. Scheduled reviews come on top.") {
                minutes = $0
            }
            if presentation == .firstLaunch {
                ReminderSettingsForm(enabled: $reminderEnabled, minutes: $reminderMinutes, denied: reminderDenied)
            }
        }, action: {
            Button { Task { await finish() } } label: {
                if steps.contains(.paywall) { Text("Next") } else { startText }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(translation == nil || isFinishing)
            .accessibilityLabel(startAccessibilityLabel)
            .accessibilityIdentifier("wizardStartButton")
        })
    }

    // MARK: Actions

    private var startText: Text {
        if let translation { Text("Start — \(studied.flag) ← \(translation.flag)") } else { Text("Start") }
    }

    private var startAccessibilityLabel: String {
        if steps.contains(.paywall) { return String(localized: "Next") }
        guard let translation else { return String(localized: "Start") }
        return String(localized: "Start: \(studied.names.inline), translated into \(translation.names.inline)")
    }

    private func translationSubtitle(_ language: Language) -> String {
        if language == studied { return String(localized: "already chosen as the language you’re learning") }
        switch choices.status(term: studied, translation: language) {
        case .existing: return String(localized: "already exists — will open")
        case .restorable: return String(localized: "will return with its words")
        case .available, .sameAsStudied: return language.endonym == language.localizedName ? "" : language.endonym
        }
    }

    private func selectStudied(_ language: Language) {
        studied = language
        translation = choices.translation(afterStudying: language, current: translation)
    }

    private func continueAfterTranslation() {
        hasCatalog ? showTopics() : showDailyLoad()
    }

    private func downloadPack() {
        guard let translation else { return }
        // Back from the next step after a successful download: nothing left to download.
        guard offlinePack != .downloaded,
              let configuration = AppleTranslationAvailability.downloadConfiguration(from: studied, to: translation) else {
            continueAfterTranslation()
            return
        }
        downloads.markRequested(from: studied, to: translation)
        packConfiguration = configuration
    }

    /// Preselects the pair's stored topics (also from a deleted row that will return) before the
    /// topics step appears.
    private func showTopics() {
        guard let translation else { return }
        let id = WorkspaceID.make(term: studied.code, translation: translation.code)
        let stored = storedWorkspaces.filter { $0.id == id }
        let existing = stored.filter(\.isActive).first ?? stored.first
        topics = CatalogPlanner.topics(from: existing?.catalogTopicIDs ?? [])
        path.append(.topics)
    }

    /// Sets the preselected goal before the daily-load step appears (no haptic without a tap): the pair's
    /// existing goal (also from a deleted row that will return), else the default.
    private func showDailyLoad() {
        guard let translation else { return }
        let id = WorkspaceID.make(term: studied.code, translation: translation.code)
        let stored = storedWorkspaces.filter { $0.id == id }
        let existing = stored.filter(\.isActive).first ?? stored.first
        minutes = existing?.dailyMinutes.flatMap { DailyPlan.isAllowed($0) ? $0 : nil } ?? DailyPlan.defaultMinutes
        path.append(.dailyLoad)
    }

    /// First launch saves the reminder choice first; a denied permission keeps the step once (note shown), the next Start finishes.
    private func finish() async {
        guard !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }
        if presentation == .firstLaunch {
            let granted = await reminders.update(ReminderSettings(enabled: reminderEnabled, minutes: reminderMinutes))
            if reminderEnabled, !granted, !reminderDenied {
                reminderDenied = true
                return
            }
        }
        if steps.contains(.paywall) { path.append(.paywall) } else { start() }
    }

    private func start() {
        guard let translation else { return }
        // A free user may restore or open an existing pair, but a brand-new one needs Premium.
        guard premium.canCreateWorkspace(activeCount: workspaces.options.count,
                                         pairStatus: choices.status(term: studied, translation: translation)) else {
            paywall = .languages
            return
        }
        do {
            try workspaces.create(term: studied.code, translation: translation.code, dailyMinutes: minutes,
                                  catalogTopics: hasCatalog ? topics : nil)
            // First launch: the gate sees the active workspace and closes the cover.
            if presentation == .sheet { dismiss() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One wizard page: progress capsules, kicker, optional tile, title, message, content, an optional
/// footnote and a bottom action.
private struct WizardPage<Tile: View, Content: View, Action: View>: View {
    let step: Int
    let total: Int
    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    var footnote: LocalizedStringKey?
    @ViewBuilder var tile: Tile
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(step: Int, total: Int, title: LocalizedStringKey, message: LocalizedStringKey? = nil,
         footnote: LocalizedStringKey? = nil, @ViewBuilder tile: () -> Tile,
         @ViewBuilder content: () -> Content, @ViewBuilder action: () -> Action) {
        self.step = step
        self.total = total
        self.title = title
        self.message = message
        self.footnote = footnote
        self.tile = tile()
        self.content = content()
        self.action = action()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.l) {
                header
                content
                if let footnote { infoLine(footnote) }
                // At accessibility sizes the action scrolls with the content instead of covering it.
                if dynamicTypeSize.isAccessibilitySize { action }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppSpacing.l)
            .padding(.top, AppSpacing.xs)
            .padding(.bottom, AppSpacing.l)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .foregroundStyle(Color.appInk)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !dynamicTypeSize.isAccessibilitySize {
                action
                    .padding(.horizontal, AppSpacing.l)
                    .padding(.vertical, AppSpacing.s)
                    .background(Color.appBackground)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            StepCapsules(step: step, total: total)
                .padding(.bottom, AppSpacing.xs)
            tile
            Text("Step \(step) of \(total)")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
            Text(title)
                .font(.title.weight(.heavy))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.subtleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func infoLine(_ text: LocalizedStringKey) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AppSpacing.xs))
        return layout {
            Image(systemName: "info.circle")
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(Color.subtleText)
    }
}

extension WizardPage where Tile == EmptyView {
    init(step: Int, total: Int, title: LocalizedStringKey, message: LocalizedStringKey? = nil,
         footnote: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content,
         @ViewBuilder action: () -> Action) {
        self.init(step: step, total: total, title: title, message: message, footnote: footnote,
                  tile: { EmptyView() }, content: content, action: action)
    }
}

/// The language list card (one selectable row per language).
private struct LanguageChoiceCard: View {
    let languages: [Language]
    let selection: Language?
    let identifierPrefix: String
    let subtitle: (Language) -> String
    let isDisabled: (Language) -> Bool
    let select: (Language) -> Void
    @ScaledMetric(relativeTo: .title2) private var flagInset: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(languages.enumerated()), id: \.element.id) { index, language in
                if index > 0 {
                    Rectangle()
                        .fill(Color.appBorder)
                        .frame(height: 1)
                        .padding(.leading, AppSpacing.m + flagInset)
                        .accessibilityHidden(true)
                }
                row(language)
            }
        }
        .cardStyle(cornerRadius: AppRadius.card)
    }

    private func row(_ language: Language) -> some View {
        let isSelected = selection == language
        let disabled = isDisabled(language)
        let detail = subtitle(language)
        return Button {
            select(language)
        } label: {
            HStack(spacing: AppSpacing.s) {
                Text(language.flag)
                    .font(.title2)
                    .opacity(disabled ? 0.45 : 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: language.localizedName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.appInk)
                        .opacity(disabled ? 0.45 : 1)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(Color.subtleText)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: AppSpacing.xs)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.bold))
                        .foregroundStyle(Color.appAccentStrong)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AppSpacing.m)
            .padding(.vertical, AppSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(WorkspaceLabels.accessibilityName(of: language) + (detail.isEmpty || detail == language.endonym ? "" : ", " + detail))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix)-\(language.code)")
    }
}

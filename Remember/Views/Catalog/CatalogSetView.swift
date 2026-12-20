import SwiftUI
import SwiftData

/// One catalog set: progress, the "Learn set" action and every word of the set with a text status.
/// Read-only: words are written only by the Learn session (through `VocabularyStore`).
struct CatalogSetView: View {
    let set: CatalogSetKey

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(CatalogStore.self) private var catalog
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(\.modelContext) private var modelContext
    @State private var content = Content()
    @State private var previewItem: CatalogSetItem?
    @ScaledMetric(relativeTo: .title3) private var tile: CGFloat = 36
    @ScaledMetric(relativeTo: .footnote) private var barHeight: CGFloat = 6

    private var isAX: Bool { dynamicTypeSize.isAccessibilitySize }

    /// Everything the screen shows, as values. Built in `reload()` (on appear and after a save), never
    /// in `body`: reading every `Word` while rendering looped the render on a device store.
    private struct Content {
        var items: [CatalogSetItem] = []
        var action: CatalogSetAction = .done
    }

    var body: some View {
        let summary = CatalogSetProgress.summary(set, items: content.items)
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.l) {
                header(summary: summary, action: content.action)
                wordsSection(content.items)
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.top, AppSpacing.xs)
            .padding(.bottom, AppSpacing.l)
        }
        .background(Color.appBackground)
        .foregroundStyle(Color.appInk)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $previewItem) { item in
            CatalogWordPreview(item: item, pair: workspaces.pair)
                .reportsModal()
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in reload() }
        .onChange(of: workspaces.activeID) { dismiss() }
        .logsScreen(.catalogSet, [.catalogSet: .name(set.rawValue)])
    }

    /// The action comes from the store, so the screen and the session share one "due in the set".
    private func reload() {
        guard let active = workspaces.active else {
            content = Content()
            return
        }
        let storedWords = (try? modelContext.fetch(FetchDescriptor<Word>())) ?? []
        let items = catalog.setItems(for: active, set: set, storedWords: storedWords)
        let available = catalog.setEntries(for: active, set: set, storedWords: storedWords,
                                           excluding: [], limit: 1).count
        content = Content(items: items,
                          action: dailyStudy.setAction(setWords: items.compactMap(\.word), availableEntries: available))
    }

    // MARK: Header

    private func header(summary: CatalogSetSummary, action: CatalogSetAction) -> some View {
        let titleLayout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        let subtitle = "\(String(localized: "\(summary.met) of \(summary.total) in dictionary")) · \(String(localized: "\(summary.known) known"))"
        return VStack(spacing: AppSpacing.s) {
            VStack(alignment: .leading, spacing: AppSpacing.s) {
                titleLayout {
                    IconTile(set.topic.catalogSymbol, size: tile, font: .title3)
                    VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                        Text(verbatim: set.topic.title)
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("catalogSetTitle")
                        Text(verbatim: subtitle)
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Color.subtleText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                }
                // The subtitle's numbers are read once, as the value of the progress element.
                ProgressSegmentsBar(segments: summary.barSegments, height: barHeight)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(set.topic.title)
                    .accessibilityValue(summary.accessibilityValueText)
                    .accessibilityIdentifier("catalogSetProgress")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actionView(action)
        }
        .padding(AppSpacing.m)
        .cardStyle()
    }

    @ViewBuilder
    private func actionView(_ action: CatalogSetAction) -> some View {
        switch action {
        case .learn:
            NavigationLink(value: CatalogRoute.session(set)) { Text("Learn set") }
                .buttonStyle(PrimaryButtonStyle(kind: .accent))
                .accessibilityHint("Introduces this set’s new words, then reviews its due words")
                .accessibilityIdentifier("catalogSetLearnButton")
        case .review(let count):
            NavigationLink(value: CatalogRoute.session(set)) { Text("Review set · \(count)") }
                .buttonStyle(PrimaryButtonStyle(kind: .accent))
                .accessibilityHint("Reviews this set’s words that are due")
                .accessibilityIdentifier("catalogSetLearnButton")
        case .done:
            Label("Nothing to review in this set right now", systemImage: "checkmark.circle")
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("catalogSetDoneLine")
        }
    }

    // MARK: Words

    private func wordsSection(_ items: [CatalogSetItem]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Words · \(items.count)")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                    if offset > 0 {
                        Rectangle()
                            .fill(Color.appBorder)
                            .frame(height: 1)
                            .padding(.leading, isAX ? 0 : AppSpacing.m)
                            .accessibilityHidden(true)
                    }
                    wordRow(item)
                }
            }
            .cardStyle()
        }
    }

    private func wordRow(_ item: CatalogSetItem) -> some View {
        let isNew = item.status == .new
        let term = item.term
        let translation = item.translation
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        return Button { previewItem = item } label: {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: term)
                        .font(.headline)
                        .foregroundStyle(isNew ? Color.subtleText : Color.appInk)
                    Text(verbatim: translation)
                        .font(.subheadline)
                        .foregroundStyle(Color.subtleText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                if !isAX { Spacer(minLength: 0) }
                SetStatusPill(status: item.status)
            }
            .padding(.vertical, AppSpacing.s)
            .padding(.horizontal, AppSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(term), \(translation)"))
        .accessibilityValue(item.status.title)
        .accessibilityHint("Show the word")
        .accessibilityIdentifier("catalogSetWord-\(item.entry.id)")
    }
}

extension CatalogSetStatus {
    /// The text status; never colour only.
    var title: String {
        switch self {
        case .new: String(localized: "New")
        case .learning: String(localized: "Learning")
        case .known: String(localized: "Known")
        }
    }
}

/// Text status of a word in a set: new (muted), learning, known (outlined).
struct SetStatusPill: View {
    let status: CatalogSetStatus

    var body: some View {
        Text(status.title)
            .font(.caption.weight(.bold))
            .foregroundStyle(foreground)
            .padding(.horizontal, AppSpacing.xs)
            .padding(.vertical, AppSpacing.xxs)
            .background(background, in: Capsule())
            .overlay {
                if status == .known { Capsule().strokeBorder(Color.appMastery, lineWidth: 1) }
            }
            .fixedSize()
    }

    private var foreground: Color {
        switch status {
        case .new: .subtleText
        case .learning: .appInk
        case .known: .appMastery
        }
    }

    private var background: Color {
        switch status {
        case .new: .appSecondarySurface
        case .learning: .appAccentSoft
        case .known: .clear
        }
    }
}

/// Read-only preview of a set word (met or not): the intro card's face without actions.
struct CatalogWordPreview: View {
    let item: CatalogSetItem
    let pair: LanguagePair

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entry = item.entry
        let term = item.term
        let gloss = item.translation
        NavigationStack {
            ScrollView {
                CatalogEntryFace(
                    entry: entry, term: term, gloss: gloss, pair: pair,
                    accessibilityLabelText: "\(entry.set.displayName), \(item.status.title): \(term) — \(gloss), \(entry.partOfSpeech.title)",
                    identifier: "catalogWordPreview") {
                        SetStatusPill(status: item.status)
                    }
                    .padding(AppSpacing.l)
            }
            .background(Color.appBackground)
            .navigationTitle(Text(verbatim: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Color.appAccentText)
                        .accessibilityIdentifier("catalogWordPreviewClose")
                }
            }
        }
        .tint(Color.appAccentText)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

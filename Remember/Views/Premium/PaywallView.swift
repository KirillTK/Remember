import SwiftUI

/// Remember Premium paywall: the last onboarding step, a sheet at a gate, or a sheet from Account.
/// Prices come from the store (`PlanOffer`); nothing is hardcoded.
struct PaywallView: View {
    enum Context: Equatable {
        case onboarding(step: Int, total: Int)
        case feature(PremiumFeature)
        case account
    }

    let context: Context
    /// Onboarding: the wizard's "Start — 🇵🇱 ← 🇷🇺" text.
    var startLabel: Text?
    /// Onboarding: "Not now" and the success "Start" create the workspace.
    var onFinish: (() -> Void)?
    /// Feature `.scan`: the escape to the add-word sheet.
    var onManualAdd: (() -> Void)?

    @Environment(PremiumStore.self) private var premium
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedID = PremiumProducts.yearly
    @State private var didPurchase = false
    @ScaledMetric(relativeTo: .body) private var benefitTile: CGFloat = 32
    @ScaledMetric(relativeTo: .largeTitle) private var heroTile: CGFloat = 64

    private var isOnboarding: Bool { if case .onboarding = context { true } else { false } }
    private var isAX: Bool { dynamicTypeSize.isAccessibilitySize }
    private var selected: PlanOffer? { premium.plans.first { $0.id == selectedID } ?? premium.plans.first }

    var body: some View {
        Group {
            if isOnboarding {
                page
            } else {
                NavigationStack {
                    page
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { dismiss() }
                                    .tint(Color.appAccentText)
                                    .accessibilityIdentifier("paywallClose")
                            }
                        }
                }
                .presentationDragIndicator(.visible)
            }
        }
        .task { if !premium.hasPlans { await premium.loadPlans() } }
        .onDisappear { premium.dismissNotice() }
        .sensoryFeedback(.success, trigger: didPurchase)
    }

    @ViewBuilder
    private var page: some View {
        if didPurchase && isOnboarding {
            successPage
        } else {
            ScrollView {
                VStack(spacing: AppSpacing.m) {
                    header
                    plansBlock
                    if isAX { actions }
                }
                .padding(.horizontal, AppSpacing.l)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.l)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .foregroundStyle(Color.appInk)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if !isAX {
                    actions
                        .padding(.horizontal, AppSpacing.l)
                        .padding(.vertical, AppSpacing.s)
                        .background(Color.appBackground)
                }
            }
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        switch context {
        case .onboarding(let step, let total):
            VStack(alignment: .leading, spacing: AppSpacing.m) {
                StepCapsules(step: step, total: total)
                Text("Step \(step) of \(total)")
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Color.subtleText)
                heroAndBenefits
            }
        case .account:
            heroAndBenefits
        case .feature(let feature):
            featureHeader(feature)
        }
    }

    private var heroAndBenefits: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text("Remember Premium")
                    .font(.title2.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                Text("Learn without limits")
                    .font(.subheadline)
                    .opacity(0.75)
            }
            .foregroundStyle(Color.appOnAccent)
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous))
            VStack(alignment: .leading, spacing: AppSpacing.s) {
                benefit("text.viewfinder", "Scan as much as you like",
                        Text("Free: \(PremiumRules.freeScansPerDay) scans a day"))
                benefit("globe", "All language pairs", Text("Polish, English and German"))
                benefit("gamecontroller", "Word games", Text(verbatim: GameText.allTitles))
            }
        }
    }

    private func benefit(_ symbol: String, _ title: LocalizedStringKey, _ subtitle: Text) -> some View {
        HStack(spacing: AppSpacing.s) {
            IconTile(symbol, size: benefitTile, font: .body)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(title).font(.subheadline.weight(.semibold))
                subtitle.font(.footnote).foregroundStyle(Color.subtleText)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func featureHeader(_ feature: PremiumFeature) -> some View {
        VStack(spacing: AppSpacing.xs) {
            IconTile(featureSymbol(feature), size: heroTile, font: .largeTitle, radius: AppRadius.card)
                .padding(.top, AppSpacing.s)
            featureTitle(feature)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("paywallFeatureTitle")
            featureBody(feature)
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func featureSymbol(_ feature: PremiumFeature) -> String {
        switch feature {
        case .scan: "text.viewfinder"
        case .languages: "globe"
        case .games: "gamecontroller"
        }
    }

    private func featureTitle(_ feature: PremiumFeature) -> Text {
        switch feature {
        case .scan: Text("\(PremiumRules.freeScansPerDay) scans for today")
        case .languages: Text("More languages with Premium")
        case .games: Text("Word games are in Premium")
        }
    }

    private func featureBody(_ feature: PremiumFeature) -> Text {
        switch feature {
        case .scan: Text("Tomorrow you get \(PremiumRules.freeScansPerDay) again. Premium has no limit.")
        case .languages: Text("Learn another language alongside this one. Your current languages and words stay free.")
        case .games: Text("\(GameText.allTitles) on your own words.")
        }
    }

    // MARK: Plans

    @ViewBuilder
    private var plansBlock: some View {
        VStack(spacing: AppSpacing.s) {
            ForEach(premium.plans) { plan in planRow(plan) }
            if !premium.hasPlans && premium.notice == nil { ProgressView().padding(AppSpacing.m) }
        }
    }

    private func planRow(_ plan: PlanOffer) -> some View {
        let isYearly = plan.period == .year
        let isSelected = plan.id == selected?.id
        let discount = isYearly ? premium.yearlyDiscountPercent : nil
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        return Button {
            selectedID = plan.id
        } label: {
            HStack(spacing: AppSpacing.s) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.appAccentStrong : Color.subtleText)
                    .accessibilityHidden(true)
                layout {
                    VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                        HStack(spacing: AppSpacing.xs) {
                            Text(isYearly ? "Yearly" : "Monthly").font(.headline)
                            if let discount {
                                Text("−\(discount)%")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(Color.appOnAccent)
                                    .padding(.horizontal, AppSpacing.xs)
                                    .padding(.vertical, AppSpacing.xxs)
                                    .background(Color.appAccent, in: Capsule())
                            }
                        }
                        planSubtitle(plan)
                    }
                    if !isAX { Spacer(minLength: AppSpacing.xs) }
                    VStack(alignment: isAX ? .leading : .trailing, spacing: AppSpacing.xxs) {
                        Text(billed(plan)).font(.headline).monospacedDigit()
                        if isYearly, let perMonth = premium.perMonthText {
                            Text("\(perMonth)/month").font(.caption).foregroundStyle(Color.subtleText).monospacedDigit()
                        }
                    }
                }
                .multilineTextAlignment(.leading)
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .strokeBorder(isSelected ? Color.appAccentStrong : Color.appCardEdge, lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isSelected)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selectedID)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(planAccessibilityLabel(plan, discount: discount))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(isYearly ? "paywallPlan-yearly" : "paywallPlan-monthly")
    }

    @ViewBuilder
    private func planSubtitle(_ plan: PlanOffer) -> some View {
        if plan.period == .year {
            if let days = plan.trialDays {
                Text(verbatim: Self.trialLine(days: days, price: plan.displayPrice))
                    .font(.subheadline.weight(.semibold))
            }
        } else {
            Text("No free trial").font(.footnote).foregroundStyle(Color.subtleText)
        }
    }

    /// "7 days free, then $39.99/year".
    private static func trialLine(days: Int, price: String) -> String {
        String(localized: "\(String(localized: "\(days) days free")), then \(price)/year")
    }

    private func billed(_ plan: PlanOffer) -> String {
        plan.period == .year ? String(localized: "\(plan.displayPrice)/year") : String(localized: "\(plan.displayPrice)/month")
    }

    /// The billed amount first, then the plan, its trial, the monthly equivalent and the saving.
    private func planAccessibilityLabel(_ plan: PlanOffer, discount: Int?) -> String {
        var parts = [billed(plan)]
        if plan.period == .year {
            parts.append(String(localized: "Yearly"))
            if let days = plan.trialDays { parts.append(String(localized: "\(days) days free")) }
            if let perMonth = premium.perMonthText { parts.append(String(localized: "\(perMonth)/month")) }
            if let discount { parts.append(String(localized: "Save \(discount)%")) }
        } else {
            parts.append(String(localized: "Monthly"))
            parts.append(String(localized: "No free trial"))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: AppSpacing.xs) {
            Button(action: buy) {
                if premium.isPurchasing {
                    ProgressView()
                } else {
                    ctaLabel
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selected == nil || premium.isPurchasing)
            .accessibilityIdentifier("paywallPurchaseButton")
            secondaryAction
            if let notice = premium.notice { noticeLine(notice) }
            Text("Renews automatically until cancelled. Cancel anytime in Settings at least 24 hours before renewal.")
                .font(.caption)
                .foregroundStyle(Color.subtleText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            links
        }
    }

    @ViewBuilder
    private var ctaLabel: some View {
        if let plan = selected {
            if plan.period == .year {
                if let days = plan.trialDays {
                    Text("Try \(days) days free")
                } else {
                    Text("Subscribe for \(plan.displayPrice)/year")
                }
            } else {
                Text("Subscribe for \(plan.displayPrice)/month")
            }
        } else {
            Text("See plans")
        }
    }

    @ViewBuilder
    private var secondaryAction: some View {
        if isOnboarding {
            secondaryButton("Not now", id: "paywallNotNow") { onFinish?() }
        } else if context == .feature(.scan) {
            secondaryButton("Add word manually", id: "paywallManualAdd") { onManualAdd?() }
        }
    }

    private func secondaryButton(_ title: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .tint(Color.appAccentText)
        .accessibilityIdentifier(id)
    }

    private func noticeLine(_ notice: PremiumStore.Notice) -> some View {
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AppSpacing.xs))
        return layout {
            CalmNote(text: Self.noticeText(notice))
            if notice == .plansUnavailable {
                Button("Try again") { Task { await premium.loadPlans() } }
                    .font(.footnote.weight(.semibold))
                    .tint(Color.appAccentText)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("paywallRetry")
            }
        }
    }

    static func noticeText(_ notice: PremiumStore.Notice) -> String {
        switch notice {
        case .plansUnavailable: String(localized: "Couldn’t load the plans. Check the connection and try again.")
        case .pendingApproval: String(localized: "The purchase is waiting for approval.")
        case .purchaseFailed: String(localized: "The purchase didn’t go through. Try again later.")
        case .restoreFailed: String(localized: "Couldn’t restore purchases. Try again later.")
        case .nothingToRestore: String(localized: "No active subscription found for this Apple ID.")
        }
    }

    private var links: some View {
        let layout = isAX
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: AppSpacing.l))
        return layout {
            Button {
                Task {
                    await premium.restore()
                    if premium.isPremium { succeed() }
                }
            } label: { linkLabel("Restore") }
                .disabled(premium.isRestoring)
                .accessibilityIdentifier("paywallRestore")
            Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                linkLabel("Terms")
            }
            .accessibilityIdentifier("paywallTerms")
            Link(destination: SupportLinks.privacyPolicy(preferredLocalization: Bundle.main.preferredLocalizations.first)) {
                linkLabel("Privacy")
            }
            .accessibilityIdentifier("paywallPrivacy")
        }
        .font(.footnote)
        .tint(Color.appAccentText)
    }

    private func linkLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    private func buy() {
        guard let plan = selected else { return }
        Task {
            if await premium.purchase(plan) { succeed() }
        }
    }

    /// A purchase or a restore made the user Premium: onboarding shows success, a sheet closes.
    private func succeed() {
        didPurchase = true
        if !isOnboarding { dismiss() }
    }

    // MARK: Success (onboarding)

    private var successPage: some View {
        VStack(spacing: AppSpacing.xs) {
            Spacer()
            IconTile("checkmark", size: heroTile, font: .largeTitle, radius: AppRadius.card,
                     background: .appMasterySurface, glyph: .appMastery)
            Text("Premium is on")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            Group {
                if let status = premium.status, status.isTrial, let date = status.expiresText {
                    Text("Free trial until \(date). Cancel anytime in Account.")
                } else {
                    Text("All Premium features are unlocked.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.subtleText)
            .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, AppSpacing.l)
        .frame(maxWidth: .infinity)
        .background(Color.appBackground.ignoresSafeArea())
        .foregroundStyle(Color.appInk)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom) {
            Button { onFinish?() } label: { startLabel ?? Text("Start") }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, AppSpacing.l)
                .padding(.vertical, AppSpacing.s)
                .background(Color.appBackground)
                .accessibilityIdentifier("paywallSuccessStart")
        }
    }
}

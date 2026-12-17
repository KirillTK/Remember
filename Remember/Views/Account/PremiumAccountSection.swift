import SwiftUI
import StoreKit

/// Account: the free upsell hero (3a) and the Premium Subscription section (3b/3c).
extension AccountView {
    @ViewBuilder var premiumHero: some View {
        if premium.isFree {
            VStack(spacing: AppSpacing.xs) {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    HStack {
                        Text("Remember Premium")
                            .font(.title3.weight(.heavy))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: AppSpacing.xs)
                        Image(systemName: "sparkles").accessibilityHidden(true)
                    }
                    Text("Unlimited scans, all languages, games")
                        .font(.subheadline)
                    Button { showingPaywall = true } label: {
                        if let days = premium.trialDays { Text("Try \(days) days free") } else { Text("See plans") }
                    }
                    .buttonStyle(PrimaryButtonStyle(kind: .inverse))
                    .padding(.top, AppSpacing.xs)
                    .accessibilityIdentifier("premiumHeroButton")
                }
                .foregroundStyle(Color.appOnAccent)
                .padding(AppSpacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("premiumHeroCard")
                Button { Task { await premium.restore() } } label: {
                    Text("Restore purchases")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .tint(Color.appAccentText)
                .disabled(premium.isRestoring)
                .accessibilityIdentifier("premiumRestoreButton")
                if let notice = premium.accountNotice {
                    CalmNote(text: PaywallView.noticeText(notice))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder var subscriptionSection: some View {
        if let status = premium.status {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("Subscription")
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Color.subtleText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    statusRow(status)
                    rowDivider
                    supportRow(icon: "gearshape", title: "Manage subscription",
                               subtitle: Text(status.willRenew ? "Change plan or cancel" : "Resume or change plan"),
                               subtitleHiddenFromVoiceOver: false, trailing: "chevron.right", isLink: false,
                               identifier: "manageSubscriptionRow") { showingManage = true }
                    rowDivider
                    supportRow(icon: "arrow.counterclockwise", title: "Restore purchases",
                               subtitle: premium.accountNotice.map { Text(verbatim: PaywallView.noticeText($0)) } ?? Text(verbatim: ""),
                               subtitleHiddenFromVoiceOver: false, trailing: "chevron.right", isLink: false,
                               identifier: "restorePurchasesRow") { Task { await premium.restore() } }
                        .disabled(premium.isRestoring)
                }
                .cardStyle()
            }
        }
    }

    private func statusRow(_ status: PremiumStatus) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(spacing: AppSpacing.s))
        return layout {
            IconTile("sparkles", size: 36, font: .body)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(status.period == .year ? "Premium · Yearly" : "Premium · Monthly")
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                if let date = status.expiresText {
                    Group {
                        if !status.willRenew {
                            Text("Cancelled · available until \(date)")
                        } else if status.isTrial {
                            Text("Free trial until \(date)")
                        } else {
                            Text("Renews on \(date)")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.subtleText)
                }
            }
            .multilineTextAlignment(.leading)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: AppSpacing.xs) }
            if status.willRenew { SoftPill("Active") }
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("premiumStatusRow")
    }
}

/// The Account sheets of Premium: the paywall and the system manage-subscription sheet.
struct PremiumAccountSheets: ViewModifier {
    @Binding var showsPaywall: Bool
    @Binding var showsManage: Bool
    @Environment(PremiumStore.self) private var premium

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsPaywall) { PaywallView(context: .account) }
            .manageSubscriptionsSheet(isPresented: $showsManage)
            // The user may have changed the plan in the system sheet.
            .onChange(of: showsManage) { _, shown in
                if !shown { Task { await premium.refresh() } }
            }
    }
}

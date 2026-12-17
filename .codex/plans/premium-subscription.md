# Premium subscription: paywall, StoreKit 2, freemium gates

Base: `878b1eb` on `feature/study-reminders`. Mockups: `.codex/plans/premium-subscription/mockups.html`
(variant A: A1–A3; marking: 2a–2d; Account: 3a–3c).

## Goal

Add Remember Premium as two auto-renewable StoreKit 2 subscriptions (monthly and yearly, with a 7-day
trial on yearly). Free users keep the whole learning core. Premium unlocks three things: unlimited
camera scans (free users get 5 a day), more than one language pair, and word games. Users see the
paywall once as the last onboarding step, and again as a sheet when they hit a gate. Account shows
an upsell card or the subscription status. There is no server, no new dependency and no Supabase
change.

## Constraints (user, verbatim)

> спроектируй мне paywall и оплату по подписее - я ожидаю что подписка либо на год либо на месяц -
> цена - проанализируй у конкурентов какая средняя? ... перед тем как пистаь план - давай подумаем
> какие фичи можно гейтить

Also: the smallest working solution, no new dependencies, no unrequested abstractions; the AGENTS.md
invariants and verification rules win.

## Decisions

Made by the user:

- **D1** Two auto-renewable subscriptions in one subscription group, monthly and yearly. Prices are set
  in App Store Connect: $5.99/month and $39.99/year, with a 7-day free trial (introductory offer) on
  yearly only (chosen by the user after the competitor price discussion). The app never hardcodes
  prices. It shows `Product.displayPrice` and
  computes the yearly discount % and per-month price from the two products. Only product IDs are in
  code.
- **D2** Native StoreKit 2, with no RevenueCat and no server. Entitlement comes from verified
  `Transaction.currentEntitlements` plus a `Transaction.updates` listener. No Supabase changes. A
  `.storekit` configuration file is used for local testing.
- **D3** Freemium. Gated (Premium):
  - (a) camera scans beyond 5 per local calendar day;
  - (b) more than one language pair. Creating a second pair needs Premium. Existing pairs always stay
    accessible, and words are never hidden or locked;
  - (c) word games (`GameKind`: trueFalse, timedPairs, memory).

  Not gated: own dictionary, the Today guided session (including listening and letter tiles),
  flashcards/quiz, catalog sets, sync/backup, account and reminders.
- **D4** Onboarding paywall: the last step of `WorkspaceWizardView` on first launch only (after the
  daily load). It is a custom screen (variant A, not `SubscriptionStoreView`) with a "Not now"
  secondary action. The same view is reused as a sheet at a gate, with the triggering feature first
  (mockup 2d for scan).
- **D5** Premium marking follows mockup section 2:
  - a soft "Premium" pill on game tiles and on "New language…";
  - the scan button shows "N of 5 left" when ≤ 2 remain (hidden for Premium);
  - Account shows a hero upsell card (3a) or a Subscription section (3b/3c) with "Manage
    subscription" (`manageSubscriptionsSheet`) and "Restore purchases" (`AppStore.sync()`);
  - SF Symbols: `text.viewfinder`, `gamecontroller`, `globe`, `sparkles`, `GameKind.symbol`.
- **D6** Apple requirements on the paywall: price and period, trial terms, Restore, Terms of Use (the
  Apple standard EULA) and the Privacy policy (`SupportLinks`).

Made by this plan (implementer follows them; the user can still override them):

- **P1** Product IDs are `com.kirilltk.remember.premium.monthly` and
  `com.kirilltk.remember.premium.yearly`, in the group "Remember Premium". These IDs cannot be
  changed later in App Store Connect (see O1).
- **P2** One scan = one recognized text handed to the result sheet (`ScannerScreen.onPick`). Opening
  and closing the camera without picking costs nothing. Premium users never record scans. The
  `UITEST_PREFILL` path never counts.
- **P3** The counter is per device in `UserDefaults` and is not synced. A reinstall resets it
  (accepted).
- **P4** (revised) Only a brand-new pair needs Premium. Restoring a soft-deleted pair is always
  free, because the Languages footer promises that a deleted pair "comes back"
  (WorkspaceManagerView.swift:45). Opening an existing pair is free too. There are two checks:
  - Entry ("New language…" / "Add language"): allowed when
    `isPremium || activeCount == 0 || hasDeletedPairs`.
  - Wizard finish (sheet presentation): a free user with ≥ 1 active pair may finish only when
    `WorkspaceWizardChoices.status(term:translation:)` is `.restorable` or `.existing`. A new
    (`.available`) pair opens the paywall sheet (`.languages`) instead of creating it.

  Pairs pulled by sync and pairs created while Premium stay usable after Premium ends.
- **P5** The onboarding paywall step is included only when all of these hold:
  - presentation is `.firstLaunch`;
  - the user is not Premium;
  - plans loaded.

  Once the user is on the step, it stays counted. A device that cannot load products (offline,
  storefront without purchases) skips the paywall and never sees a broken one.
- **P6** After a successful purchase, a gate sheet just dismisses with `.success` haptic, and the
  unlocked feature is tapped again. The onboarding paywall shows A3 instead. "Add word manually"
  (2d) dismisses the paywall and opens `AddWordView`.
- **P7** UI-test mode defaults to Premium when `UITEST_PREMIUM` is absent. Existing E2E suites
  (wizard step counts, games, workspaces, scan) therefore stay unchanged. New tests opt into `free`.

## Acceptance criteria

- **AC-1** First launch, free, plans loaded: after "How much time per day?" the primary button reads
  "Next". The next step is the paywall. Its capsules show the paywall as the last step. Yearly is
  preselected, and the CTA reads "Try 7 days free".
- **AC-2** On the onboarding paywall:
  - selecting Monthly changes the CTA to "Subscribe for <monthly displayPrice>/month";
  - "Not now" creates the workspace and opens Today with no Premium.
- **AC-3** An onboarding purchase shows A3: "Premium is on" plus the trial end date, or "All Premium
  features are unlocked". "Start — <flags>" creates the workspace. Account then shows the
  Subscription section with the bought plan.
- **AC-4** A Premium user, or a device with no loaded plans, finishes the wizard with "Start" on the
  daily-load step, and no paywall step is shown or counted.
- **AC-5** Free user scans:
  - every scan entry point opens the scanner while scans remain today: Today FAB, Dictionary FAB,
    camera card, empty-state scan button and the Home Screen quick action;
  - each picked text uses one scan;
  - with 0 left, every entry point opens the paywall sheet with the scan header (2d) instead of the
    camera;
  - "Add word manually" opens the add-word sheet;
  - at local midnight the count resets to 5.
- **AC-6** With ≤ 2 scans left, a free user sees the scan FAB label "Scan" plus "N of 5 left", and
  VoiceOver reads "N of 5 scans left today". Premium users and free users with ≥ 3 left see the
  current icon-only FAB. With scans left, tapping it still opens the scanner.
- **AC-7** Games for a free user:
  - the picker cards show a "Premium" pill, and their VoiceOver value is "Premium required";
  - tapping a card opens the paywall sheet with the games header and never starts a round;
  - after a purchase the same card starts the game;
  - the Today warm-up card still opens the picker.
- **AC-8** Language pairs for a free user with ≥ 1 active pair:
  - Without deleted pairs: "New language…" in the title menu shows a "Premium" subtitle and opens
    the paywall sheet with the languages header. "Add language" in Languages opens the same sheet.
  - With a deleted pair: both entries open the wizard. Restoring the deleted pair works free and its
    words come back. Choosing a brand-new pair and tapping Start opens the paywall sheet, and no
    workspace is created.
  - Switching between existing pairs keeps working, and deleting a pair keeps its current
    behaviour.
  - No word is hidden.
- **AC-9** Account for a free user shows the 3a hero: "Remember Premium", a CTA that opens the
  paywall, and "Restore purchases" below.
- **AC-10** Account for a Premium user shows the Subscription section:
  - 3b: plan, renew date or trial end, "Active" pill;
  - 3c when auto-renew is off: "Cancelled · available until <date>", no pill;
  - "Manage subscription" opens the system manage sheet;
  - "Restore purchases" runs `AppStore.sync()`.
- **AC-11** Every paywall shows price and period, the trial terms when eligible, an auto-renew line,
  Restore, Terms (Apple standard EULA) and Privacy. If plans fail to load, a calm `info.circle` note
  and "Try again" appear, the CTA is disabled, and "Not now"/"Close" still work.
- **AC-12** Purchase outcomes:
  - cancelled: no message;
  - pending (Ask to Buy): calm note "The purchase is waiting for approval.";
  - failed: calm note "The purchase didn’t go through. Try again later.";
  - Restore with nothing to restore: "No active subscription found for this Apple ID."
- **AC-13** Entitlement follows StoreKit: a purchase, renewal, refund or revocation from
  `Transaction.updates`, or an expiry noticed on return to foreground, updates every gate without a
  relaunch. Unverified transactions never grant Premium.
- **AC-14** All new strings have en and ru (all plural forms) in `Localizable.xcstrings`. The build
  has zero warnings. `scripts/check-localization.sh` passes.

## Design spec

Tokens only (DESIGN.md). One accent primary per state. State is never colour-only. 44 pt targets.
AX sizes stack rows. Every animation has a Reduce Motion branch.

### Paywall (`Views/Premium/PaywallView.swift`)

The paywall has three contexts:

- `.onboarding(step:total:)`: A1/A2/A3, inside the wizard's `NavigationStack`, no close button;
- `.feature(PremiumFeature)`: a sheet; `PremiumFeature` is `.scan`, `.languages` or `.games`; 2d
  style;
- `.account`: a sheet with the A1 body and a "Close" button.

**Layout.** A `ScrollView` with a `VStack(spacing: AppSpacing.m)`, horizontal padding `AppSpacing.l`.
Bottom actions sit in `.safeAreaInset(edge: .bottom)` on `appBackground`, like `WizardPage`. At AX
sizes they scroll with the content.

**Header by context:**

- Onboarding:
  - `StepCapsules(step:total:)` on top, plus a hidden-from-view "Step N of M" accessibility label as
    in `WizardPage`.
  - A hero card: `appAccent` fill, radius `hero`, padding `m`. Title "Remember Premium" in
    `.title2.weight(.heavy)`, `appOnAccent`. Subtitle "Learn without limits" in `.subheadline`,
    `appOnAccent.opacity(0.75)` (same pattern as Today's empty card).
  - The benefit list: three rows, each an `IconTile(symbol, size: @ScaledMetric 32, font: .body)` plus
    a title (`.subheadline.weight(.semibold)`, ink) and a subtitle (`.footnote`, `subtleText`), one
    combined accessibility element each:
    1. `text.viewfinder` "Scan as much as you like" / "Free: 5 scans a day" (`PremiumRules.freeScansPerDay`)
    2. `globe` "All language pairs" / "Polish, English and German"
    3. `gamecontroller` "Word games" / `GameText.allTitles`
- Account: hero and benefits as in onboarding, without capsules.
- Feature (2d): a centred 64 pt `IconTile` (`text.viewfinder` / `globe` / `gamecontroller`, radius
  `card`), a `.title3.bold` title (header trait, id `paywallFeatureTitle`) and a `.subheadline`
  `subtleText` body (copy table below). There is no benefit list (as in 2d).

**Plan rows** (both contexts, yearly first, yearly preselected):

- Each row is a `Button` with `.isSelected`, id `paywallPlan-yearly` / `paywallPlan-monthly`.
- Card: `cardBackground`, radius `card`, minimum height 56, padding `m`. Border: 2 pt
  `appAccentStrong` when selected, 1 pt `appCardEdge` otherwise.
- Radio: `largecircle.fill.circle` in `appAccentStrong`, or `circle` in `subtleText`.
- Title: `.headline` "Yearly"/"Monthly". The yearly title has a discount pill "−44%" (`appAccent`
  fill, `appOnAccent` `.caption.weight(.heavy)`, `Capsule`). The pill is hidden when the discount is
  nil.
- Subtitle:
  - yearly with an eligible trial: "7 days free, then $39.99/year" in `.subheadline.weight(.semibold)`,
    `appInk`. It is readable, not fine print, because the trial is what the CTA offers;
  - yearly without a trial: none;
  - monthly: "No free trial" (`.footnote`, `subtleText`).
- Trailing, right-aligned. The billed price is the most prominent price in the row (Apple 3.1.2):
  - yearly: `.headline` `.monospacedDigit()` "$39.99/year", with a `.caption` `subtleText` line
    "$3.33/month" below;
  - monthly: `.headline` "$5.99/month".
- At AX sizes the trailing block moves below the text.
- Selection change: `.sensoryFeedback(.selection)`, border change `.snappy(duration: 0.25)`, no
  animation with Reduce Motion.
- Accessibility label, billed amount first: "Yearly, $39.99/year, 7 days free, $3.33/month, save
  44%". Monthly: "Monthly, $5.99/month, no free trial".

**Bottom actions:**

1. CTA, `PrimaryButtonStyle()` (accent), id `paywallPurchaseButton`. It shows a `ProgressView` and
   is disabled while purchasing or without plans. Label:
   - yearly with trial: "Try 7 days free" (plural on days);
   - yearly without trial: "Subscribe for $39.99/year";
   - monthly: "Subscribe for $5.99/month".
2. Secondary: a system `Button`, `appAccentText`, `.body.weight(.semibold)`, minimum height 44:
   - onboarding: "Not now", id `paywallNotNow`;
   - feature `.scan`: "Add word manually", id `paywallManualAdd`;
   - other feature contexts and account: none, since "Close" is in the toolbar.
3. Notice line, when the store has one: `info.circle` `.footnote` `subtleText`. When plans failed it
   adds an inline "Try again" button (id `paywallRetry`).
4. Fine print: `.caption`, `subtleText`, centred, "Renews automatically until cancelled. Cancel
   anytime in Settings at least 24 hours before renewal."
5. Links row: `HStack(spacing: AppSpacing.l)`, or a `VStack` at AX sizes; `.footnote`,
   `appAccentText`, each item a 44 pt hit frame:
   - "Restore" (id `paywallRestore`);
   - `Link` "Terms" to `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/` (id
     `paywallTerms`);
   - `Link` "Privacy" to `SupportLinks.privacyPolicy(...)` (id `paywallPrivacy`).

**Sheet chrome** (feature and account contexts): a `NavigationStack` with an inline empty title.
`ToolbarItem(.cancellationAction)` holds "Close" (id `paywallClose`, `appAccentText`).
`.presentationDragIndicator(.visible)`.

**Success (A3, onboarding only):**

- A centred `IconTile("checkmark", size: 64, font: .largeTitle, radius: AppRadius.card)` with
  `background: .appMasterySurface, glyph: .appMastery`.
- A `.title3.bold` title "Premium is on".
- A `.subheadline` `subtleText` body: "Free trial until <date>. Cancel anytime in Account." during a
  trial, otherwise "All Premium features are unlocked."
- A bottom accent CTA "Start — 🇵🇱 ← 🇷🇺" (the wizard passes its label), id `paywallSuccessStart`.
- `.sensoryFeedback(.success)` on appear.

### Premium marking

- **`SoftPill`** (`Views/Components/SoftPill.swift`, used by the game picker and Account): text in
  `.caption.weight(.heavy)`, `appAccentText` on `appAccentSoft`, `Capsule`, padding `xs`/`xxs`.
  Contrast is 4.54 in light mode and about 10 in dark. The text says the state, so it is never
  colour-only.
- **Game picker card (2a)**, when locked:
  - a `SoftPill("Premium")` trails the title in an `HStack(title, Spacer, pill)`;
  - the chevron stays;
  - the `NavigationLink` becomes a `Button` that opens the paywall;
  - the accessibility value is "Premium required";
  - the card keeps the id `gameCard-<kind>`.
- **Scan FAB (2b)**, when `premium.scanCaption(now:)` is non-nil:
  - the scan button becomes `HStack(spacing: xs)` with the `text.viewfinder` icon and a
    `VStack(alignment: .leading)` of "Scan" (`.subheadline.weight(.bold)`, ink) and "2 of 5 left"
    (`.caption2.weight(.semibold)`, `subtleText`, `.monospacedDigit()`);
  - horizontal padding `s`, height `fabSize - 4`, same card background, edge and shadow;
  - at AX sizes the caption still shows and the button keeps its width (`fixedSize`);
  - the accessibility value is "2 of 5 scans left today";
  - otherwise the button is unchanged.
- **Title menu (2c)**, when the user cannot add a pair: `Button { … } label: { Label("New language…",
  systemImage: "plus"); Text("Premium") }`. iOS renders the second `Text` as the menu subtitle. A
  menu cannot hold a custom pill, so the subtitle is the menu form of the pill.
- **Languages sheet**: the "Add language" row gets a trailing `SoftPill("Premium")` when locked.

### Account (3a–3c), `Views/Account/PremiumAccountSection.swift`

Placement:

- The free hero (3a) goes on top, after `AuthErrorLine`/the deleted notice when signed out and after
  `accountCard` when signed in, before `StreakSection`.
- The Subscription section (3b/3c) goes after `supportSection`, before sign-out and delete.

This deviates from mockup 3b, which shows the section on top. Under the E2E Premium default (P7) a
top section would push the rows the existing Account, StudyPlan, Reminder, Streak, Sync and
Workspace E2E tests tap below the fold. At the bottom it moves nothing they use without
`scrollTo`: sign-out and delete already scroll to their rows.

- **Free (3a):**
  - A hero card: `appAccent`, radius `hero`, padding `m`. Title row "Remember Premium"
    (`.title3.weight(.heavy)`) plus a `sparkles` image (`appOnAccent`, hidden from accessibility).
    Body "Unlimited scans, all languages, games" (`.subheadline`).
  - An inverse CTA (`PrimaryButtonStyle(kind: .inverse)`): "Try 7 days free" when the yearly trial
    is eligible, otherwise "See plans". It opens `PaywallView(.account)`. Id `premiumHeroButton`; the
    card id is `premiumHeroCard`.
  - Below the card: a "Restore purchases" secondary button (id `premiumRestoreButton`) and the
    notice line.
- **Premium (3b/3c):** the kicker "Subscription" (same style as "Support"), then a card in the
  `supportRow` style. The row helper is reused, so `supportRow` becomes `fileprivate` → internal.
  1. Status row (not a button; id `premiumStatusRow`, combined):
     - `sparkles` with "Premium · Yearly" or "Premium · Monthly";
     - subtitle "Renews on <date>", "Free trial until <date>" or "Cancelled · available until
       <date>" (`date: .long`);
     - trailing `SoftPill("Active")` only when it will renew.
  2. "Manage subscription" with `gearshape` and subtitle "Change plan or cancel" (3c: "Resume or
     change plan"). It opens `.manageSubscriptionsSheet(isPresented:)`; on close it refreshes the
     status. Id `manageSubscriptionRow`.
  3. "Restore purchases" with `arrow.counterclockwise`. Id `restorePurchasesRow`.

### Copy (Localizable.xcstrings, en / ru)

| en | ru |
|---|---|
| Remember Premium | Remember Premium |
| Learn without limits | Учите без ограничений |
| Scan as much as you like | Сканируйте сколько угодно |
| Free: %lld scans a day (plural) | Бесплатно — %lld скан/скана/сканов в день |
| All language pairs | Все языковые пары |
| Polish, English and German | Польский, английский и немецкий |
| Word games | Игры со словами |
| Yearly / Monthly | Год / Месяц |
| −%lld%% | −%lld%% |
| %lld days free, then %@/year (plural) | %lld день/дня/дней бесплатно, затем %@/год |
| %@/year | %@/год |
| %@/month | %@/мес |
| No free trial | Без пробного периода |
| Try %lld days free (plural) | Попробовать %lld день/дня/дней бесплатно |
| Subscribe for %@/year | Оформить за %@/год |
| Subscribe for %@/month | Оформить за %@/мес |
| Not now | Не сейчас |
| Restore / Terms / Privacy | Восстановить / Условия / Конфиденциальность |
| Renews automatically until cancelled. Cancel anytime in Settings at least 24 hours before renewal. | Продлевается автоматически, пока вы не отмените. Отменить можно в Настройках не позднее чем за 24 часа до продления. |
| Couldn’t load the plans. Check the connection and try again. | Не удалось загрузить тарифы. Проверьте подключение и попробуйте снова. |
| Try again | existing key, keep its ru value «Ещё раз» (do not overwrite) |
| The purchase is waiting for approval. | Покупка ждёт подтверждения. |
| The purchase didn’t go through. Try again later. | Покупка не прошла. Попробуйте позже. |
| No active subscription found for this Apple ID. | Для этого Apple ID нет активной подписки. |
| Premium is on | Premium включён |
| Free trial until %@. Cancel anytime in Account. | Пробный период до %@. Отменить можно в Аккаунте. |
| All Premium features are unlocked. | Все возможности Premium открыты. |
| %lld scans for today (plural) | %lld скан/скана/сканов на сегодня |
| Tomorrow you get %lld again. Premium has no limit. | Завтра снова будет %lld. С Premium — без ограничений. |
| Add word manually | Добавить слово вручную |
| More languages with Premium | Больше языков с Premium |
| Learn another language alongside this one. Your current languages and words stay free. | Учите ещё один язык параллельно. Ваши языки и слова остаются бесплатными. |
| Word games are in Premium | Игры — в Premium |
| %@ on your own words. | %@ на ваших словах. |
| Premium | Premium |
| Premium required | Требуется Premium |
| Scan | Скан |
| %lld of %lld left | Осталось %lld из %lld |
| %lld of %lld scans left today | Сегодня осталось сканов: %lld из %lld |
| Unlimited scans, all languages, games | Безлимитный скан, все языки, игры |
| See plans | Посмотреть тарифы |
| Restore purchases | Восстановить покупки |
| Subscription | Подписка |
| Premium · Yearly / Premium · Monthly | Premium · Год / Premium · Месяц |
| Renews on %@ | Продлится %@ |
| Free trial until %@ | Пробный период до %@ |
| Cancelled · available until %@ | Отменена · доступна до %@ |
| Active | Активна |
| Manage subscription | Управлять подпиской |
| Change plan or cancel / Resume or change plan | Сменить план или отменить / Возобновить или сменить план |
| Close | existing key «Закрыть», reuse |

Russian "Year/Month" in the plan title follows the mockup. Keep "Remember Premium" and "Premium" as
the brand in both languages.

## Changes by file

### Model / Services

- **`Remember/Services/Premium/PremiumRules.swift`** (new): pure logic only, no StoreKit import.
  - `enum PremiumProducts { static let monthly = "com.kirilltk.remember.premium.monthly"; static let yearly = "…yearly"; static let all = [yearly, monthly] }`
  - `enum PremiumFeature: Hashable, Identifiable { case scan, languages, games }`
  - `enum PremiumRules`:
    - `freeScansPerDay = 5`, `scanCaptionThreshold = 2`;
    - `canOpenAddWorkspace(isPremium:activeCount:hasDeletedPairs:) -> Bool`, which is
      `isPremium || activeCount == 0 || hasDeletedPairs` (P4 entry);
    - `canCreateWorkspace(isPremium:activeCount:pairStatus: WorkspaceWizardChoices.PairStatus) -> Bool`,
      which is `isPremium || activeCount == 0 || pairStatus == .restorable || pairStatus == .existing`
      (P4 finish). The `.sameAsStudied` status is never reached at finish;
    - `yearlyDiscountPercent(monthly: Decimal, yearly: Decimal) -> Int?` returns
      `floor((1 - yearly / (monthly * 12)) * 100)`, or nil when monthly ≤ 0 or the result < 1.
      Floor never overstates the saving; 5.99/39.99 gives 44;
    - `perMonth(yearly: Decimal) -> Decimal` returns `yearly / 12` (formatting rounds per currency);
    - `trialDays(unitIsWeek: Bool, value: Int) -> Int`, so the StoreKit adapter stays thin.
  - `struct ScanAllowance: Codable, Equatable { var day: Date?; var used: Int }`:
    - `remaining(now:calendar:) -> Int` is `max(0, freeScansPerDay - usedToday)`, where `usedToday`
      is 0 when `day` is not `calendar.startOfDay(for: now)`;
    - `mutating record(now:calendar:)` resets on a new day, then adds 1.
- **`Remember/Services/Premium/SubscriptionBackend.swift`** (new):
  - `enum PlanPeriod: String { case month, year }`.
  - `struct PlanOffer: Identifiable, Equatable { id: String; period: PlanPeriod; displayPrice: String; price: Decimal; priceFormat: Decimal.FormatStyle.Currency; trialDays: Int? }`.
    `trialDays` is non-nil only for an eligible free-trial intro offer. It has
    `func format(_ amount: Decimal) -> String`.
  - `struct PremiumStatus: Equatable { period: PlanPeriod; expiresAt: Date?; willRenew: Bool; isTrial: Bool }`.
  - `enum PurchaseOutcome { case purchased, pending, cancelled }`.
  - `@MainActor protocol SubscriptionBackend: AnyObject` with:
    - `loadPlans() async throws -> [PlanOffer]`
    - `currentStatus() async -> PremiumStatus?`
    - `purchase(planID: String) async throws -> PurchaseOutcome`
    - `restore() async throws -> Bool` (false = the user cancelled)
    - `transactionUpdates() -> AsyncStream<Void>`
  - `final class StaticSubscriptionBackend: SubscriptionBackend` (like `StaticAuthBackend`, not
    DEBUG-only because previews and the unit-test host use it):
    - `init(status: PremiumStatus? = nil, plans: [PlanOffer] = StaticSubscriptionBackend.samplePlans, failsLoad: Bool = false)`;
    - `purchase` sets the status (a yearly purchase with a trial gives `isTrial: true`,
      `expiresAt: now + 7 days`) and returns `.purchased`;
    - `restore` is a no-op returning true;
    - updates is an empty never-ending stream;
    - `failsLoad: true` makes `loadPlans` throw (used by `UITestPremium.freeNoPlans`);
    - `samplePlans` are yearly "$39.99" (39.99, trial 7) and monthly "$5.99" (5.99), currency
      "USD".
- **`Remember/Services/Premium/StoreKitSubscriptionBackend.swift`** (new; the only `import StoreKit`
  in Services):
  - `loadPlans`: `Product.products(for: PremiumProducts.all)` maps to `PlanOffer`. The period comes
    from `subscription.subscriptionPeriod.unit` (`.year` → year, otherwise month). The trial comes
    from `subscription.introductoryOffer` with `paymentMode == .freeTrial`, and only if
    `await subscription.isEligibleForIntroOffer`. Products are cached by ID.
  - `currentStatus`:
    - iterate `Transaction.currentEntitlements` and keep `.verified` transactions with
      `productID ∈ all` and `revocationDate == nil`. Take the latest `expirationDate`.
      There is no manual `expirationDate > now` filter: StoreKit already drops expired
      subscriptions from `currentEntitlements` and keeps them during the billing grace period, which a
      date filter would wrongly lock. The selection is a pure helper,
      `PremiumRules.pickEntitlement(_ candidates: [(productID: String, expiresAt: Date?, revoked: Bool)]) -> index?`,
      so it can be unit-tested without StoreKit;
    - `willRenew` comes from `await transaction.subscriptionStatus?.renewalInfo` when verified
      (`willAutoRenew`), default true;
    - `isTrial` is `transaction.offer?.type == .introductory && transaction.offer?.paymentMode == .freeTrial`.
  - `purchase`:
    - `product.purchase()`;
    - `.success(.verified(t))` → `await t.finish()` → `.purchased`;
    - `.success(.unverified)` → throw;
    - `.pending` → `.pending`;
    - `.userCancelled` → `.cancelled`.

    If the SDK marks `purchase()` deprecated (warnings are errors), use `purchase(confirmIn:)` with
    the foreground active `UIWindowScene`. This is a mechanical fallback with the same outcomes.
  - `restore`: `try await AppStore.sync()`. When the error is `StoreKitError.userCancelled` (the user
    dismissed the Apple ID prompt), return normally and throw nothing. The protocol gains
    `restore() async throws -> Bool`, where false means cancelled.
  - `transactionUpdates`: `AsyncStream { continuation in let task = Task { for await result in Transaction.updates { if case .verified(let t) = result { await t.finish() }; continuation.yield(()) } }; continuation.onTermination = { _ in task.cancel() } }`.

### UI-test support

- **`Remember/Services/UITestSupport/UITestLaunchConfiguration.swift`**:
  - add `static let premiumKey = "UITEST_PREMIUM"`, `var premium: UITestPremium = .premium` (P7),
    a `ParseError.unknownPremium`, and the key in the `guard … != nil` list;
  - add `enum UITestPremium: String, CaseIterable, Sendable { case premium, free, freeNoPlans, scansLow, scansUsedUp }`:
    - `makeBackend()`: `.premium` → static backend with a yearly, renewing, non-trial status;
      `.freeNoPlans` → free with `failsLoad: true`; the others → free;
    - `seedScans(into defaults: UserDefaults, now: Date)`: `scansLow` → used 3, `scansUsedUp` →
      used 5, today, written through the same key `PremiumStore` reads.

### Stores

- **`Remember/Stores/PremiumStore.swift`** (new): `@MainActor @Observable final class PremiumStore`.
  - Init: `init(backend: any SubscriptionBackend, defaults: UserDefaults, calendar: Calendar = .autoupdatingCurrent)`.
    It loads `ScanAllowance` from the defaults key `premium.scanAllowance` (JSON); corrupt data means
    an empty allowance.
  - State: `private(set) var status: PremiumStatus?`, `plans: [PlanOffer]`, `isPurchasing`,
    `notice: Notice?` (`enum Notice { case plansUnavailable, pendingApproval, purchaseFailed, nothingToRestore }`).
  - Derived:
    - `isPremium` (status != nil);
    - `hasPlans`;
    - `yearly` and `monthly`;
    - `yearlyDiscountPercent`;
    - `perMonthText`;
    - `trialDays` (the yearly plan's).
  - `start()`: idempotent (`guard updatesTask == nil`). It sets
    `updatesTask = Task { for await _ in backend.transactionUpdates() { await refresh(); await loadPlans() } }`.
    The task is stored on the store, not tied to a view or scene `.task`, so it lives as long as the
    app. It also starts two independent tasks, `Task { await refresh() }` and
    `Task { await loadPlans() }`, so the entitlement status never waits for, or depends on, product
    loading.
  - `refresh() async`: `status = await backend.currentStatus()`.
  - Intro-offer eligibility changes after a purchase or a transaction update. A successful
    `purchase`, a `restore` and every updates event therefore also call `loadPlans()`, so
    `trialDays` stays correct.
  - `loadPlans() async`:
    - success sets `plans`, sorted yearly first, and clears `.plansUnavailable`;
    - an error or an empty result sets `notice = .plansUnavailable`.
  - `purchase(_ plan: PlanOffer) async -> Bool`:
    - guards `!isPurchasing` and sets busy;
    - `.purchased` → `refresh()` then `loadPlans()`, true;
    - `.pending` → notice, false;
    - `.cancelled` → false;
    - throws → `.purchaseFailed`, false.
  - `restore() async`: `backend.restore()`. If it returns false (cancelled), stop with no notice.
    Otherwise run `refresh()` and `loadPlans()`; if the user is still not Premium, set
    `.nothingToRestore`. Errors set `.purchaseFailed`.
  - `dismissNotice()`.
  - Gates:
    - `canStartScan(now:) -> Bool`: `isPremium || allowance.remaining(...) > 0`;
    - `recordScan(now:)`: no-op for Premium; otherwise `record` and persist;
    - `scanCaption(now:) -> (left: Int, total: Int)?`: nil for Premium or `left > threshold`;
    - `canOpenAddWorkspace(activeCount:hasDeletedPairs:)` and
      `canCreateWorkspace(activeCount:pairStatus:)` → `PremiumRules`;
    - `canPlayGames` → `isPremium`.
- **`Remember/RememberApp.swift`**:
  - `AppResources` gets `let premium: PremiumStore` and an init parameter
    `subscriptionBackend: (any SubscriptionBackend)? = nil`. The default is
    `StoreKitSubscriptionBackend()` in `production()` (pass it explicitly there). `unitTestHost()` and
    `preview` use `StaticSubscriptionBackend()` (free).
  - `uiTest()`: call `configuration.premium.seedScans(into: defaults, now: now)` before
    `AppResources(...)`, and pass `subscriptionBackend: configuration.premium.makeBackend()`.
  - `RememberApp`: add `@State premium`, `.environment(premium)`, and
    `.task { auth.start(); premium.start() }`. Add `Task { await premium.refresh() }` in the
    `.active` scene phase, which catches a natural expiry since `Transaction.updates` does not fire
    on expiry.

### Views

- **`Remember/Services/Workspaces/WorkspaceGate.swift`**:
  - `WizardStep` gets `.paywall`;
  - `steps(offersSignIn:includesOfflinePack:includesTopics:includesPaywall: Bool = false)` appends
    `.paywall` after `.dailyLoad`;
  - add `static func includesPaywall(firstLaunch: Bool, isPremium: Bool, hasPlans: Bool, onStep: Bool) -> Bool`,
    which is `firstLaunch && (onStep || (!isPremium && hasPlans))` (P5).
- **`Remember/Views/Workspaces/WorkspaceWizardView.swift`**:
  - Read `@Environment(PremiumStore.self)`. `steps` passes `includesPaywall:` using
    `path.contains(.paywall)` for `onStep`.
  - Daily-load action: when `steps.contains(.paywall)`, the label is "Next" (keep id
    `wizardStartButton`) and `finish()` ends with `path.append(.paywall)` instead of `start()`. The
    reminder permission handling stays before it, unchanged.
  - Sheet presentation (P4 finish): `start()` first checks
    `premium.canCreateWorkspace(activeCount: workspaces.options.count, pairStatus: choices.status(term: studied, translation: translation))`.
    When that is false it sets `@State paywall: PremiumFeature? = .languages` and creates nothing;
    the wizard shows `.sheet(item: $paywall) { PaywallView(context: .feature($0)) }` over itself.
    After a purchase the sheet dismisses and the user taps Start again (P6). First launch never
    hits this, because the active count is 0.
  - `.paywall` renders `PaywallView(context: .onboarding(step:total:), startLabel: <the existing Start text>, onFinish: start)`.
    "Not now" and the success "Start" both call `onFinish`. Back navigation from the paywall step
    stays as on other steps.
- **`Remember/Views/Premium/PaywallView.swift`** (new): the design spec above.
  - Inputs: `context`, `startLabel: Text?` (onboarding), `onFinish: (() -> Void)?` (onboarding),
    and `onManualAdd: (() -> Void)?` (feature `.scan`).
  - Local state: the selected plan ID (default yearly) and `didPurchase` (onboarding success).
    Everything else comes from `PremiumStore`.
  - Purchase success: onboarding shows success; sheets call `dismiss()`.
  - `.task { if !premium.hasPlans { await premium.loadPlans() } }`. `onDisappear` →
    `premium.dismissNotice()`.
- **`Remember/Views/Dictionary/ScanFlowHost.swift`**: the single scan gate.
  - The modifier becomes `scanFlow(request: Binding<Bool>)`. Internal state: `showsScanner`,
    `showsPaywall` and `showsManualAdd`.
  - `private func open()` is `premium.canStartScan(now: .now) ? (showsScanner = true) : (showsPaywall = true)`.
    It runs from `.onChange(of: request)` (when true: reset to false, then `open()`) and from the
    quick-action branch instead of `isPresented = true`.
  - The `ScannerScreen` `onPick` closure calls `premium.recordScan(now: .now)` first.
  - The paywall sheet uses `PaywallView(context: .feature(.scan), onManualAdd: …)`. `onManualAdd`
    sets a flag and dismisses the sheet. The sheet's `onDismiss` turns the flag into
    `showsManualAdd = true`.
  - The add sheet is `AddWordView(pair: workspaces.pair, inputSide: workspaces.activeInputSide)`.
  - The workspace-change reset also clears `showsPaywall` and `showsManualAdd`.
- **`Remember/Views/RootTabView.swift`**: rename `showScanner` to `scanRequested`, pass
  `.scanFlow(request: $scanRequested)`, and add `.environment(resources.premium)` to the preview.
  The `openScanner` closures stay `{ scanRequested = true }`.
- **`Remember/Views/Components/FloatingActionButtons.swift`**: read `@Environment(PremiumStore.self)`
  and render the caption variant from `premium.scanCaption(now: .now)` (design spec). The ids are
  unchanged.
- **`Remember/Views/Components/SoftPill.swift`** (new): the pill from the design spec.
- **`Remember/Views/Games/GamePickerView.swift`**:
  - `GamePickerCard` gets `isLocked` and `onLocked`. When locked it is a `Button` with the same
    label, the pill and the value "Premium required".
  - The picker owns `@State paywall: PremiumFeature?` and
    `.sheet(item:) { PaywallView(context: .feature($0)) }`.
  - `isLocked = !premium.canPlayGames`.
  - `.disabled(!isPlayable)` is kept for unlocked cards only.
- **`Remember/Views/Components/WorkspaceTitleMenu.swift`**:
  - add `@Query private var storedWorkspaces: [Workspace]`, and set
    `hasDeletedPairs = storedWorkspaces.contains { !$0.isActive }` (the same source as the wizard's
    `choices`);
  - the "New language…" action is
    `premium.canOpenAddWorkspace(activeCount: workspaces.options.count, hasDeletedPairs:) ? (showNewLanguage = true) : (paywall = .languages)`;
  - it uses the label with the "Premium" subtitle when locked and adds the paywall `.sheet(item:)`.
- **`Remember/Views/Workspaces/WorkspaceManagerView.swift`**: the same `@Query` and entry gate on
  `addWorkspaceButton`, a trailing `SoftPill` when locked, and its own paywall sheet.
- **`Remember/Views/Account/PremiumAccountSection.swift`** (new) and
  **`Remember/Views/Account/AccountView.swift`**:
  - insert the hero (free) and the Subscription section (Premium) at the positions in the design
    spec;
  - make `supportRow` internal for reuse;
  - `import StoreKit` (for `manageSubscriptionsSheet`) goes in the section file only;
  - add `.environment(resources.premium)` to the preview.
- **Previews**: add `.environment(resources.premium)` wherever a `#Preview` renders a view that
  reads `PremiumStore`: RootTabView, TodayView, WordListView, AccountView (FAB or Account).
- **`Remember/Localizable.xcstrings`**: every key in the copy table, en + ru, with plural variations
  for the `%lld` days and scans keys.

### Project / config / docs

- **`StoreKit/Remember.storekit`** (new, outside `Remember/` so it is not bundled): the group
  "Remember Premium" with the monthly product (1 month, 5.99) and the yearly product (1 year, 39.99,
  introductory offer free trial 1 week). Localized display names are en + ru.
- **`project.yml`**: `fileGroups: [StoreKit]` and
  `schemes.Remember.run.storeKitConfiguration: StoreKit/Remember.storekit`. Run `xcodegen generate`.
- **`docs/architecture.md`**:
  - a new "## Premium" section: products, the entitlement source, gates and their hook points, the
    scan rule (P2/P3), the onboarding step (P5), and that there is no server state;
  - "Testing and CI": `UITEST_PREMIUM` (`premium` default, `free`, `freeNoPlans`, `scansLow`, `scansUsedUp`).
- **`RememberUITests/E2ETestCase.swift`**: `enum PremiumState: String { case premium, free, freeNoPlans, scansLow, scansUsedUp }`
  and `launch(..., premium: PremiumState? = nil)`, which sets `UITEST_PREMIUM` when non-nil.

## Reuse

- `PrimaryButtonStyle` (accent / inverse), `IconTile` (with `background`/`glyph` for the success
  tile), `StepCapsules`, `cardStyle`, the `supportRow` layout, `SupportLinks.privacyPolicy` and
  `GameText.allTitles`.
- The `StaticAuthBackend` / `UITestAuthState.makeBackend()` pattern for the subscription backend and
  launch flag.
- The `UserDefaults`-backed small-state pattern for the scan counter.
- `WorkspaceWizardSteps` for the step list and position.
- The existing `QuickActionStore.takeScanRequest` for the quick action.
- `AddWordView` as is.

## Data compatibility

- No SwiftData model, schema, migration, sync or Supabase change. Words, folders and workspaces are
  untouched, and no gate hides or deletes data.
- New `UserDefaults` key `premium.scanAllowance`. When it is absent, the user has a full 5 today.
- Users who already have several pairs keep all of them (the app is not in production).
- Entitlement lives with the Apple ID in StoreKit, so nothing is stored or synced by the app.

## Tests

### Unit (RememberTests, `RememberUnitTests` scheme)

- **`PremiumRulesTests`** (new):
  - discount: 5.99/39.99 gives 44, equal prices give nil, monthly 0 gives nil, and the result is
    floored (`0.4437` gives 44);
  - `perMonth`: 39.99/12 is 3.3325;
  - P4 truth tables:
    - `canOpenAddWorkspace`: free with 0 active is true; free with 1 or 2 active and no deleted pair
      is false; free with 1 active and a deleted pair is true; Premium with 3 is true;
    - `canCreateWorkspace`: free with 1 active and `.available` is false; free with `.restorable` or
      `.existing` is true; free with 0 active and `.available` is true; Premium with `.available` is
      true;
  - `pickEntitlement`: a revoked entry is ignored; a foreign productID is ignored; the latest
    `expiresAt` wins; an entry whose `expiresAt` is in the past (grace period) is still picked; an
    empty input gives nil;
  - `trialDays`: week 1 gives 7, day 7 gives 7;
  - `ScanAllowance`: fresh gives 5; recording 5 gives 0 and never goes negative; the next calendar
    day gives 5 (use a fixed `TimeZone` calendar at 23:59 to 00:01); after the day changes,
    `record` starts at 1.
- **`PremiumStoreTests`** (new, `FakeSubscriptionBackend` with scripted results):
  - `start` loads plans yearly first and the status;
  - `start` sets the status even when `loadPlans` never returns (the fake suspends forever) or throws;
  - a second `start()` adds no second updates listener (the fake counts `transactionUpdates()`
    calls);
  - an empty or failed load gives `.plansUnavailable`;
  - purchase `.purchased` refreshes to Premium and returns true;
  - `.pending` gives `.pendingApproval`; `.cancelled` gives no notice; a throw gives
    `.purchaseFailed`;
  - a second concurrent purchase is ignored;
  - restore without an entitlement gives `.nothingToRestore`;
  - restore cancelled (the fake returns false) gives no notice and no refresh;
  - an updates-stream yield triggers `refresh` and `loadPlans`; for example, the fake flips
    `trialDays` from 7 to nil after the purchase and the store shows nil;
  - a successful purchase reloads plans, so trial eligibility is re-read;
  - scans:
    - free: `canStartScan` is false after 5 `recordScan`;
    - a new store on the same defaults keeps the count;
    - Premium: `recordScan` is a no-op and `canStartScan` is always true;
    - `scanCaption` is nil at 3 left, (2, 5) at 2 left, (0, 5) at 0 left, and nil for Premium;
    - corrupt defaults data gives 5 left.
- **`CatalogSyncAndWorkspaceTests`** (wizard steps, where `WorkspaceWizardSteps` is already tested):
  - `includesPaywall` appends `.paywall` last;
  - `WorkspaceGate.includesPaywall` truth table: the sheet is never included; Premium is excluded
    unless `onStep`; `!hasPlans` is excluded unless `onStep`.
- **`UITestSupportTests`**:
  - `UITEST_PREMIUM` parses every case (including `freeNoPlans`);
  - an unknown value throws `unknownPremium`;
  - an absent key gives `.premium`;
  - the key alone activates UI-test mode;
  - `seedScans` writes 3 or 5 used today, and a `PremiumStore` built on those defaults reports 2 or
    0 left.
- Localization: `LocalizationCatalogTests` already checks en/ru completeness. No new test.

### E2E (`RememberUITests/PremiumFlowTests.swift`, new, `final class PremiumFlowTests: E2ETestCase`)

All tests use fixtures and launch flags, not real purchases. The static backend's `purchase`
succeeds instantly. The suite runs in Russian.

1. **`testOnboardingPaywallNotNowLeavesFreeApp`**:
   - `launch(.freshInstall, premium: .free)`;
   - continue without an account, Next, Next, then `wizardStartButton`;
   - `paywallPlan-yearly` is selected, and the `paywallPurchaseButton` label is "Попробовать 7 дней
     бесплатно";
   - tap `paywallNotNow`, then `waitForToday()`;
   - `openAccount()`, and `premiumHeroCard` exists.
2. **`testOnboardingMonthlyPurchaseShowsSubscriptionInAccount`**:
   - same launch, reach the paywall;
   - tap `paywallPlan-monthly`, and the CTA label contains "/мес";
   - tap the CTA, wait for `paywallSuccessStart`, tap it, then `waitForToday()`;
   - `openAccount()`, and the `premiumStatusRow` label contains "Premium · Месяц".
3. **`testScanLimitOpensPaywallAndManualAdd`**:
   - `launch(.basicVocabulary, premium: .scansUsedUp)`, then `waitForToday()`;
   - the `todayScanButton` value is "Сегодня осталось сканов: 0 из 5";
   - tap it: `paywallFeatureTitle` appears and `closeScannerButton` does not exist;
   - tap `paywallManualAdd`, and `sourceField` appears.
4. **`testGamesLockedUntilPurchase`**:
   - `launch(.wordGames, games: .quick, premium: .free)`, open the picker (reuse the GamesFlowTests
     steps locally in the class);
   - the `gameCard-true_false` value is "Требуется Premium";
   - tap it: the paywall appears;
   - tap `paywallPurchaseButton`, and the sheet disappears;
   - tap `gameCard-true_false`, and the round screen's first element appears (use the id
     GamesFlowTests waits for).
5. **`testFreeUserSwitchesPairsButNewLanguageNeedsPremium`**:
   - `launch(.multiWorkspace, premium: .free)`, then `waitForDictionary()`;
   - `openTitleMenu("🇵🇱 Польский")`, pick German, and the "das Haus" row exists;
   - `openTitleMenu("🇩🇪 Немецкий")`, tap the "Новый язык…" button, and `paywallFeatureTitle`
     appears;
   - tap `paywallClose`;
   - open "Управлять языками", tap `addWorkspaceButton`, and `paywallFeatureTitle` appears (AC-8,
     Languages entry).
6. **`testLowScansShowCaptionAndStillOpenScanner`**:
   - `launch(.basicVocabulary, premium: .scansLow)`, then `waitForToday()`;
   - the `todayScanButton` value is "Сегодня осталось сканов: 2 из 5";
   - tap it, and `closeScannerButton` appears (AC-6).
7. **`testPaywallWithoutPlansShowsRetryAndCloses`**:
   - `launch(.basicVocabulary, premium: .freeNoPlans)`, then `waitForDictionary()`;
   - title menu, then "Новый язык…";
   - `paywallRetry` exists, and `paywallPurchaseButton` is not enabled;
   - tap `paywallClose`, and the paywall disappears (AC-11).

**Changed existing test.** `WorkspaceFlowTests.testDeleteAndRestoreWorkspace` launches with
`premium: .free` (one-argument change). With that, its existing delete → "Новый язык…" → German →
Start → "das Haus" back path proves that restoring a deleted pair is free (P4, AC-8). No other step
changes: the entry gate passes because a deleted pair exists, and the finish gate passes because the
pair is `.restorable`. The finish-gate refusal of a brand-new pair is covered by unit tests plus a
manual check.

**Account E2E under the Premium default (P7).** The Subscription section (3b) goes after Support
(design spec), so the rows the existing tests use stay where they are:
- `accountCard`, `signIn.*`, `studyPlanPerDay`/`studyPlanTopics`, `reminderCaption`, `streak*`,
  `offlineTranslationRow`/`offlinePackDownload` and `syncNowButton` sit above it;
- `signOutButton`/`deleteAccountButton` already use `scrollTo`.

So AccountFlowTests, StudyPlanFlowTests, ReminderFlowTests, StreakCalendarFlowTests,
WorkspaceFlowTests and SyncFlowTests need no change. Run AccountFlowTests and ReminderFlowTests
locally to confirm.

Other existing suites need no change (P7). `ScanAccessFlowTests` keeps asserting the plain "Сканировать
текст" label under the Premium default, which also covers "no caption for Premium".

**Shards and PR labels.** `PremiumFlowTests` lands in the `dictionary` catch-all, so no ci.yml change
is needed. Run `bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml RememberUITests`.
The change touches Stores/, Services/, `RememberApp`, `E2ETestCase` and the catalog, which are shared
across screens, so the PR gets **no `e2e:` label** and all shards run.

## Verification

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -project Remember.xcodeproj -scheme Remember \
  -destination 'platform=iOS Simulator,id=<iOS 26 sim id>' build | grep -E 'error:|warning:|SUCCEEDED|FAILED'
scripts/check-localization.sh <DerivedData>
xcodebuild -project Remember.xcodeproj -scheme RememberUnitTests -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,id=<id>' test   # totals from the xcresult summary
xcodebuild -project Remember.xcodeproj -scheme RememberE2E -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,id=<id>' \
  -only-testing:RememberUITests/PremiumFlowTests -only-testing:RememberUITests/ScanAccessFlowTests \
  -only-testing:RememberUITests/WorkspaceFlowTests -only-testing:RememberUITests/AccountFlowTests \
  -only-testing:RememberUITests/ReminderFlowTests test
bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml RememberUITests
scripts/check-secrets.sh
```

Also: `-warn-long-expression-type-checking=100` on the new views (CI compiler), and simulator
screenshots of A1/A2/A3, 2a–2d and 3a–3c in light, dark and AX5 for design approval (pilot: the
paywall plus the Account section).

**Manual checks** (StoreKit config in Xcode → Run, then Debug › StoreKit › Manage Transactions):

- Yearly trial purchase: A3 shows the date, and Account shows 3b "Free trial until".
- Monthly purchase: the CTA has no trial wording.
- Cancel auto-renew in Manage Transactions: Account shows 3c on return.
- Expire or refund in the transaction manager: the gates lock again after returning to foreground
  or through `Transaction.updates`.
- Ask to Buy (enable in the config): the pending note appears.
- Intro-offer eligibility: after the trial is used, yearly shows no trial text and the CTA reads
  "Subscribe for …/year".
- Offline launch: the onboarding paywall is skipped (P5), and the gate sheets show the plans note
  with "Try again".
- Restore with no purchase shows the note; cancelling the Apple ID prompt shows nothing.
- Free user with a deleted pair: open "New language…", choose a brand-new pair, tap Start. The
  paywall opens and no workspace is created.
- Billing grace period (enable it in the config, fail a renewal): Premium stays on.
- `manageSubscriptionsSheet` opens (sandbox on a device).
- Terms and Privacy links open in Safari.
- Scan counting on a device: 5 picks lock the 6th, and the caption appears at 2 left.
- The quick action with 0 left opens the paywall.
- Midnight reset (change the device date).
- VoiceOver on the plan rows, pills and FAB value. Dynamic Type AX5 on the paywall (actions
  scroll) and the FAB caption.
- Sandbox purchase on a physical device with a sandbox Apple ID before submitting.

## Risks

- **Russia storefront.** Apple IDs in the Russia region cannot pay in the App Store. Products may not
  load, so the onboarding paywall is skipped (P5), or the purchase fails (calm note). The main
  audience (Russian speakers) is often on RU Apple IDs, so expect low conversion there. This is a
  business risk, not a code one.
- **App Store Connect setup is manual work for the user:**
  - Paid Apps agreement, tax and banking;
  - the subscription group and both products with the exact IDs (P1);
  - prices and the yearly free-trial intro offer;
  - localized names;
  - the review screenshot of the paywall;
  - a Terms (EULA) and Privacy link in the app description or metadata.

  Missing items mean the products do not load, or review rejects under guideline 3.1.2.
- **Review: onboarding paywall.** "Not now" must be as discoverable as the CTA, and the price and
  period must be prominent (they are in the plan row and the CTA).
- **The status loads async at launch.** For a moment a Premium user is treated as free. The gates
  re-check at tap time and the onboarding step is decided late, so the visible effect is a brief
  pill. Accepted; caching the last status was skipped.
- **Scan counter.** Users can game it by changing the clock or reinstalling. It is per device, not
  per account. Accepted for a soft limit.
- **Free user with a single pair and no deleted pairs.** They cannot delete it (the manager forbids
  deleting the last pair) and cannot add a new one, so they cannot change the studied language
  without Premium (O2). A user who has a deleted pair can always bring it back (P4).
- **`Product.purchase()` and the scene.** If the SDK deprecates it, a mechanical switch to
  `purchase(confirmIn:)` is planned.
- **The FAB caption lags.** It refreshes on store changes, not at midnight. The gate itself uses
  the tap time.
- **Family Sharing** is an App Store Connect switch (O4). `currentEntitlements` already includes
  shared transactions when it is enabled.

## Open decisions

- **O1** Confirm the product IDs `com.kirilltk.remember.premium.monthly` and `.yearly`. They are
  permanent in App Store Connect.
- **O2** Restoring deleted pairs is free now (P4 revised). A free user with exactly one pair and no
  deleted pair still cannot switch to a brand-new language. Keep this for v1 (recommended), or let
  a free user replace the only pair?
- **O3** A Premium pill on Today's dark warm-up card as well (recommended: no; the picker shows it
  per game)?
- **O4** Family Sharing for the subscriptions: on or off? It is set in App Store Connect only, with
  no code change. Recommended: on.
- **O5** P2 counting rule: a scan is a picked text, not a camera open. Confirm.
- **O6** After a purchase from the scan gate, open the scanner automatically (one extra line in
  `ScanFlowHost`) instead of just dismissing (P6)?

## Revision log

Revision 1 (critic findings):

1. P4 changed: restoring is free, and only a new pair is gated, at two checks (entry and wizard
   finish). The truth tables are unit tests. The existing restore E2E now runs as free.
2. The billed price is the trailing headline, per-month moves to the caption, the trial line is
   readable, and the accessibility label starts with the billed amount.
3. No manual expiry filter, so the billing grace period keeps Premium. `pickEntitlement` is a unit
   test.
4. `start()` runs `refresh` independently of `loadPlans`. Unit test added.
5. `freeNoPlans` and the `scansLow` E2E were added. The Languages "Add language" gate is in E2E 5.
6. The existing "Try again" key and its ru value «Ещё раз» are reused.
7. Restore cancel shows no message. Unit test added.
8. Plans (and so intro eligibility) reload after a purchase, a restore and update events.
9. The updates listener is a stored task on the store; `onTermination` cancels the inner task.

The Account section was checked against the existing E2E under the Premium default: the
Subscription section moved below Support so no existing test changes.

Skipped on purpose: AppLog events for paywall and purchase (none were requested), a cached Premium
status, server-side receipts and promotional or offer codes.

### Plan review (final pass): approve, low findings folded in
- The locked "New language…" button gets `.accessibilityIdentifier("newLanguageButton")`; new E2E taps it by id (the "Premium" subtitle changes its label). Check that the subtitle renders inside `toolbarTitleMenu` in the screenshot pass.
- The scan FAB sets `accessibilityValue` in every caption state (2, 1 and 0 left), not only one.
- Optional E2E: `launch(.freshInstall, premium: .freeNoPlans)`, the wizard still ends with "Start" and creates the workspace.

## Decisions (user, 2026-12-17, open questions)
- O1 Product IDs `com.kirilltk.remember.premium.monthly` and `com.kirilltk.remember.premium.yearly`.
- O2 A brand-new pair needs Premium even for a free user with one pair; restoring a deleted pair stays free.
- O3 No Premium pill on Today's warm-up card (default taken).
- O4 Family Sharing off for now (App Store Connect checkbox; it cannot be turned off once on). No code impact.
- O5 A scan counts on a picked text, not on opening the camera (default taken).
- O6 After a purchase from a gate sheet the sheet closes; the user taps the feature again (default taken).
- Account Subscription section (3b/3c) sits below Support; the free hero card (3a) stays at the top.

## Approval

2026-12-17 — approved by user.
- E2E run: items inside `toolbarTitleMenu` do not expose accessibility ids to XCUITest; the id was removed and the tests match the label prefix "Новый язык".

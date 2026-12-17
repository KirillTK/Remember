# Study reminders (local notifications)

Base: 5be15f2. Pre-existing unrelated change: `Remember/InfoPlist.xcstrings` (do not touch/commit).

## Goal

A daily local study reminder at a time the user picks. The first-launch wizard's existing Daily
load step gets a reminder toggle and a time picker. The Account screen lets the user change them
later. One `ReminderService` is the only code that talks to `UNUserNotificationCenter`. Every
reschedule removes our fixed identifiers and then adds them again from settings, so pending
notifications cannot drift from settings.

## Decisions

User decisions:
- Skip today's reminder once today's plan is done: YES (keep the one-shot design).
- The reminder time is picked directly by the user. There is no bedtime field and no "2 hours before" math.
- Existing installs: reminders default to off; the user turns them on in Account.
- No HTML mockups; the text design spec below is the design.
- No separate wizard step. The toggle and time picker go into the existing Daily load step, on `.firstLaunch` only (not in the "New language…" / «Новый язык…» sheet).
- The toggle and time UI is one reusable component, `Views/Components/ReminderSettingsForm.swift`. The wizard and Account both use it, including the denied `CalmNote`.
- Window: 30 one-shot requests (`studyReminder.0` … `studyReminder.29`, under the iOS limit of 64 pending).

Reviewer fixes:
- The wizard form seeds its own `@State` (enabled = true, 20:00); it does not read stored settings.
- New `UITEST_NOTIFICATIONS` key with a parse error for unknown values, plus a unit test. `E2ETestCase.launch` defaults to `granted`.
- Permission is asked on Start when the toggle is on. Denial shows the `CalmNote` in that step.
- No in-memory done flag; the done day is persisted in `reminders.doneDay`.
- Also reschedule on day change and time-zone change.

## Constraints (user instructions verbatim)

- "нужна система нотификашек - пусть в визарде их надо выбирать - когда надо уведомлтья и пусть за два часа до sleeping time пользователя уведомлть - делай сервис нотификашек чтоб был один канал нотификашек и никогда не было бы рассинхрона" (the "2 hours before sleep time" part was later replaced by "user picks the time directly", see Decisions)
- "reminder settings must also be changeable on the Account screen"
- "the reminder toggle+time UI must be one reusable component in Views/Components (e.g. ReminderSettingsForm) used by both the wizard Daily load step and the Account Reminders section, including the denied CalmNote."
- AGENTS.md invariants: logic in Stores/Services, en+ru strings, AppLog only enum/Int/Bool values, unit tests, fixture-based E2E.

## Acceptance criteria

- AC-1 In the first-launch wizard, the Daily load step shows `ReminderSettingsForm` under `DailyLoadPicker`. It has the toggle "Remind me to study" (on by default) and the time picker "Remind at" (20:00 by default; hidden when the toggle is off). The "New language…" sheet does not show the form. The number of wizard steps stays the same.
- AC-2 Tapping Start with the toggle on saves the settings and asks for permission when the status is `.notDetermined`.
  - Granted: reminders are scheduled and the wizard finishes.
  - Denied: the form shows the denied `CalmNote` with "Open Settings", and the wizard stays on the step. The next tap on Start finishes without asking again.
  - With the toggle off: the wizard saves `enabled = false` and finishes.
- AC-3 Pending requests are exactly 30 one-shot requests (`studyReminder.0` … `29`), one per local day at the chosen time. The 30 days start today, unless today is skipped. Today is skipped when the time has already passed or `reminders.doneDay` is today.
  - Toggle off or permission not granted: none of our requests are pending.
- AC-4 Rescheduling runs on:
  - the app becoming active
  - `.NSCalendarDayChanged`
  - `NSSystemTimeZoneDidChange`
  - wizard finish
  - a settings change in Account
  - TodayView's `progress.isDone` (`.onChange(initial: true)`)

  Running it twice gives the same pending set.
- AC-4a When Today sees `isDone == true`, it writes `reminders.doneDay` (start of day). Every reschedule computes skip-today from that value, so it also works after a cold launch.
- AC-5 Account shows a "Reminders" section in both the signed-in and signed-out layouts, using the same `ReminderSettingsForm` bound to the stored settings. When the status is `.denied` and reminders are on, the denied `CalmNote` with "Open Settings" (`UIApplication.openNotificationSettingsURLString`) replaces the time caption.
- AC-6 Notification text (en/ru):
  - Title: "Time to practice" / «Пора позаниматься».
  - Body: "A few minutes now keeps your words fresh." / «Несколько минут сейчас — и слова не забудутся.»
  - Tapping it opens the app; there is no deep link.
- AC-7 All new strings exist in en and ru, and `scripts/check-localization.sh` passes.

## Changes by file

### Services
- `Remember/Services/Reminders/ReminderService.swift` (new)
  - `protocol NotificationCenterClient: AnyObject` with these four members:
    - `authorizationStatus() async -> UNAuthorizationStatus`
    - `requestAuthorization(options:) async throws -> Bool`
    - `add(_:) async throws`
    - `removePendingNotificationRequests(withIdentifiers:)`
  - `extension UNUserNotificationCenter: NotificationCenterClient`. Its `authorizationStatus()` returns `notificationSettings().authorizationStatus`.
  - `struct ReminderSettings: Equatable { var enabled = false; var minutes = 20*60 }`. `minutes` is minutes after midnight. Load and save use UserDefaults keys `reminders.enabled` and `reminders.minutes`. `reminders.doneDay` is a `Date`.
  - `static let identifiers = (0..<30).map { "studyReminder.\($0)" }`.
  - `static func triggerComponents(settings:, now:, calendar:, skipToday:) -> [DateComponents]`. It is pure and returns 30 entries of year/month/day/hour/minute. Today is included only if `!skipToday` and the time is still ahead of `now`. Days advance with `calendar.date(byAdding: .day)`.
  - `@MainActor final class ReminderService`
    - `init(center:, defaults:, calendar:)`
    - `requestPermissionIfNeeded() async -> Bool`
    - `reschedule(now:) async`:
      - First, always remove all 30 identifiers.
      - Then, if enabled and the status is `.authorized` or `.provisional`, add 30 requests with `UNCalendarNotificationTrigger(dateMatching:repeats: false)`.
      - `skipToday` is `calendar.isDate(doneDay, inSameDayAs: now)`.
      - Calls are serialized by chaining each one onto the previous `Task`.
    - AppLog events: `reminders.rescheduled(enabled: Bool, count: Int)` and `reminders.permission(granted: Bool)`.
- `Remember/Services/UITestSupport/UITestLaunchConfiguration.swift`
  - Add `static let notificationsKey = "UITEST_NOTIFICATIONS"` and `enum UITestNotifications: String { case granted, denied }` (default `.granted`).
  - Add `ParseError.unknownNotifications(String)` with a message that lists the known values, following the pattern of the existing keys.
- `Remember/Services/UITestSupport/UITestNotificationCenter.swift` (new, DEBUG): a `NotificationCenterClient` whose status comes from the config. It keeps pending requests in memory and never shows a system alert.

### Stores
- `Remember/Stores/ReminderStore.swift` (new, `@Observable @MainActor`)
  - State: `settings` and `authorization`.
  - `update(_:)`: save, request permission if enabled, then `refresh()`. Returns whether permission is granted.
  - `refresh()`: reload the status, then `service.reschedule()`.
  - `markPlanDone(_ done: Bool)`: when `done`, write `doneDay = startOfDay(now)`, then `refresh()`.
  - `init` adds observers for `.NSCalendarDayChanged` and `.NSSystemTimeZoneDidChange` on an injected `NotificationCenter` (default `.default`). Each one runs `refresh()`.
- `Remember/RememberApp.swift`
  - Build `ReminderStore`: with a UI-test config use `UITestNotificationCenter` and the UI-test defaults suite; otherwise use `UNUserNotificationCenter.current()`.
  - Add `.environment(reminders)`.
  - In the `.active` phase, run `Task { await reminders.refresh() }`.

### Views
- `Remember/Views/Components/ReminderSettingsForm.swift` (new): `ReminderSettingsForm(enabled: Binding<Bool>, minutes: Binding<Int>, denied: Bool)`.
  - Toggle `reminderToggle`.
  - `DatePicker(.hourAndMinute)` `reminderTime`, bridged from minutes to a `Date` on today.
  - Caption `reminderCaption`: "Every day at %@", unless denied.
  - When `denied && enabled`: `CalmNote` "Notifications are off in Settings" plus the button `reminderOpenSettings`.
- `WorkspaceWizardView.swift`
  - Add `@State reminderEnabled = true`, `reminderMinutes = 20*60`, `reminderDenied = false`.
  - In `dailyLoadStep`, add `if presentation == .firstLaunch { ReminderSettingsForm(...) }` under `DailyLoadPicker`.
  - On Start for `.firstLaunch`: if `!reminderDenied`, call `let granted = await reminders.update(...)`. If enabled and not granted, set `reminderDenied = true` and return. Otherwise call the existing `start()`.
  - `WizardStep` and `WorkspaceGate.swift` do not change.
- `AccountView.swift`: add `remindersSection`, styled like `studyPlanSection` with the uppercase footnote header "Reminders". Place it after the study plan section in both layouts. Bindings write through `reminders.update`.
- `TodayView.swift`: `.onChange(of: progress.isDone, initial: true) { _, done in Task { await reminders.markPlanDone(done) } }`.

### Strings (Localizable.xcstrings, en + ru)
New keys, none with plurals:
- "Reminders"
- "Remind me to study"
- "Remind at"
- "Every day at %@" (the time is formatted with `Date.FormatStyle` hour/minute)
- "Notifications are off in Settings"
- "Open Settings"
- the AC-6 title and body

## Design spec

No new tokens.
- **Wizard:** the form sits under `DailyLoadPicker` inside the existing `WizardPage` content, `AppSpacing.l` above it.
- **Form:** rows on the card surface, styled like the Account rows: `AppSpacing.m` padding and 1 pt `Color.appBorder` dividers.
  - Native `Toggle` tinted with the accent token.
  - Compact `DatePicker`.
  - Caption in `.footnote` with `Color.subtleText`.
  - The denied state uses `CalmNote` with a plain-style button.
- **Accessibility:** native labels. At accessibility text sizes the time row stacks vertically. State is never shown by colour alone (the toggle has its own state, and the denied state has text). No custom animation.

## Reuse

`DailyLoadPicker`'s step (`WizardPage`), `CalmNote`, `PrimaryButtonStyle`, the Account section styling, `AppSpacing`, `AppLog`, `DailyStudyStore.Summary.isDone`, the `scenePhase` handler in RememberApp, and the parse pattern in `UITestLaunchConfiguration`.

## Data compatibility

No SwiftData change. Settings live in UserDefaults, on the device only (not synced). An existing install has no `reminders.enabled` key, so reminders are off until the user turns them on in Account.

## Verification

Unit tests:
- `RememberTests/ReminderServiceTests.swift` uses a `FakeNotificationCenter` that records adds and removes and has a settable status.
  - `triggerComponents` returns 30 entries at the chosen hour and minute.
  - Today is included when the time is still ahead and skipped when it has passed or `skipToday` is set.
  - Days are consecutive and distinct.
  - DST: use a `Calendar` with a fixed `TimeZone(identifier: "Europe/Warsaw")`.
    - Spans over 2027-03-28 and 2027-10-31 keep the chosen time (20:00) in their components.
    - Skipped hour: time 02:30 on 2027-03-28 is emitted as the components 2027-03-28 02:30, and the 30 days stay distinct.
  - `reschedule`:
    - It removes all 30 identifiers first.
    - Enabled and authorized: 30 adds with the expected identifiers.
    - Disabled or denied: 0 adds.
    - Run twice: the same pending set.
    - Overlapping calls do not interleave.
- `RememberTests/ReminderStoreTests.swift`
  - Turning reminders on with status `.notDetermined` asks for permission once.
  - Settings persist in the injected defaults.
  - Cold launch: `doneDay = today` with a fresh store on the same defaults skips today; `doneDay = yesterday` includes it.
  - Posting `.NSCalendarDayChanged` or `.NSSystemTimeZoneDidChange` on the injected center triggers a reschedule.
- `RememberTests/UITestSupportTests.swift`: `UITEST_NOTIFICATIONS` parses `granted` and `denied`, is `granted` when missing, and an unknown value gives `ParseError.unknownNotifications`.

E2E:
- `RememberUITests/E2ETestCase.swift`: `launch(..., notifications: .granted)` sets `UITEST_NOTIFICATIONS`.
- New `RememberUITests/ReminderFlowTests.swift` lands in the `dictionary` shard by default:
  - `testWizardReminderTimeShowsInAccount`: fixture `freshInstall`, granted. On the Daily load step, set the time and tap Start. Then open Account and check that `reminderCaption` shows the chosen time.
  - `testDeniedWizardShowsNoticeThenFinishes`: fixture `freshInstall`, denied. Tap Start; `reminderOpenSettings` appears. Tap Start again; the wizard closes and the Today tab is shown.
- Existing tests: no step-count or tap changes. The wizard keeps its steps, and Start with the toggle on (the default) sees the fake `granted` status, so no system alert appears. Re-check the first-launch Start sites still pass: `WorkspaceFlowTests.swift:35, 55, 156` and `CatalogFlowTests.swift:171`.
- PR labels:
  - `e2e:workspace` (WorkspaceFlowTests and AccountFlowTests: wizard and Account)
  - `e2e:practice` (CatalogFlowTests wizard path, TodayFlowTests because TodayView changes)
  - `e2e:dictionary` (ReminderFlowTests)
  - The RememberApp, E2ETestCase and UITestLaunchConfiguration changes are shared code, so a no-label run of all shards is also acceptable.

Build with zero warnings; run `scripts/check-localization.sh`, the unit tests, and the affected E2E classes locally (WorkspaceFlowTests, CatalogFlowTests, ReminderFlowTests).

Manual checks:
- On a device or simulator: the real permission prompt appears.
- A notification arrives at the chosen time (set it to now + 2 min).
- When permission is denied, "Open Settings" opens the app's notification settings.
- Finishing today's plan removes today's reminder.
- Changing the time zone in Settings moves the reminders.
- Light, dark and accessibility text sizes for the wizard step and the Account section.
- The Russian copy.

## Risks

- Reminders end 30 days after the app was last opened (the one-shot window). That is accepted; opening the app refills it.
- Skip-today depends on Today seeing `isDone` on this device. Finishing the plan on another device does not cancel the local reminder.
- A time inside the skipped DST hour fires at the next valid time on iOS. This needs a device check.
- Only our 30 identifiers are removed, so other notifications are not affected.

## Open decisions

None left. All earlier ones were decided by the user (see Decisions).

## Approval

2026-12-13 — approved by user (without the bedtime-minus-2h part; user picks the reminder time directly).

import Foundation

/// What the root shows before the tabs: a waiting state, the first-launch wizard or the app.
enum WorkspaceGatePhase: Equatable {
    /// The session is still being restored.
    case loading
    /// Signed in and linked: the first workspace pull decides whether the account already has workspaces.
    case waitingForAccount
    /// No workspace exists and none is coming: the first-launch wizard.
    case needsSetup
    case ready

    var isWaiting: Bool { self == .loading || self == .waitingForAccount }
}

/// Steps of the language wizard.
enum WizardStep: Hashable {
    case signIn, studied, translation, offlinePack, topics, dailyLoad, paywall
}

enum WorkspaceWizardSteps {
    /// Sign-in (first launch while signed out only), the languages, the optional topics step (only
    /// for a pair that has a word catalog) and the daily load.
    static func steps(offersSignIn: Bool, includesOfflinePack: Bool = false,
                      includesTopics: Bool = false, includesPaywall: Bool = false) -> [WizardStep] {
        var steps: [WizardStep] = offersSignIn ? [.signIn] : []
        steps += [.studied, .translation]
        if includesOfflinePack { steps.append(.offlinePack) }
        if includesTopics { steps.append(.topics) }
        steps.append(.dailyLoad)
        if includesPaywall { steps.append(.paywall) }
        return steps
    }

    /// The step stays counted once the user is on it or past it, so a download that flips the status
    /// does not renumber the steps.
    static func includesOfflinePack(_ state: OfflinePackState, onStep: Bool) -> Bool {
        onStep || state == .notDownloaded
    }

    /// 1-based position of the step in `steps`.
    static func position(of step: WizardStep, in steps: [WizardStep]) -> (index: Int, total: Int) {
        ((steps.firstIndex(of: step) ?? 0) + 1, steps.count)
    }
}

/// Pure gate logic (the view feeds it store state and a single 10 s timer).
enum WorkspaceGate {
    enum Auth: Equatable {
        case unknown, signedOut, signedIn
    }

    /// `timedOut` covers `loading` and `waitingForAccount` together: once it fires the wizard shows.
    /// `setupShown` keeps the wizard up once shown (a sync retry must not tear it down mid-choice and
    /// return to an untimed wait); only an active workspace ends it.
    static func phase(hasActiveWorkspace: Bool, auth: Auth, syncAvailable: Bool,
                      linkedToCurrentAccount: Bool, workspacePullFinished: Bool,
                      syncFailed: Bool, timedOut: Bool, setupShown: Bool = false) -> WorkspaceGatePhase {
        if hasActiveWorkspace { return .ready }
        if timedOut || setupShown { return .needsSetup }
        switch auth {
        case .unknown:
            return .loading
        case .signedIn where syncAvailable && linkedToCurrentAccount && !workspacePullFinished && !syncFailed:
            return .waitingForAccount
        case .signedIn, .signedOut:
            return .needsSetup
        }
    }

    /// A sign-in while the wizard is up restarts the wait: the gate shows the loading view while the
    /// account's first pull runs, then the account's workspace or a 3-step wizard. Any transition into
    /// signed in counts, including a late session restore from `.unknown`.
    static func restartsWaitAfterSignIn(from previous: Auth, to current: Auth, phase: WorkspaceGatePhase) -> Bool {
        current == .signedIn && previous != .signedIn && phase == .needsSetup
    }

    /// The paywall closes the first-launch wizard for a free user whose plans loaded; once the user is on
    /// the step it stays counted (a purchase or a late status must not renumber it).
    static func includesPaywall(firstLaunch: Bool, isPremium: Bool, hasPlans: Bool, onStep: Bool) -> Bool {
        firstLaunch && (onStep || (!isPremium && hasPlans))
    }

    /// The seconds after which waiting gives up (loading and waiting share one timer).
    static let timeout: Duration = .seconds(10)
}

import Foundation

/// How onboarding treats a permission: required ones must be granted to finish, recommended
/// ones may be skipped (the app works with reduced function without them).
public enum PermissionClass: Sendable, Equatable {
    case required
    case recommended
}

public extension PermissionKind {
    /// Required: microphone and screen recording (no recording without them). Recommended:
    /// calendars (participant names) and the two browser-tab detection permissions.
    var onboardingClass: PermissionClass {
        switch self {
        case .microphone, .screenRecording: return .required
        case .calendars, .accessibility, .appleEvents: return .recommended
        }
    }
}

/// What onboarding shows for one permission.
public enum OnboardingStepState: Equatable, Sendable {
    case needsGrant      // not granted; press the action button
    case granted         // verified granted
    case needsRelaunch   // granted in Settings but this process predates it; quit and reopen
    case unverifiable    // no clean preflight (Automation); never shown as granted
}

/// The current reading for one permission: its live status, plus whether the user has pressed
/// its action button this session. The extra bit is what tells a never-granted Screen Recording
/// from one granted after this process launched (both preflight as not-granted).
public struct OnboardingInput: Equatable, Sendable {
    public let status: PermissionStatus
    public let actedThisSession: Bool
    public init(status: PermissionStatus, actedThisSession: Bool) {
        self.status = status
        self.actedThisSession = actedThisSession
    }
}

/// One row of the onboarding flow.
public struct OnboardingStep: Equatable, Sendable {
    public let kind: PermissionKind
    public let cls: PermissionClass
    public let state: OnboardingStepState
    public init(kind: PermissionKind, cls: PermissionClass, state: OnboardingStepState) {
        self.kind = kind
        self.cls = cls
        self.state = state
    }
}

/// The ordered step list plus whether the required permissions are all granted.
public struct OnboardingPlan: Equatable, Sendable {
    public let steps: [OnboardingStep]
    public var isComplete: Bool
    public init(steps: [OnboardingStep], isComplete: Bool) {
        self.steps = steps
        self.isComplete = isComplete
    }
}

/// Build the onboarding plan from the current per-permission inputs. Steps are in
/// `PermissionKind.allCases` order; a kind with no input is treated as unknown/not-acted.
public func onboardingPlan(inputs: [PermissionKind: OnboardingInput]) -> OnboardingPlan {
    let steps = PermissionKind.allCases.map { kind -> OnboardingStep in
        let input = inputs[kind] ?? OnboardingInput(status: .unknown, actedThisSession: false)
        return OnboardingStep(kind: kind, cls: kind.onboardingClass, state: stepState(kind, input))
    }
    let isComplete = steps
        .filter { $0.cls == .required }
        .allSatisfy { $0.state == .granted }
    return OnboardingPlan(steps: steps, isComplete: isComplete)
}

private func stepState(_ kind: PermissionKind, _ input: OnboardingInput) -> OnboardingStepState {
    if kind == .appleEvents { return .unverifiable }
    if input.status == .granted { return .granted }
    if kind == .screenRecording && input.actedThisSession { return .needsRelaunch }
    return .needsGrant
}

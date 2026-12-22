import XCTest
@testable import MeetingScribeKit

final class OnboardingTests: XCTestCase {

    func test_onboardingClass() {
        XCTAssertEqual(PermissionKind.microphone.onboardingClass, .required)
        XCTAssertEqual(PermissionKind.screenRecording.onboardingClass, .required)
        XCTAssertEqual(PermissionKind.calendars.onboardingClass, .recommended)
        XCTAssertEqual(PermissionKind.accessibility.onboardingClass, .recommended)
        XCTAssertEqual(PermissionKind.appleEvents.onboardingClass, .recommended)
    }

    func test_steps_orderedByAllCases() {
        XCTAssertEqual(onboardingPlan(inputs: [:]).steps.map(\.kind), PermissionKind.allCases)
    }

    func test_screenRecording_grantedButProcessPredates_needsRelaunch() {   // RF5
        let p = onboardingPlan(inputs: [.screenRecording: .init(status: .denied, actedThisSession: true)])
        XCTAssertEqual(p.steps.first { $0.kind == .screenRecording }?.state, .needsRelaunch)
    }

    func test_screenRecording_notActed_needsGrant() {
        let p = onboardingPlan(inputs: [.screenRecording: .init(status: .denied, actedThisSession: false)])
        XCTAssertEqual(p.steps.first { $0.kind == .screenRecording }?.state, .needsGrant)
    }

    func test_screenRecording_granted_isGranted() {
        let p = onboardingPlan(inputs: [.screenRecording: .init(status: .granted, actedThisSession: true)])
        XCTAssertEqual(p.steps.first { $0.kind == .screenRecording }?.state, .granted)
    }

    func test_appleEvents_alwaysUnverifiable() {
        for input in [OnboardingInput(status: .granted, actedThisSession: true),
                      OnboardingInput(status: .denied, actedThisSession: false)] {
            let p = onboardingPlan(inputs: [.appleEvents: input])
            XCTAssertEqual(p.steps.first { $0.kind == .appleEvents }?.state, .unverifiable)
        }
    }

    func test_isComplete_onRequiredPairAlone() {                            // RF6
        let p = onboardingPlan(inputs: [
            .microphone: .init(status: .granted, actedThisSession: true),
            .screenRecording: .init(status: .granted, actedThisSession: true),
            .calendars: .init(status: .denied, actedThisSession: false),
            .appleEvents: .init(status: .unknown, actedThisSession: false)])
        XCTAssertTrue(p.isComplete)
    }

    func test_isComplete_falseWhenRequiredMissing() {
        let p = onboardingPlan(inputs: [.microphone: .init(status: .granted, actedThisSession: true)])
        XCTAssertFalse(p.isComplete)
    }
}

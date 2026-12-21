import Foundation
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

/// Gates hardware/permission-bound audio tests so they skip cleanly where the
/// capability is unavailable, and run for real where it is granted.
enum AudioTestEnv {
    static var micAvailable: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static var screenRecordingGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// An app whose audio the system-audio tests capture. Override with SCRIBE_TEST_AUDIO_APP.
    static var toneAppBundleID: String {
        ProcessInfo.processInfo.environment["SCRIBE_TEST_AUDIO_APP"] ?? "com.apple.Music"
    }

    /// True only when the system-audio capture can actually run: Screen Recording is
    /// granted, a display is present, and the target app is running and capturable.
    /// Mirrors exactly what `SystemAudioRecorder.start` requires, so the live tests
    /// skip (rather than fail) when the target app simply isn't open.
    static func toneAppCapturable() async -> Bool {
        guard screenRecordingGranted else { return false }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false) else { return false }
        return content.displays.first != nil
            && content.applications.contains { $0.bundleIdentifier == toneAppBundleID }
    }
}

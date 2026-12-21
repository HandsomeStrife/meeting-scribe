import Foundation

/// What the app is doing right now, surfaced in the menu-bar icon and panel. The string
/// mappings are the only UI copy owned in the pure layer, so they can be asserted.
public enum AppActivity: Equatable, Sendable {
    case idle
    /// Automatic detection is running and listening for a meeting.
    case armed
    case recording(since: Date)
    case processing(meetingID: String?)
    case delivering
    case error(String)

    /// An SF Symbol name for the menu-bar icon.
    public var iconName: String {
        switch self {
        case .idle: return "mic.slash"
        case .armed: return "ear"
        case .recording: return "record.circle"
        case .processing: return "waveform"
        case .delivering: return "arrow.up.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    /// A short human label for the current-state line.
    public var label: String {
        switch self {
        case .idle: return "Idle"
        case .armed: return "Listening"
        case .recording: return "Recording"
        case .processing: return "Transcribing"
        case .delivering: return "Delivering"
        case .error: return "Error"
        }
    }
}

/// An automatically-started recording shorter than the minimum length is discarded
/// without processing or delivery. The one place that policy is expressed.
public func shouldDiscardShort(_ durationTooShort: Bool) -> Bool {
    durationTooShort
}

/// Automatic detection may only stop a recording it started itself: a manually-started
/// recording is the user's, and detection never touches it (manual override is absolute).
public func shouldAutoStop(isRecording: Bool, autoStarted: Bool) -> Bool {
    isRecording && autoStarted
}

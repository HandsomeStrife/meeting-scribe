import Foundation

/// What the app is doing right now, surfaced in the menu-bar icon and panel. The string
/// mappings are the only UI copy owned in the pure layer, so they can be asserted.
public enum AppActivity: Equatable, Sendable {
    case idle
    case recording(since: Date)
    case processing(meetingID: String?)
    case delivering
    case error(String)

    /// An SF Symbol name for the menu-bar icon.
    public var iconName: String {
        switch self {
        case .idle: return "mic.slash"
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
        case .recording: return "Recording"
        case .processing: return "Transcribing"
        case .delivering: return "Delivering"
        case .error: return "Error"
        }
    }
}

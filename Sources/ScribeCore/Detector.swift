import Foundation

/// Debounce windows for automatic meeting detection, in seconds.
public struct DetectionConfig: Sendable {
    public var startDebounce: TimeInterval = 20
    public var stopDebounce: TimeInterval = 30
    public var minLength: TimeInterval = 60
    public init() {}
}

/// What the detector wants the coordinator to do, given the latest sample.
public enum DetectionCommand: Equatable, Sendable {
    case none
    case start(DetectedMeeting)
    case stop(durationTooShort: Bool)
}

/// A debounced state machine turning a stream of (mic-live, meeting-context, now)
/// samples into start/stop commands. Pure: time is injected, nothing is observed.
public struct Detector: Sendable {
    private let config: DetectionConfig
    private enum Phase { case idle, recording }
    private var phase: Phase = .idle
    /// When the start condition (mic live AND a meeting) began holding continuously.
    private var startPendingSince: Date?
    /// When the stop condition (mic not live OR no meeting) began holding continuously.
    private var stopPendingSince: Date?
    /// When the current recording was commanded to start.
    private var recordingStartedAt: Date?

    public init(config: DetectionConfig = .init()) {
        self.config = config
    }

    public mutating func update(micLive: Bool, meeting: DetectedMeeting?, now: Date) -> DetectionCommand {
        switch phase {
        case .idle:
            if micLive, let meeting {
                let since = startPendingSince ?? now
                startPendingSince = since
                if now.timeIntervalSince(since) >= config.startDebounce {
                    phase = .recording
                    recordingStartedAt = now
                    startPendingSince = nil
                    stopPendingSince = nil
                    return .start(meeting)
                }
            } else {
                // Anchor the debounce to the moment the condition last broke, so a brief
                // blip does not discard the time already accumulated toward it.
                startPendingSince = now
            }
            return .none

        case .recording:
            if !micLive || meeting == nil {
                let since = stopPendingSince ?? now
                stopPendingSince = since
                if now.timeIntervalSince(since) >= config.stopDebounce {
                    let duration = now.timeIntervalSince(recordingStartedAt ?? now)
                    phase = .idle
                    stopPendingSince = nil
                    recordingStartedAt = nil
                    startPendingSince = nil
                    return .stop(durationTooShort: duration < config.minLength)
                }
            } else {
                stopPendingSince = nil
            }
            return .none
        }
    }
}

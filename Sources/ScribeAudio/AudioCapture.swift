import Foundation

/// The two recorded tracks and the meeting's wall-clock bounds.
public struct CaptureResult: Sendable {
    public let micURL: URL
    public let themURL: URL
    public let startedAt: Date
    public let endedAt: Date

    public init(micURL: URL, themURL: URL, startedAt: Date, endedAt: Date) {
        self.micURL = micURL
        self.themURL = themURL
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

public enum AudioCaptureError: Error {
    case notRecording
}

/// Orchestrates the two-stream recording: the microphone and the meeting app's audio,
/// each written to its own 16 kHz mono WAV, started together so their timelines align.
public actor AudioCapture {
    private let mic = MicRecorder()
    private let system = SystemAudioRecorder()
    private var micURL: URL?
    private var themURL: URL?
    private var startedAt: Date?

    public init() {}

    public func start(appBundleID: String, into directory: URL) async throws {
        let micURL = directory.appendingPathComponent("mic.wav")
        let themURL = directory.appendingPathComponent("them.wav")
        self.micURL = micURL
        self.themURL = themURL
        self.startedAt = Date()

        // Start the far-side capture first (it has async setup), then the mic, so both
        // are live within a few milliseconds of each other.
        try await system.start(appBundleID: appBundleID, writingTo: themURL)
        do {
            try mic.start(writingTo: micURL)
        } catch {
            // Don't leave the far-side recorder running if the mic fails to start.
            _ = await system.stop()
            throw error
        }
    }

    public func stop() async throws -> CaptureResult {
        guard let micURL, let themURL, let startedAt else {
            throw AudioCaptureError.notRecording
        }
        _ = mic.stop()
        _ = await system.stop()
        let endedAt = Date()

        self.micURL = nil
        self.themURL = nil
        self.startedAt = nil
        return CaptureResult(micURL: micURL, themURL: themURL, startedAt: startedAt, endedAt: endedAt)
    }
}

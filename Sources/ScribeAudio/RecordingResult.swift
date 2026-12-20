import Foundation

/// The outcome of recording one audio track.
public struct RecordingResult: Sendable {
    public let url: URL
    public let startHostTime: UInt64
    public let frameCount: Int

    public init(url: URL, startHostTime: UInt64, frameCount: Int) {
        self.url = url
        self.startHostTime = startHostTime
        self.frameCount = frameCount
    }
}

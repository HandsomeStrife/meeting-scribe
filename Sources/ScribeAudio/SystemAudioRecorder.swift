import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

public enum SystemAudioError: Error {
    case appNotRunning(String)
    case noDisplay
}

/// Records a single application's audio via ScreenCaptureKit to a 16 kHz mono WAV.
/// The microphone is captured separately (MicRecorder); this avoids ScreenCaptureKit's
/// microphone-capture corruption bug and keeps the two tracks cleanly separated.
public final class SystemAudioRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                             sampleRate: 16000, channels: 1, interleaved: true)!
    private let sampleQueue = DispatchQueue(label: "scribe.systemaudio.samples")
    private let lock = NSLock()

    private var stream: SCStream?
    private var writer: WavWriter?
    private var converter: AVAudioConverter?
    private var frameCount = 0
    private var startHostTime: UInt64 = 0
    private var outputURL: URL?

    public override init() { super.init() }

    public func start(appBundleID: String, writingTo url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let app = content.applications.first(where: { $0.bundleIdentifier == appBundleID }) else {
            throw SystemAudioError.appNotRunning(appBundleID)
        }
        guard let display = content.displays.first else {
            throw SystemAudioError.noDisplay
        }

        let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        // A display filter still produces video frames; keep them tiny and infrequent, then ignore them.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let writer = try WavWriter(url: url)
        lock.withLock {
            self.writer = writer
            self.outputURL = url
            self.frameCount = 0
            self.startHostTime = 0
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func stop() async -> RecordingResult {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        return lock.withLock {
            try? writer?.finalize()
            let result = RecordingResult(url: outputURL ?? URL(fileURLWithPath: "/dev/null"),
                                         startHostTime: startHostTime, frameCount: frameCount)
            writer = nil
            return result
        }
    }

    // MARK: SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                       of type: SCStreamOutputType) {
        guard type == .audio, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        appendAudio(sampleBuffer)
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return }
        var asbd = asbdPtr.pointee
        guard let inputFormat = AVAudioFormat(streamDescription: &asbd) else { return }

        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frames) else { return }
        inputBuffer.frameLength = frames
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: inputBuffer.mutableAudioBufferList)
        guard copyStatus == noErr else { return }

        lock.lock()
        defer { lock.unlock() }
        guard let writer else { return }
        if startHostTime == 0 { startHostTime = mach_absolute_time() }

        if converter == nil || converter?.inputFormat != inputFormat {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        }
        guard let converter else { return }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(frames) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: outputBuffer, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return inputBuffer
        }
        guard error == nil, outputBuffer.frameLength > 0, let channel = outputBuffer.int16ChannelData else { return }
        let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(outputBuffer.frameLength)))
        try? writer.append(samples)
        frameCount += samples.count
    }
}

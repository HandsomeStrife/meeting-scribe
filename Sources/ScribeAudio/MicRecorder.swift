import Foundation
import AVFoundation

/// Records the default input device to a 16 kHz mono WAV, surviving device/route
/// changes mid-recording by reinstalling its tap on an engine configuration change.
public final class MicRecorder {
    private let engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                             sampleRate: 16000, channels: 1, interleaved: true)!
    private let lock = NSLock()

    private var writer: WavWriter?
    private var converter: AVAudioConverter?
    private var frameCount = 0
    private var startHostTime: UInt64 = 0
    private var outputURL: URL?
    private var observer: NSObjectProtocol?
    private var stopped = false

    public init() {}

    public func start(writingTo url: URL) throws {
        outputURL = url
        writer = try WavWriter(url: url)
        stopped = false
        installTap()
        try engine.start()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    public func stop() -> RecordingResult {
        lock.lock()
        stopped = true
        lock.unlock()

        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        try? writer?.finalize()
        writer = nil

        return RecordingResult(url: outputURL ?? URL(fileURLWithPath: "/dev/null"),
                               startHostTime: startHostTime, frameCount: frameCount)
    }

    private func installTap() {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        let newConverter = AVAudioConverter(from: inFormat, to: targetFormat)
        // Publish the converter under the same lock `append` reads it under, so a
        // configuration-change reinstall never races an in-flight tap callback.
        lock.lock(); converter = newConverter; lock.unlock()
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, time in
            self?.append(buffer, at: time)
        }
    }

    private func handleConfigurationChange() {
        lock.lock(); let done = stopped; lock.unlock()
        guard !done else { return }
        engine.inputNode.removeTap(onBus: 0)
        installTap()
        if !engine.isRunning { try? engine.start() }
    }

    private func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, let writer, let converter else { return }
        if startHostTime == 0 { startHostTime = time.hostTime }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.int16ChannelData else { return }
        let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(out.frameLength)))
        try? writer.append(samples)
        frameCount += samples.count
    }
}

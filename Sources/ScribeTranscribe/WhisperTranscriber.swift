import Foundation
import AVFoundation
import ScribeCore
import whisper

public enum WhisperError: Error {
    case couldNotLoadModel(URL)
    case couldNotReadAudio(URL)
    case inferenceFailed
}

/// Transcribes a 16 kHz mono WAV with whisper.cpp, returning raw segments with timestamps
/// and a per-segment average token logprob (turned into confidence downstream).
public final class WhisperTranscriber {
    private let context: OpaquePointer

    public init(modelPath: URL) throws {
        var params = whisper_context_default_params()
        params.flash_attn = true
        guard let ctx = whisper_init_from_file_with_params(modelPath.path, params) else {
            throw WhisperError.couldNotLoadModel(modelPath)
        }
        self.context = ctx
    }

    deinit {
        whisper_free(context)
    }

    public func transcribe(wav url: URL, language: String = "en") throws -> [RawSegment] {
        let samples = try Self.loadMono16kFloat(url)
        guard !samples.isEmpty else { return [] }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.print_realtime = false
        params.print_progress = false
        params.print_timestamps = false
        params.print_special = false
        params.translate = false
        params.no_context = true
        params.single_segment = false
        params.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))

        let status: Int32 = language.withCString { lang in
            params.language = lang
            return samples.withUnsafeBufferPointer { buf in
                whisper_full(context, params, buf.baseAddress, Int32(buf.count))
            }
        }
        guard status == 0 else { throw WhisperError.inferenceFailed }

        var segments: [RawSegment] = []
        let n = whisper_full_n_segments(context)
        for i in 0..<n {
            let t0 = whisper_full_get_segment_t0(context, i) // centiseconds
            let t1 = whisper_full_get_segment_t1(context, i)
            let text = String(cString: whisper_full_get_segment_text(context, i))

            var logs: [Double] = []
            let tokenCount = whisper_full_n_tokens(context, i)
            for j in 0..<tokenCount {
                let p = Double(whisper_full_get_token_p(context, i, j))
                if p > 0 { logs.append(Foundation.log(p)) }
            }
            let avgLogprob = logs.isEmpty ? 0 : logs.reduce(0, +) / Double(logs.count)

            segments.append(RawSegment(start: Double(t0) / 100.0,
                                       end: Double(t1) / 100.0,
                                       text: text,
                                       avgLogprob: avgLogprob))
        }
        return segments
    }

    /// Load any WAV as mono 16 kHz float samples, resampling/downmixing if needed.
    static func loadMono16kFloat(_ url: URL) throws -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else {
            throw WhisperError.couldNotReadAudio(url)
        }
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                   channels: 1, interleaved: false)!

        if file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1 {
            let frames = AVAudioFrameCount(file.length)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
                return []
            }
            try file.read(into: buffer)
            return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }

        // Needs conversion to 16 kHz mono float.
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
            throw WhisperError.couldNotReadAudio(url)
        }
        let srcFrames = AVAudioFrameCount(file.length)
        guard srcFrames > 0, let srcBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: srcFrames) else {
            return []
        }
        try file.read(into: srcBuffer)

        let ratio = target.sampleRate / file.processingFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(srcFrames) * ratio) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else { return [] }

        var fed = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        if let error { throw error }
        return Array(UnsafeBufferPointer(start: outBuffer.floatChannelData![0], count: Int(outBuffer.frameLength)))
    }
}

import Foundation
import AVFoundation
import ScribeCore
import SherpaOnnx

public enum DiarizeError: Error, Equatable {
    case createFailed
    case audioLoadFailed(String)
}

/// Offline speaker diarisation of a single mono track, via sherpa-onnx.
/// Pairs a pyannote segmentation model with a speaker-embedding model and
/// discovers the number of speakers by clustering with a threshold.
public final class SpeakerDiarizer {
    private let wrapper: SherpaOnnxOfflineSpeakerDiarizationWrapper

    public init(segmentationModel: URL, embeddingModel: URL, clusteringThreshold: Double = 0.5) throws {
        // Build the config and create the diariser in one straight-line scope:
        // the config holds C-string pointers whose backing NSString temporaries
        // (from the sherpa helper's toCPointer) must stay alive until the create
        // call copies them, which it does during this init.
        let pyannote = sherpaOnnxOfflineSpeakerSegmentationPyannoteModelConfig(model: segmentationModel.path)
        let segmentation = sherpaOnnxOfflineSpeakerSegmentationModelConfig(pyannote: pyannote)
        let embedding = sherpaOnnxSpeakerEmbeddingExtractorConfig(model: embeddingModel.path)
        let clustering = sherpaOnnxFastClusteringConfig(numClusters: -1, threshold: Float(clusteringThreshold))
        var config = sherpaOnnxOfflineSpeakerDiarizationConfig(
            segmentation: segmentation, embedding: embedding, clustering: clustering)

        let created = withUnsafePointer(to: &config) {
            SherpaOnnxOfflineSpeakerDiarizationWrapper(config: $0)
        }
        guard created.impl != nil else { throw DiarizeError.createFailed }
        self.wrapper = created
    }

    public func diarize(wav url: URL) throws -> [DiarizationSegment] {
        let samples = try Self.loadMono16kFloat(url: url)
        guard !samples.isEmpty else { return [] }
        return wrapper.process(samples: samples).map {
            DiarizationSegment(speaker: $0.speaker, start: Double($0.start), end: Double($0.end))
        }
    }

    /// Decode a WAV to mono 16 kHz float samples, resampling if needed.
    static func loadMono16kFloat(url: URL) throws -> [Float] {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw DiarizeError.audioLoadFailed(error.localizedDescription)
        }

        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: 16_000, channels: 1, interleaved: false) else {
            throw DiarizeError.audioLoadFailed("cannot build target format")
        }

        let inFormat = file.processingFormat
        guard let converter = AVAudioConverter(from: inFormat, to: target) else {
            throw DiarizeError.audioLoadFailed("cannot build converter")
        }

        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: frameCount) else {
            return []
        }
        do {
            try file.read(into: inBuffer)
        } catch {
            throw DiarizeError.audioLoadFailed(error.localizedDescription)
        }

        let ratio = target.sampleRate / inFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(inBuffer.frameLength) * ratio) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else {
            throw DiarizeError.audioLoadFailed("cannot build output buffer")
        }

        var fed = false
        var conversionError: NSError?
        converter.convert(to: outBuffer, error: &conversionError) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return inBuffer
        }
        if let conversionError {
            throw DiarizeError.audioLoadFailed(conversionError.localizedDescription)
        }

        guard let channel = outBuffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(outBuffer.frameLength)))
    }
}

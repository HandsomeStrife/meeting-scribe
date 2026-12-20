import Foundation

/// Where the diarisation ONNX models live on disk. Shared with the whisper
/// model location: ~/Library/Application Support/MeetingScribe/models.
public enum DiarizeModelLocator {
    public static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MeetingScribe/models", isDirectory: true)
    }

    /// The pyannote speaker-segmentation model.
    public static var segmentationModel: URL {
        modelsDirectory.appendingPathComponent("sherpa-segmentation.onnx")
    }

    /// The speaker-embedding model.
    public static var embeddingModel: URL {
        modelsDirectory.appendingPathComponent("sherpa-embedding.onnx")
    }
}

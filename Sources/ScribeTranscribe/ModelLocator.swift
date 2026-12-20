import Foundation

/// Where whisper ggml models live on disk, downloaded by Scripts/fetch-whisper-model.sh.
public enum ModelLocator {
    public static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MeetingScribe/models", isDirectory: true)
    }

    public static func path(forModelNamed name: String) -> URL {
        modelsDirectory.appendingPathComponent(name)
    }
}

import Foundation

/// Streams 16-bit PCM samples to a canonical WAV file, patching the header sizes on finalize.
/// Little-endian sample bytes; intended for Apple Silicon (little-endian) hosts.
public final class WavWriter {
    private let handle: FileHandle
    private let sampleRate: Int
    private let channels: Int
    private var dataBytes: Int = 0
    private var finalized = false

    public init(url: URL, sampleRate: Int = 16000, channels: Int = 1) throws {
        self.sampleRate = sampleRate
        self.channels = channels
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        guard fm.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Self.header(sampleRate: sampleRate, channels: channels, dataBytes: 0))
    }

    public func append(_ samples: [Int16]) throws {
        let data = samples.withUnsafeBytes { Data($0) }
        try handle.write(contentsOf: data)
        dataBytes += data.count
    }

    public func finalize() throws {
        guard !finalized else { return }
        finalized = true
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: Self.le32(UInt32(36 + dataBytes)))
        try handle.seek(toOffset: 40)
        try handle.write(contentsOf: Self.le32(UInt32(dataBytes)))
        try handle.close()
    }

    /// Convenience: write a whole sample buffer to a file in one call.
    public static func write(_ samples: [Int16], to url: URL, sampleRate: Int = 16000, channels: Int = 1) throws {
        let writer = try WavWriter(url: url, sampleRate: sampleRate, channels: channels)
        try writer.append(samples)
        try writer.finalize()
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xff), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)])
    }

    private static func header(sampleRate: Int, channels: Int, dataBytes: Int) -> Data {
        let byteRate = UInt32(sampleRate * channels * 2)
        let blockAlign = UInt16(channels * 2)
        var d = Data()
        d.append(Data("RIFF".utf8))
        d.append(le32(UInt32(36 + dataBytes)))
        d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8))
        d.append(le32(16))                       // Subchunk1Size (PCM)
        d.append(le16(1))                        // AudioFormat = PCM
        d.append(le16(UInt16(channels)))
        d.append(le32(UInt32(sampleRate)))
        d.append(le32(byteRate))
        d.append(le16(blockAlign))
        d.append(le16(16))                       // BitsPerSample
        d.append(Data("data".utf8))
        d.append(le32(UInt32(dataBytes)))
        return d
    }
}

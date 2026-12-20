import XCTest
import Foundation
@testable import ScribeAudio

final class WavWriterTests: XCTestCase {
    private func u16(_ d: Data, _ offset: Int) -> UInt16 {
        UInt16(d[offset]) | (UInt16(d[offset + 1]) << 8)
    }
    private func u32(_ d: Data, _ offset: Int) -> UInt32 {
        UInt32(d[offset]) | (UInt32(d[offset + 1]) << 8) | (UInt32(d[offset + 2]) << 16) | (UInt32(d[offset + 3]) << 24)
    }

    func test_wav_headerReportsMono16kAndCorrectDataLength() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try WavWriter.write([Int16](repeating: 0, count: 16000), to: url) // 1 second

        let d = try Data(contentsOf: url)
        XCTAssertEqual(d.subdata(in: 0..<4), Data("RIFF".utf8))
        XCTAssertEqual(d.subdata(in: 8..<12), Data("WAVE".utf8))
        XCTAssertEqual(u16(d, 22), 1)        // mono
        XCTAssertEqual(u32(d, 24), 16000)    // 16 kHz
        XCTAssertEqual(u16(d, 34), 16)       // bits per sample
        XCTAssertEqual(u32(d, 40), 32000)    // data length = 16000 samples * 2 bytes
        XCTAssertEqual(u32(d, 4), 36 + 32000)
        XCTAssertEqual(d.count, 44 + 32000)
    }
}

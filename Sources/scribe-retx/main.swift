import Foundation
import ScribeCore
import ScribeTranscribe
import ScribeDiarize
import ScribeDelivery

// Re-transcribe the saved tracks of an already-recorded meeting with a different
// whisper model. Reads <folder>/mic.wav, <folder>/them.wav and <folder>/meta.json,
// re-runs transcription + diarisation, and writes a fresh transcript folder under --out.
// This is a dev comparison harness, not part of the delivery pipeline.

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func arg(_ name: String, _ args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

@main
struct ScribeRetx {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let folderPath = arg("--folder", args),
              let modelPath = arg("--model", args),
              let outPath = arg("--out", args) else {
            die("usage: scribe-retx --folder <recorded meeting dir> --model <ggml .bin> --out <dir>\n" +
                "            [--deliver] [--dest-host <h>] [--dest-path <p>] [--ssh-config <path>] [--identity <path>]")
        }

        let folder = URL(fileURLWithPath: folderPath)
        let micURL = folder.appendingPathComponent("mic.wav")
        let themURL = folder.appendingPathComponent("them.wav")
        let metaURL = folder.appendingPathComponent("meta.json")
        for u in [micURL, themURL, metaURL] where !FileManager.default.fileExists(atPath: u.path) {
            die("missing \(u.lastPathComponent) in \(folder.path)")
        }

        // Pull the few metadata scalars we need from the original meta.json.
        let metaData = try Data(contentsOf: metaURL)
        guard let obj = try JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
            die("could not parse \(metaURL.path)")
        }
        let iso = ISO8601DateFormatter()
        func date(_ key: String) -> Date { (obj[key] as? String).flatMap(iso.date(from:)) ?? Date() }
        let started = date("started_at")
        let ended = date("ended_at")
        let title = (obj["title"] as? String) ?? "Meeting"
        let bundleID = ((obj["source_app"] as? [String: Any])?["bundle_id"] as? String) ?? "unknown"
        let meetingID = (obj["meeting_id"] as? String)
            ?? makeMeetingID(title: title, start: started, calendar: .current, timeZone: .current)

        let modelName = URL(fileURLWithPath: modelPath).deletingPathExtension().lastPathComponent
        FileHandle.standardError.write(Data("Transcribing both tracks with \(modelName)...\n".utf8))

        let transcriber = try WhisperTranscriber(modelPath: URL(fileURLWithPath: modelPath))
        let meSegments = labelSegments(try transcriber.transcribe(wav: micURL), as: .me)
        var themSegments = labelSegments(try transcriber.transcribe(wav: themURL), as: .them)

        let seg = DiarizeModelLocator.segmentationModel
        let emb = DiarizeModelLocator.embeddingModel
        if FileManager.default.fileExists(atPath: seg.path),
           FileManager.default.fileExists(atPath: emb.path) {
            let diar = try SpeakerDiarizer(segmentationModel: seg, embeddingModel: emb).diarize(wav: themURL)
            themSegments = applyDiarization(to: themSegments, diarization: diar)
        }

        let merged = mergeTranscript(me: meSegments, them: themSegments)
        let diarisedCount = distinctThemSpeakerCount(merged)
        let speakerCountThem = diarisedCount > 0 ? diarisedCount : (themSegments.isEmpty ? 0 : 1)

        let metadata = MeetingMetadata(
            schemaVersion: 1,
            meetingID: meetingID,
            title: title,
            titleSource: "argument",
            sourceApp: SourceApp(name: bundleID, bundleID: bundleID),
            platformGuess: (obj["platform_guess"] as? String) ?? "unknown",
            startedAt: started,
            endedAt: ended,
            durationSeconds: Int(ended.timeIntervalSince(started)),
            speakerCountThem: speakerCountThem,
            micDevice: (obj["mic_device"] as? String) ?? "default input",
            participants: nil,
            calendarEvent: nil,
            appVersion: "0.1.0-retx-\(modelName)",
            host: (obj["host"] as? String) ?? "mac"
        )

        let markdown = renderMarkdown(metadata: metadata, segments: merged, timeZone: .current)
        let document = TranscriptDocument(schemaVersion: 1, meetingID: meetingID, segments: merged)
        let out = try TranscriptStore(baseDirectory: URL(fileURLWithPath: outPath))
            .write(document: document, metadata: metadata, markdown: markdown)
        print(out.path)

        // Deliver the re-transcribed contract files to cerberus, replacing any earlier
        // version at the same meeting id. The local copy stays the source of truth.
        if args.contains("--deliver") {
            let target = DeliveryTarget(
                hostAlias: arg("--dest-host", args) ?? "cerberus",
                basePath: arg("--dest-path", args) ?? "/srv/apps/transcripts/storage/incoming",
                sshConfigPath: arg("--ssh-config", args),
                identityFile: arg("--identity", args))
            do {
                try await SSHDelivery(target: target).deliver(meetingFolder: out, meetingID: meetingID)
                print("Delivered to \(target.hostAlias):\(target.basePath)/\(meetingID)")
            } catch {
                die("delivery failed (local copy kept at \(out.path)): \(error)")
            }
        }
    }
}

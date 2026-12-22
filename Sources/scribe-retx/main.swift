import Foundation
import ScribeCore
import ScribePipeline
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
                "            [--deliver] [--deliver-local <dir>] [--dest-host <h>] [--dest-path <p>]\n" +
                "            [--ssh-config <path>] [--identity <path>]")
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

        // Reuse the shared pipeline, pinning the original meeting id and a retx app_version,
        // and skipping calendar enrichment (this is a re-run of already-captured audio).
        let options = ProcessOptions(
            modelPath: URL(fileURLWithPath: modelPath),
            appBundleID: bundleID,
            outDirectory: URL(fileURLWithPath: outPath),
            diarize: true,
            useCalendar: false,
            title: title,
            meetingIDOverride: meetingID,
            appVersion: "0.1.0-retx-\(modelName)")
        let result = try await MeetingProcessor().process(
            micURL: micURL, themURL: themURL, startedAt: started, endedAt: ended, options: options)
        let out = result.folder
        print(out.path)

        // Deliver the re-transcribed contract files to the chosen destination, replacing any
        // earlier version at the same meeting id. The local copy stays the source of truth.
        if let localPath = arg("--deliver-local", args) {
            if args.contains("--deliver") { die("--deliver and --deliver-local are mutually exclusive") }
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("scribe-local-staging", isDirectory: true)
            do {
                try await LocalFolderDelivery(base: URL(fileURLWithPath: localPath), stagingRoot: staging)
                    .deliver(meetingFolder: out, meetingID: meetingID)
                print("Delivered to \(localPath)/\(meetingID)")
            } catch {
                die("delivery failed (local copy kept at \(out.path)): \(error)")
            }
        } else if args.contains("--deliver") {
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

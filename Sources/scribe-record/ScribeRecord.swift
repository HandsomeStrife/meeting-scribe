import Foundation
import ScribeCore
import ScribeAudio
import ScribeTranscribe
import ScribePipeline
import ScribeDelivery

func warn(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// A meeting was recorded but could not be processed. Never lose it: move the raw
/// tracks somewhere discoverable and tell the user where, rather than dying silently.
func salvageRecording(from tempDir: URL, to outDir: URL, reason: String) -> Never {
    let stamp = DateFormatter()
    stamp.locale = Locale(identifier: "en_US_POSIX")
    stamp.dateFormat = "yyyyMMdd-HHmmss"
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let rescue = outDir.appendingPathComponent("unprocessed-\(stamp.string(from: Date()))", isDirectory: true)
    try? FileManager.default.moveItem(at: tempDir, to: rescue)
    fail("\(reason)\nYour recording was kept at: \(rescue.path)")
}

func waitForSIGINT() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        signal(SIGINT, SIG_IGN)
        source.setEventHandler {
            continuation.resume()
            source.cancel()
        }
        source.resume()
    }
}

@main
struct ScribeRecord {
    static func main() async throws {
        let usage = """
        usage: scribe-record --app <bundleID> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]
                             [--no-diarize] [--no-calendar] [--deliver] [--deliver-local <dir>]
                             [--dest-host <h>] [--dest-path <p>] [--ssh-config <path>] [--identity <path>]
        """

        let options: RecordOptions
        do {
            options = try parseRecordArguments(Array(CommandLine.arguments.dropFirst()))
        } catch {
            fail("\(usage)\n\(error)")
        }

        let modelPath = options.modelPath ?? ModelLocator.path(forModelNamed: "ggml-large-v3-turbo.bin")
        guard FileManager.default.fileExists(atPath: modelPath.path) else {
            fail("model not found at \(modelPath.path)\nrun: Scripts/fetch-whisper-model.sh large-v3-turbo  (or pass --model)")
        }

        let outDirectory = options.outDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingScribe/recordings", isDirectory: true)

        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let capture = AudioCapture()
        let stopHint = options.seconds.map { "for \($0)s" } ?? "press Ctrl-C to stop"
        print("Recording \(options.appBundleID) \(stopHint)...")

        do {
            try await capture.start(appBundleID: options.appBundleID, into: tempDirectory)
        } catch {
            fail("could not start capture: \(error)")
        }

        if let seconds = options.seconds {
            try await Task.sleep(for: .seconds(Double(seconds)))
        } else {
            await waitForSIGINT()
        }

        let captureResult: CaptureResult
        do {
            captureResult = try await capture.stop()
        } catch {
            salvageRecording(from: tempDirectory, to: outDirectory, reason: "capture failed to finalise: \(error)")
        }

        print("Transcribing (this can take a minute on a long call)...")

        let folder: URL
        var producedMeetingID = ""
        do {
            let processOptions = ProcessOptions(
                modelPath: modelPath,
                appBundleID: options.appBundleID,
                outDirectory: outDirectory,
                diarize: options.diarize,
                useCalendar: options.useCalendar,
                title: options.title)
            let result = try await MeetingProcessor().process(
                micURL: captureResult.micURL, themURL: captureResult.themURL,
                startedAt: captureResult.startedAt, endedAt: captureResult.endedAt,
                options: processOptions)
            folder = result.folder
            producedMeetingID = result.meetingID
        } catch {
            salvageRecording(from: tempDirectory, to: outDirectory,
                             reason: "transcription or save failed after a successful recording: \(error)")
        }

        // Keep the audio tracks alongside the transcript, as the local source of truth.
        for name in ["mic.wav", "them.wav"] {
            let source = tempDirectory.appendingPathComponent(name)
            let destination = folder.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.moveItem(at: source, to: destination)
        }
        try? FileManager.default.removeItem(at: tempDirectory)

        print(folder.path)

        // Deliver the transcript (not the audio) to the chosen destination. The local copy is
        // the source of truth: a delivery failure is reported, never fatal.
        if let localPath = options.deliverLocalPath {
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("scribe-local-staging", isDirectory: true)
            do {
                try await LocalFolderDelivery(base: URL(fileURLWithPath: localPath), stagingRoot: staging)
                    .deliver(meetingFolder: folder, meetingID: producedMeetingID)
                print("Delivered to \(localPath)/\(producedMeetingID)")
            } catch {
                warn("delivery failed (local copy kept at \(folder.path)): \(error)")
            }
        } else if options.deliver {
            let target = DeliveryTarget(hostAlias: options.destinationHost, basePath: options.destinationPath,
                                        sshConfigPath: options.sshConfigPath, identityFile: options.identityFile)
            do {
                try await SSHDelivery(target: target).deliver(meetingFolder: folder, meetingID: producedMeetingID)
                print("Delivered to \(options.destinationHost):\(options.destinationPath)/\(producedMeetingID)")
            } catch {
                warn("delivery failed (local copy kept at \(folder.path)): \(error)")
            }
        }
    }
}

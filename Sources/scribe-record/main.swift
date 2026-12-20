import Foundation
import ScribeCore
import ScribeAudio
import ScribeTranscribe

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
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

let usage = "usage: scribe-record --app <bundleID> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]"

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

let captureResult = try await capture.stop()
print("Transcribing (this can take a minute on a long call)...")

let transcriber = try WhisperTranscriber(modelPath: modelPath)
let meSegments = labelSegments(try transcriber.transcribe(wav: captureResult.micURL), as: .me)
let themSegments = labelSegments(try transcriber.transcribe(wav: captureResult.themURL), as: .them)
let merged = mergeTranscript(me: meSegments, them: themSegments)

let rawTitle = options.title
let cleanTitle = rawTitle.map(cleanMeetingTitle).flatMap { $0.isEmpty ? nil : $0 } ?? "Meeting"
let meetingID = makeMeetingID(title: rawTitle, start: captureResult.startedAt,
                              calendar: .current, timeZone: .current)
let duration = Int(captureResult.endedAt.timeIntervalSince(captureResult.startedAt))

let metadata = MeetingMetadata(
    schemaVersion: 1,
    meetingID: meetingID,
    title: cleanTitle,
    titleSource: rawTitle == nil ? "fallback-timestamp" : "argument",
    sourceApp: SourceApp(name: options.appBundleID, bundleID: options.appBundleID),
    platformGuess: guessPlatform(fromURLOrTitle: rawTitle ?? options.appBundleID).rawValue,
    startedAt: captureResult.startedAt,
    endedAt: captureResult.endedAt,
    durationSeconds: duration,
    speakerCountThem: 1,
    micDevice: "default input",
    participants: nil,
    calendarEvent: nil,
    appVersion: "0.1.0",
    host: Host.current().localizedName ?? "mac"
)

let markdown = renderMarkdown(metadata: metadata, segments: merged, timeZone: .current)
let document = TranscriptDocument(schemaVersion: 1, meetingID: meetingID, segments: merged)
let folder = try TranscriptStore(baseDirectory: outDirectory)
    .write(document: document, metadata: metadata, markdown: markdown)

// Keep the audio tracks alongside the transcript, as the local source of truth.
for name in ["mic.wav", "them.wav"] {
    let source = tempDirectory.appendingPathComponent(name)
    let destination = folder.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: destination)
    try? FileManager.default.moveItem(at: source, to: destination)
}
try? FileManager.default.removeItem(at: tempDirectory)

print(folder.path)

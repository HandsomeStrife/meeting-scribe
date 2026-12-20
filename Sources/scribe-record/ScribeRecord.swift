import Foundation
import ScribeCore
import ScribeAudio
import ScribeTranscribe
import ScribeDiarize
import ScribeCalendar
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
                             [--no-diarize] [--no-calendar] [--deliver] [--dest-host <h>] [--dest-path <p>]
                             [--ssh-config <path>] [--identity <path>]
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
            let transcriber = try WhisperTranscriber(modelPath: modelPath)
            let meSegments = labelSegments(try transcriber.transcribe(wav: captureResult.micURL), as: .me)
            var themSegments = labelSegments(try transcriber.transcribe(wav: captureResult.themURL), as: .them)

            // Diarise the far side (best-effort: a failure degrades to a flat `them`).
            if options.diarize {
                let seg = DiarizeModelLocator.segmentationModel
                let emb = DiarizeModelLocator.embeddingModel
                if FileManager.default.fileExists(atPath: seg.path),
                   FileManager.default.fileExists(atPath: emb.path) {
                    do {
                        let diar = try SpeakerDiarizer(segmentationModel: seg, embeddingModel: emb)
                            .diarize(wav: captureResult.themURL)
                        themSegments = applyDiarization(to: themSegments, diarization: diar)
                    } catch {
                        warn("diarisation failed, keeping flat far side: \(error)")
                    }
                } else {
                    warn("diarisation models missing; keeping flat far side (run Scripts/fetch-diarization-models.sh)")
                }
            }

            let merged = mergeTranscript(me: meSegments, them: themSegments)
            let diarisedCount = distinctThemSpeakerCount(merged)
            let speakerCountThem = diarisedCount > 0 ? diarisedCount : (themSegments.isEmpty ? 0 : 1)

            let rawTitle = options.title
            var resolvedTitle = rawTitle.map(cleanMeetingTitle).flatMap { $0.isEmpty ? nil : $0 } ?? "Meeting"
            var titleSource = rawTitle == nil ? "fallback-timestamp" : "argument"
            var participants: [Participant]?
            var calendarEvent: CalendarEventRef?

            // Enrich from the calendar (best-effort: no access or no match just omits it).
            if options.useCalendar {
                do {
                    let pad: TimeInterval = 300
                    let candidates = try await EventKitCalendarSource().candidates(
                        from: captureResult.startedAt.addingTimeInterval(-pad),
                        to: captureResult.endedAt.addingTimeInterval(pad))
                    if let match = selectCalendarEvent(candidates, meetingStart: captureResult.startedAt,
                                                       meetingEnd: captureResult.endedAt, hintTitle: rawTitle) {
                        participants = match.participants.isEmpty ? nil : match.participants
                        calendarEvent = CalendarEventRef(id: match.id, title: match.title, matchedBy: "time-overlap")
                        let matchedTitle = cleanMeetingTitle(match.title)
                        if !matchedTitle.isEmpty {
                            resolvedTitle = matchedTitle
                            titleSource = "calendar"
                        }
                    }
                } catch {
                    warn("calendar lookup skipped: \(error)")
                }
            }

            let meetingID = makeMeetingID(title: resolvedTitle, start: captureResult.startedAt,
                                          calendar: .current, timeZone: .current)
            producedMeetingID = meetingID
            let duration = Int(captureResult.endedAt.timeIntervalSince(captureResult.startedAt))

            let metadata = MeetingMetadata(
                schemaVersion: 1,
                meetingID: meetingID,
                title: resolvedTitle,
                titleSource: titleSource,
                sourceApp: SourceApp(name: options.appBundleID, bundleID: options.appBundleID),
                platformGuess: guessPlatform(fromURLOrTitle: rawTitle ?? options.appBundleID).rawValue,
                startedAt: captureResult.startedAt,
                endedAt: captureResult.endedAt,
                durationSeconds: duration,
                speakerCountThem: speakerCountThem,
                micDevice: "default input",
                participants: participants,
                calendarEvent: calendarEvent,
                appVersion: "0.1.0",
                host: Host.current().localizedName ?? "mac"
            )

            let markdown = renderMarkdown(metadata: metadata, segments: merged, timeZone: .current)
            let document = TranscriptDocument(schemaVersion: 1, meetingID: meetingID, segments: merged)
            folder = try TranscriptStore(baseDirectory: outDirectory)
                .write(document: document, metadata: metadata, markdown: markdown)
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

        // Deliver the transcript (not the audio) to cerberus. The local copy is the
        // source of truth: a delivery failure is reported, never fatal.
        if options.deliver {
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

import Foundation
import ScribeCore
import ScribeTranscribe
import ScribeDiarize
import ScribeCalendar

/// What to do when turning a finished two-track recording into a delivered transcript folder.
public struct ProcessOptions: Sendable {
    public var modelPath: URL
    public var appBundleID: String
    public var outDirectory: URL
    public var diarize: Bool
    public var useCalendar: Bool
    public var title: String?
    /// Reuse a known meeting id (re-transcription) instead of minting a new one.
    public var meetingIDOverride: String?
    public var appVersion: String

    public init(modelPath: URL, appBundleID: String, outDirectory: URL,
                diarize: Bool = true, useCalendar: Bool = true, title: String? = nil,
                meetingIDOverride: String? = nil, appVersion: String = "0.1.0") {
        self.modelPath = modelPath
        self.appBundleID = appBundleID
        self.outDirectory = outDirectory
        self.diarize = diarize
        self.useCalendar = useCalendar
        self.title = title
        self.meetingIDOverride = meetingIDOverride
        self.appVersion = appVersion
    }
}

public struct ProcessResult: Sendable {
    public let folder: URL
    public let meetingID: String
    public init(folder: URL, meetingID: String) {
        self.folder = folder
        self.meetingID = meetingID
    }
}

/// Turns two recorded tracks into the contract folder: transcribe each side locally, diarise
/// the far side, enrich from the calendar, merge, and write transcript.json/md + meta.json +
/// status.json. The single processing path shared by the CLI and the menu-bar app. Diarisation
/// and calendar steps are best-effort: a failure degrades gracefully, it never loses the meeting.
public struct MeetingProcessor {
    public init() {}

    private func warn(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    public func process(micURL: URL, themURL: URL, startedAt: Date, endedAt: Date,
                        options: ProcessOptions) async throws -> ProcessResult {
        let transcriber = try WhisperTranscriber(modelPath: options.modelPath)
        let meSegments = labelSegments(try transcriber.transcribe(wav: micURL), as: .me)
        var themSegments = labelSegments(try transcriber.transcribe(wav: themURL), as: .them)

        if options.diarize {
            let seg = DiarizeModelLocator.segmentationModel
            let emb = DiarizeModelLocator.embeddingModel
            if FileManager.default.fileExists(atPath: seg.path),
               FileManager.default.fileExists(atPath: emb.path) {
                do {
                    let diar = try SpeakerDiarizer(segmentationModel: seg, embeddingModel: emb)
                        .diarize(wav: themURL)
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

        if options.useCalendar {
            do {
                let pad: TimeInterval = 300
                let candidates = try await EventKitCalendarSource().candidates(
                    from: startedAt.addingTimeInterval(-pad), to: endedAt.addingTimeInterval(pad))
                if let match = selectCalendarEvent(candidates, meetingStart: startedAt,
                                                   meetingEnd: endedAt, hintTitle: rawTitle) {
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

        let meetingID = options.meetingIDOverride
            ?? makeMeetingID(title: resolvedTitle, start: startedAt, calendar: .current, timeZone: .current)
        let duration = Int(endedAt.timeIntervalSince(startedAt))

        let metadata = MeetingMetadata(
            schemaVersion: 1,
            meetingID: meetingID,
            title: resolvedTitle,
            titleSource: titleSource,
            sourceApp: SourceApp(name: options.appBundleID, bundleID: options.appBundleID),
            platformGuess: guessPlatform(fromURLOrTitle: rawTitle ?? options.appBundleID).rawValue,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: duration,
            speakerCountThem: speakerCountThem,
            micDevice: "default input",
            participants: participants,
            calendarEvent: calendarEvent,
            appVersion: options.appVersion,
            host: Host.current().localizedName ?? "mac"
        )

        let markdown = renderMarkdown(metadata: metadata, segments: merged, timeZone: .current)
        let document = TranscriptDocument(schemaVersion: 1, meetingID: meetingID, segments: merged)
        let folder = try TranscriptStore(baseDirectory: options.outDirectory)
            .write(document: document, metadata: metadata, markdown: markdown)
        return ProcessResult(folder: folder, meetingID: meetingID)
    }
}

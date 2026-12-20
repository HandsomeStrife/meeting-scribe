import Foundation

/// Format a number of seconds as "HH:MM:SS".
public func hms(_ seconds: Double) -> String {
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return String(format: "%02d:%02d:%02d", h, m, s)
}

/// Format a duration in seconds as "55m" or "1h 05m".
public func humanDuration(_ seconds: Int) -> String {
    let minutes = seconds / 60
    if minutes < 60 {
        return "\(minutes)m"
    }
    let h = minutes / 60
    let m = minutes % 60
    return "\(h)h \(String(format: "%02d", m))m"
}

/// The display name for a speaker in the readable transcript.
public func speakerDisplayName(_ speaker: SpeakerLabel) -> String {
    switch speaker {
    case .me: return "Me"
    case .them: return "Them"
    case .themSpeaker(let n): return "Speaker \(n)"
    }
}

private func platformLabel(_ raw: String) -> String? {
    switch raw {
    case MeetingPlatform.googleMeet.rawValue: return "Google Meet"
    case MeetingPlatform.teams.rawValue: return "Microsoft Teams"
    case MeetingPlatform.zoom.rawValue: return "Zoom"
    default: return nil
    }
}

/// Render the readable transcript (transcript.md).
public func renderMarkdown(metadata: MeetingMetadata, segments: [TranscriptSegment], timeZone: TimeZone) -> String {
    let dateFormatter = DateFormatter()
    dateFormatter.locale = Locale(identifier: "en_US_POSIX")
    dateFormatter.timeZone = timeZone
    dateFormatter.dateFormat = "yyyy-MM-dd"

    let timeFormatter = DateFormatter()
    timeFormatter.locale = Locale(identifier: "en_US_POSIX")
    timeFormatter.timeZone = timeZone
    timeFormatter.dateFormat = "HH:mm"

    let dateStr = dateFormatter.string(from: metadata.startedAt)
    let startStr = timeFormatter.string(from: metadata.startedAt)
    let endStr = timeFormatter.string(from: metadata.endedAt)
    let tzAbbr = timeZone.abbreviation(for: metadata.startedAt) ?? timeZone.identifier

    var meta = "\(dateStr) \(startStr) to \(endStr) \(tzAbbr) · \(humanDuration(metadata.durationSeconds))"
    if let label = platformLabel(metadata.platformGuess) {
        meta += " · \(label)"
    }

    var lines = ["# \(metadata.title)", meta, ""]
    for seg in segments {
        lines.append("[\(hms(seg.start))] \(speakerDisplayName(seg.speaker)): \(seg.text)")
    }
    return lines.joined(separator: "\n")
}

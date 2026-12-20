import Foundation

/// The meeting service a call is running on.
public enum MeetingPlatform: String, Equatable, Sendable {
    case googleMeet = "google-meet"
    case teams
    case zoom
    case unknown
}

private let titleSuffixes: [String] = [
    " - Google Meet",
    " | Google Meet",
    " - Microsoft Teams",
    " | Microsoft Teams",
    " - Zoom Meeting",
    " - Zoom",
    " | Zoom",
]

/// Strip a trailing meeting-service marker from a browser tab or window title.
public func cleanMeetingTitle(_ raw: String) -> String {
    var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for suffix in titleSuffixes where title.hasSuffix(suffix) {
        title = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        break
    }
    return title
}

/// Guess the meeting platform from a URL or title string.
public func guessPlatform(fromURLOrTitle s: String) -> MeetingPlatform {
    let lower = s.lowercased()
    if lower.contains("meet.google.com") || lower.contains("google meet") {
        return .googleMeet
    }
    if lower.contains("teams.microsoft.com") || lower.contains("teams.live.com") || lower.contains("microsoft teams") {
        return .teams
    }
    if lower.contains("zoom.us") || lower.contains("zoom.com") || lower.contains("zoom meeting") {
        return .zoom
    }
    return .unknown
}

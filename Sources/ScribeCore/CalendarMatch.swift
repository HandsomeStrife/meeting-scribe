import Foundation

/// A calendar event considered as the source of a meeting's title and attendees.
public struct CandidateEvent: Equatable, Sendable {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let participants: [Participant]

    public init(id: String, title: String, start: Date, end: Date, participants: [Participant]) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.participants = participants
    }
}

/// Choose the calendar event that best matches a recorded meeting's time window.
///
/// The event with the greatest temporal overlap wins. Ties are broken by how
/// close `hintTitle` is to the event title (case-insensitive), then by the
/// earliest start, then by id, so the result is always deterministic. Returns
/// nil when no candidate overlaps the window at all.
public func selectCalendarEvent(_ candidates: [CandidateEvent],
                                meetingStart: Date, meetingEnd: Date,
                                hintTitle: String?) -> CandidateEvent? {
    let windowStart = meetingStart.timeIntervalSinceReferenceDate
    let windowEnd = meetingEnd.timeIntervalSinceReferenceDate

    // Intersection-over-union, so an event that tightly matches the window beats
    // one that merely contains it (e.g. an all-day "WFH" event spanning the call).
    func score(_ e: CandidateEvent) -> Double {
        let eStart = e.start.timeIntervalSinceReferenceDate
        let eEnd = e.end.timeIntervalSinceReferenceDate
        let intersection = max(0, min(windowEnd, eEnd) - max(windowStart, eStart))
        guard intersection > 0 else { return 0 }
        let union = max(windowEnd, eEnd) - min(windowStart, eStart)
        return union > 0 ? intersection / union : 0
    }

    let overlapping = candidates.filter { score($0) > 0 }
    guard !overlapping.isEmpty else { return nil }

    let hint = hintTitle?.lowercased()

    return overlapping.max { lhs, rhs in
        let lo = score(lhs), ro = score(rhs)
        if lo != ro { return lo < ro }

        if let hint {
            let ls = titleSimilarity(lhs.title.lowercased(), hint)
            let rs = titleSimilarity(rhs.title.lowercased(), hint)
            if ls != rs { return ls < rs }
        }

        let lStart = lhs.start.timeIntervalSinceReferenceDate
        let rStart = rhs.start.timeIntervalSinceReferenceDate
        if lStart != rStart { return lStart > rStart } // earlier start wins
        return lhs.id > rhs.id                          // stable final tiebreak
    }
}

/// Merge duplicate attendees, keyed by email (case-insensitive) or, failing that,
/// name. The organizer and the self flags are OR-ed, so an attendee who is also
/// the organizer appears once with `organizer: true` rather than twice. EventKit
/// commonly returns the organizer as a separate object from its attendees entry.
public func dedupeParticipants(_ participants: [Participant]) -> [Participant] {
    var result: [Participant] = []
    var indexByKey: [String: Int] = [:]

    for p in participants {
        let key = p.email.map { "e:\($0.lowercased())" } ?? "n:\(p.name.lowercased())"
        if let i = indexByKey[key] {
            let existing = result[i]
            result[i] = Participant(
                name: existing.name.isEmpty ? p.name : existing.name,
                email: existing.email ?? p.email,
                isSelf: existing.isSelf || p.isSelf,
                organizer: existing.organizer || p.organizer)
        } else {
            indexByKey[key] = result.count
            result.append(p)
        }
    }
    return result
}

/// A cheap 0...1 similarity: the fraction of hint words that appear in the title.
private func titleSimilarity(_ title: String, _ hint: String) -> Double {
    let hintWords = hint.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard !hintWords.isEmpty else { return 0 }
    let titleWords = Set(title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    let hits = hintWords.filter { titleWords.contains($0) }.count
    return Double(hits) / Double(hintWords.count)
}

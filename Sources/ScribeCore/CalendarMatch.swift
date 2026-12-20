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

    func overlapSeconds(_ e: CandidateEvent) -> Double {
        max(0, min(windowEnd, e.end.timeIntervalSinceReferenceDate)
                - max(windowStart, e.start.timeIntervalSinceReferenceDate))
    }

    let overlapping = candidates.filter { overlapSeconds($0) > 0 }
    guard !overlapping.isEmpty else { return nil }

    let hint = hintTitle?.lowercased()

    return overlapping.max { lhs, rhs in
        let lo = overlapSeconds(lhs), ro = overlapSeconds(rhs)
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

/// A cheap 0...1 similarity: the fraction of hint words that appear in the title.
private func titleSimilarity(_ title: String, _ hint: String) -> Double {
    let hintWords = hint.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard !hintWords.isEmpty else { return 0 }
    let titleWords = Set(title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    let hits = hintWords.filter { titleWords.contains($0) }.count
    return Double(hits) / Double(hintWords.count)
}

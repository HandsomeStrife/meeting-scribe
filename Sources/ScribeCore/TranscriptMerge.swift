import Foundation

/// Give a batch of raw whisper segments a speaker label, trimming text,
/// dropping empties, and turning the average token logprob into a 0...1 confidence.
public func labelSegments(_ raw: [RawSegment], as speaker: SpeakerLabel) -> [TranscriptSegment] {
    raw.compactMap { seg in
        let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let confidence = min(1.0, max(0.0, exp(seg.avgLogprob)))
        return TranscriptSegment(start: seg.start, end: seg.end, speaker: speaker,
                                 text: text, confidence: confidence)
    }
}

/// Merge the two speaker tracks into one transcript, ordered by start time.
/// Ties are broken so `me` precedes any `them*`; otherwise input order is preserved (stable).
public func mergeTranscript(me: [TranscriptSegment], them: [TranscriptSegment]) -> [TranscriptSegment] {
    func meFirst(_ label: SpeakerLabel) -> Int { label == .me ? 0 : 1 }
    let decorated = (me + them).enumerated()
    return decorated.sorted { lhs, rhs in
        if lhs.element.start != rhs.element.start {
            return lhs.element.start < rhs.element.start
        }
        let l = meFirst(lhs.element.speaker), r = meFirst(rhs.element.speaker)
        if l != r { return l < r }
        return lhs.offset < rhs.offset
    }.map(\.element)
}

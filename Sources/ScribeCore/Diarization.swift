import Foundation

/// One far-side speaker turn as produced by the diariser. `speaker` is the
/// diariser's own cluster index (0-based, arbitrary), not a final label.
public struct DiarizationSegment: Equatable, Sendable {
    public let speaker: Int
    public let start: Double
    public let end: Double

    public init(speaker: Int, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// Overlap in seconds between two half-open intervals, never negative.
private func overlap(_ aStart: Double, _ aEnd: Double, _ bStart: Double, _ bEnd: Double) -> Double {
    max(0, min(aEnd, bEnd) - max(aStart, bStart))
}

/// Relabel far-side (`them`) transcript segments with distinct speakers.
///
/// Each `them` segment is assigned the diarisation cluster it overlaps most in
/// time; clusters are mapped to 1-based `them-N` labels in the order they first
/// appear across the input (which is assumed ordered by start). A segment that
/// overlaps no diarisation cluster keeps its `them` label. Non-`them` segments
/// are returned unchanged.
public func applyDiarization(to themSegments: [TranscriptSegment],
                             diarization: [DiarizationSegment]) -> [TranscriptSegment] {
    var clusterToLabel: [Int: Int] = [:]
    var nextLabel = 1

    return themSegments.map { segment in
        guard segment.speaker == .them else { return segment }

        var bestCluster: Int?
        var bestOverlap = 0.0
        for d in diarization {
            let o = overlap(segment.start, segment.end, d.start, d.end)
            if o > bestOverlap {
                bestOverlap = o
                bestCluster = d.speaker
            }
        }

        guard let cluster = bestCluster else { return segment }

        let label: Int
        if let existing = clusterToLabel[cluster] {
            label = existing
        } else {
            label = nextLabel
            clusterToLabel[cluster] = nextLabel
            nextLabel += 1
        }

        return TranscriptSegment(start: segment.start, end: segment.end,
                                 speaker: .themSpeaker(label), text: segment.text,
                                 confidence: segment.confidence)
    }
}

/// The number of distinct `them-N` speakers present in a labelled transcript.
public func distinctThemSpeakerCount(_ segments: [TranscriptSegment]) -> Int {
    var labels = Set<Int>()
    for s in segments {
        if case .themSpeaker(let n) = s.speaker { labels.insert(n) }
    }
    return labels.count
}

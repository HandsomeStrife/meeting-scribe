import Foundation
import EventKit
import ScribeCore

public enum CalendarError: Error, Equatable {
    case accessDenied
}

/// Reads the user's calendars via EventKit and maps events overlapping a time
/// window to `CandidateEvent`s the pure selector can rank.
public struct EventKitCalendarSource {
    private let store: EKEventStore

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    /// Candidate events whose span overlaps [from, to]. Requests full calendar
    /// access first and throws `accessDenied` if the user has not granted it.
    public func candidates(from: Date, to: Date) async throws -> [CandidateEvent] {
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw CalendarError.accessDenied }

        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).map { Self.candidate(from: $0) }
    }

    static func candidate(from event: EKEvent) -> CandidateEvent {
        // Build organizer first, then every attendee, then dedupe by email/name:
        // EventKit often returns the organizer as a distinct object from its
        // matching attendees entry, so a reference compare would list it twice.
        var raw: [Participant] = []
        if let organizer = event.organizer {
            raw.append(participant(from: organizer, isOrganizer: true))
        }
        for attendee in event.attendees ?? [] {
            raw.append(participant(from: attendee, isOrganizer: false))
        }

        return CandidateEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "Meeting",
            start: event.startDate,
            end: event.endDate,
            participants: dedupeParticipants(raw)
        )
    }

    private static func participant(from p: EKParticipant, isOrganizer: Bool) -> Participant {
        // EKParticipant.url is a mailto: URL; strip the scheme for the address.
        let email: String?
        if p.url.scheme?.lowercased() == "mailto" {
            email = String(p.url.absoluteString.dropFirst("mailto:".count))
        } else {
            email = nil
        }
        return Participant(
            name: p.name ?? email ?? "Unknown",
            email: email,
            isSelf: p.isCurrentUser,
            organizer: isOrganizer
        )
    }
}

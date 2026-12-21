import Foundation

/// The result of attempting one delivery.
public enum DeliveryOutcome: Equatable, Sendable {
    case delivered
    case failed(String)
}

/// What happened to one meeting in a drain pass, for the caller to reflect into status.json.
public struct DeliveryEvent: Equatable, Sendable {
    public let meetingID: String
    public let outcome: DeliveryOutcome
    public let newState: DeliveryState
    public let attempts: Int

    public init(meetingID: String, outcome: DeliveryOutcome, newState: DeliveryState, attempts: Int) {
        self.meetingID = meetingID
        self.outcome = outcome
        self.newState = newState
        self.attempts = attempts
    }
}

/// Attempt every due delivery once, updating the queue in place and returning an event per
/// attempt so the caller can write each meeting's status.json. Pure: the actual transport is
/// the injected `deliver` closure, which makes this fully testable without a network.
public func drainDueDeliveries(queue: inout DeliveryQueue, now: Date,
                               deliver: (PendingDelivery) -> DeliveryOutcome) -> [DeliveryEvent] {
    var events: [DeliveryEvent] = []
    for item in queue.due(now: now) {
        switch deliver(item) {
        case .delivered:
            queue.markDelivered(item.meetingID)
            events.append(DeliveryEvent(meetingID: item.meetingID, outcome: .delivered,
                                        newState: .delivered, attempts: item.attempts))
        case .failed(let message):
            queue.markFailed(item.meetingID, now: now)
            let attempts = queue.all.first { $0.meetingID == item.meetingID }?.attempts ?? item.attempts + 1
            events.append(DeliveryEvent(meetingID: item.meetingID, outcome: .failed(message),
                                        newState: .failed, attempts: attempts))
        }
    }
    return events
}

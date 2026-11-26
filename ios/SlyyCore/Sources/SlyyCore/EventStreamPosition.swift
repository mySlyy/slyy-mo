import Foundation

/// Where one RACP event subscription stands: the last durable event applied
/// and how many durable events still need an `events/ack`.
///
/// Durable events carry a `sequence` and are replayed after a reconnect;
/// ephemeral ones (`item.delta`, `turn.activity`, …) are live-only. The Host
/// drops ephemeral events once 500 durable ones are unacknowledged and closes
/// the subscription at 1000, so the client acks as it goes.
public struct EventStreamPosition: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// New: apply it.
        case apply
        /// Already applied (replay overlap): ignore it.
        case skip
        /// The stream restarted or cannot be continued: reload a snapshot.
        case resync
    }

    /// The last applied durable event; pass it as `after` to resume.
    public private(set) var cursor: Cursor?
    private var unacknowledged = 0

    public init(cursor: Cursor? = nil) {
        self.cursor = cursor
    }

    /// The position just before `subscription.starting`, for a fresh
    /// subscription that did not ask for a replay.
    public init(starting: Cursor?) {
        self.cursor = starting.map { Cursor(epoch: $0.epoch, sequence: max(0, $0.sequence - 1)) }
    }

    public mutating func accept(_ envelope: EventEnvelope) -> Verdict {
        if envelope.kind == .resyncRequired { return .resync }
        if let cursor, cursor.epoch != envelope.epoch { return .resync }
        guard let sequence = envelope.sequence else { return .apply }
        if let cursor, sequence <= cursor.sequence { return .skip }
        cursor = Cursor(epoch: envelope.epoch, sequence: sequence)
        unacknowledged += 1
        return .apply
    }

    /// The sequence to acknowledge once at least `batch` durable events are
    /// unacknowledged, or nil. Resets the count when it returns a value.
    public mutating func takeAck(batch: Int) -> Int? {
        guard unacknowledged >= batch, let cursor else { return nil }
        unacknowledged = 0
        return cursor.sequence
    }
}

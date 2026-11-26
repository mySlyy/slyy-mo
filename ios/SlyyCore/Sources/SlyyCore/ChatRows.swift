import Foundation

public struct ChatRow: Equatable, Identifiable, Sendable {
    public enum Kind: Sendable { case user, assistant, tool }
    public let id: String
    public let kind: Kind
    public var text: String
    public var streaming: Bool

    public init(id: String, kind: Kind, text: String, streaming: Bool = false) {
        self.id = id
        self.kind = kind
        self.text = text
        self.streaming = streaming
    }
}

/// Folds RACP items and item events into transcript rows.
///
/// - `item.started` adds a row (once per id).
/// - `item.delta` appends `deltaText` (or replaces it on `resetText`, or
///   takes the full `message` of a snapshot frame).
/// - `item.completed` replaces the row. The durable message can carry a new
///   id: `replacesMessageId` (assistant) or `optimisticMessageId` (the user's
///   own message) names the provisional row it re-keys.
public enum ChatRows {
    public static func row(from item: ItemSummary) -> ChatRow? {
        row(id: item.id, type: item.itemType, content: item.content, streaming: item.status == .streaming)
    }

    public static func apply(_ rows: [ChatRow], _ envelope: EventEnvelope) -> [ChatRow] {
        let payload = envelope.payload
        guard let itemId = payload["itemId"]?.stringValue,
              let event = payload["event"] else { return rows }
        let type = ItemType(rawValue: payload["itemType"]?.stringValue ?? "")
        let content = event["message"] ?? event
        switch envelope.kind {
        case .itemStarted:
            guard !rows.contains(where: { $0.id == itemId }),
                  let row = row(id: itemId, type: type, content: content, streaming: true) else { return rows }
            return rows + [row]
        case .itemDelta:
            guard let index = rows.firstIndex(where: { $0.id == itemId }) else { return rows }
            var updated = rows
            if event["stream"]?.stringValue == "delta" {
                let delta = event["deltaText"]?.stringValue ?? ""
                if event["resetText"] == .bool(true) {
                    updated[index].text = delta
                } else if !delta.isEmpty {
                    updated[index].text += delta
                }
            } else if let text = event["message"]?["content"]?.stringValue {
                // A snapshot frame carries the whole message so far.
                updated[index].text = text
            } else if let delta = event["deltaText"]?.stringValue {
                updated[index].text += delta
            }
            updated[index].streaming = true
            return updated
        case .itemCompleted:
            var updated = rows
            if let previousId = event["replacesMessageId"]?.stringValue ?? event["optimisticMessageId"]?.stringValue,
               previousId != itemId, let provisional = updated.firstIndex(where: { $0.id == previousId }) {
                if updated.contains(where: { $0.id == itemId }) {
                    updated.remove(at: provisional)
                } else {
                    let old = updated[provisional]
                    updated[provisional] = ChatRow(id: itemId, kind: old.kind, text: old.text, streaming: old.streaming)
                }
            }
            let done = row(id: itemId, type: type, content: content, streaming: false)
            guard let index = updated.firstIndex(where: { $0.id == itemId }) else {
                return done.map { updated + [$0] } ?? updated
            }
            guard var done else {
                // Nothing visible (e.g. a system message): drop the provisional row.
                updated.remove(at: index)
                return updated
            }
            // A tool's completion carries its result, not its name: keep the label.
            if done.kind == .tool, updated[index].kind == .tool { done.text = updated[index].text }
            updated[index] = done
            return updated
        default:
            return rows
        }
    }

    static func row(id: String, type: ItemType, content: JSONValue?, streaming: Bool) -> ChatRow? {
        switch type {
        case .message:
            // Model instructions travel as messages but are never shown.
            guard content?["modelSystem"] == nil else { return nil }
            let text = content?["content"]?.stringValue ?? ""
            switch content?["role"]?.stringValue {
            case "user": return ChatRow(id: id, kind: .user, text: text, streaming: streaming)
            case "assistant": return ChatRow(id: id, kind: .assistant, text: text, streaming: streaming)
            default: return nil
            }
        case .tool:
            let name = content?["toolName"]?.stringValue ?? content?["name"]?.stringValue ?? content?["tool"]?["name"]?.stringValue ?? "tool"
            return ChatRow(id: id, kind: .tool, text: name, streaming: streaming)
        default:
            return nil
        }
    }
}

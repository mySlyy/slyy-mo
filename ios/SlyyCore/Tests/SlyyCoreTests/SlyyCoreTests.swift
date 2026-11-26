import Foundation
import XCTest
@testable import SlyyCore

final class SlyyCoreTests: XCTestCase {
    let approvalJSON = """
    {"id":"approval_1","sessionId":"s1","turnId":"turn_1","kind":"tool","summary":"Run the selected shell command",
     "expiresAt":"2026-09-10T00:30:00.000Z","revision":22,"toolName":"Bash","risk":"high",
     "allowedDecisions":["allow-once","allow-session","deny"]}
    """

    func testApprovalDecodesAndRoundTrips() throws {
        let approval = try JSONDecoder().decode(ApprovalRequest.self, from: Data(approvalJSON.utf8))
        XCTAssertEqual(approval.risk, .high)
        XCTAssertEqual(approval.allowedDecisions, [.allowOnce, .allowSession, .deny])
        let again = try JSONDecoder().decode(ApprovalRequest.self, from: JSONEncoder().encode(approval))
        XCTAssertEqual(again, approval)
    }

    func testUnknownEnumFromNewerHostIsKept() throws {
        let json = approvalJSON.replacingOccurrences(of: #""risk":"high""#, with: #""risk":"critical""#)
        let approval = try JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8))
        XCTAssertEqual(approval.risk, .unknown("critical"))
        XCTAssertEqual(approval.risk?.rawValue, "critical")
    }

    func testMissingRequiredFieldFails() {
        let json = approvalJSON.replacingOccurrences(of: #""sessionId":"s1","#, with: "")
        XCTAssertThrowsError(try JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8)))
    }

    func testRequestFrameShape() throws {
        let response = ApprovalResponse(approvalId: "approval_1", decision: .allowOnce, context: RequestContext(requestId: "r1"))
        let frame = try RacpConnection.encodeFrame(id: 7, method: "approval/respond", params: response)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        XCTAssertEqual(object["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(object["id"] as? Int, 7)
        let params = try XCTUnwrap(object["params"] as? [String: Any])
        XCTAssertEqual(params["decision"] as? String, "allow-once")
        XCTAssertNil(params["permissionMode"])
    }

    func testPairingPayloadMatchesSharedContract() {
        let token = "ppt1.AbCdEfGhIjKlMnOpQrStUvWx"
        let ok = #"{"slyy":1,"url":"wss://demo.slyy.example/v1/racp/ws","token":"\#(token)","exp":"2026-11-26T10:05:00.000Z"}"#
        XCTAssertEqual(MobilePairing.parse(ok)?.token, token)
        XCTAssertNotNil(MobilePairing.parse(ok.replacingOccurrences(of: "wss://demo.slyy.example", with: "ws://127.0.0.1:8443")))
        XCTAssertNil(MobilePairing.parse(ok.replacingOccurrences(of: "wss://", with: "ws://")))
        XCTAssertNil(MobilePairing.parse(ok.replacingOccurrences(of: "ppt1.", with: "pdt1.")))
        XCTAssertNil(MobilePairing.parse(ok.replacingOccurrences(of: #""slyy":1"#, with: #""slyy":2"#)))
        XCTAssertNil(MobilePairing.parse(ok.replacingOccurrences(of: "/v1/racp/ws", with: "/v1/racp/ws?token=x")))
        XCTAssertNil(MobilePairing.parse("not json"))
    }

    private func envelope(_ kind: String, item: String, type: String = "message", _ event: String, sequence: Int? = nil) throws -> EventEnvelope {
        let sequenceField = sequence.map { #","sequence":\#($0)"# } ?? ""
        let json = #"{"eventId":"e","scope":"session","sessionId":"s1","epoch":"ep","revision":1,"kind":"\#(kind)","occurredAt":"x"\#(sequenceField),"payload":{"itemType":"\#(type)","itemId":"\#(item)","event":\#(event)}}"#
        return try JSONDecoder().decode(EventEnvelope.self, from: Data(json.utf8))
    }

    func testStreamingDeltasAppendAndCompletionReplaces() throws {
        var rows = ChatRows.apply([], try envelope("item.started", item: "m1", #"{"type":"message_start","message":{"id":"m1","role":"assistant","content":""}}"#))
        rows = ChatRows.apply(rows, try envelope("item.delta", item: "m1", #"{"type":"message_update","deltaText":"Hal"}"#))
        rows = ChatRows.apply(rows, try envelope("item.delta", item: "m1", #"{"type":"message_update","stream":"delta","message":{"id":"m1","role":"assistant"},"deltaText":"lo"}"#))
        XCTAssertEqual(rows, [ChatRow(id: "m1", kind: .assistant, text: "Hallo", streaming: true)])
        rows = ChatRows.apply(rows, try envelope("item.completed", item: "m1", #"{"type":"message_end","message":{"id":"m1","role":"assistant","content":"Hallo!"}}"#))
        XCTAssertEqual(rows, [ChatRow(id: "m1", kind: .assistant, text: "Hallo!", streaming: false)])
    }

    func testDeltaResetAndSnapshotFramesReplaceText() throws {
        var rows = [ChatRow(id: "m1", kind: .assistant, text: "draft", streaming: true)]
        rows = ChatRows.apply(rows, try envelope("item.delta", item: "m1", #"{"type":"message_update","stream":"delta","resetText":true,"deltaText":"New","message":{"id":"m1","role":"assistant"}}"#))
        XCTAssertEqual(rows.first?.text, "New")
        rows = ChatRows.apply(rows, try envelope("item.delta", item: "m1", #"{"type":"message_update","message":{"id":"m1","role":"assistant","content":"Full text"}}"#))
        XCTAssertEqual(rows.first?.text, "Full text")
    }

    func testDurableMessagesReKeyProvisionalRows() throws {
        // The phone's own message is shown at once under its messageId, then
        // the Host persists it under a new id; the assistant's live row is
        // likewise replaced by its durable entry. No duplicates either way.
        var rows = [ChatRow(id: "local-1", kind: .user, text: "Hi")]
        rows = ChatRows.apply(rows, try envelope("item.started", item: "local-1", #"{"type":"message_start","message":{"id":"local-1","role":"user","content":"Hi"}}"#))
        rows = ChatRows.apply(rows, try envelope("item.completed", item: "u-9", #"{"type":"user_message_persisted","optimisticMessageId":"local-1","message":{"id":"u-9","role":"user","content":"Hi"}}"#))
        rows = ChatRows.apply(rows, try envelope("item.started", item: "live-a", #"{"type":"message_start","message":{"id":"live-a","role":"assistant","content":""}}"#))
        rows = ChatRows.apply(rows, try envelope("item.delta", item: "live-a", #"{"type":"message_update","deltaText":"Hello"}"#))
        rows = ChatRows.apply(rows, try envelope("item.completed", item: "a-10", #"{"type":"message_end","replacesMessageId":"live-a","message":{"id":"a-10","role":"assistant","content":"Hello."}}"#))
        XCTAssertEqual(rows, [
            ChatRow(id: "u-9", kind: .user, text: "Hi"),
            ChatRow(id: "a-10", kind: .assistant, text: "Hello."),
        ])
    }

    func testToolCompletionKeepsToolNameAndSystemMessagesStayHidden() throws {
        var rows = ChatRows.apply([], try envelope("item.started", item: "call-1", type: "tool", #"{"type":"tool_start","toolCallId":"call-1","toolName":"Bash","args":{}}"#))
        rows = ChatRows.apply(rows, try envelope("item.completed", item: "call-1", type: "tool", #"{"type":"tool_end","toolCallId":"call-1","result":"ok","isError":false}"#))
        XCTAssertEqual(rows, [ChatRow(id: "call-1", kind: .tool, text: "Bash")])
        rows = ChatRows.apply(rows, try envelope("item.completed", item: "sys", #"{"type":"message_end","message":{"id":"sys","role":"user","content":"x","modelSystem":{"version":1,"messageJson":"{}"}}}"#))
        XCTAssertEqual(rows.count, 1)
    }

    func testStreamPositionSkipsReplayedEventsAndBatchesAcks() throws {
        var position = EventStreamPosition(cursor: Cursor(epoch: "ep", sequence: 4))
        let event = #"{"type":"message_end","message":{"id":"m","role":"assistant","content":""}}"#
        XCTAssertEqual(position.accept(try envelope("item.completed", item: "m", event, sequence: 4)), .skip)
        XCTAssertEqual(position.accept(try envelope("item.delta", item: "m", #"{"deltaText":"x"}"#)), .apply)
        XCTAssertEqual(position.accept(try envelope("item.completed", item: "m", event, sequence: 5)), .apply)
        XCTAssertEqual(position.cursor, Cursor(epoch: "ep", sequence: 5))
        XCTAssertNil(position.takeAck(batch: 2))
        XCTAssertEqual(position.accept(try envelope("item.completed", item: "m", event, sequence: 6)), .apply)
        XCTAssertEqual(position.takeAck(batch: 2), 6)
        XCTAssertNil(position.takeAck(batch: 1))

        var other = EventStreamPosition(starting: Cursor(epoch: "old", sequence: 1))
        XCTAssertEqual(other.cursor, Cursor(epoch: "old", sequence: 0))
        XCTAssertEqual(other.accept(try envelope("item.completed", item: "m", event, sequence: 7)), .resync)
    }

    func testSubscribeResultAndIntegersSurviveJSONValue() throws {
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"subscriptionId":"sub_1","starting":{"epoch":"ep","sequence":12},"replayComplete":false}"#.utf8))
        let subscription = try JSONDecoder().decode(EventSubscription.self, from: JSONEncoder().encode(raw))
        XCTAssertEqual(subscription, EventSubscription(subscriptionId: "sub_1", starting: Cursor(epoch: "ep", sequence: 12), replayComplete: false))
    }
}

/// Runs only with `SLYY_E2E_QR` set to a pairing payload from
/// `pi-host --pair-mobile` behind `host-core --gateway` (see README.md).
final class LiveGatewayTests: XCTestCase {
    private struct PairParams: Encodable { let deviceLabel: String }
    private struct SessionsResult: Decodable { let sessions: [Session] }

    func testPairsAndListsSessionsThroughGateway() async throws {
        guard let qr = ProcessInfo.processInfo.environment["SLYY_E2E_QR"] else { throw XCTSkip("SLYY_E2E_QR not set") }
        let pairing = try XCTUnwrap(MobilePairing.parse(qr))
        let pairingConnection = RacpConnection(url: pairing.url, token: pairing.token)
        let first = try await pairingConnection.open(clientVersion: "test")
        XCTAssertEqual(first.principal.roles, [])
        let paired: PairResult = try await pairingConnection.request("connection/pair", PairParams(deviceLabel: "swift e2e"))
        XCTAssertEqual(paired.roles, [.controller, .approver])
        await pairingConnection.close()

        let phone = RacpConnection(url: pairing.url, token: paired.deviceToken)
        let initialized = try await phone.open(clientVersion: "test")
        XCTAssertEqual(initialized.principal.subject, paired.deviceId)
        let list: SessionsResult = try await phone.request("session/list")
        XCTAssertNotNil(list.sessions)
        do {
            let _: JSONValue = try await phone.rawRequest("device/list", [String: JSONValue]())
            XCTFail("a phone must not list devices")
        } catch let error as RacpError {
            XCTAssertEqual(error.code, "FORBIDDEN")
        }
        await phone.close()

        let bad = RacpConnection(url: pairing.url, token: "pdt1.not-a-device")
        do {
            _ = try await bad.open(clientVersion: "test")
            XCTFail("unknown device must be refused")
        } catch let error as RacpError {
            XCTAssertEqual(error.code, "REMOTE_AUTH_FAILED")
        }
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A RACP failure with the protocol's error code (`REMOTE_AUTH_FAILED`, `FORBIDDEN`, …).
public struct RacpError: Error, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    /// The gateway refused this credential (upgrade 401 or close code 4401):
    /// the device was revoked or the pairing token is spent.
    public var isAuthFailure: Bool { code == "REMOTE_AUTH_FAILED" }
}

public enum RacpInbound: Sendable {
    case event(EventEnvelope)
    case subscriptionClosed(String)
    case closed(authFailed: Bool)
}

/// The result of `events/subscribe`. `starting` is the first sequence the
/// subscription will deliver; `replayComplete == false` means the requested
/// cursor could not be replayed and the client must reload a snapshot.
public struct EventSubscription: Decodable, Equatable, Sendable {
    public let subscriptionId: String
    public let starting: Cursor?
    public let replayComplete: Bool?

    public init(subscriptionId: String, starting: Cursor? = nil, replayComplete: Bool? = nil) {
        self.subscriptionId = subscriptionId
        self.starting = starting
        self.replayComplete = replayComplete
    }
}

struct RequestFrame<Params: Encodable>: Encodable {
    var jsonrpc = "2.0"
    let id: Int
    let method: String
    let params: Params
}

/// One RACP-WS connection (JSON-RPC 2.0 over text frames) to the user's gateway.
///
/// All state lives on the actor. Completion handlers from
/// `URLSessionWebSocketTask` run on URLSession's queue and only hop back onto
/// the actor with a `Task`; they never touch actor state directly.
public actor RacpConnection {
    public static let subprotocol = "pi-racp.v1.jsonrpc"
    public static let protocolVersion = "1.0"
    /// Seconds between WebSocket pings. A ping still unanswered at the next
    /// tick closes the connection, so a dead network is noticed within ~50 s.
    static let keepAliveSeconds: UInt64 = 25

    private let task: URLSessionWebSocketTask
    private var nextId = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var finished = false
    private var awaitingPong = false
    private var keepAlive: Task<Void, Never>?
    private let inboundContinuation: AsyncStream<RacpInbound>.Continuation
    public nonisolated let inbound: AsyncStream<RacpInbound>

    public init(url: URL, token: String, session: URLSession = .shared) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.subprotocol, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 2 * 1024 * 1024
        (inbound, inboundContinuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    public func open(clientVersion: String) async throws -> InitializeResult {
        task.resume()
        Task { await self.receiveLoop() }
        keepAlive = Task { await self.keepAliveLoop() }
        let params = InitializeParams(
            protocolVersion: Self.protocolVersion,
            client: InitializeParamsClient(name: "slyy-ios", version: clientVersion),
            bindings: [.racpWs],
            capabilities: InitializeParamsCapabilities(eventReplay: true, approvals: true, hostEvents: true, history: true)
        )
        let result: InitializeResult = try await request("connection/initialize", params)
        try await notify("notifications/initialized")
        return result
    }

    public func request<Params: Encodable & Sendable, Result: Decodable & Sendable>(
        _ method: String, _ params: Params
    ) async throws -> Result {
        let raw = try await rawRequest(method, params)
        do {
            return try JSONDecoder().decode(Result.self, from: JSONEncoder().encode(raw))
        } catch {
            throw RacpError(code: "INVALID_RESPONSE", message: "\(method): \(error)")
        }
    }

    public func request<Result: Decodable & Sendable>(_ method: String) async throws -> Result {
        try await request(method, [String: JSONValue]())
    }

    public func rawRequest<Params: Encodable & Sendable>(_ method: String, _ params: Params) async throws -> JSONValue {
        guard !finished else { throw RacpError(code: "REMOTE_CONNECTION_FAILED", message: "not connected") }
        let id = nextId
        nextId += 1
        let frame = try Self.encodeFrame(id: id, method: method, params: params)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            task.send(.string(frame)) { [weak self] error in
                // A failed send means the socket is gone; find out whether the
                // gateway rejected the credential before failing everything.
                guard error != nil, let self else { return }
                Task { await self.transportFailed() }
            }
        }
    }

    public func notify(_ method: String) async throws {
        let frame = #"{"jsonrpc":"2.0","method":"\#(method)","params":{}}"#
        try await task.send(.string(frame))
    }

    public func close() {
        task.cancel(with: .normalClosure, reason: nil)
        finish(authFailed: false)
    }

    static func encodeFrame<Params: Encodable>(id: Int, method: String, params: Params) throws -> String {
        String(decoding: try JSONEncoder().encode(RequestFrame(id: id, method: method, params: params)), as: UTF8.self)
    }

    /// Only a definite refusal of the credential counts: HTTP 401 on the
    /// upgrade or close code 4401. A 403 can be a perimeter decision (network,
    /// region) and must not wipe the device credential.
    private var credentialRejected: Bool {
        (task.response as? HTTPURLResponse)?.statusCode == 401 || task.closeCode.rawValue == 4401
    }

    private func transportFailed() {
        finish(authFailed: credentialRejected)
    }

    private func finish(authFailed: Bool) {
        guard !finished else { return }
        finished = true
        keepAlive?.cancel()
        keepAlive = nil
        let error = RacpError(code: authFailed ? "REMOTE_AUTH_FAILED" : "REMOTE_CONNECTION_FAILED", message: "connection closed")
        for continuation in pending.values { continuation.resume(throwing: error) }
        pending.removeAll()
        inboundContinuation.yield(.closed(authFailed: authFailed))
        inboundContinuation.finish()
    }

    private func receiveLoop() async {
        while !finished {
            do {
                let message = try await task.receive()
                if case .string(let text) = message { handle(text) }
            } catch {
                transportFailed()
            }
        }
    }

    private func keepAliveLoop() async {
        while !finished {
            try? await Task.sleep(nanoseconds: Self.keepAliveSeconds * 1_000_000_000)
            guard !finished else { return }
            if awaitingPong {
                task.cancel(with: .goingAway, reason: nil)
                transportFailed()
                return
            }
            awaitingPong = true
            task.sendPing { [weak self] error in
                guard let self else { return }
                Task { await self.pong(failed: error != nil) }
            }
        }
    }

    private func pong(failed: Bool) {
        if failed { transportFailed() } else { awaitingPong = false }
    }

    private struct Inbound: Decodable {
        let id: JSONValue?
        let method: String?
        let result: JSONValue?
        let error: InboundError?
        let params: JSONValue?
    }

    private struct InboundError: Decodable {
        let message: String
        let data: JSONValue?
    }

    private func handle(_ text: String) {
        guard let frame = try? JSONDecoder().decode(Inbound.self, from: Data(text.utf8)) else { return }
        switch (frame.id, frame.method) {
        case (.number(let number)?, nil):
            guard let id = Int(exactly: number), let continuation = pending.removeValue(forKey: id) else { return }
            if let error = frame.error {
                continuation.resume(throwing: RacpError(code: error.data?["code"]?.stringValue ?? "INTERNAL", message: error.message))
            } else {
                continuation.resume(returning: frame.result ?? .object([:]))
            }
        case (nil, "session/event"):
            guard let params = frame.params,
                  let envelope = try? JSONDecoder().decode(EventEnvelope.self, from: JSONEncoder().encode(params)) else { return }
            inboundContinuation.yield(.event(envelope))
        case (nil, "events/closed"):
            inboundContinuation.yield(.subscriptionClosed(frame.params?["subscriptionId"]?.stringValue ?? ""))
        case (let id?, _?):
            // A server request this client did not advertise; echo its id as sent.
            guard let idJSON = try? JSONEncoder().encode(id) else { return }
            let reply = #"{"jsonrpc":"2.0","id":\#(String(decoding: idJSON, as: UTF8.self)),"error":{"code":-32601,"message":"not supported by Slyy iOS"}}"#
            task.send(.string(reply)) { _ in }
        default:
            break
        }
    }
}

import Combine
import Foundation
import SlyyCore
import UIKit

enum LinkState: Equatable {
    case unpaired, connecting, online, offline, revoked
}

struct OpenChat: Equatable {
    var sessionId: String
    var title: String
    var rows: [ChatRow] = []
    var status: SessionStatus = .idle
    var activeTurnId: String?
}

private struct SessionsResult: Decodable, Sendable { let sessions: [Session] }
private struct SessionResult: Decodable, Sendable { let session: Session }
private struct AttachResult: Decodable, Sendable { let snapshot: SessionSnapshot? }
private struct SubscribeParams: Encodable, Sendable { let scope: String; let sessionId: String?; let after: Cursor? }
private struct AckParams: Encodable, Sendable { let subscriptionId: String; let sequence: Int }
private struct AttachParams: Encodable, Sendable { let sessionId: String; let includeSnapshot = true }
private struct TurnInput: Encodable, Sendable { let text: String; let messageId: String }
private struct TurnStartParams: Encodable, Sendable { let sessionId: String; let admission = "queue"; let input: TurnInput; let context: RequestContext }
private struct TurnIdParams: Encodable, Sendable { let turnId: String }
private struct PairParams: Encodable, Sendable { let deviceLabel: String }
private struct UnsubscribeParams: Encodable, Sendable { let subscriptionId: String }

/// The phone's single source of state: one RACP connection to the user's
/// gateway, the session list, pending approvals and the open chat.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var link: LinkState
    @Published private(set) var deviceId: String?
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var approvals: [ApprovalRequest] = []
    /// Approvals whose decision is on its way; their buttons are disabled.
    @Published private(set) var responding: Set<String> = []
    @Published private(set) var chat: OpenChat?
    /// A failed action the user should know about, shown until dismissed.
    @Published var notice: String?
    @Published var lockApprovals: Bool = UserDefaults.standard.object(forKey: "lockApprovals") as? Bool ?? true {
        didSet { UserDefaults.standard.set(lockApprovals, forKey: "lockApprovals") }
    }

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    /// Acknowledge durable events in batches so the Host keeps streaming.
    private static let ackBatch = 16

    private var connection: RacpConnection?
    private var loop: Task<Void, Never>?
    private var retryDelay: Task<Void, Never>?
    private var hostSubscription: String?
    private var hostPosition = EventStreamPosition()
    private var chatSubscription: String?
    /// Survives reconnects, so the open chat resumes from its last event.
    private var chatPosition: EventStreamPosition?

    init() {
        let credential = KeychainVault.load()
        deviceId = credential?.deviceId
        link = credential == nil ? .unpaired : .connecting
    }

    func start() {
        guard loop == nil, let credential = KeychainVault.load() else { return }
        deviceId = credential.deviceId
        loop = Task { await run(credential) }
    }

    /// Back in the foreground: retry now instead of waiting out the backoff.
    func wake() {
        retryDelay?.cancel()
    }

    // MARK: Connection

    private func run(_ credential: DeviceCredential) async {
        var backoff: UInt64 = 1
        while !Task.isCancelled {
            link = .connecting
            let conn = RacpConnection(url: credential.url, token: credential.token)
            do {
                _ = try await conn.open(clientVersion: version)
                connection = conn
                try await subscribeHost(conn)
                link = .online
                backoff = 1
                await refreshAll()
                await resumeChat()
                for await message in conn.inbound {
                    switch message {
                    case .event(let envelope): await onEvent(envelope)
                    case .subscriptionClosed(let id): await onSubscriptionClosed(id)
                    case .closed(let authFailed):
                        if authFailed { throw RacpError(code: "REMOTE_AUTH_FAILED", message: "revoked") }
                    }
                }
            } catch let error as RacpError where error.isAuthFailure {
                await conn.close()
                disconnected()
                guard !Task.isCancelled else { return }
                KeychainVault.clear()
                reset(to: .revoked)
                loop = nil
                return
            } catch {
                // Network or protocol failure: retry below.
            }
            await conn.close()
            disconnected()
            guard !Task.isCancelled else { return }
            link = .offline
            let seconds = backoff
            let delay = Task<Void, Never> { try? await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            retryDelay = delay
            await delay.value
            retryDelay = nil
            backoff = min(backoff * 2, 30)
        }
    }

    private func disconnected() {
        connection = nil
        hostSubscription = nil
        chatSubscription = nil
    }

    private func reset(to state: LinkState) {
        sessions = []
        approvals = []
        responding = []
        chat = nil
        chatPosition = nil
        deviceId = nil
        link = state
    }

    private func subscribeHost(_ conn: RacpConnection) async throws {
        let subscription: EventSubscription = try await conn.request(
            "events/subscribe", SubscribeParams(scope: "host", sessionId: nil, after: nil)
        )
        hostSubscription = subscription.subscriptionId
        hostPosition = EventStreamPosition(starting: subscription.starting)
    }

    private func onSubscriptionClosed(_ id: String) async {
        if id == hostSubscription, let conn = connection {
            hostSubscription = nil
            try? await subscribeHost(conn)
            await refreshAll()
        } else if id == chatSubscription {
            chatSubscription = nil
            await resumeChat()
        }
    }

    private func acknowledge(_ subscription: String?, _ sequence: Int?) {
        guard let conn = connection, let subscription, let sequence else { return }
        Task { _ = try? await conn.rawRequest("events/ack", AckParams(subscriptionId: subscription, sequence: sequence)) }
    }

    private func onEvent(_ envelope: EventEnvelope) async {
        if envelope.scope == .host {
            switch hostPosition.accept(envelope) {
            case .skip:
                return
            case .resync:
                hostPosition = EventStreamPosition()
                _ = hostPosition.accept(envelope)
                await refreshAll()
            case .apply:
                switch envelope.kind {
                case .sessionCreated, .sessionChanged, .sessionArchived: await refreshAll()
                default: break
                }
            }
            acknowledge(hostSubscription, hostPosition.takeAck(batch: Self.ackBatch))
            return
        }
        guard var open = chat, envelope.sessionId == open.sessionId, var position = chatPosition else { return }
        switch position.accept(envelope) {
        case .skip:
            return
        case .resync:
            await attach(open.sessionId, title: open.title)
            return
        case .apply:
            break
        }
        chatPosition = position
        open.rows = ChatRows.apply(open.rows, envelope)
        switch envelope.kind {
        case .turnStarted:
            open.status = .running
            open.activeTurnId = envelope.turnId
        case .approvalRequested: open.status = .waitingPermission
        case .approvalResolved: open.status = .running
        case .turnCompleted, .turnFailed, .turnInterrupted, .turnCanceled:
            open.status = .idle
            open.activeTurnId = nil
        default: break
        }
        chat = open
        acknowledge(chatSubscription, chatPosition?.takeAck(batch: Self.ackBatch))
        if envelope.kind == .approvalRequested || envelope.kind == .approvalResolved { await refreshAll() }
    }

    private func refreshAll() async {
        guard let conn = connection, let result: SessionsResult = try? await conn.request("session/list") else { return }
        sessions = result.sessions.sorted { $0.updatedAt > $1.updatedAt }
        var pending: [ApprovalRequest] = []
        for session in result.sessions where session.status == .waitingPermission || session.planningState == .awaitingApproval {
            if let snapshot = await snapshot(conn, session.id) { pending += snapshot.pendingApprovals }
        }
        approvals = pending.sorted { $0.expiresAt < $1.expiresAt }
    }

    private func snapshot(_ conn: RacpConnection, _ sessionId: String) async -> SessionSnapshot? {
        let result: AttachResult? = try? await conn.request("session/attach", AttachParams(sessionId: sessionId))
        return result?.snapshot
    }

    // MARK: Chat

    func open(_ session: Session) {
        releaseChatSubscription()
        chat = OpenChat(sessionId: session.id, title: session.title, status: session.status, activeTurnId: session.activeTurnId)
        chatPosition = nil
        Task { await attach(session.id, title: session.title) }
    }

    func closeChat() {
        releaseChatSubscription()
        chat = nil
        chatPosition = nil
    }

    private func releaseChatSubscription() {
        guard let subscription = chatSubscription else { return }
        chatSubscription = nil
        if let conn = connection {
            Task { _ = try? await conn.rawRequest("events/unsubscribe", UnsubscribeParams(subscriptionId: subscription)) }
        }
    }

    /// Load the transcript snapshot, then follow the session from its cursor.
    private func attach(_ sessionId: String, title: String) async {
        releaseChatSubscription()
        guard let conn = connection, let snapshot = await snapshot(conn, sessionId), chat?.sessionId == sessionId else { return }
        var seen = Set<String>()
        let rows = (snapshot.items + snapshot.activeItems).filter { seen.insert($0.id).inserted }.compactMap(ChatRows.row(from:))
        chat = OpenChat(sessionId: sessionId, title: title, rows: rows, status: snapshot.session.status, activeTurnId: snapshot.session.activeTurnId)
        chatPosition = EventStreamPosition(cursor: snapshot.cursor)
        _ = await subscribeChat(conn, sessionId, after: snapshot.cursor)
    }

    /// Returns false when the Host could not replay from `after`.
    private func subscribeChat(_ conn: RacpConnection, _ sessionId: String, after: Cursor) async -> Bool {
        let params = SubscribeParams(scope: "session", sessionId: sessionId, after: after)
        guard let subscription: EventSubscription = try? await conn.request("events/subscribe", params) else { return false }
        guard chat?.sessionId == sessionId else {
            Task { _ = try? await conn.rawRequest("events/unsubscribe", UnsubscribeParams(subscriptionId: subscription.subscriptionId)) }
            return true
        }
        releaseChatSubscription()
        chatSubscription = subscription.subscriptionId
        return subscription.replayComplete != false
    }

    /// After a reconnect or a closed subscription, continue the open chat from
    /// the last event it applied; the Host replays what was missed. Streaming
    /// deltas are never replayed, so a chat that is mid-turn reloads its
    /// snapshot instead, as does one whose cursor the Host no longer holds.
    private func resumeChat() async {
        guard let open = chat, let conn = connection else { return }
        let midTurn = open.status == .running || sessions.first(where: { $0.id == open.sessionId })?.status == .running
        if !midTurn, let cursor = chatPosition?.cursor, await subscribeChat(conn, open.sessionId, after: cursor) {
            return
        }
        await attach(open.sessionId, title: open.title)
    }

    func newChat() {
        guard let conn = connection else { notice = localized("conn.offlineAction"); return }
        Task {
            do {
                let created: SessionResult = try await conn.request("session/create")
                open(created.session)
            } catch {
                notice = localized("chats.newFailed", Self.describe(error))
            }
        }
    }

    /// Starts a turn; false (and a notice) when there is no connection.
    @discardableResult
    func send(_ text: String) -> Bool {
        guard !text.isEmpty, var open = chat else { return false }
        guard let conn = connection else {
            notice = localized("conn.offlineAction")
            return false
        }
        // The Host reuses this id for the user's message item and later
        // re-keys it to the persisted id (`optimisticMessageId`).
        let messageId = UUID().uuidString.lowercased()
        open.rows.append(ChatRow(id: messageId, kind: .user, text: text))
        open.status = .running
        chat = open
        let params = TurnStartParams(
            sessionId: open.sessionId,
            input: TurnInput(text: text, messageId: messageId),
            context: RequestContext(requestId: UUID().uuidString, idempotencyKey: messageId)
        )
        Task {
            do {
                _ = try await conn.rawRequest("turn/start", params)
            } catch {
                if chat?.sessionId == params.sessionId { chat?.status = .error }
                notice = localized("chat.sendFailed", Self.describe(error))
            }
        }
        return true
    }

    func stop() {
        guard let turnId = chat?.activeTurnId, let conn = connection else { return }
        Task {
            do {
                _ = try await conn.rawRequest("turn/stop", TurnIdParams(turnId: turnId))
            } catch {
                notice = localized("chat.stopFailed", Self.describe(error))
            }
        }
    }

    // MARK: Approvals

    func respond(_ approval: ApprovalRequest, _ decision: ApprovalDecision) {
        guard !responding.contains(approval.id) else { return }
        responding.insert(approval.id)
        Task {
            defer { responding.remove(approval.id) }
            if lockApprovals {
                guard Presence.isAvailable else {
                    notice = localized("approval.noPasscode")
                    return
                }
                guard await Presence.confirm(reason: localized("approval.unlock")) else { return }
            }
            guard let conn = connection else {
                notice = localized("conn.offlineAction")
                return
            }
            let response = ApprovalResponse(
                approvalId: approval.id,
                decision: decision,
                context: RequestContext(requestId: UUID().uuidString, idempotencyKey: "\(approval.id):\(decision.rawValue)")
            )
            do {
                _ = try await conn.rawRequest("approval/respond", response)
                approvals.removeAll { $0.id == approval.id }
            } catch {
                notice = localized("approval.failed", Self.describe(error))
            }
            await refreshAll()
        }
    }

    // MARK: Pairing

    /// Exchange a scanned pairing code for this phone's own device credential.
    /// Returns a message to show when pairing failed.
    func pair(code: String) async -> String? {
        guard let pairing = MobilePairing.parse(code.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return localized("pair.invalid")
        }
        let conn = RacpConnection(url: pairing.url, token: pairing.token)
        defer { Task { await conn.close() } }
        do {
            _ = try await conn.open(clientVersion: version)
            let paired: PairResult = try await conn.request("connection/pair", PairParams(deviceLabel: UIDevice.current.name))
            try KeychainVault.save(DeviceCredential(url: pairing.url, deviceId: paired.deviceId, token: paired.deviceToken))
            notice = nil
            link = .connecting
            start()
            return nil
        } catch let error as RacpError where error.isAuthFailure {
            return localized("pair.expired")
        } catch {
            return localized("pair.failed", Self.describe(error))
        }
    }

    func signOut() {
        loop?.cancel()
        loop = nil
        retryDelay?.cancel()
        if let conn = connection { Task { await conn.close() } }
        disconnected()
        KeychainVault.clear()
        notice = nil
        reset(to: .unpaired)
    }

    private static func describe(_ error: Error) -> String {
        (error as? RacpError)?.message ?? error.localizedDescription
    }
}

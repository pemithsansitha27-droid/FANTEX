import Foundation
import Observation

/// Typed front door for the Fantex Socket.IO protocol. `WebSocketManager` deals
/// in frames; `RealtimeClient` knows the application events, their JSON shapes
/// and the `{ ok, error?, ... }` ack envelope.
@MainActor
@Observable
final class RealtimeClient {
    let socket: WebSocketManager

    init(socket: WebSocketManager = WebSocketManager()) {
        self.socket = socket
    }

    var state: WebSocketManager.ConnectionState { socket.state }

    func connect(baseURL: URL, accessToken: String) async throws {
        try await socket.connect(baseURL: baseURL, accessToken: accessToken)
    }

    func disconnect() {
        socket.disconnect()
    }

    func updateAccessToken(_ accessToken: String) {
        socket.updateAccessToken(accessToken)
    }

    // MARK: - Emits

    /// `presence:update` with ack; returns the server timestamp sampled with the ack.
    @discardableResult
    func publishPresence(_ input: NowPlayingInput) async throws -> Int64 {
        let data = try await socket.emit(
            RealtimeEvent.presenceUpdate,
            arguments: [try JSONValueCoding.object(input)]
        )
        return try decodeAck(PresenceUpdateResult.self, from: data).serverTimestampMs
    }

    /// Fire-and-forget presence publish used by the playback broadcaster.
    func postPresence(_ input: NowPlayingInput) {
        guard state == .connected, let object = try? JSONValueCoding.object(input) else { return }
        socket.post(RealtimeEvent.presenceUpdate, arguments: [object])
    }

    func createJam(controlMode: JamControlMode = .hostOnly, track: Track? = nil, queue: [Track] = []) async throws -> JamState {
        var payload: [String: Any] = [
            "controlMode": controlMode.rawValue,
            "queue": try queue.map { try JSONValueCoding.object($0) },
        ]
        if let track {
            payload["track"] = try JSONValueCoding.object(track)
        }
        let data = try await socket.emit(RealtimeEvent.jamCreate, arguments: [payload])
        return try decodeAck(JamStateResult.self, from: data).state
    }

    func joinJam(code: String) async throws -> JamState {
        let data = try await socket.emit(RealtimeEvent.jamJoin, arguments: [["code": code]])
        return try decodeAck(JamStateResult.self, from: data).state
    }

    func leaveJam(roomId: UUID) async throws {
        let data = try await socket.emit(
            RealtimeEvent.jamLeave,
            arguments: [["roomId": roomId.uuidString.lowercased()]]
        )
        _ = try decodeAck(EmptyResult.self, from: data)
    }

    func controlJam(_ command: JamControlCommand) async throws -> JamState {
        let data = try await socket.emit(RealtimeEvent.jamControl, arguments: [try command.jsonObject()])
        return try decodeAck(JamStateResult.self, from: data).state
    }

    // MARK: - Server event streams

    func presenceUpdates() -> AsyncStream<PresenceUpdate> {
        decodedStream(RealtimeEvent.presenceUpdate, as: PresenceUpdate.self)
    }

    func friendsUpdates() -> AsyncStream<FriendsUpdatedPayload> {
        decodedStream(RealtimeEvent.friendsUpdated, as: FriendsUpdatedPayload.self)
    }

    func jamStates() -> AsyncStream<JamState> {
        decodedStream(RealtimeEvent.jamState, as: JamState.self)
    }

    // MARK: - Ack decoding

    private struct AckStatus: Decodable {
        let ok: Bool
        let error: ServerErrorPayload?
    }

    private struct PresenceUpdateResult: Decodable {
        let serverTimestampMs: Int64
    }

    private struct JamStateResult: Decodable {
        let state: JamState
    }

    private struct EmptyResult: Decodable {}

    private func decodeAck<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder.fantex()
        let status: AckStatus
        do {
            status = try decoder.decode(AckStatus.self, from: data)
        } catch {
            throw WebSocketManager.Failure.encodingFailed
        }
        guard status.ok else {
            throw status.error ?? ServerErrorPayload(
                code: "ACK_REJECTED",
                message: "The realtime server rejected the request."
            )
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw WebSocketManager.Failure.encodingFailed
        }
    }

    private func decodedStream<T: Decodable & Sendable>(_ event: String, as type: T.Type) -> AsyncStream<T> {
        let socket = self.socket
        return AsyncStream { continuation in
            let task = Task { @MainActor in
                for await data in socket.events(named: event) {
                    if let value = try? JSONDecoder.fantex().decode(T.self, from: data) {
                        continuation.yield(value)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

/// Commands accepted by `jam:control`, serialized to the backend's discriminated
/// union payload (`backend/src/realtime/schemas.ts`).
enum JamControlCommand: Sendable, Equatable {
    case play(roomId: UUID)
    case pause(roomId: UUID)
    case seek(roomId: UUID, positionMs: Int)
    case skip(roomId: UUID)
    case load(roomId: UUID, track: Track)
    case queueAdd(roomId: UUID, track: Track)
    case queueRemove(roomId: UUID, queueItemId: UUID)
    case setMode(roomId: UUID, controlMode: JamControlMode)
    case close(roomId: UUID)

    var roomId: UUID {
        switch self {
        case .play(let id), .pause(let id), .seek(let id, _), .skip(let id), .load(let id, _),
             .queueAdd(let id, _), .queueRemove(let id, _), .setMode(let id, _), .close(let id):
            return id
        }
    }

    func jsonObject() throws -> [String: Any] {
        var payload: [String: Any] = ["roomId": roomId.uuidString.lowercased()]

        switch self {
        case .play:
            payload["action"] = "play"
        case .pause:
            payload["action"] = "pause"
        case .skip:
            payload["action"] = "skip"
        case .close:
            payload["action"] = "close"
        case .seek(_, let positionMs):
            payload["action"] = "seek"
            payload["positionMs"] = max(0, positionMs)
        case .load(_, let track):
            payload["action"] = "load"
            payload["track"] = try JSONValueCoding.object(track)
        case .queueAdd(_, let track):
            payload["action"] = "queue_add"
            payload["track"] = try JSONValueCoding.object(track)
        case .queueRemove(_, let queueItemId):
            payload["action"] = "queue_remove"
            payload["queueItemId"] = queueItemId.uuidString.lowercased()
        case .setMode(_, let controlMode):
            payload["action"] = "mode"
            payload["controlMode"] = controlMode.rawValue
        }
        return payload
    }
}

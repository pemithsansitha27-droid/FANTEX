import Foundation
import Observation

/// Socket.IO v5 client built directly on `URLSessionWebSocketTask`.
///
/// It speaks the Engine.IO v4 / Socket.IO v5 wire protocol implemented by the
/// Fastify backend (`backend/src/realtime/io.ts`) over a pure WebSocket
/// connection — no polling transport and no third-party dependency:
///
///  * handshake: `0{...}` open -> send `40` connect -> await `40{"sid"}`
///  * heartbeat: reply `3` to every server `2` ping, plus a local watchdog
///  * events/acks: `42[id]["event", payload]` out, `42["event", payload]` in,
///    `43<id>[ack]` resolves the matching continuation
///  * recovery: exponential backoff with jitter after a previously healthy
///    connection drops; auth failures (`44` UNAUTHORIZED / timed-out connect)
///    surface as errors instead of retrying forever
///
/// All state lives on the main actor; network I/O is awaited, never blocking.
@MainActor
@Observable
final class WebSocketManager {
    enum ConnectionState: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
        case reconnecting(attempt: Int)

        var isConnected: Bool { self == .connected }

        var isReconnecting: Bool {
            if case .reconnecting = self { return true }
            return false
        }
    }

    enum Failure: Error, LocalizedError, Equatable, Sendable {
        case invalidURL
        case notConnected
        case unauthorized
        case connectFailed(String)
        case timedOut
        case transportClosed
        case encodingFailed
        case cancelled

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "The realtime server address is invalid."
            case .notConnected:
                return "Not connected to the realtime service."
            case .unauthorized:
                return "The realtime server rejected this session. Sign in again."
            case .connectFailed(let message):
                return message
            case .timedOut:
                return "The realtime server took too long to handshake."
            case .transportClosed:
                return "The realtime connection was interrupted."
            case .encodingFailed:
                return "Could not encode the realtime payload."
            case .cancelled:
                return "The realtime request was cancelled."
            }
        }
    }

    private(set) var state: ConnectionState = .disconnected
    private(set) var lastFailure: Failure?

    @ObservationIgnored private let urlSession: URLSession
    @ObservationIgnored private var socketTask: URLSessionWebSocketTask?
    @ObservationIgnored private var receiveTask: Task<Void, Never>?
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var handshakeContinuation: CheckedContinuation<Void, Error>?
    @ObservationIgnored private var endpoint: Endpoint?
    @ObservationIgnored private var handshake: EngineIOHandshake?
    @ObservationIgnored private var namespaceConnected = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var nextAckId = 1
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var pendingAcks: [Int: PendingAck] = [:]
    @ObservationIgnored private var subscribers: [String: [UUID: AsyncStream<Data>.Continuation]] = [:]

    private struct Endpoint {
        let baseURL: URL
        var accessToken: String
        let socketPath: String
    }

    private struct PendingAck {
        let continuation: CheckedContinuation<Data, Error>
        let timeoutTask: Task<Void, Never>
    }

    /// - Parameter session: injected for tests; defaults to a dedicated
    ///   ephemeral session with a 15 s handshake timeout.
    init(session: URLSession? = nil) {
        if let session {
            self.urlSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 0
            configuration.waitsForConnectivity = false
            self.urlSession = URLSession(configuration: configuration)
        }
    }

    // MARK: - Public API

    /// Connects and completes the Engine.IO + Socket.IO handshake. Throws on
    /// the first attempt; after a successful connection, drops are recovered
    /// automatically by reconnecting with backoff (inspect `state`).
    func connect(baseURL: URL, accessToken: String, socketPath: String = "/socket.io/") async throws {
        teardown()
        let newEndpoint = Endpoint(baseURL: baseURL, accessToken: accessToken, socketPath: socketPath)
        endpoint = newEndpoint
        lastFailure = nil
        state = .connecting

        do {
            try await openSocket(endpoint: newEndpoint, isReconnect: false)
        } catch {
            let failure = Self.failure(from: error)
            closeSocket()
            endpoint = nil
            state = .disconnected
            lastFailure = failure
            throw failure
        }
    }

    /// Closes the connection and cancels reconnection. Safe to call at any time.
    func disconnect() {
        endpoint = nil
        teardown()
        state = .disconnected
    }

    /// Keeps the token used for future reconnect handshakes in sync after a REST
    /// refresh. The live socket is unaffected because auth happens at handshake.
    func updateAccessToken(_ accessToken: String) {
        endpoint?.accessToken = accessToken
    }

    /// Emits `event` with an ack and returns the first ack argument as JSON data
    /// (`null` when the server acked with no arguments).
    func emit(_ event: String, arguments: [Any] = [], timeout: Duration = .seconds(10)) async throws -> Data {
        guard namespaceConnected, state == .connected, socketTask != nil else {
            throw Failure.notConnected
        }

        let ackId = nextAckId
        nextAckId += 1

        let frame: String
        do {
            frame = try SocketIOFrame.encodeEvent(name: event, arguments: arguments, ackId: ackId)
        } catch {
            throw Failure.encodingFailed
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                // Register before sending so a fast ack can never race the table insert.
                let timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.timeoutAck(id: ackId)
                }
                pendingAcks[ackId] = PendingAck(continuation: continuation, timeoutTask: timeoutTask)
                sendRaw(frame)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelAck(id: ackId)
            }
        }
    }

    /// Fire-and-forget emit (no ack requested). Silently ignored while disconnected.
    func post(_ event: String, arguments: [Any] = []) {
        guard state == .connected, socketTask != nil else { return }
        guard let frame = try? SocketIOFrame.encodeEvent(name: event, arguments: arguments, ackId: nil) else {
            return
        }
        sendRaw(frame)
    }

    /// Subscribes to a server event. Each element is the event's first argument
    /// as JSON data. Buffers the newest 64 payloads while the consumer is busy.
    func events(named event: String) -> AsyncStream<Data> {
        AsyncStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            let id = UUID()
            subscribers[event, default: [:]][id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in
                    self?.subscribers[event]?[id] = nil
                }
            }
        }
    }

    /// `ws(s)://host[:port][/prefix]/socket.io/?EIO=4&transport=websocket`
    nonisolated static func socketURL(baseURL: URL, socketPath: String = "/socket.io/") -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        switch components.scheme?.lowercased() {
        case "https", "wss":
            components.scheme = "wss"
        case "http", "ws":
            components.scheme = "ws"
        default:
            return nil
        }

        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let socketSuffix = socketPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + (basePath.isEmpty ? "" : basePath + "/") + socketSuffix + "/"
        components.queryItems = [
            URLQueryItem(name: "EIO", value: "4"),
            URLQueryItem(name: "transport", value: "websocket"),
        ]
        return components.url
    }

    // MARK: - Connection lifecycle

    private func openSocket(endpoint: Endpoint, isReconnect: Bool) async throws {
        guard let url = Self.socketURL(baseURL: endpoint.baseURL, socketPath: endpoint.socketPath) else {
            throw Failure.invalidURL
        }

        closeSocket()
        let gen = generation
        if !isReconnect {
            state = .connecting
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(endpoint.accessToken)", forHTTPHeaderField: "Authorization")

        let task = urlSession.webSocketTask(with: request)
        socketTask = task
        task.resume()

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, generation: gen)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            handshakeContinuation = continuation
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.handshakeTimedOut(generation: gen)
            }
        }
    }

    private func teardown() {
        reconnectTask?.cancel()
        reconnectTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        closeSocket()
        failPendingAcks(with: .cancelled)
        finishHandshake(.failure(.cancelled))
        reconnectAttempt = 0
    }

    /// Ends the current socket without touching the endpoint or a pending
    /// handshake continuation (its owner resumes it).
    private func closeSocket() {
        generation += 1
        receiveTask?.cancel()
        receiveTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil
        namespaceConnected = false
        handshake = nil
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation gen: Int) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                guard gen == generation else { return }
                switch message {
                case .string(let text):
                    handleIncoming(text: text, generation: gen)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handleIncoming(text: text, generation: gen)
                    }
                @unknown default:
                    break
                }
            } catch {
                guard gen == generation, !Task.isCancelled else { return }
                handleTransportFailure(generation: gen, error: error)
                return
            }
        }
    }

    private func handleIncoming(text: String, generation gen: Int) {
        guard gen == generation else { return }
        if handshake != nil {
            resetWatchdog(generation: gen)
        }

        for packet in SocketIOFrame.decode(frame: text) {
            switch packet {
            case .open(let handshake):
                self.handshake = handshake
                resetWatchdog(generation: gen)
                sendRaw(SocketIOFrame.encodeConnect())

            case .ping:
                sendRaw(SocketIOFrame.encodePong())

            case .pong, .noop:
                break

            case .close:
                handleTransportFailure(generation: gen, error: nil)
                return

            case .message(let body):
                if let socketPacket = SocketIOFrame.decodeSocketIOPacket(body) {
                    process(socketPacket, generation: gen)
                    if gen != generation {
                        return
                    }
                }

            case .unknown:
                break
            }
        }
    }

    private func process(_ packet: SocketIOPacket, generation gen: Int) {
        switch packet {
        case .connect:
            guard gen == generation else { return }
            namespaceConnected = true
            reconnectAttempt = 0
            lastFailure = nil
            state = .connected
            finishHandshake(.success(()))

        case .disconnect:
            handleTransportFailure(generation: gen, error: nil)

        case .connectError(let message):
            let failure: Failure = message.uppercased().contains("UNAUTHORIZED")
                ? .unauthorized
                : .connectFailed(message)
            let hadPendingHandshake = handshakeContinuation != nil
            lastFailure = failure
            closeSocket()
            failPendingAcks(with: failure)

            if hadPendingHandshake {
                finishHandshake(.failure(failure))
            } else {
                // Reconnect handshake was refused (expired token): stop retrying
                // until the app refreshes the token and calls connect() again.
                endpoint = nil
                reconnectTask?.cancel()
                reconnectTask = nil
                state = .disconnected
            }

        case .event(let name, let arguments, _):
            deliver(event: name, payload: arguments.first ?? Data("null".utf8))

        case .ack(let id, let arguments):
            resolveAck(id: id, data: arguments.first ?? Data("null".utf8))

        case .other:
            break
        }
    }

    private func handleTransportFailure(generation gen: Int, error: Error?) {
        guard gen == generation else { return }

        let hadPendingHandshake = handshakeContinuation != nil
        closeSocket()
        failPendingAcks(with: .transportClosed)

        if hadPendingHandshake {
            // connect() or attemptReconnect() is awaiting the handshake and decides what happens next.
            let reason = error?.localizedDescription ?? "The realtime connection closed during the handshake."
            finishHandshake(.failure(.connectFailed(reason)))
            return
        }

        guard endpoint != nil else {
            state = .disconnected
            return
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard endpoint != nil, reconnectTask == nil else { return }
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        state = .reconnecting(attempt: attempt)

        let baseDelay = min(15.0, 0.5 * pow(2.0, Double(attempt - 1)))
        let delay = baseDelay * Double.random(in: 0.8...1.2)

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.attemptReconnect()
        }
    }

    private func attemptReconnect() async {
        guard let endpoint else { return }
        do {
            try await openSocket(endpoint: endpoint, isReconnect: true)
        } catch {
            let failure = Self.failure(from: error)
            switch failure {
            case .unauthorized:
                // Token rejected: stop. SessionStore refreshes and calls connect() again.
                self.endpoint = nil
                state = .disconnected
                lastFailure = failure
            case .cancelled:
                return
            default:
                closeSocket()
                scheduleReconnect()
            }
        }
    }

    private func finishHandshake(_ result: Result<Void, Failure>) {
        guard let continuation = handshakeContinuation else { return }
        handshakeContinuation = nil
        switch result {
        case .success:
            continuation.resume()
        case .failure(let failure):
            continuation.resume(throwing: failure)
        }
    }

    private func handshakeTimedOut(generation gen: Int) {
        guard gen == generation, handshakeContinuation != nil else { return }
        closeSocket()
        finishHandshake(.failure(.timedOut))
    }

    // MARK: - Heartbeat watchdog

    private func resetWatchdog(generation gen: Int) {
        watchdogTask?.cancel()
        guard let handshake else { return }
        let timeoutSeconds = Double(handshake.pingInterval + handshake.pingTimeout) / 1000.0 + 5.0
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard !Task.isCancelled, let self else { return }
            self.watchdogFired(generation: gen)
        }
    }

    private func watchdogFired(generation gen: Int) {
        guard gen == generation, socketTask != nil else { return }
        handleTransportFailure(generation: gen, error: nil)
    }

    // MARK: - Sending / delivery

    private func sendRaw(_ text: String) {
        guard let task = socketTask else { return }
        let gen = generation
        Task { [weak self] in
            do {
                try await task.send(.string(text))
            } catch {
                self?.handleTransportFailure(generation: gen, error: error)
            }
        }
    }

    private func deliver(event: String, payload: Data) {
        guard let continuations = subscribers[event] else { return }
        for continuation in continuations.values {
            continuation.yield(payload)
        }
    }

    // MARK: - Ack table

    private func resolveAck(id: Int, data: Data) {
        guard let pending = pendingAcks.removeValue(forKey: id) else { return }
        pending.timeoutTask.cancel()
        pending.continuation.resume(returning: data)
    }

    private func timeoutAck(id: Int) {
        guard let pending = pendingAcks.removeValue(forKey: id) else { return }
        pending.timeoutTask.cancel()
        pending.continuation.resume(throwing: Failure.timedOut)
    }

    private func cancelAck(id: Int) {
        guard let pending = pendingAcks.removeValue(forKey: id) else { return }
        pending.timeoutTask.cancel()
        pending.continuation.resume(throwing: Failure.cancelled)
    }

    private func failPendingAcks(with failure: Failure) {
        let pending = pendingAcks
        pendingAcks.removeAll()
        for entry in pending.values {
            entry.timeoutTask.cancel()
            entry.continuation.resume(throwing: failure)
        }
    }

    private nonisolated static func failure(from error: Error) -> Failure {
        if let failure = error as? Failure {
            return failure
        }
        return .connectFailed(error.localizedDescription)
    }
}

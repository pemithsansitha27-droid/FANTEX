import Foundation

/// Engine.IO v4 handshake payload (`0{...}`).
struct EngineIOHandshake: Decodable, Equatable, Sendable {
    let sid: String
    let pingInterval: Int
    let pingTimeout: Int
}

/// A decoded Engine.IO packet carried over a WebSocket text frame.
enum EngineIOPacket: Equatable, Sendable {
    case open(EngineIOHandshake)
    case close
    case ping
    case pong
    case message(String)
    case noop
    case unknown(type: String, body: String)
}

/// The Socket.IO v5 packets the Fantex backend uses inside Engine.IO messages.
enum SocketIOPacket: Equatable, Sendable {
    case connect(serverSid: String?)
    case disconnect
    case event(name: String, arguments: [Data], ackId: Int?)
    case ack(id: Int, arguments: [Data])
    case connectError(message: String)
    case other(type: String)
}

enum SocketIOFrameError: Error, Equatable {
    case encodingFailed
}

/// Codec for the subset of Engine.IO v4 + Socket.IO v5 that Fantex speaks over a
/// raw WebSocket (`/socket.io/?EIO=4&transport=websocket`):
///
///   server -> client   `0{handshake}` `2` (ping) `41` `42["event",arg]` `43<id>[arg]` `44{message}`
///   client -> server   `40` (connect) `3` (pong) `41` (disconnect) `42[<id>]["event",arg]`
///
/// Binary attachments and HTTP long-polling are intentionally not implemented;
/// the backend sends JSON events only and the client connects with
/// `transport=websocket` directly.
enum SocketIOFrame {
    static let recordSeparator: Character = "\u{1e}"

    // MARK: Decoding

    /// One WebSocket text frame may hold several Engine.IO packets separated by 0x1E.
    static func decode(frame: String) -> [EngineIOPacket] {
        frame
            .split(separator: recordSeparator, omittingEmptySubsequences: true)
            .compactMap { decodeEnginePacket(String($0)) }
    }

    static func decodeEnginePacket(_ text: String) -> EngineIOPacket? {
        guard let type = text.first else { return nil }
        let body = String(text.dropFirst())

        switch type {
        case "0":
            guard
                let handshake = try? JSONDecoder().decode(EngineIOHandshake.self, from: Data(body.utf8))
            else {
                return nil
            }
            return .open(handshake)
        case "1":
            return .close
        case "2":
            return .ping
        case "3":
            return .pong
        case "4":
            return .message(body)
        case "6":
            return .noop
        default:
            return .unknown(type: String(type), body: body)
        }
    }

    /// Decodes the Socket.IO packet carried inside an Engine.IO message.
    static func decodeSocketIOPacket(_ text: String) -> SocketIOPacket? {
        guard let type = text.first else { return nil }
        let rest = String(text.dropFirst())

        switch type {
        case "0":
            // CONNECT: optional `{"sid":"..."}` payload from the server namespace.
            if let object = jsonValue(rest) as? [String: Any], let sid = object["sid"] as? String {
                return .connect(serverSid: sid)
            }
            return .connect(serverSid: nil)
        case "1":
            return .disconnect
        case "2":
            // EVENT: optional ack id, then `["eventName", arg1, arg2, ...]`.
            let (ackId, arrayText) = splitLeadingDigits(rest)
            guard let array = jsonArray(arrayText), let name = array.first as? String else {
                return nil
            }
            return .event(name: name, arguments: array.dropFirst().map(argumentData), ackId: ackId)
        case "3":
            // ACK: `<id>[...ackArgs]`.
            let (ackId, arrayText) = splitLeadingDigits(rest)
            guard let ackId, let array = jsonArray(arrayText) else {
                return nil
            }
            return .ack(id: ackId, arguments: array.map(argumentData))
        case "4":
            // CONNECT_ERROR: `{"message":"UNAUTHORIZED"}` or a bare string.
            if let object = jsonValue(rest) as? [String: Any], let message = object["message"] as? String {
                return .connectError(message: message)
            }
            if let message = jsonValue(rest) as? String {
                return .connectError(message: message)
            }
            return .connectError(message: rest.isEmpty ? "Connection refused by the server." : rest)
        default:
            return .other(type: String(type))
        }
    }

    // MARK: Encoding (client -> server)

    /// Socket.IO CONNECT to the default namespace.
    static func encodeConnect() -> String { "40" }

    static func encodeDisconnect() -> String { "41" }

    /// Engine.IO pong, sent in reply to every server ping.
    static func encodePong() -> String { "3" }

    /// `42<ackId>["event", arg1, ...]` (the ack id is omitted when no ack is requested).
    static func encodeEvent(name: String, arguments: [Any] = [], ackId: Int? = nil) throws -> String {
        var array: [Any] = [name]
        array.append(contentsOf: arguments)

        let payload: Data
        do {
            payload = try JSONSerialization.data(withJSONObject: array, options: [.withoutEscapingSlashes])
        } catch {
            throw SocketIOFrameError.encodingFailed
        }
        guard let json = String(data: payload, encoding: .utf8) else {
            throw SocketIOFrameError.encodingFailed
        }
        return "42" + (ackId.map(String.init) ?? "") + json
    }

    // MARK: Helpers

    /// Splits the optional Socket.IO ack id (leading ASCII digits) from the JSON payload.
    static func splitLeadingDigits(_ text: String) -> (Int?, String) {
        var digits = ""
        var index = text.startIndex
        while index < text.endIndex, let ascii = text[index].asciiValue, ascii >= 48, ascii <= 57 {
            digits.append(text[index])
            index = text.index(after: index)
        }
        guard let id = Int(digits) else {
            return (nil, text)
        }
        return (id, String(text[index...]))
    }

    private static func jsonValue(_ text: String) -> Any? {
        guard !text.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    private static func jsonArray(_ text: String) -> [Any]? {
        jsonValue(text) as? [Any]
    }

    /// Re-serializes one event argument to standalone JSON data for typed decoding.
    private static func argumentData(_ value: Any) -> Data {
        if let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: [.fragmentsAllowed, .withoutEscapingSlashes]
        ) {
            return data
        }
        return Data("null".utf8)
    }
}

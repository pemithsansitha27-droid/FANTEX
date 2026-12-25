import Foundation

/// Wire error payload produced by the backend for REST errors, socket ack
/// failures and Socket.IO connect errors: `{ "code", "message" }`.
struct ServerErrorPayload: Codable, Sendable, Hashable, Error, LocalizedError {
    let code: String
    let message: String

    var errorDescription: String? { message }
}

struct APIErrorEnvelope: Codable, Sendable {
    let error: ServerErrorPayload
}

enum APIError: Error, LocalizedError, Equatable {
    case invalidURL
    case transport(String)
    case unauthorized
    case server(status: Int, code: String, message: String)
    case decoding(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The server address is invalid."
        case .transport(let message):
            return message
        case .unauthorized:
            return "Your session has expired. Sign in again."
        case .server(_, _, let message):
            return message
        case .decoding:
            return "The server sent a response the app could not read."
        case .invalidResponse:
            return "The server returned an unexpected response."
        }
    }

    /// Stable backend error code when the failure came from the API itself.
    var code: String? {
        if case .server(_, let code, _) = self {
            return code
        }
        return nil
    }

    var isUnauthorized: Bool {
        switch self {
        case .unauthorized:
            return true
        case .server(let status, _, _):
            return status == 401
        default:
            return false
        }
    }
}

import Foundation

/// REST transport. Stateless apart from the URLSession and two closures the
/// `SessionStore` installs: one supplies the current access token, the other
/// refreshes it when a request comes back 401 so the call can be retried once
/// transparently.
@MainActor
final class APIClient {
    typealias TokenProvider = @MainActor () async -> String?
    typealias Reauthorizer = @MainActor () async -> String?

    let baseURL: URL
    var accessTokenProvider: TokenProvider?
    var reauthorize: Reauthorizer?

    private let session: URLSession
    private let decoder = JSONDecoder.fantex()

    init(baseURL: URL, session: URLSession = .fantex) {
        self.baseURL = baseURL
        self.session = session
    }

    func send<Response: Decodable>(_ endpoint: APIEndpoint, as type: Response.Type = Response.self) async throws -> Response {
        let data = try await perform(endpoint)
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    @discardableResult
    func sendNoContent(_ endpoint: APIEndpoint) async throws -> Data {
        try await perform(endpoint)
    }

    private func perform(_ endpoint: APIEndpoint) async throws -> Data {
        guard let url = endpoint.url(baseURL: baseURL) else {
            throw APIError.invalidURL
        }

        var token: String?
        if endpoint.requiresAuth {
            token = await accessTokenProvider?()
            guard token != nil else {
                throw APIError.unauthorized
            }
        }

        let (data, response) = try await execute(endpoint, url: url, token: token)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        if http.statusCode == 401, endpoint.requiresAuth {
            guard let fresh = await reauthorize?() else {
                throw APIError.unauthorized
            }
            let (retryData, retryResponse) = try await execute(endpoint, url: url, token: fresh)
            guard let retryHTTP = retryResponse as? HTTPURLResponse else {
                throw APIError.invalidResponse
            }
            return try validated(retryData, statusCode: retryHTTP.statusCode)
        }

        return try validated(data, statusCode: http.statusCode)
    }

    private func execute(_ endpoint: APIEndpoint, url: URL, token: String?) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if endpoint.body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private func validated(_ data: Data, statusCode: Int) throws -> Data {
        guard (200..<300).contains(statusCode) else {
            if let envelope = try? decoder.decode(APIErrorEnvelope.self, from: data) {
                throw APIError.server(status: statusCode, code: envelope.error.code, message: envelope.error.message)
            }
            if statusCode == 401 {
                throw APIError.unauthorized
            }
            throw APIError.server(
                status: statusCode,
                code: "HTTP_\(statusCode)",
                message: "Request failed with status \(statusCode)."
            )
        }
        return data
    }
}

extension URLSession {
    /// Shared session for REST calls. The realtime manager builds its own session
    /// because WebSocket tasks have different timeout needs.
    static let fantex: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
        return URLSession(configuration: configuration)
    }()
}

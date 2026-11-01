import Foundation

public enum HomeAssistantError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidResponse
    case unauthorized
    case server(statusCode: Int, message: String?)
    case transport(String)
    case malformedData(String)
    case websocket(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Adresse Home Assistant invalide."
        case .invalidResponse:
            "Réponse Home Assistant invalide."
        case .unauthorized:
            "Jeton refusé par Home Assistant."
        case .server(let statusCode, let message):
            message.map { "Home Assistant (\(statusCode)) : \($0)" }
                ?? "Home Assistant a répondu avec le code \(statusCode)."
        case .transport(let message):
            "Connexion impossible : \(message)"
        case .malformedData(let message):
            "Réponse illisible : \(message)"
        case .websocket(let message):
            "Temps réel indisponible : \(message)"
        }
    }
}

public enum ProbeResult: Equatable, Sendable {
    case available
    case unauthorized
    case unavailable(String)
}

public actor HomeAssistantAPI {
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: configuration)
        self.decoder = .homeAssistant
        self.encoder = JSONEncoder()
    }

    public func probe(baseURL: URL, token: String, timeout: TimeInterval) async -> ProbeResult {
        do {
            let request = try makeRequest(
                baseURL: baseURL,
                path: ["api"],
                token: token,
                timeout: timeout,
                lastComponentIsDirectory: true
            )
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable("Réponse non HTTP") }
            switch http.statusCode {
            case 200..<300: return .available
            case 401, 403: return .unauthorized
            default: return .unavailable("HTTP \(http.statusCode)")
            }
        } catch is CancellationError {
            return .unavailable("connexion annulée")
        } catch {
            if Task.isCancelled { return .unavailable("connexion annulée") }
            return .unavailable(Self.transportMessage(for: error))
        }
    }

    public func fetchStates(baseURL: URL, token: String, timeout: TimeInterval) async throws -> [EntityState] {
        let data = try await perform(
            baseURL: baseURL,
            path: ["api", "states"],
            token: token,
            timeout: timeout
        )
        do {
            return try decoder.decode([EntityState].self, from: data)
        } catch {
            throw HomeAssistantError.malformedData(error.localizedDescription)
        }
    }

    public func fetchState(
        entityID: String,
        baseURL: URL,
        token: String,
        timeout: TimeInterval
    ) async throws -> EntityState {
        let data = try await perform(
            baseURL: baseURL,
            path: ["api", "states", entityID],
            token: token,
            timeout: timeout
        )
        do {
            return try decoder.decode(EntityState.self, from: data)
        } catch {
            throw HomeAssistantError.malformedData(error.localizedDescription)
        }
    }

    @discardableResult
    public func callService(
        _ call: ServiceCall,
        baseURL: URL,
        token: String,
        timeout: TimeInterval
    ) async throws -> [EntityState] {
        let body: Data
        do {
            body = try encoder.encode(call.data)
        } catch {
            throw HomeAssistantError.malformedData(error.localizedDescription)
        }

        let data = try await perform(
            baseURL: baseURL,
            path: ["api", "services", call.domain, call.service],
            method: "POST",
            body: body,
            token: token,
            timeout: timeout
        )

        guard !data.isEmpty else { return [] }
        do {
            return try decoder.decode([EntityState].self, from: data)
        } catch {
            // Some custom integrations return a valid, non-state JSON response.
            return []
        }
    }

    private func perform(
        baseURL: URL,
        path: [String],
        method: String = "GET",
        body: Data? = nil,
        token: String,
        timeout: TimeInterval
    ) async throws -> Data {
        let request = try makeRequest(
            baseURL: baseURL,
            path: path,
            method: method,
            body: body,
            token: token,
            timeout: timeout
        )

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw HomeAssistantError.invalidResponse
            }

            switch http.statusCode {
            case 200..<300:
                return data
            case 401, 403:
                throw HomeAssistantError.unauthorized
            default:
                let message = (try? decoder.decode(APIErrorBody.self, from: data))?.message
                throw HomeAssistantError.server(statusCode: http.statusCode, message: message)
            }
        } catch let error as HomeAssistantError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw HomeAssistantError.transport(Self.transportMessage(for: error))
        }
    }

    private func makeRequest(
        baseURL: URL,
        path: [String],
        method: String = "GET",
        body: Data? = nil,
        token: String,
        timeout: TimeInterval,
        lastComponentIsDirectory: Bool = false
    ) throws -> URLRequest {
        var url = baseURL
        for (index, component) in path.enumerated() {
            url.appendPathComponent(
                component,
                isDirectory: lastComponentIsDirectory && index == path.count - 1
            )
        }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw HomeAssistantError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = max(1, timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private nonisolated static func transportMessage(for error: Error) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorTimedOut: return "délai dépassé"
        case NSURLErrorCannotFindHost: return "hôte introuvable"
        case NSURLErrorCannotConnectToHost: return "hôte injoignable"
        case NSURLErrorNotConnectedToInternet: return "réseau indisponible"
        case NSURLErrorCancelled: return "connexion annulée"
        default: return error.localizedDescription
        }
    }
}

private struct APIErrorBody: Decodable {
    let message: String?
}

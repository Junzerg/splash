import Foundation

final class DirectServer: Sendable {
    let url: URL
    private let session: URLSession

    init?(_ address: String) {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              let url = parts.url else { return nil }

        let scheme = parts.scheme?.lowercased()
        #if DEBUG && targetEnvironment(simulator)
        let local = scheme == "http" && host.lowercased() == "localhost"
        #else
        let local = false
        #endif
        guard scheme == "https" || local else { return nil }
        var normalized = parts
        normalized.scheme = scheme
        normalized.host = host.lowercased()
        if normalized.port == 443 && scheme == "https" { normalized.port = nil }
        while normalized.percentEncodedPath.hasSuffix("/") { normalized.percentEncodedPath.removeLast() }
        self.url = normalized.url ?? url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 210
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func signIn(token: String) async throws -> ProjectList {
        var login = URLRequest(url: url.appending(component: "login"))
        login.httpMethod = "POST"
        login.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        login.httpBody = Data(token.trimmingCharacters(in: .whitespacesAndNewlines).utf8)

        let (_, loginResponse) = try await session.data(for: login)
        guard let loginStatus = (loginResponse as? HTTPURLResponse)?.statusCode else {
            throw ConnectionError.unexpectedResponse
        }
        switch loginStatus {
        case 204:
            break
        case 401:
            throw ConnectionError.tokenRejected
        case 429:
            throw ConnectionError.throttled
        case 300..<400, 403:
            throw ConnectionError.gatewaySignIn
        default:
            throw ConnectionError.unexpectedResponse
        }

        return try await read(url.appending(path: "__mobile/v1/projects"), unavailable: .projectsUnavailable)
    }

    func sessions(project: String) async throws -> [ProjectSession] {
        let endpoint = url.appending(path: "__mobile/v1/sessions")
            .appending(queryItems: [URLQueryItem(name: "project", value: project)])
        return try await read(endpoint, unavailable: .sessionsUnavailable)
    }

    func conversation(session id: String, cursor: String?) async throws -> ConversationUpdate? {
        let endpoint = url.appending(path: "__mobile/v1/conversation")
            .appending(queryItems: conversationQuery(session: id, cursor: cursor))
        return try await read(endpoint, unavailable: .conversationUnavailable, allowsUnchanged: true)
    }

    func download(_ file: RemoteFile) async throws -> LocalCopy {
        try await file.fetch(file.request(url.appending(path: "__mobile/v1/download")), using: session)
    }

    func operation(_ body: Data, delivery: Bool) async throws -> Data {
        let write = operationRequest(url.appending(path: delivery ? "__mobile/v1/deliver" : "__mobile/v1/action"), body)
        let (data, response) = try await session.data(for: write)
        return try operationResult(data, (response as? HTTPURLResponse)?.statusCode)
    }

    func cancel(session id: String) async throws {
        let request = try conversationCancel(url.appending(path: "__mobile/v1/cancel"), session: id)
        let (body, response) = try await session.data(for: request)
        try checkPromptReply(body, status: (response as? HTTPURLResponse)?.statusCode)
    }

    func prompt(session id: String, text: String) async throws {
        let request = try conversationPrompt(url.appending(path: "__mobile/v1/prompt"), session: id, text: text)
        let (body, response) = try await session.data(for: request)
        try checkPromptReply(body, status: (response as? HTTPURLResponse)?.statusCode)
    }

    private func read<Value: Decodable>(
        _ endpoint: URL,
        unavailable: ConnectionError,
        allowsUnchanged: Bool = false
    ) async throws -> Value {
        let (body, projectResponse) = try await session.data(from: endpoint)
        guard let projectStatus = (projectResponse as? HTTPURLResponse)?.statusCode else {
            throw ConnectionError.unexpectedResponse
        }
        switch projectStatus {
        case 204 where allowsUnchanged:
            return try JSONDecoder().decode(Value.self, from: Data("null".utf8))
        case 200:
            do {
                return try JSONDecoder().decode(Value.self, from: body)
            } catch {
                throw ConnectionError.unexpectedResponse
            }
        case 401:
            throw ConnectionError.sessionExpired
        case 404:
            throw unavailable
        case 300..<400, 403:
            throw ConnectionError.gatewaySignIn
        default:
            throw ConnectionError.unexpectedResponse
        }
    }
}

struct ProjectList: Decodable {
    let host: String
    let projects: [Project]
    let features: [String]?

    struct Project: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let latest: Double?
        let running: Int?
        let pending: Int?
        let is_git: Bool?
        let path: String?
    }
}

struct ProjectSession: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let agentID: String
    let status: String
    let goal_status: String?

    enum CodingKeys: String, CodingKey {
        case id, title, status, goal_status
        case agentID = "agent_id"
    }

    var agentName: String {
        switch agentID {
        case "codex": "Codex"
        case "claude": "Claude Code"
        case "antigravity": "Antigravity"
        default: agentID
        }
    }

    var statusLabel: String {
        switch status {
        case "awaiting_permission": "Waiting for permission"
        case "idle": "Ready"
        case "error": "Failed"
        case "exited": "Stopped"
        default: status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

enum ConnectionError: LocalizedError, Equatable {
    case tokenRejected
    case sessionExpired
    case throttled
    case gatewaySignIn
    case gatewaySignInFailed
    case credentialsUnavailable
    case projectsUnavailable
    case sessionsUnavailable
    case conversationUnavailable
    case messageRejected(String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .tokenRejected: "The server token did not match."
        case .sessionExpired: "Your session expired. Connect again to continue."
        case .throttled: "Too many sign-in attempts. Try again shortly."
        case .gatewaySignIn: "This host requires gateway sign-in. Select Tinyauth Gateway."
        case .gatewaySignInFailed: "Gateway sign-in could not be completed. Try again."
        case .credentialsUnavailable: "Splash could not save the session to Keychain."
        case .projectsUnavailable: "This Splash Server does not provide the mobile projects endpoint."
        case .sessionsUnavailable: "Sessions for this project could not be found."
        case .conversationUnavailable: "This conversation is no longer available."
        case .messageRejected(let message): message
        case .unexpectedResponse: "The server returned an unexpected response."
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

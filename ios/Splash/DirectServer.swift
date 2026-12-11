import Foundation

struct DirectServer {
    let url: URL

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
        self.url = url
    }

    func signIn(token: String) async throws -> ProjectList {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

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

        let projects = url.appending(path: "__mobile/v1/projects")
        let (body, projectResponse) = try await session.data(from: projects)
        guard let projectStatus = (projectResponse as? HTTPURLResponse)?.statusCode else {
            throw ConnectionError.unexpectedResponse
        }
        switch projectStatus {
        case 200:
            do {
                return try JSONDecoder().decode(ProjectList.self, from: body)
            } catch {
                throw ConnectionError.unexpectedResponse
            }
        case 401:
            throw ConnectionError.sessionExpired
        case 404:
            throw ConnectionError.projectsUnavailable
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

    struct Project: Decodable, Identifiable {
        let id: String
        let name: String
    }
}

enum ConnectionError: LocalizedError {
    case tokenRejected
    case sessionExpired
    case throttled
    case gatewaySignIn
    case gatewaySignInFailed
    case credentialsUnavailable
    case projectsUnavailable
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

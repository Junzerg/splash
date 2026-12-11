import AuthenticationServices
import CryptoKit
import Security
import UIKit

struct GatewayServer {
    static let callbackScheme = "no.helgesverre.splash.ios"

    let url: URL

    init?(_ address: String) {
        guard let server = DirectServer(address), server.url.scheme == "https",
              let host = server.url.host?.lowercased(),
              var parts = URLComponents(url: server.url, resolvingAgainstBaseURL: false)
        else { return nil }
        let basePath = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard basePath.range(of: #"^hosts/[a-z0-9-]+$"#, options: .regularExpression) != nil else { return nil }
        parts.host = host
        if parts.port == 443 { parts.port = nil }
        parts.path = "/" + basePath
        guard let url = parts.url else { return nil }
        self.url = url
    }

    @MainActor
    func signIn(hostToken: String) async throws -> GatewayCredentials {
        let verifier = try Self.randomSecret()
        let state = try Self.randomSecret()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var signInURL = endpoint("authorize")
        signInURL.append(queryItems: [
            URLQueryItem(name: "challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
        ])

        let callback = try await BrowserSignIn().authenticate(signInURL)
        guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.scheme == Self.callbackScheme, parts.host == nil, parts.path == "/gateway",
              parts.fragment == nil,
              let items = parts.queryItems,
              items.count == 2,
              items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value
        else { throw ConnectionError.gatewaySignInFailed }

        var exchange = URLRequest(url: endpoint("exchange"))
        exchange.httpMethod = "POST"
        exchange.setValue("application/json", forHTTPHeaderField: "Content-Type")
        exchange.httpBody = try JSONEncoder().encode(Exchange(code: code, verifier: verifier))
        let (body, status) = try await request(exchange)
        guard status == 200 else {
            throw status == 429 ? ConnectionError.throttled : ConnectionError.gatewaySignInFailed
        }
        let session = try JSONDecoder().decode(Session.self, from: body)
        return GatewayCredentials(session: session.token, hostToken: hostToken)
    }

    func projects(credentials: GatewayCredentials) async throws -> ProjectList {
        guard let session = credentials.session else { throw ConnectionError.sessionExpired }
        var projects = URLRequest(url: endpoint("projects"))
        projects.setValue(session, forHTTPHeaderField: "X-Splash-Gateway-Session")
        projects.setValue("Bearer \(credentials.hostToken)", forHTTPHeaderField: "Authorization")
        let (body, status) = try await request(projects)
        switch status {
        case 200:
            do {
                return try JSONDecoder().decode(ProjectList.self, from: body)
            } catch {
                throw ConnectionError.unexpectedResponse
            }
        case 401: throw ConnectionError.sessionExpired
        case 403: throw ConnectionError.tokenRejected
        case 404: throw ConnectionError.projectsUnavailable
        case 429: throw ConnectionError.throttled
        default: throw ConnectionError.unexpectedResponse
        }
    }

    func revoke(_ credentials: GatewayCredentials) async {
        guard let session = credentials.session else { return }
        var revoke = URLRequest(url: endpoint("session"))
        revoke.httpMethod = "DELETE"
        revoke.setValue(session, forHTTPHeaderField: "X-Splash-Gateway-Session")
        _ = try? await request(revoke)
    }

    private func endpoint(_ action: String) -> URL {
        url.appending(path: "__mobile/v1/auth").appending(component: action)
    }

    private func request(_ request: URLRequest) async throws -> (Data, Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw ConnectionError.unexpectedResponse
        }
        return (data, status)
    }

    private static func randomSecret() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw ConnectionError.gatewaySignInFailed
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private struct Exchange: Encodable {
        let code: String
        let verifier: String
    }

    private struct Session: Decodable {
        let token: String
    }
}

@MainActor
private final class BrowserSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    func authenticate(_ url: URL) async throws -> URL {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow
        else { throw ConnectionError.gatewaySignInFailed }
        self.window = window

        return try await withCheckedThrowingContinuation { continuation in
            let browser = ASWebAuthenticationSession(url: url, callbackURLScheme: GatewayServer.callbackScheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: ConnectionError.gatewaySignInFailed)
                }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            if !browser.start() {
                continuation.resume(throwing: ConnectionError.gatewaySignInFailed)
            }
        }
    }

    private var window: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? ASPresentationAnchor()
    }
}

struct GatewayCredentials: Codable {
    let session: String?
    let hostToken: String

    private static func query(for server: GatewayServer) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "no.helgesverre.splash.ios.gateway",
            kSecAttrAccount as String: server.url.absoluteString,
        ]
    }

    static func load(for server: GatewayServer) -> Self? {
        var query = query(for: server)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(for server: GatewayServer) throws {
        let query = Self.query(for: server)
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: try JSONEncoder().encode(self),
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes, uniquingKeysWith: { _, value in value }) as CFDictionary, nil)
                    == errSecSuccess else { throw ConnectionError.credentialsUnavailable }
        } else if status != errSecSuccess {
            throw ConnectionError.credentialsUnavailable
        }
    }

    static func remove(for server: GatewayServer) {
        SecItemDelete(query(for: server) as CFDictionary)
    }
}

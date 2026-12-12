import Security
import UserNotifications
import WebKit

struct Counts: Decodable {
  let busy_count: Int
  let attention_count: Int
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

@MainActor
final class Host: NSObject, ObservableObject, WKHTTPCookieStoreObserver {
  let name: String
  let remote: URL
  private let gateway: WKWebsiteDataStore
  private(set) var url: URL
  private(set) var store: WKWebsiteDataStore
  private var cookieStore: WKHTTPCookieStore
  var isLocal: Bool { store !== gateway }
  var routeLabel: String { isLocal ? "Local" : "Gateway" }
  @Published var summary = "Sign in"
  private var previous: Counts?
  private var polling: Task<Void, Never>?
  private var revision = 0
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cn.junzerg.SplashMini.sessions",
      kSecAttrAccount as String: remote.absoluteString,
    ]
  }

  init(_ name: String, _ address: URL, gateway: WKWebsiteDataStore) {
    self.name = name
    remote = address
    url = address
    self.gateway = gateway
    store = gateway
    cookieStore = gateway.httpCookieStore
    super.init()
  }

  // The NUC entry also owns the shared gateway cookies for compatibility with
  // earlier installs. Splash cookies are scoped to their exact host mount.
  private func owns(_ cookie: HTTPCookie) -> Bool {
    if cookie.name.hasPrefix("splash_auth_") {
      return cookie.path == remote.path(percentEncoded: false)
    }
    return remote.lastPathComponent == "nuc"
  }

  func restore() async {
    #if !SMOKE
      var item: CFTypeRef?
      var lookup = query
      lookup[kSecReturnData as String] = true
      let result = SecItemCopyMatching(lookup as CFDictionary, &item)
      if result == errSecSuccess, let data = item as? Data,
        let raw = try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [[HTTPCookiePropertyKey: Any]]
      {
        let cookies = raw.compactMap(HTTPCookie.init(properties:))
        for cookie in cookies where valid(cookie) && owns(cookie) {
          await store.httpCookieStore.setCookie(cookie)
        }
      }
    #endif
  }

  func connect(_ local: Routes.Local? = nil) async {
    revision += 1
    polling?.cancel()
    cookieStore.remove(self)
    url = local?.url ?? remote
    store = local == nil ? gateway : .nonPersistent()
    cookieStore = store.httpCookieStore
    if let local { await cookieStore.setCookie(local.cookie) }
    previous = nil
    summary = "Sign in"
    cookieStore.add(self)
    await refresh(save: false)
  }

  private func valid(_ cookie: HTTPCookie) -> Bool {
    let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return (domain == url.host || (domain == "junzerg.cn" && url.scheme == "https"))
      && (cookie.expiresDate ?? .distantFuture) > Date()
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
    if cookieStore === self.cookieStore { syncCookies() }
  }

  func syncCookies() {
    Task { await refresh(save: true) }
  }

  private func refresh(save: Bool) async {
    revision += 1
    let id = revision
    let cookies = await cookieStore.allCookies().filter {
      valid($0)
        && (!$0.name.hasPrefix("splash_auth_") || $0.path == url.path(percentEncoded: false))
    }
    guard id == revision else { return }
    #if !SMOKE
      if save && !isLocal && remote.scheme == "https" {
        let persistent = cookies.filter { !$0.isSessionOnly && owns($0) }
        if persistent.isEmpty {
          SecItemDelete(query as CFDictionary)
        } else if let data = try? PropertyListSerialization.data(
          fromPropertyList: persistent.compactMap { $0.properties }, format: .binary, options: 0)
        {
          let value = [kSecValueData as String: data]
          var result = SecItemUpdate(query as CFDictionary, value as CFDictionary)
          if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil)
          }
          if result != errSecSuccess { NSLog("Keychain save failed: %d", result) }
        }
      }
    #endif
    polling?.cancel()
    guard cookies.contains(where: { $0.name.hasPrefix("splash_auth_") }) else {
      previous = nil
      summary = "Sign in"
      return
    }
    let target = url.appendingPathComponent("__server/state")
    polling = Task {
      while !Task.isCancelled {
        await poll(target, cookies)
        try? await Task.sleep(for: .seconds(30))
      }
    }
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForRequest = 8
    return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
  }()

  private func poll(_ target: URL, _ cookies: [HTTPCookie]) async {
    var request = URLRequest(url: target)
    let applicable = cookies.filter {
      valid($0) && target.path.hasPrefix($0.path) && (!$0.isSecure || target.scheme == "https")
    }
    request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: applicable)
    do {
      let (data, response) = try await Self.session.data(for: request)
      guard !Task.isCancelled else { return }
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      if [301, 302, 303, 307, 308, 401, 403].contains(code) {
        summary = "Sign in"
        return
      }
      guard code == 200 else { throw URLError(.badServerResponse) }
      let state = try JSONDecoder().decode(Counts.self, from: data)
      summary = "\(state.busy_count) running · \(state.attention_count) waiting"
      if let previous, state.attention_count > previous.attention_count,
        UserDefaults.standard.bool(forKey: "alerts")
      {
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = "\(state.attention_count) waiting for you"
        try? await UNUserNotificationCenter.current().add(
          .init(identifier: name, content: content, trigger: nil))
      }
      previous = state
    } catch {
      if !Task.isCancelled { summary = "Offline" }
    }
  }

  var waiting: Int { summary.contains("waiting") ? previous?.attention_count ?? 0 : 0 }
}

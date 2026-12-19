import UserNotifications
import WebKit

struct Counts: Codable {
  let busy_count: Int
  let attention_count: Int
  // Older hosts and saved standby snapshots only have the combined count.
  let waiting_count: Int?

  var summary: String {
    let running = "\(busy_count) running"
    guard let waiting_count else { return "\(running) · \(attention_count) attention" }
    return "\(running) · \(waiting_count) waiting · \(attention_count - waiting_count) to review"
  }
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

// A menu-only session can poll with Foundation without starting WebKit.
@MainActor
final class BrowserSession {
  lazy var store = WKWebsiteDataStore.nonPersistent()
}

@MainActor
final class Host: NSObject, WKHTTPCookieStoreObserver {
  let name: String
  let remote: URL
  private let gateway: BrowserSession
  private(set) var url: URL
  private var sessionStore: BrowserSession
  var store: WKWebsiteDataStore { sessionStore.store }
  private var cookieStore: WKHTTPCookieStore { store.httpCookieStore }
  var isLocal: Bool { sessionStore !== gateway }
  var routeLabel: String { isLocal ? "Local" : "Gateway" }
  var summaryChanged: ((String) -> Void)?
  private(set) var summary = "Sign in"
  private(set) var waiting = 0
  private(set) var previous: Counts?
  private var observing = false
  private var polling: Task<Void, Never>?
  private var revision = 0

  init(_ name: String, _ address: URL, gateway: BrowserSession) {
    self.name = name
    remote = address
    url = address
    self.gateway = gateway
    sessionStore = gateway
    super.init()
  }

  static var gatewayCookie: String {
    #if SMOKE
      return "fixture_gateway"
    #else
      return "__Host-splash"
    #endif
  }

  // Reapplying Max-Age would restart the lifetime on every launch.
  nonisolated static func persistentCookie(_ properties: [HTTPCookiePropertyKey: Any])
    -> HTTPCookie?
  {
    var absolute = properties
    absolute.removeValue(forKey: .maximumAge)
    guard let expires = absolute[.expires] as? Date, expires > Date() else { return nil }
    return HTTPCookie(properties: absolute)
  }

  func monitor(_ cookies: [HTTPCookie], local: Routes.Local?, previous: Counts?) {
    self.previous = previous
    if let local {
      url = local.url
      sessionStore = BrowserSession()
      startPolling([local.cookie])
    } else {
      startPolling(applicable(cookies))
    }
  }

  func connect(_ local: Routes.Local? = nil) async {
    revision += 1
    syncing?.cancel()
    polling?.cancel()
    if observing { cookieStore.remove(self) }
    url = local?.url ?? remote
    sessionStore = local == nil ? gateway : BrowserSession()
    if let local { await cookieStore.setCookie(local.cookie) }
    previous = nil
    setSummary("Sign in")
    cookieStore.add(self)
    observing = true
    await refresh()
  }

  private func valid(_ cookie: HTTPCookie) -> Bool {
    return cookie.domain == url.host
      && (cookie.expiresDate ?? .distantFuture) > Date()
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
    if cookieStore === self.cookieStore { syncCookies() }
  }

  private var syncing: Task<Void, Never>?
  func syncCookies() {
    syncing?.cancel()
    syncing = Task {
      await Task.yield()
      guard !Task.isCancelled else { return }
      await refresh()
    }
  }

  private func applicable(_ cookies: [HTTPCookie]) -> [HTTPCookie] {
    cookies.filter {
      valid($0)
        && (($0.name.hasPrefix("splash_auth_") && $0.path == url.path(percentEncoded: false))
          || (!isLocal && $0.name == Self.gatewayCookie && $0.path == "/"))
    }
  }

  private func refresh() async {
    revision += 1
    let id = revision
    let cookies = applicable(await cookieStore.allCookies())
    guard id == revision, !Task.isCancelled else { return }
    startPolling(cookies)
  }

  private func startPolling(_ cookies: [HTTPCookie]) {
    polling?.cancel()
    guard cookies.contains(where: { $0.name.hasPrefix("splash_auth_") }),
      isLocal || cookies.contains(where: { $0.name == Self.gatewayCookie })
    else {
      previous = nil
      setSummary("Sign in")
      return
    }
    let target = url.appendingPathComponent("__server/state")
    polling = Task {
      while !Task.isCancelled {
        await poll(target, cookies)
        try? await Task.sleep(for: .seconds(30), tolerance: .seconds(1))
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
    guard applicable.count == cookies.count else {
      previous = nil
      setSummary("Sign in")
      return
    }
    request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: applicable)
    do {
      let (data, response) = try await Self.session.data(for: request)
      guard !Task.isCancelled else { return }
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      if [301, 302, 303, 307, 308, 401, 403].contains(code) {
        previous = nil
        setSummary("Sign in")
        return
      }
      guard code == 200 else { throw URLError(.badServerResponse) }
      let state = try JSONDecoder().decode(Counts.self, from: data)
      let lastWaiting = previous?.waiting_count
      apply(state)
      if let lastWaiting, let waiting = state.waiting_count, waiting > lastWaiting,
        UserDefaults.standard.bool(forKey: "alerts")
      {
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = "\(waiting) waiting for you"
        try? await UNUserNotificationCenter.current().add(
          .init(identifier: name, content: content, trigger: nil))
      }
    } catch {
      if !Task.isCancelled { setSummary("Offline") }
    }
  }

  private func setSummary(_ title: String, waiting count: Int = 0) {
    guard title != summary || count != waiting else { return }
    summary = title
    waiting = count
    summaryChanged?(title)
  }

  func apply(_ state: Counts) {
    previous = state
    setSummary(state.summary, waiting: state.waiting_count ?? 0)
  }
}

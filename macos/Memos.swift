import WebKit

// Only installed on the verified MacBook loopback view. The page never
// receives a gateway cookie and cannot choose a URL or request headers.
@MainActor
final class LocalMemos: NSObject, WKScriptMessageHandlerWithReply {
  private let local: URL
  private let store: WKHTTPCookieStore
  private let gateway: URL

  init(local: URL, store: WKHTTPCookieStore, gateway: URL) {
    self.local = local
    self.store = store
    self.gateway = gateway
  }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage,
    replyHandler: @escaping (Any?, String?) -> Void
  ) {
    let frame = message.frameInfo
    #if SMOKE
      guard gateway.host == "127.0.0.1" else { return replyHandler(nil, "Expected fixture") }
    #else
      guard gateway.absoluteString == "https://splash.junzerg.cn/" else { return replyHandler(nil, "Invalid gateway") }
    #endif
    guard frame.isMainFrame, frame.securityOrigin.protocol == "http",
      frame.securityOrigin.host == "127.0.0.1", frame.securityOrigin.port == local.port,
      frame.request.url?.path == local.path,
      let body = message.body as? String, body.utf8.count <= 524288
    else { return replyHandler(nil, "Invalid local Memos request") }
    Task {
      let cookies = await store.allCookies().filter {
        $0.name == Host.gatewayCookie && $0.domain == gateway.host && $0.path == "/" && ($0.isSecure || gateway.scheme == "http")
      }
      guard cookies.count == 1 else { return replyHandler(["status": 401, "body": ""], nil) }
      var request = URLRequest(url: gateway.appendingPathComponent("oidc/memos"), timeoutInterval: 20)
      request.httpMethod = "POST"
      request.httpShouldHandleCookies = false
      request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: cookies)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(String(gateway.absoluteString.dropLast()), forHTTPHeaderField: "Origin")
      request.httpBody = Data(body.utf8)
      let session = URLSession(configuration: .ephemeral)
      defer { session.finishTasksAndInvalidate() }
      do {
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 503
        replyHandler(["status": status, "body": status == 200 ? String(decoding: data, as: UTF8.self) : ""], nil)
      } catch { replyHandler(nil, "Cannot reach Memos") }
    }
  }
}

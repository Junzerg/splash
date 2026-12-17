import Foundation
import WebKit

@MainActor
private final class FixtureStorage: SessionStorage {
  var items: [String: Data] = [:]
  var reads: [String] = []
  var writes: [String] = []
  var denied: Set<String> = []

  func read(_ account: String) throws -> Data? {
    reads.append(account)
    if denied.contains(account) { throw CocoaError(.fileReadNoPermission) }
    return items[account]
  }

  func write(_ data: Data, account: String) throws {
    writes.append(account)
    if denied.contains(account) { throw CocoaError(.fileWriteNoPermission) }
    items[account] = data
  }
}

@MainActor
func checkGatewaySessions() async throws {
  let base = URL(string: "https://splash.example.test/")!
  let host = Host("Fixture", base, gateway: BrowserSession())
  var badges: [Int] = []
  host.summaryChanged = { [weak host] _ in badges.append(host!.waiting) }
  host.apply(Counts(busy_count: 2, attention_count: 29, waiting_count: 1))
  precondition(host.summary == "2 running · 1 waiting · 28 to review")
  host.apply(Counts(busy_count: 0, attention_count: 29, waiting_count: 0))
  precondition(host.summary == "0 running · 0 waiting · 29 to review")
  let legacyCounts = Data(#"{"busy_count":0,"attention_count":29}"#.utf8)
  host.apply(try JSONDecoder().decode(Counts.self, from: legacyCounts))
  precondition(host.summary == "0 running · 29 attention")
  precondition(badges == [1, 0, 0])

  let routes = Routes(
    loopback: URL(string: "http://127.0.0.1/")!, gateway: base,
    directory: FileManager.default.temporaryDirectory)
  let expiry = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 3600)
  func cookie(_ name: String, _ path: String, domain: String = "splash.example.test") -> HTTPCookie
  {
    HTTPCookie(properties: [
      .name: name, .value: "fixture", .domain: domain, .path: path,
      .secure: "TRUE", .expires: expiry, HTTPCookiePropertyKey("HttpOnly"): "TRUE",
    ])!
  }
  func encode(_ cookies: [HTTPCookie]) throws -> Data {
    try PropertyListSerialization.data(
      fromPropertyList: cookies.map { $0.properties! },
      format: .binary, options: 0)
  }

  let mac = cookie("splash_auth_mac", "/hosts/mac/")
  let nuc = cookie("splash_auth_nuc", "/hosts/nuc/")
  let third = cookie("splash_auth_go", "/hosts/go-rich-2/")
  let gateway = cookie("__Host-splash", "/")
  let storage = FixtureStorage()
  storage.items[routes.mac.absoluteString] = try encode([mac, nuc])
  storage.items[routes.nuc.absoluteString] = try encode([nuc, gateway])
  storage.items[routes.goRich.absoluteString] = try encode([third])
  let sessions = GatewaySessions(routes: routes, storage: storage)
  let expected = [mac, nuc, third, gateway]
  precondition(StandbyState.canRestore(expected, from: sessions.savedCookies()))
  precondition(storage.writes.count == 1 && storage.reads.count == 4)
  let account = storage.writes[0]
  let menu = GatewaySessions(routes: routes, storage: storage)
  precondition(StandbyState.canRestore(expected, from: menu.savedCookies()))
  let browser = WKWebsiteDataStore.nonPersistent()
  await menu.restore(into: browser.httpCookieStore)
  let restored = await browser.httpCookieStore.allCookies()
  precondition(StandbyState.canRestore(expected, from: restored))
  precondition(storage.reads.count == 5 && storage.reads.last == account)
  menu.save(
    restored + [
      cookie("__Host-splash-login", "/"),
      cookie("__Host-splash", "/", domain: "auth.example.test"),
      cookie("splash_auth_unknown", "/hosts/unknown/"),
    ])
  precondition(storage.writes.count == 1)
  await browser.httpCookieStore.deleteCookie(mac)
  menu.scheduleSave()
  menu.scheduleSave()
  for _ in 0..<40 {
    if storage.writes.count == 2 { break }
    try await Task.sleep(for: .milliseconds(50))
  }
  precondition(StandbyState.canRestore([nuc, third, gateway], from: menu.savedCookies()))
  precondition(storage.reads.count == 5 && storage.writes == [account, account])
  menu.save([])
  let restarted = GatewaySessions(routes: routes, storage: storage)
  precondition(restarted.savedCookies().isEmpty && storage.reads.count == 6)
  storage.denied = [account]
  let blocked = GatewaySessions(routes: routes, storage: storage)
  precondition(blocked.savedCookies().isEmpty && !blocked.available)
  blocked.save(expected)
  precondition(blocked.savedCookies().isEmpty && storage.reads.count == 7)
  precondition(storage.writes.count == 3)
  let legacy = FixtureStorage()
  legacy.denied = [routes.mac.absoluteString]
  legacy.items[routes.nuc.absoluteString] = try encode([nuc, gateway])
  let partial = GatewaySessions(routes: routes, storage: legacy)
  precondition(StandbyState.canRestore([nuc, gateway], from: partial.savedCookies()))
  legacy.denied = [account]
  partial.save([])
  precondition(!partial.available)
  print("Gateway session migration, cache, isolation, sign-out and denial passed")
}

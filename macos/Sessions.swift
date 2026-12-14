import Foundation
import Security
import WebKit

@MainActor
protocol SessionStorage {
  func read(_ account: String) throws -> Data?
  func write(_ data: Data, account: String) throws
}

// The original login Keychain is file based. Scope its interaction policy to
// synchronous calls only. Neither a denied legacy ACL nor a locked keychain
// should open a password dialog, including during a menu-only launch.
@MainActor
struct SessionKeychain: SessionStorage {
  let service: String

  private func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private func silently(_ operation: () -> OSStatus) throws -> OSStatus {
    var allowed: DarwinBoolean = true
    guard SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess,
      SecKeychainSetUserInteractionAllowed(false) == errSecSuccess
    else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInteractionNotAllowed)) }
    defer { SecKeychainSetUserInteractionAllowed(allowed.boolValue) }
    let status = operation()
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return status
  }

  func read(_ account: String) throws -> Data? {
    var lookup = query(account)
    lookup[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = try silently { SecItemCopyMatching(lookup as CFDictionary, &item) }
    if status == errSecItemNotFound { return nil }
    guard let data = item as? Data else { throw CocoaError(.fileReadCorruptFile) }
    return data
  }

  func write(_ data: Data, account: String) throws {
    let key = query(account)
    let values = [kSecValueData as String: data]
    let status = try silently {
      let result = SecItemUpdate(key as CFDictionary, values as CFDictionary)
      guard result == errSecItemNotFound else { return result }
      return SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
}

@MainActor
final class GatewaySessions: NSObject, WKHTTPCookieStoreObserver {
  private static let account = "gateway-v2"
  private let routes: Routes
  private let hosts: [URL]
  private let storage: SessionStorage?
  private var loaded = false
  private var snapshot: [HTTPCookie] = []
  private var observedStore: WKHTTPCookieStore?
  private var sync: Task<Void, Never>?
  private(set) var available = true

  init(routes: Routes, storage: SessionStorage?) {
    self.routes = routes
    hosts = [routes.mac, routes.nuc, routes.goRich]
    self.storage = storage
  }

  static func live(_ routes: Routes) -> GatewaySessions {
    #if SMOKE
      let storage: SessionStorage? = nil
    #else
      let storage =
        routes.verifying ? nil : SessionKeychain(service: "cn.junzerg.SplashMini.sessions")
    #endif
    return GatewaySessions(routes: routes, storage: storage)
  }

  private func accepts(_ cookie: HTTPCookie) -> Bool {
    guard !cookie.isSessionOnly, cookie.isSecure, cookie.domain == routes.gateway.host,
      let expiry = cookie.expiresDate, expiry > Date()
    else { return false }
    if cookie.name == "__Host-splash" { return cookie.path == "/" }
    return cookie.name.hasPrefix("splash_auth_")
      && hosts.contains { $0.path(percentEncoded: false) == cookie.path }
  }

  private func decode(_ data: Data) throws -> [HTTPCookie] {
    guard
      let properties = try PropertyListSerialization.propertyList(from: data, format: nil)
        as? [[HTTPCookiePropertyKey: Any]]
    else { throw CocoaError(.fileReadCorruptFile) }
    return properties.compactMap(Host.persistentCookie).filter(accepts)
  }

  func savedCookies() -> [HTTPCookie] {
    guard let storage else { return [] }
    if loaded { return snapshot.filter(accepts) }
    loaded = true
    do {
      if let data = try storage.read(Self.account) {
        snapshot = try decode(data)
      } else {
        // A single empty record also marks migration complete after sign-out.
        // Never delete legacy items or ask for access to an older signature.
        var imported: [HTTPCookie] = []
        for host in hosts {
          guard let data = try? storage.read(host.absoluteString),
            let cookies = try? decode(data)
          else { continue }
          imported += cookies.filter {
            $0.name == "__Host-splash"
              ? host == routes.nuc : $0.path == host.path(percentEncoded: false)
          }
        }
        try persist(imported, in: storage)
      }
    } catch {
      available = false
      NSLog("Splash session storage unavailable (%ld)", (error as NSError).code)
    }
    return snapshot.filter(accepts)
  }

  private func persist(_ cookies: [HTTPCookie], in storage: SessionStorage) throws {
    let data = try PropertyListSerialization.data(
      fromPropertyList: cookies.compactMap { $0.properties }, format: .binary, options: 0)
    try storage.write(data, account: Self.account)
    snapshot = cookies
  }

  func restore(into store: WKHTTPCookieStore) async {
    guard storage != nil else { return }
    for cookie in savedCookies() { await store.setCookie(cookie) }
    if available {
      observedStore = store
      store.add(self)
    }
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
    scheduleSave()
  }

  // WebKit does not always notify observers of programmatic deletions.
  // Reconcile the complete jar on navigation and window teardown too.
  func scheduleSave() {
    guard let cookieStore = observedStore, available else { return }
    sync?.cancel()
    sync = Task {
      let cookies = await cookieStore.allCookies()
      guard !Task.isCancelled else { return }
      save(cookies)
    }
  }

  func save(_ cookies: [HTTPCookie]) {
    guard let storage, loaded, available else { return }
    let filtered = cookies.filter(accepts)
    guard !StandbyState.canRestore(filtered, from: snapshot) else { return }
    do {
      try persist(filtered, in: storage)
    } catch {
      available = false
      NSLog("Splash session save failed (%ld)", (error as NSError).code)
    }
  }
}

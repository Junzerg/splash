import Foundation

struct Routes {
  let loopback: URL
  let gateway: URL
  let directory: URL

  static var current: Routes {
    #if SMOKE
      return Routes(
        loopback: URL(string: CommandLine.arguments[1])!,
        gateway: URL(string: CommandLine.arguments[2])!,
        directory: URL(fileURLWithPath: CommandLine.arguments[3]))
    #else
      let support = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
      let directory =
        ProcessInfo.processInfo.environment["SPLASH_DATA_DIR"].map {
          URL(fileURLWithPath: $0)
        } ?? support.appendingPathComponent("SplashServer")
      // A packaged-app smoke run is confined to its temporary loopback server.
      if ProcessInfo.processInfo.environment["SPLASH_DATA_DIR"] != nil,
        let port = ProcessInfo.processInfo.environment["SPLASH_MINI_VERIFY_PORT"].flatMap(
          UInt16.init)
      {
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        return Routes(loopback: url, gateway: url, directory: directory)
      }
      return Routes(
        loopback: URL(string: "http://127.0.0.1:4780/")!,
        gateway: URL(string: "https://splash.junzerg.cn/")!, directory: directory)
    #endif
  }

  var verifying: Bool { loopback == gateway }
  var mac: URL { gateway.appendingPathComponent("hosts/mac", isDirectory: true) }
  var nuc: URL { gateway.appendingPathComponent("hosts/nuc", isDirectory: true) }

  var goRich: URL { gateway.appendingPathComponent("hosts/go-rich-2", isDirectory: true) }

  var issuer: URL {
    #if SMOKE
      return URL(string: CommandLine.arguments[4])!
    #else
      return URL(string: "https://auth.junzerg.cn/")!
    #endif
  }

  struct Local {
    let url: URL
    let cookie: HTTPCookie
  }

  private struct Identity: Decodable {
    let name: String
    let base_path: String
  }

  // Never send a disk credential to an arbitrary listener on the default port.
  // Match the current user's listening PID to the process holding server.lock.
  private func processes(_ args: [String]) throws -> Set<String> {
    let task = Process()
    let output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    task.arguments = ["-nP", "-w", "-a", "-u", String(getuid()), "-t"] + args
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { return [] }
    return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
  }

  func local() async -> Local? {
    let file = directory.appendingPathComponent("server.token")
    let lock = directory.appendingPathComponent("server.lock")
    guard loopback.host == "127.0.0.1", let port = loopback.port,
      let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
      attributes[.type] as? FileAttributeType == .typeRegular,
      attributes[.ownerAccountID] as? NSNumber == NSNumber(value: getuid()),
      let mode = attributes[.posixPermissions] as? Int, mode & 0o077 == 0
    else { return nil }
    do {
      let holders = try processes([lock.path])
      guard holders.count == 1,
        try processes(["-iTCP@127.0.0.1:\(port)", "-sTCP:LISTEN"]) == holders
      else { return nil }
      let token = try String(contentsOf: file, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard token.count == 64, token.allSatisfy(\.isHexDigit) else { return nil }
      let config = URLSessionConfiguration.ephemeral
      config.httpCookieStorage = nil
      config.urlCache = nil
      config.connectionProxyDictionary = [:]
      config.timeoutIntervalForResource = 3
      let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
      defer { session.invalidateAndCancel() }
      var probe = URLRequest(url: loopback.appendingPathComponent("__server/state"))
      probe.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
      let (body, response) = try await session.data(for: probe)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      let identity = try JSONDecoder().decode(Identity.self, from: body)
      guard identity.name == "MacBook", ["", "/hosts/mac"].contains(identity.base_path)
      else { return nil }
      let url =
        identity.base_path.isEmpty
        ? loopback : loopback.appendingPathComponent("hosts/mac", isDirectory: true)
      var login = URLRequest(url: url.appendingPathComponent("login"))
      login.httpMethod = "POST"
      login.httpBody = Data(token.utf8)
      login.setValue("text/plain", forHTTPHeaderField: "Content-Type")
      let (_, result) = try await session.data(for: login)
      guard let http = result as? HTTPURLResponse, http.statusCode == 204,
        let fields = http.allHeaderFields as? [String: String],
        let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
          .first(where: { $0.name.hasPrefix("splash_auth_") && $0.path == identity.base_path + "/" }
          )
      else { return nil }
      return Local(url: url, cookie: cookie)
    } catch {
      return nil
    }
  }
}

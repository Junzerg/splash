import AppKit

// WebKit retains its GPU and networking processes after the last view closes.
// Only hand off non-secret counts. The menu rechecks the local service and
// reads persistent gateway cookies from the same signed app's Keychain.
struct StandbyState: Codable {
  let local: Bool
  let counts: [Counts?]

  static var current: Self? {
    let args = CommandLine.arguments
    guard args.count >= 3, args[args.count - 2] == "--standby",
      let data = Data(base64Encoded: args.last!)
    else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  static func canRestore(_ current: [HTTPCookie], from saved: [HTTPCookie]) -> Bool {
    current.count == saved.count
      && current.allSatisfy { cookie in
        !cookie.isSessionOnly
          && saved.contains {
            $0.domain == cookie.domain && $0.name == cookie.name && $0.path == cookie.path
              && $0.value == cookie.value && $0.expiresDate == cookie.expiresDate
          }
      }
  }

  @MainActor func launch() async throws -> NSRunningApplication {
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.activates = false
    config.addsToRecentItems = false
    #if SMOKE
      config.arguments = Array(CommandLine.arguments[1...4])
    #endif
    config.arguments += ["--standby", try JSONEncoder().encode(self).base64EncodedString()]
    if let directory = ProcessInfo.processInfo.environment["SPLASH_DATA_DIR"] {
      config.environment = ["SPLASH_DATA_DIR": directory]
      if let port = ProcessInfo.processInfo.environment["SPLASH_MINI_VERIFY_PORT"] {
        config.environment["SPLASH_MINI_VERIFY_PORT"] = port
      }
    }
    let next = try await NSWorkspace.shared.openApplication(
      at: Bundle.main.bundleURL, configuration: config)
    for _ in 0..<50 {
      if next.isFinishedLaunching || next.isTerminated || Task.isCancelled { break }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return next
  }
}

import WebKit

@MainActor
func smoke(_ app: App) async {
  try! await checkGatewaySessions()
  func pause(_ seconds: Int) async { try? await Task.sleep(for: .seconds(seconds)) }
  func capture(_ name: String) async {
    await pause(2)
    if ProcessInfo.processInfo.environment["SPLASH_MINI_SKIP_CAPTURE"] == "1" { return }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l\(app.window.windowNumber)", "screenshots/macos/\(name).png"]
    try! tool.run()
    tool.waitUntilExit()
    precondition(tool.terminationStatus == 0)
  }
  let deadline = Date(timeIntervalSinceNow: 3600)
  var properties: [HTTPCookiePropertyKey: Any] = [
    .name: "__Host-splash", .domain: "splash.example.test", .path: "/", .value: "fixture",
    .secure: "TRUE", .maximumAge: "604800", .expires: deadline,
  ]
  let restoredCookie = Host.persistentCookie(properties)!
  precondition(abs(restoredCookie.expiresDate!.timeIntervalSince(deadline)) < 1)
  precondition(StandbyState.canRestore([restoredCookie], from: [restoredCookie]))
  precondition(!StandbyState.canRestore([restoredCookie], from: []))
  precondition(!StandbyState.canRestore([], from: [restoredCookie]))
  properties[.expires] = Date.distantPast
  precondition(Host.persistentCookie(properties) == nil)

  app.show(0)
  await pause(3)
  let editItems = NSApp.mainMenu?.items.dropFirst().first?.submenu?.items ?? []
  precondition(editItems.map(\.action) == [
    Selector(("undo:")), Selector(("redo:")),
    #selector(NSText.cut(_:)), #selector(NSText.copy(_:)),
    #selector(NSText.paste(_:)), #selector(NSResponder.selectAll(_:)),
  ])
  precondition(editItems.allSatisfy { $0.action.map(NSStringFromSelector)?.contains(" ") == false })
  precondition(app.hosts[0].isLocal)
  let direct = try! await app.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  precondition(direct == true)
  try! await app.web!.evaluateJavaScript("\(firstSession)?.click()")
  await capture("local")
  let absent = Routes(
    loopback: app.routes.loopback, gateway: app.routes.gateway,
    directory: app.routes.directory.appendingPathComponent("absent"))
  let missing = await absent.local()
  precondition(missing == nil)
  app.dispose()
  await app.hosts[0].connect(missing)
  app.show(0)
  await capture("login")
  precondition(!app.window.title.contains("offline"))
  let token = try! String(
    contentsOfFile: CommandLine.arguments[3] + "/server.token", encoding: .utf8)
  setbuf(stdout, nil)
  app.web!.callAsyncJavaScript(
    """
    \(loginToken).value = token
    \(loginSubmit).click()
    """, arguments: ["token": token], in: nil, in: .page)
  await pause(3)
  let found = try! await app.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  print("session", found as Any, app.hosts[0].summary)
  try! await app.web!.evaluateJavaScript("\(firstSession)?.click()")
  await capture("workbench")
  print(app.hosts[0].summary)
  precondition(found == true && app.hosts[0].summary.contains("running"))
  do {
    let macView = app.web!
    precondition((macView.value(forKey: "drawsBackground") as? Bool) == false)
    _ = try! await macView.evaluateJavaScript("window.__miniCacheCheck = 'mac'")
    app.status.menu!.performActionForItem(at: 1)
    await pause(2)
    let nucView = app.web!
    precondition(nucView !== macView)
    let isolated = try! await nucView.evaluateJavaScript("!!\(loginToken)") as? Bool
    precondition(isolated == true)
    precondition(nucView.url == app.routes.nuc)
    // Switching back to an already-visited host must reuse its WKWebView without reloading.
    app.status.menu!.performActionForItem(at: 0)
    precondition(app.web === macView && macView.isHidden == false && nucView.isHidden == true)
    let kept = try! await macView.evaluateJavaScript("window.__miniCacheCheck") as? String
    precondition(kept == "mac")
    app.status.menu!.performActionForItem(at: 1)
    precondition(app.web === nucView && nucView.isHidden == false && macView.isHidden == true)
  }
  app.status.menu!.performActionForItem(at: 2)
  await capture("go-rich-2")
  precondition(app.web?.url == app.routes.goRich)
  let third = try! await app.web!.evaluateJavaScript("!!\(loginToken)") as? Bool
  precondition(third == true)
  app.signOut()
  await pause(2)
  precondition((app.web?.value(forKey: "drawsBackground") as? Bool) == true)
  precondition(app.hosts[0].summary.contains("running"))
  try! await app.web!.evaluateJavaScript("\(gatewaySignOut).click()")
  await pause(2)
  precondition(app.hosts[0].summary == "Sign in")
  precondition(app.webs[0] == nil && app.webs[1] == nil)
  app.show(0)
  await pause(3)
  precondition(app.hosts[0].summary.contains("running"))
  precondition(app.webs[2] == nil)
  let expired = app.routes.directory.deletingLastPathComponent().appendingPathComponent("expired")
  try! Data().write(to: expired)
  app.hosts[0].syncCookies()
  await pause(2)
  precondition(app.hosts[0].summary == "Sign in")
  app.web!.reload()
  await pause(3)
  precondition(app.hosts[0].summary.contains("running"))
  // Open a second host before closing so we prove closing releases all cached WebViews.
  app.status.menu!.performActionForItem(at: 1)
  await pause(2)
  let released = { [weak first = app.webs[0], weak second = app.webs[1]] in
    first == nil && second == nil
  }
  app.close()
  precondition(app.web == nil && app.webs.isEmpty)
  print("closed", Date())
  await pause(45)
  precondition(released())
  app.status.menu!.performActionForItem(at: 0)
  await pause(3)
  let restored = try! await app.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  precondition(restored == true)
  // A memory-only login kept the original process alive above. Clear the
  // fixture cookies and exercise the lightweight menu and its wake-up path.
  app.dispose()
  let jar = app.hosts[1].store.httpCookieStore
  for cookie in await jar.allCookies() { await jar.deleteCookie(cookie) }
  let local = await app.routes.local()
  precondition(local != nil)
  await app.hosts[0].connect(local)
  app.show(0)
  await pause(3)
  app.close()
  await pause(2)
  app.show(0)
  await pause(11)
  precondition(app.web != nil)
  app.close()
  await pause(30)
  fatalError("Menu handoff failed")
}

@MainActor
func smokeStandby(_ app: App) async {
  try? await Task.sleep(for: .seconds(3))
  precondition(app.web == nil && app.hosts[0].isLocal)
  precondition(app.hosts[0].summary.contains("running"))
  app.status.menu!.performActionForItem(at: 0)
  try? await Task.sleep(for: .seconds(5))
  let found = try! await app.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  precondition(found == true)
  try! Data().write(to: app.routes.directory.appendingPathComponent("standby-passed"))
  NSApp.terminate(nil)
}

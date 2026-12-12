import WebKit

@MainActor
func smoke(_ app: App) async {
  func pause(_ seconds: Int) async { try? await Task.sleep(for: .seconds(seconds)) }
  func capture(_ name: String) async {
    await pause(2)
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l\(app.window.windowNumber)", "screenshots/macos/\(name).png"]
    try! tool.run()
    tool.waitUntilExit()
    precondition(tool.terminationStatus == 0)
  }
  app.show(0)
  await pause(3)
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
  app.status.menu!.performActionForItem(at: 1)
  await pause(2)
  let isolated = try! await app.web!.evaluateJavaScript("!!\(loginToken)") as? Bool
  precondition(isolated == true)
  precondition(app.web?.url == app.routes.nuc)
  app.show(0)
  await pause(3)
  let released = { [weak view = app.web] in view == nil }
  app.close()
  precondition(app.web == nil)
  print("closed", Date())
  await pause(45)
  precondition(released())
  app.status.menu!.performActionForItem(at: 0)
  await pause(3)
  let restored = try! await app.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  precondition(restored == true)
  print("PASS")
  NSApp.terminate(nil)
}

import ScreenCaptureKit
import WebKit

@MainActor
func smoke(_ app: App) async {
  let process = ProcessInfo.processInfo
  let activity = process.beginActivity(
    options: .userInitiated, reason: "Verify Mini downloads and workbench")
  defer { process.endActivity(activity) }
  try! await checkGatewaySessions()
  let button = app.status.button!
  let icon = button.image!
  precondition(icon.size == NSSize(width: 18, height: 18) && !icon.isTemplate)
  let pixels = NSBitmapImageRep(data: icon.tiffRepresentation!)!
  func pixel(_ x: Int, _ y: Int) -> NSColor {
    pixels.colorAt(x: x * pixels.pixelsWide / 18, y: y * pixels.pixelsHigh / 18)!.usingColorSpace(.sRGB)!
  }
  precondition(pixel(2, 2).alphaComponent == 0)
  for (x, y) in [(9, 9), (1, 12), (16, 11), (14, 16), (3, 16)] {
    let color = pixel(x, y)
    precondition(color.alphaComponent > 0.4 && color.redComponent > 0.9 && color.greenComponent > 0.7 && color.blueComponent < 0.2)
  }
  let fixture = app.hosts[2]
  fixture.apply(Counts(busy_count: 0, attention_count: 1, waiting_count: 1))
  precondition(button.image === icon && button.title == " 1")
  fixture.apply(Counts(busy_count: 0, attention_count: 1, waiting_count: 0))
  precondition(button.image === icon && button.title.isEmpty)
  await fixture.connect()
  func pause(_ seconds: Int) async { try? await Task.sleep(for: .seconds(seconds)) }
  func capture(_ name: String) async {
    await pause(2)
    if ProcessInfo.processInfo.environment["SPLASH_MINI_SKIP_CAPTURE"] == "1" { return }
    if #available(macOS 14.4, *) {
      let content = try! await SCShareableContent.currentProcess
      let window = content.windows.first { $0.windowID == app.window.windowNumber }!
      let filter = SCContentFilter(desktopIndependentWindow: window)
      let config = SCStreamConfiguration()
      config.width = Int(window.frame.width * app.window.backingScaleFactor)
      config.height = Int(window.frame.height * app.window.backingScaleFactor)
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      let image = try! await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
      try! png.write(to: URL(fileURLWithPath: "screenshots/macos/\(name).png"))
      return
    }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l\(app.window.windowNumber)", "screenshots/macos/\(name).png"]
    try! tool.run()
    tool.waitUntilExit()
    precondition(tool.terminationStatus == 0)
  }
  func waitFor(_ element: String, in view: WKWebView) async {
    for _ in 0..<120 {
      if (try? await view.evaluateJavaScript("!!(\(element))") as? Bool) == true { return }
      try? await Task.sleep(for: .milliseconds(100))
    }
    fatalError("Missing fixture control \(element)")
  }

  func verifyDownloads(_ view: WKWebView, gateway: Bool = false) async {
    let page = view.url
    let folder = app.routes.directory.appendingPathComponent("Downloads")
    let binary = "收成 + 01.bin"
    let payload = Data("Orchard\0export\n".utf8)
    func click(_ button: String) async {
      await waitFor(button, in: view)
      try! await view.evaluateJavaScript("\(button).click()")
    }
    func check(_ name: String, _ bytes: Data) async {
      let output = folder.appendingPathComponent(name)
      let timeout = Date().addingTimeInterval(12)
      while Date() < timeout {
        if let data = try? Data(contentsOf: output) {
          precondition(view.url == page && data == bytes)
          try! FileManager.default.removeItem(at: output)
          print("Download passed", gateway ? "gateway" : "local", name)
          return
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
      fatalError("Missing download: \(name)")
    }

    await click(chatFileDownload)
    await check("果园 + 01.log", Data("Orchard\n".utf8))
    await click(chatImageOpen)
    await click(chatOriginalDownload)
    await check("Orchard.png", try! Data(contentsOf: URL(fileURLWithPath: "app/public/icon.png")))
    await click(chatImageClose)
    await click(chatFileLink)
    await check(binary, payload)
    await click(filesTab)
    await click(workspaceDownload)
    await check(binary, payload)
    await click(fixtureNode)
    await click(previewDownload)
    await check(binary, payload)
    await click(closeFixture)
    await click(reviewTab)
    if gateway {
      // Existing hosts still serve the original direct attachment link.
      try! await view.evaluateJavaScript(
        """
        (() => {
          const link = document.createElement('a');
          link.href = './__attachments/s_demo/file_log?download';
          link.download = '果园 + 01.log';
          link.click();
        })()
        """)
      await check("果园 + 01.log", Data("Orchard\n".utf8))

      // No download attribute here. The response alone requests a download.
      let url = URL(
        string:
          "__workspace/download?session=s_demo&path=\(binary.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)",
        relativeTo: app.routes.mac)!
      view.load(URLRequest(url: url))
      await check(binary, payload)
    }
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

  let mathOnly = process.environment["SPLASH_MINI_MATH_ONLY"] == "1"
  app.window.setContentSize(mathOnly ? NSSize(width: 1440, height: 960) : NSSize(width: 1220, height: 760))
  app.show(0)
  await pause(3)
  let editItems = NSApp.mainMenu?.items.dropFirst().first?.submenu?.items ?? []
  setbuf(stdout, nil)
  // macOS can append dictation and character palette items after our commands.
  let editing: [Selector] = [
    Selector(("undo:")), Selector(("redo:")),
    #selector(NSText.cut(_:)), #selector(NSText.copy(_:)),
    #selector(NSText.paste(_:)), #selector(NSResponder.selectAll(_:)),
  ]
  precondition(editItems.prefix(editing.count).compactMap(\.action) == editing)
  precondition(app.hosts[0].isLocal)
  await waitFor(firstSession, in: app.left.web!)
  try! await app.left.web!.evaluateJavaScript("\(firstSession)?.click()")
  if process.environment["SPLASH_MINI_ATTACH_ONLY"] == "1" {
    let view = app.left.web!
    let folder = app.routes.directory.appendingPathComponent("Uploads")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try! Data("remove".utf8).write(to: folder.appendingPathComponent("Harvest.csv"))
    try! Data("Fuji 80".utf8).write(to: folder.appendingPathComponent("收成 + 01.txt"))
    func openPicker() async -> NSOpenPanel {
      await waitFor(attachButton, in: view)
      try! await view.evaluateJavaScript("\(attachButton).click()")
      for _ in 0..<100 where app.window.attachedSheet == nil {
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard let panel = app.window.attachedSheet as? NSOpenPanel else {
        fatalError("Paperclip did not present the file picker")
      }
      precondition(panel.allowsMultipleSelection && panel.canChooseFiles && !panel.canChooseDirectories)
      return panel
    }
    let panel = await openPicker()
    panel.cancel(nil)
    await pause(1)
    precondition(app.window.attachedSheet == nil)
    await waitFor("!\(removeAttachment)", in: view)
    print("Verified native file panel and cancellation")
    if process.environment["SPLASH_MINI_MANUAL_PICK"] == "1" {
      _ = await openPicker()
      for _ in 0..<900 where app.window.attachedSheet != nil {
        try? await Task.sleep(for: .milliseconds(100))
      }
    } else {
      app.left.fixtureAttachments = ["Harvest.csv", "收成 + 01.txt"].map { folder.appendingPathComponent($0) }
      try! await view.evaluateJavaScript("\(attachButton).click()")
    }
    await waitFor("\(draftNames).sort().join('|') === 'Harvest.csv|收成 + 01.txt'", in: view)
    try! await view.evaluateJavaScript("""
      \(draftInput).value = 'Check the Fuji count.';
      \(draftInput).dispatchEvent(new Event('input', { bubbles: true })); void 0
      """)
    if process.environment["SPLASH_MINI_SKIP_CAPTURE"] != "1" {
      await pause(1)
      let snapshot = try! await view.takeSnapshot(configuration: nil)
      let png = NSBitmapImageRep(data: snapshot.tiffRepresentation!)!.representation(
        using: .png, properties: [:])!
      try! png.write(to: URL(fileURLWithPath: "screenshots/macos/attachments.png"))
    }
    try! await view.evaluateJavaScript("\(removeCSV).click()")
    await waitFor("\(draftNames).join('|') === '收成 + 01.txt'", in: view)
    try! await view.evaluateJavaScript("\(sendButton).click()")
    await waitFor("!\(removeAttachment) && !\(draftInput).value", in: view)
    try! Data().write(to: app.routes.directory.appendingPathComponent("attach-passed"))
    print("Verified multi-file attachment draft and removal")
    NSApp.terminate(nil)
    return
  }
  if process.environment["SPLASH_MINI_MEMOS_ONLY"] == "1" {
    let view = app.left.web!
    let cookie = HTTPCookie(properties: [.name: Host.gatewayCookie, .value: "ok", .path: "/",
      .domain: "127.0.0.1"])!
    await app.gateway.store.httpCookieStore.setCookie(cookie)
    await waitFor("\(miniMore)?.dataset.remaining === '6'", in: view)
    try! await view.evaluateJavaScript("\(miniMore).click()")
    await waitFor("\(miniMore)?.dataset.remaining === '1'", in: view)
    try! await view.evaluateJavaScript("\(miniLess).click()")
    await waitFor(miniNotes, in: view)
    try! await view.evaluateJavaScript("\(miniNotes).click()")
    await waitFor(miniNote, in: view)
    try! await view.evaluateJavaScript("\(miniQuote).click()")
    await waitFor("\(draftInput)?.value.includes('#orchard')", in: view)
    await pause(1)
    let snapshot = try! await view.takeSnapshot(configuration: nil)
    let png = NSBitmapImageRep(data: snapshot.tiffRepresentation!)!.representation(
      using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "screenshots/macos/local-memos.png"))
    try! Data().write(to: app.routes.directory.appendingPathComponent("memos-passed"))
    print("Verified Mini More/Less, local Memos and quote")
    NSApp.terminate(nil)
    return
  }
  if mathOnly {
    let view = app.left.web!
    await waitFor(displayMath, in: view)
    await waitFor(inlineMath, in: view)
    let display = try! await view.evaluateJavaScript("\(displayMath).textContent") as? String
    precondition(display?.contains("上涨") == true && display?.contains("54%") == true)
    _ = try! await view.callAsyncJavaScript(
      "await document.fonts.ready; return true", arguments: [:], in: nil, contentWorld: .page)
    if process.environment["SPLASH_CAPTURE_SCREENSHOTS"] == "1" {
      let snapshot = try! await view.takeSnapshot(configuration: nil)
      let png = NSBitmapImageRep(data: snapshot.tiffRepresentation!)!.representation(
        using: .png, properties: [:])!
      try! png.write(to: URL(fileURLWithPath: "screenshots/macos/math.png"))
    }
    try! Data().write(to: app.routes.directory.appendingPathComponent("math-passed"))
    print("Verified inline and display math in Mini")
    NSApp.terminate(nil)
    return
  }
  await capture("local")
  await verifyDownloads(app.left.web!)
  do {
    let original = app.left.web!
    app.left.splitButton!.performClick(nil)
    await capture("split-library")
    let pane = app.right!
    await waitFor(librarySession("s_pack"), in: pane.web!)
    // A pristine session picker on an older server can be released too.
    weak var picker = pane.web
    try! await pane.web!.evaluateJavaScript("\(miniWorkbench).removeAttribute('data-mini-discardable')")
    app.toggleSplit()
    pane.scheduleHiddenPages(after: .milliseconds(100))
    await pane.waitForEvictions()
    precondition(pane.webs.isEmpty && app.left.web === original)
    app.toggleSplit()
    let second = app.right!.web!
    precondition(app.isSplit && original !== second)
    await waitFor(librarySession("s_pack"), in: second)
    precondition(picker == nil)
    try! await second.evaluateJavaScript("\(librarySession("s_pack")).click()")
    await pause(1)
    try! await second.evaluateJavaScript(
      """
      \(draftInput).value = 'Add a shift for quality checks.'
      \(draftInput).dispatchEvent(new Event('input')); void 0
      """)
    await capture("split-project")
    precondition(original.url?.fragment == "/session/s_demo")
    precondition(second.url?.fragment == "/session/s_pack")
    let draft = try! await original.evaluateJavaScript("\(draftInput).value") as? String
    precondition(draft == "")
    app.toggleSplit()
    precondition(!app.isSplit && app.left.web === original)
    app.toggleSplit()
    precondition(app.right?.web === second)
    app.status.menu!.performActionForItem(at: 1)
    await pause(3)
    let remote = app.right!.web!
    precondition(app.left.web === original && remote !== second)
    let token = try! String(
      contentsOf: app.routes.directory.deletingLastPathComponent()
        .appendingPathComponent("nuc/server.token"), encoding: .utf8)
    remote.callAsyncJavaScript(
      "\(loginToken).value = token; \(loginSubmit).click()",
      arguments: ["token": token], in: nil, in: .page)
    await pause(3)
    await waitFor(librarySession("s_demo"), in: remote)
    try! await remote.evaluateJavaScript("\(librarySession("s_demo")).click()")
    await capture("split-hosts")
    precondition(remote.url?.fragment == original.url?.fragment)
    app.trimHiddenPages()
    await pane.waitForEvictions()
    precondition(pane.webs[0] === second && pane.web === remote && app.left.web === original)
    app.right!.show(0)
    let kept = try! await second.evaluateJavaScript("\(draftInput).value") as? String
    precondition(kept == "Add a shift for quality checks.")
    app.window.setContentSize(NSSize(width: 900, height: 700))
    app.window.contentView?.layoutSubtreeIfNeeded()
    precondition(original.bounds.width >= 440 && second.bounds.width >= 440)
    precondition(app.left.splitButton?.window === app.window)
    app.window.setContentSize(NSSize(width: 1220, height: 760))
    app.reload()
    await pause(3)
    precondition(second.url?.fragment == "/session/s_pack")
    precondition(app.left.web === original && original.url?.fragment == "/session/s_demo")
    // An attachment in a different session is invisible to the current composer.
    await waitFor(attachmentInput, in: second)
    try! await second.evaluateJavaScript("""
      (() => {
        const input = \(attachmentInput);
        const files = new DataTransfer();
        files.items.add(new File(['draft'], 'harvest.txt'));
        input.files = files.files;
        input.dispatchEvent(new Event('change', { bubbles: true }));
      })()
      """)
    await waitFor(removeAttachment, in: second)
    try! await second.evaluateJavaScript("\(sessionSidebar)?.click()")
    await waitFor(firstSession, in: second)
    try! await second.evaluateJavaScript("\(firstSession).click()")
    await pause(1)
    precondition(second.url?.fragment == "/session/s_demo")
    app.toggleSplit()
    app.trimHiddenPages()
    await pane.waitForEvictions()
    precondition(pane.web === second && pane.webs[1] == nil)
    app.toggleSplit()
    pane.show(1)
    let reopened = pane.web!
    precondition(reopened !== remote)
    await waitFor(draftInput, in: reopened)
    precondition(reopened.url?.fragment == "/session/s_demo")
    // Re-showing the pane cancels a pending timer, even if it hides again.
    app.toggleSplit()
    pane.scheduleHiddenPages(after: .milliseconds(100))
    app.toggleSplit()
    await pause(1)
    precondition(pane.web === reopened)
    app.toggleSplit()
    app.trimHiddenPages()
    await pane.waitForEvictions()
    precondition(pane.web == nil && pane.webs[0] === second)
    app.toggleSplit()
    precondition(pane.index == 1)
    await waitFor(draftInput, in: pane.web!)
    precondition(pane.web?.url?.fragment == "/session/s_demo")
    pane.show(0)
    try! await second.evaluateJavaScript("\(sessionSidebar)?.click()")
    await waitFor(packingSession, in: second)
    try! await second.evaluateJavaScript("\(packingSession).click()")
    await waitFor(removeAttachment, in: second)
    try! await second.evaluateJavaScript("\(removeAttachment).click()")
    await pause(1)
    // Older clients cannot vouch for other sessions after any interaction.
    let flag = try! await second.evaluateJavaScript("\(miniWorkbench).dataset.miniDiscardable")
    precondition(flag as? String == "true")
    try! await second.evaluateJavaScript("\(miniWorkbench).removeAttribute('data-mini-discardable')")
    app.toggleSplit()
    app.trimHiddenPages()
    await pane.waitForEvictions()
    precondition(pane.web === second)
    try! await second.evaluateJavaScript("\(miniWorkbench).setAttribute('data-mini-discardable', 'true')")
    app.trimHiddenPages()
    await pane.waitForEvictions()
    precondition(pane.webs.isEmpty && app.left.web === original)
    print("Hidden workbench eviction, draft protection and restore passed")
    let jar = app.hosts[1].store.httpCookieStore
    for cookie in await jar.allCookies() { await jar.deleteCookie(cookie) }
  }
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
  app.left.web!.callAsyncJavaScript(
    """
    \(loginToken).value = token
    \(loginSubmit).click()
    """, arguments: ["token": token], in: nil, in: .page)
  await pause(3)
  let found = try! await app.left.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  print("session", found as Any, app.hosts[0].summary)
  try! await app.left.web!.evaluateJavaScript("\(firstSession)?.click()")
  await capture("workbench")
  await verifyDownloads(app.left.web!, gateway: true)
  print(app.hosts[0].summary)
  precondition(found == true && app.hosts[0].summary.contains("running"))
  do {
    let macView = app.left.web!
    precondition((macView.value(forKey: "drawsBackground") as? Bool) == false)
    _ = try! await macView.evaluateJavaScript("window.__miniCacheCheck = 'mac'")
    app.status.menu!.performActionForItem(at: 1)
    await pause(2)
    let nucView = app.left.web!
    precondition(nucView !== macView)
    let isolated = try! await nucView.evaluateJavaScript("!!\(loginToken)") as? Bool
    precondition(isolated == true)
    precondition(nucView.url == app.routes.nuc)
    // Switching back to an already-visited host must reuse its WKWebView without reloading.
    app.status.menu!.performActionForItem(at: 0)
    precondition(app.left.web === macView && macView.isHidden == false && nucView.isHidden == true)
    let kept = try! await macView.evaluateJavaScript("window.__miniCacheCheck") as? String
    precondition(kept == "mac")
    app.status.menu!.performActionForItem(at: 1)
    precondition(app.left.web === nucView && nucView.isHidden == false && macView.isHidden == true)
  }
  app.status.menu!.performActionForItem(at: 2)
  await capture("go-rich-2")
  precondition(app.left.web?.url == app.routes.goRich)
  let third = try! await app.left.web!.evaluateJavaScript("!!\(loginToken)") as? Bool
  precondition(third == true)
  app.toggleSplit()
  app.right!.show(0)
  await pause(2)
  precondition(app.right?.web != nil)
  app.left.show(2)
  app.signOut()
  await waitFor(gatewaySignOut, in: app.left.web!)
  precondition((app.left.web?.value(forKey: "drawsBackground") as? Bool) == true)
  precondition(app.hosts[0].summary.contains("running"))
  try! await app.left.web!.evaluateJavaScript("\(gatewaySignOut).click()")
  await pause(2)
  precondition(app.hosts[0].summary == "Sign in")
  precondition(!app.isSplit && app.right?.webs.isEmpty == true)
  precondition(app.left.webs[0] == nil && app.left.webs[1] == nil)
  app.show(0)
  await pause(3)
  precondition(app.hosts[0].summary.contains("running"))
  precondition(app.left.webs[2] == nil)
  let expired = app.routes.directory.deletingLastPathComponent().appendingPathComponent("expired")
  try! Data().write(to: expired)
  app.hosts[0].syncCookies()
  await pause(2)
  precondition(app.hosts[0].summary == "Sign in")
  app.left.web!.reload()
  await pause(3)
  precondition(app.hosts[0].summary.contains("running"))
  // Open a second host before closing so we prove closing releases all cached WebViews.
  app.status.menu!.performActionForItem(at: 1)
  await pause(2)
  app.toggleSplit()
  await pause(2)
  let released = {
    [weak first = app.left.webs[0], weak second = app.left.webs[1], weak other = app.right?.web] in
    first == nil && second == nil && other == nil
  }
  app.close()
  precondition(app.left.web == nil && app.left.webs.isEmpty)
  print("closed", Date())
  await pause(45)
  precondition(released())
  app.status.menu!.performActionForItem(at: 0)
  await pause(3)
  let restored = try! await app.left.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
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
  precondition(app.left.web != nil)
  app.close()
  await pause(30)
  fatalError("Menu handoff failed")
}

@MainActor
func smokeStandby(_ app: App) async {
  try? await Task.sleep(for: .seconds(3))
  precondition(app.left.web == nil && app.hosts[0].isLocal)
  precondition(app.hosts[0].summary.contains("running"))
  app.status.menu!.performActionForItem(at: 0)
  try? await Task.sleep(for: .seconds(5))
  let found = try! await app.left.web!.evaluateJavaScript("!!\(firstSession)") as? Bool
  precondition(found == true)
  try! Data().write(to: app.routes.directory.appendingPathComponent("standby-passed"))
  NSApp.terminate(nil)
}

import AppKit
import UserNotifications
import WebKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate {
  let routes = Routes.current
  private let gateway = BrowserSession()
  private lazy var sessions = GatewaySessions.live(routes)
  lazy var hosts: [Host] = {
    return [
      Host("MacBook", routes.mac, gateway: gateway),
      Host("peng-nuc", routes.nuc, gateway: gateway),
      Host("Go Rich 2", routes.goRich, gateway: gateway),
    ]
  }()
  private var routing: Task<Void, Never>?
  private var ready = false
  private var standby: Task<Void, Never>?
  private var asleep = false
  lazy var window: NSWindow = {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1150, height: 760),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    window.center()
    window.minSize = NSSize(width: 650, height: 460)
    window.isReleasedWhenClosed = false
    window.delegate = self
    if !routes.verifying { window.setFrameAutosaveName("Workbench") }
    return window
  }()
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  var index = 0
  var web: WKWebView?
  var retry: Task<Void, Never>?
  var labels: [NSMenuItem] = []
  private weak var summaryLabel: NSTextField?
  let defaults = UserDefaults.standard

  func applicationDidFinishLaunching(_ notification: Notification) {
    let menu = NSMenu()
    status.menu = menu
    for (i, host) in hosts.enumerated() {
      let item = menu.addItem(
        withTitle: host.name, action: #selector(choose), keyEquivalent: String(i + 1))
      item.tag = i
      labels.append(item)
      host.summaryChanged = { [weak self] summary in
        guard let self else { return }
        item.title = "\(self.hosts[i].name)    \(summary)"
        if self.index == i { self.summaryLabel?.stringValue = summary }
        self.updateIcon()
        NSApp.mainMenu?.items.first?.submenu?.items[i].title = item.title
      }
    }
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Notify when attention is needed", action: #selector(alerts), keyEquivalent: ""
    )
    .state = defaults.bool(forKey: "alerts") ? .on : .off
    menu.addItem(withTitle: "Reconnect", action: #selector(reload), keyEquivalent: "r")
    menu.addItem(
      withTitle: "Sign Out of Splash Gateway…", action: #selector(signOut), keyEquivalent: "")
    menu.addItem(withTitle: "Close Window", action: #selector(close), keyEquivalent: "w")
    menu.addItem(
      withTitle: "Quit Splash Mini", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    for item in menu.items where item.action != #selector(NSApplication.terminate) {
      item.target = self
    }
    let bar = NSMenu()
    bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = menu.copy() as? NSMenu
    for (copy, original) in zip(bar.items[0].submenu!.items, menu.items) {
      copy.target = original.target
    }
    let edit = NSMenu(title: "Edit")
    bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
    for (name, key) in [
      ("Undo", "z"), ("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a"),
    ] {
      edit.addItem(
        withTitle: name, action: Selector(name.prefix(1).lowercased() + name.dropFirst() + ":"),
        keyEquivalent: key)
    }
    NSApp.mainMenu = bar
    for host in hosts { host.summaryChanged?(host.summary) }
    let saved = defaults.integer(forKey: "host")
    index = !routes.verifying && hosts.indices.contains(saved) ? saved : 0
    Task {
      if let state = StandbyState.current, state.counts.count == hosts.count {
        let cookies = sessions.savedCookies()
        let local = state.local ? await routes.local() : nil
        for (i, host) in hosts.enumerated() {
          host.monitor(cookies, local: i == 0 ? local : nil, previous: state.counts[i])
        }
        asleep = true
        ready = true
        #if SMOKE
          await smokeStandby(self)
        #endif
      } else {
        await startBrowser(index)
        #if SMOKE
          await smoke(self)
        #endif
      }
    }
  }

  private func startBrowser(_ selection: Int, logout: Bool = false) async {
    await sessions.restore(into: gateway.store.httpCookieStore)
    await hosts[0].connect(await routes.local())
    for host in hosts.dropFirst() { await host.connect() }
    ready = true
    show(selection)
    if logout { signOut() }
  }

  private func wake(_ selection: Int, logout: Bool = false) {
    asleep = false
    ready = false
    Task { await startBrowser(selection, logout: logout) }
  }

  func updateIcon() {
    let waiting = hosts.reduce(0) { $0 + $1.waiting }
    status.button?.image = NSImage(
      systemSymbolName: waiting > 0 ? "bell.badge.fill" : "drop.fill",
      accessibilityDescription: "Splash Mini")
    status.button?.title = waiting > 0 ? " \(waiting)" : ""
    status.button?.toolTip = labels.map(\.title).joined(separator: "\n")
  }

  @objc func alerts(_ sender: NSMenuItem) {
    Task {
      let enable = !defaults.bool(forKey: "alerts")
      var allowed = false
      if enable {
        allowed =
          (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
          == true
      }
      defaults.set(allowed, forKey: "alerts")
      for menu in [status.menu, NSApp.mainMenu?.items.first?.submenu] {
        menu?.item(withTitle: sender.title)?.state = allowed ? .on : .off
      }
    }
  }

  @objc func choose(_ sender: NSMenuItem) { show(sender.tag) }
  @objc func signOut() {
    guard ready, !routes.verifying else { return }
    if asleep {
      wake(index, logout: true)
      return
    }
    show(hosts[index].isLocal ? 1 : index)
    retry?.cancel()
    web?.load(URLRequest(url: routes.gateway.appendingPathComponent("oidc/logout")))
  }

  @objc func close() { if web != nil { window.performClose(nil) } }
  @objc func reload() {
    guard ready else { return }
    if asleep {
      wake(index)
      return
    }
    guard index == 0 else {
      loadPage()
      return
    }
    routeMac()
  }

  private func routeMac(fallback: Bool = false) {
    retry?.cancel()
    routing?.cancel()
    routing = Task {
      let local = fallback ? nil : await routes.local()
      guard !Task.isCancelled, index == 0 else { return }
      dispose()
      await hosts[0].connect(local)
      guard !Task.isCancelled, index == 0 else { return }
      show(0)
    }
  }

  private func loadPage() {
    guard let web else {
      show(index)
      return
    }
    retry?.cancel()
    window.title = "Splash Mini — " + hosts[index].name
    web.load(URLRequest(url: hosts[index].url))
  }

  @objc private func switchHost(_ sender: NSSegmentedControl) {
    show(sender.selectedSegment)
  }

  private func makeHeader() -> NSView {
    let host = hosts[index]
    let picker = NSSegmentedControl(
      labels: hosts.map(\.name), trackingMode: .selectOne,
      target: self, action: #selector(switchHost))
    picker.selectedSegment = index
    picker.setAccessibilityLabel("Server")
    let icon = NSImageView(
      image: NSImage(
        systemSymbolName: host.isLocal ? "laptopcomputer" : "network",
        accessibilityDescription: nil)!)
    icon.contentTintColor = .secondaryLabelColor
    let route = NSTextField(labelWithString: host.routeLabel)
    route.textColor = .secondaryLabelColor
    let summary = NSTextField(labelWithString: host.summary)
    summary.textColor = .secondaryLabelColor
    summary.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    summaryLabel = summary
    let reconnect = NSButton(
      image: NSImage(
        systemSymbolName: "arrow.clockwise",
        accessibilityDescription: "Reconnect")!, target: self, action: #selector(reload))
    reconnect.isBordered = false
    reconnect.toolTip = "Reconnect (⌘R)"
    let row = NSStackView(views: [picker, icon, route, NSView(), summary, reconnect])
    row.spacing = 14
    row.setCustomSpacing(5, after: icon)
    row.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    row.heightAnchor.constraint(equalToConstant: 44).isActive = true
    return row
  }

  func show(_ i: Int) {
    guard ready else { return }
    standby?.cancel()
    if asleep {
      wake(i)
      return
    }
    if i != index { routing?.cancel() }
    if web == nil || i != index {
      dispose()
      index = i
      if !routes.verifying { defaults.set(i, forKey: "host") }
      let config = WKWebViewConfiguration()
      config.websiteDataStore = hosts[i].store
      let browser = WKWebView(frame: .zero, configuration: config)
      browser.navigationDelegate = self
      web = browser
      let header = makeHeader()
      let content = NSView(frame: window.contentView!.bounds)
      window.contentView = content
      for view in [header, browser] as [NSView] {
        view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(view)
        view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
        view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
      }
      NSLayoutConstraint.activate([
        header.topAnchor.constraint(equalTo: content.topAnchor),
        browser.topAnchor.constraint(equalTo: header.bottomAnchor),
        browser.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      ])
      loadPage()
    }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func dispose() {
    retry?.cancel()
    if web != nil && !hosts[index].isLocal { sessions.scheduleSave() }
    web?.navigationDelegate = nil
    web?.stopLoading()
    web?.removeFromSuperview()
    web = nil
    window.contentView?.subviews.forEach { $0.removeFromSuperview() }
  }

  func windowWillClose(_ notification: Notification) {
    routing?.cancel()
    dispose()
    standby?.cancel()
    standby = Task {
      do {
        try await Task.sleep(for: .seconds(10))
        guard web == nil, !Task.isCancelled else { return }
        // Never discard a temporary login or a cookie not recoverable from Keychain.
        let current = await gateway.store.httpCookieStore.allCookies()
        let saved = sessions.savedCookies()
        guard sessions.available, StandbyState.canRestore(current, from: saved), !Task.isCancelled
        else { return }
        let state = StandbyState(local: hosts[0].isLocal, counts: hosts.map(\.previous))
        let next = try await state.launch()
        guard next.processIdentifier != getpid() else { return }
        if !Task.isCancelled && web == nil && !next.isTerminated && next.isFinishedLaunching {
          NSApp.terminate(nil)
        } else {
          next.terminate()
        }
      } catch is CancellationError {
      } catch {
        NSLog("Keeping the current menu process: %@", error.localizedDescription)
      }
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show(index)
    return true
  }

  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = action.request.url else {
      decisionHandler(.cancel)
      return
    }
    let host = hosts[index]
    func matches(_ base: URL) -> Bool {
      url.scheme == base.scheme && url.host == base.host && url.port == base.port
        && url.user == nil && url.password == nil
    }
    let remote = !host.isLocal && !routes.verifying
    let main = action.targetFrame?.isMainFrame == true
    // Web OIDC returns to the host picker. Mini already has a selection.
    if remote && main && matches(routes.gateway) && url.path == "/" {
      decisionHandler(.cancel)
      loadPage()
    } else if matches(host.url) || (remote && main && matches(routes.issuer)) {
      decisionHandler(.allow)
    } else {
      decisionHandler(.cancel)
      if action.navigationType == .linkActivated && ["http", "https"].contains(url.scheme) {
        NSWorkspace.shared.open(url)
      }
    }
  }

  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    // Cancelling the gateway landing page is an intentional policy change.
    let failure = error as NSError
    if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
    if failure.domain == "WebKitErrorDomain" && failure.code == 102 { return }
    if hosts[index].isLocal {
      routeMac(fallback: true)
    } else {
      reconnect()
    }
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    retry?.cancel()
    window.title = "Splash Mini — " + hosts[index].name
    if !hosts[index].isLocal { sessions.scheduleSave() }
    for host in hosts where host.isLocal == hosts[index].isLocal { host.syncCookies() }
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reconnect() }
  func reconnect() {
    window.title = "Splash Mini — \(hosts[index].name) offline · Retrying in 10 seconds"
    retry?.cancel()
    retry = Task {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled { reload() }
    }
  }
}

MainActor.assumeIsolated {
  let application = NSApplication.shared
  let delegate = App()
  application.delegate = delegate
  withExtendedLifetime(delegate) { application.run() }
}

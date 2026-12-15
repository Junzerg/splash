import AppKit
import UserNotifications
import WebKit

@MainActor
private final class StageView: NSView {
  static let color = NSColor(
    srgbRed: 10.0 / 255.0, green: 10.0 / 255.0, blue: 11.0 / 255.0, alpha: 1)

  override var wantsUpdateLayer: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func updateLayer() {
    layer?.backgroundColor = Self.color.cgColor
  }
}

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
  var webs: [Int: WKWebView] = [:]
  var web: WKWebView? { webs[index] }
  private var retries: [Int: Task<Void, Never>] = [:]
  private var offline: Set<Int> = []
  var labels: [NSMenuItem] = []
  private weak var stage: StageView?
  private weak var hostPicker: NSSegmentedControl?
  private weak var routeIcon: NSImageView?
  private weak var routeLabel: NSTextField?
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
    let editItems: [(String, Selector, String, NSEvent.ModifierFlags)] = [
      ("Undo", Selector(("undo:")), "z", .command),
      ("Redo", Selector(("redo:")), "z", [.command, .shift]),
      ("Cut", #selector(NSText.cut(_:)), "x", .command),
      ("Copy", #selector(NSText.copy(_:)), "c", .command),
      ("Paste", #selector(NSText.paste(_:)), "v", .command),
      ("Select All", #selector(NSResponder.selectAll(_:)), "a", .command),
    ]
    for (name, action, key, modifiers) in editItems {
      let item = edit.addItem(withTitle: name, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = modifiers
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
    let target = hosts[index].isLocal ? 1 : index
    show(target)
    retries[target]?.cancel()
    retries.removeValue(forKey: target)
    offline.remove(target)
    webs[target]?.load(URLRequest(url: routes.gateway.appendingPathComponent("oidc/logout")))
  }

  @objc func close() { if !webs.isEmpty { window.performClose(nil) } }
  @objc func reload() {
    guard ready else { return }
    if asleep {
      wake(index)
      return
    }
    reloadHost(index)
  }

  private func reloadHost(_ i: Int) {
    guard hosts.indices.contains(i) else { return }
    if i == 0 {
      routeMac()
    } else {
      loadPage(for: i)
    }
  }

  private func routeMac(fallback: Bool = false) {
    retries[0]?.cancel()
    retries.removeValue(forKey: 0)
    offline.remove(0)
    routing?.cancel()
    routing = Task {
      let local = fallback ? nil : await routes.local()
      guard !Task.isCancelled, index == 0 else { return }
      dispose(0)
      await hosts[0].connect(local)
      guard !Task.isCancelled, index == 0 else { return }
      show(0)
    }
  }

  private func loadPage(for i: Int) {
    guard let view = webs[i] else {
      if i == index { show(i) }
      return
    }
    retries[i]?.cancel()
    retries.removeValue(forKey: i)
    offline.remove(i)
    view.setValue(false, forKey: "drawsBackground")
    view.underPageBackgroundColor = StageView.color
    if i == index { updateChrome() }
    view.load(URLRequest(url: hosts[i].url))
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
    hostPicker = picker
    let icon = NSImageView(
      image: NSImage(
        systemSymbolName: host.isLocal ? "laptopcomputer" : "network",
        accessibilityDescription: nil)!)
    icon.contentTintColor = .secondaryLabelColor
    routeIcon = icon
    let route = NSTextField(labelWithString: host.routeLabel)
    route.textColor = .secondaryLabelColor
    routeLabel = route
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

  private func ensureWindowChrome() {
    guard stage == nil else { return }
    let header = makeHeader()
    let container = StageView(frame: .zero)
    let content = NSView(frame: window.contentView?.bounds ?? .zero)
    window.contentView = content
    for view in [header, container] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(view)
      view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
      view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: content.topAnchor),
      container.topAnchor.constraint(equalTo: header.bottomAnchor),
      container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    stage = container
  }

  private func updateChrome() {
    let host = hosts[index]
    hostPicker?.selectedSegment = index
    routeIcon?.image = NSImage(
      systemSymbolName: host.isLocal ? "laptopcomputer" : "network",
      accessibilityDescription: nil)
    routeLabel?.stringValue = host.routeLabel
    summaryLabel?.stringValue = host.summary
    window.title =
      offline.contains(index)
      ? "Splash Mini — \(host.name) offline · Retrying in 10 seconds"
      : "Splash Mini — \(host.name)"
  }

  private func makeWebView(for i: Int) -> WKWebView {
    ensureWindowChrome()
    let config = WKWebViewConfiguration()
    config.websiteDataStore = hosts[i].store
    let browser = WKWebView(frame: .zero, configuration: config)
    browser.navigationDelegate = self
    browser.setValue(false, forKey: "drawsBackground")
    browser.underPageBackgroundColor = StageView.color
    browser.translatesAutoresizingMaskIntoConstraints = false
    if let stage {
      stage.addSubview(browser)
      NSLayoutConstraint.activate([
        browser.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
        browser.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
        browser.topAnchor.constraint(equalTo: stage.topAnchor),
        browser.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
      ])
    }
    webs[i] = browser
    return browser
  }

  private func hostIndex(for view: WKWebView) -> Int? {
    webs.first { $0.value === view }?.key
  }

  private func sameOrigin(_ url: URL, _ base: URL) -> Bool {
    url.scheme == base.scheme && url.host == base.host && url.port == base.port
      && url.user == nil && url.password == nil
  }

  private func isHostPage(_ url: URL?, for host: Host) -> Bool {
    guard let url, sameOrigin(url, host.url) else { return false }
    if url.path.hasPrefix("/oidc/") { return false }
    let basePath = host.url.path(percentEncoded: false)
    return url.path(percentEncoded: false).hasPrefix(basePath)
  }

  private func isTemporaryAuthPage(_ view: WKWebView) -> Bool {
    guard let url = view.url else { return false }
    if sameOrigin(url, routes.gateway) && url.path.hasPrefix("/oidc/") { return true }
    return sameOrigin(url, routes.issuer)
  }

  private func updateBackground(for view: WKWebView, host: Host) {
    let transparent = isHostPage(view.url, for: host)
    view.setValue(!transparent, forKey: "drawsBackground")
    view.underPageBackgroundColor = transparent ? StageView.color : nil
  }

  func show(_ i: Int) {
    guard ready, hosts.indices.contains(i) else { return }
    standby?.cancel()
    if asleep {
      wake(i)
      return
    }
    let previous = index
    if i != previous {
      routing?.cancel()
      if let current = webs[previous] {
        if isTemporaryAuthPage(current) {
          dispose(previous)
        } else if !hosts[previous].isLocal {
          sessions.scheduleSave()
        }
      }
      index = i
      if !routes.verifying { defaults.set(i, forKey: "host") }
    }
    ensureWindowChrome()
    let created: Bool
    let active: WKWebView
    if let existing = webs[i] {
      active = existing
      created = false
    } else {
      active = makeWebView(for: i)
      created = true
    }
    for (hostIndex, view) in webs {
      view.isHidden = hostIndex != i
    }
    updateChrome()
    if created { loadPage(for: i) }
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(active)
    NSApp.activate(ignoringOtherApps: true)
  }

  func dispose(_ i: Int) {
    retries[i]?.cancel()
    retries.removeValue(forKey: i)
    offline.remove(i)
    guard let view = webs.removeValue(forKey: i) else { return }
    if !hosts[i].isLocal { sessions.scheduleSave() }
    view.navigationDelegate = nil
    view.stopLoading()
    view.removeFromSuperview()
  }

  func dispose() {
    for retry in retries.values { retry.cancel() }
    retries.removeAll()
    offline.removeAll()
    if webs.keys.contains(where: { !hosts[$0].isLocal }) { sessions.scheduleSave() }
    for view in webs.values {
      view.navigationDelegate = nil
      view.stopLoading()
      view.removeFromSuperview()
    }
    webs.removeAll()
    stage = nil
    hostPicker = nil
    routeIcon = nil
    routeLabel = nil
    summaryLabel = nil
    window.contentView?.subviews.forEach { $0.removeFromSuperview() }
  }

  func windowWillClose(_ notification: Notification) {
    routing?.cancel()
    dispose()
    standby?.cancel()
    standby = Task {
      do {
        try await Task.sleep(for: .seconds(10))
        guard webs.isEmpty, !Task.isCancelled else { return }
        // Never discard a temporary login or a cookie not recoverable from Keychain.
        let current = await gateway.store.httpCookieStore.allCookies()
        let saved = sessions.savedCookies()
        guard sessions.available, StandbyState.canRestore(current, from: saved), !Task.isCancelled
        else { return }
        let state = StandbyState(local: hosts[0].isLocal, counts: hosts.map(\.previous))
        let next = try await state.launch()
        guard next.processIdentifier != getpid() else { return }
        if !Task.isCancelled && webs.isEmpty && !next.isTerminated && next.isFinishedLaunching {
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
    guard let url = action.request.url, let hostIndex = hostIndex(for: view) else {
      decisionHandler(.cancel)
      return
    }
    let host = hosts[hostIndex]
    let remote = !host.isLocal && !routes.verifying
    let main = action.targetFrame?.isMainFrame == true
    // Web OIDC returns to the host picker. Mini already has a selection.
    if remote && main && sameOrigin(url, routes.gateway) && url.path == "/" {
      decisionHandler(.cancel)
      loadPage(for: hostIndex)
    } else if sameOrigin(url, host.url) || (remote && main && sameOrigin(url, routes.issuer)) {
      decisionHandler(.allow)
    } else {
      decisionHandler(.cancel)
      if action.navigationType == .linkActivated && ["http", "https"].contains(url.scheme) {
        NSWorkspace.shared.open(url)
      }
    }
  }

  func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
    guard let hostIndex = hostIndex(for: view) else { return }
    updateBackground(for: view, host: hosts[hostIndex])
  }

  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    guard let hostIndex = hostIndex(for: view) else { return }
    // Cancelling the gateway landing page is an intentional policy change.
    let failure = error as NSError
    if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
    if failure.domain == "WebKitErrorDomain" && failure.code == 102 { return }
    if hostIndex == 0 && hosts[0].isLocal {
      routeMac(fallback: true)
    } else {
      reconnect(hostIndex)
    }
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    guard let hostIndex = hostIndex(for: view) else { return }
    let host = hosts[hostIndex]
    retries[hostIndex]?.cancel()
    retries.removeValue(forKey: hostIndex)
    offline.remove(hostIndex)
    updateBackground(for: view, host: host)
    if hostIndex == index { updateChrome() }
    if !host.isLocal {
      sessions.scheduleSave()
      if view.url?.path == "/oidc/logout" {
        let gatewayHost = routes.gateway.host
        Task {
          let cookies = await gateway.store.httpCookieStore.allCookies()
          let signedIn = cookies.contains {
            $0.name == Host.gatewayCookie && $0.domain == gatewayHost && $0.path == "/"
              && ($0.expiresDate ?? .distantFuture) > Date()
          }
          if !signedIn {
            for other in Array(self.webs.keys)
            where other != hostIndex && !self.hosts[other].isLocal {
              self.dispose(other)
            }
          }
        }
      }
    }
    for candidate in hosts where candidate.isLocal == host.isLocal { candidate.syncCookies() }
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard let hostIndex = hostIndex(for: webView) else { return }
    if hostIndex == index {
      reconnect(hostIndex)
    } else {
      dispose(hostIndex)
    }
  }
  func reconnect(_ i: Int) {
    offline.insert(i)
    if i == index { updateChrome() }
    retries[i]?.cancel()
    retries[i] = Task {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled, webs[i] != nil { reloadHost(i) }
    }
  }
}

MainActor.assumeIsolated {
  let application = NSApplication.shared
  let delegate = App()
  application.delegate = delegate
  withExtendedLifetime(delegate) { application.run() }
}

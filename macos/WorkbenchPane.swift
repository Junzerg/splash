import AppKit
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
final class WorkbenchPane: NSViewController, WKNavigationDelegate, WKUIDelegate {
  private unowned let app: App
  private var hosts: [Host] { app.hosts }
  private var routes: Routes { app.routes }
  private var sessions: GatewaySessions { app.sessions }
  var index = 0
  private(set) var webs: [Int: WKWebView] = [:]
  var web: WKWebView? { webs[index] }
  private var eviction: [Int: Task<Void, Never>] = [:]
  private var savedFragments: [Int: String] = [:]
  private var retries: [Int: Task<Void, Never>] = [:]
  private var offline: Set<Int> = []
  weak var splitButton: NSButton?
  private weak var stage: StageView?
  private weak var hostPicker: NSSegmentedControl?
  private weak var routeIcon: NSImageView?
  private weak var routeLabel: NSTextField?
  private weak var summaryLabel: NSTextField?

  init(app: App) {
    self.app = app
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  func logout(_ target: Int) {
    retries.removeValue(forKey: target)?.cancel()
    offline.remove(target)
    webs[target]?.load(URLRequest(url: routes.gateway.appendingPathComponent("oidc/logout")))
  }

  @objc func reload() { reloadHost(index) }

  private func reloadHost(_ i: Int) {
    if i == 0 { app.routeMac(from: self) } else { loadPage(for: i) }
  }

  func loadPage(for i: Int) {
    guard let view = webs[i] else {
      if i == index { display(i) }
      return
    }
    retries[i]?.cancel()
    retries.removeValue(forKey: i)
    offline.remove(i)
    view.setValue(false, forKey: "drawsBackground")
    view.underPageBackgroundColor = StageView.color
    if i == index { updateChrome() }
    var url = hosts[i].url
    // Keep the current conversation on reconnect. A new right-hand
    // workbench starts in the session picker, including on compact layouts.
    if let saved = savedFragments.removeValue(forKey: i) {
      url = URL(string: "#" + saved, relativeTo: url)?.absoluteURL ?? url
    } else if isHostPage(view.url, for: hosts[i]), let fragment = view.url?.fragment,
      fragment.hasPrefix("/session/")
    {
      url = URL(string: "#" + fragment, relativeTo: url)?.absoluteURL ?? url
    } else if self !== app.left {
      url = URL(string: "#/library", relativeTo: url)!.absoluteURL
    }
    view.load(URLRequest(url: url))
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
    row.setVisibilityPriority(.detachOnlyIfNecessary, for: summary)
    if self === app.left {
      let button = NSButton(
        image: NSImage(
          systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Split Right")!,
        target: app, action: #selector(App.toggleSplit))
      button.isBordered = false
      button.toolTip = "Split Right (⌘\\)"
      row.addArrangedSubview(button)
      splitButton = button
    }
    row.spacing = 14
    row.setCustomSpacing(5, after: icon)
    row.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    row.heightAnchor.constraint(equalToConstant: 44).isActive = true
    return row
  }

  override func loadView() {
    let header = makeHeader()
    let container = StageView(frame: .zero)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 700))
    view = content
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

  func updateChrome() {
    let host = hosts[index]
    hostPicker?.selectedSegment = index
    routeIcon?.image = NSImage(
      systemSymbolName: host.isLocal ? "laptopcomputer" : "network",
      accessibilityDescription: nil)
    routeLabel?.stringValue = host.routeLabel
    summaryLabel?.stringValue = host.summary
    app.updateTitle()
  }

  var titleText: String {
    hosts[index].name + (offline.contains(index) ? " offline · Retrying in 10 seconds" : "")
  }

  private func makeWebView(for i: Int) {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = hosts[i].store
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.userContentController.addUserScript(Self.trackInteraction)
    if i == 0, hosts[i].isLocal, !routes.verifying {
      let notes = LocalMemos(local: hosts[i].url, store: app.gateway.store.httpCookieStore, gateway: routes.gateway)
      config.userContentController.addScriptMessageHandler(notes, contentWorld: .page, name: "splashMemos")
    }
    let browser = WKWebView(frame: .zero, configuration: config)
    browser.navigationDelegate = self
    browser.uiDelegate = self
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
    display(i)
    app.window.makeFirstResponder(web)
  }

  func display(_ i: Int) {
    eviction.removeValue(forKey: i)?.cancel()
    let previous = index
    if i != previous {
      if let current = webs[previous] {
        if isTemporaryAuthPage(current) {
          dispose(previous)
        } else if !hosts[previous].isLocal {
          sessions.scheduleSave()
        }
      }
      index = i
      if self === app.left && !routes.verifying { app.defaults.set(i, forKey: "host") }
    }
    let created = webs[i] == nil
    if created { makeWebView(for: i) }
    for (hostIndex, view) in webs {
      view.isHidden = hostIndex != i
    }
    updateChrome()
    if created { loadPage(for: i) }
    scheduleHiddenPages()
  }

  // Older hosts cannot report off-screen drafts. Only discard a pristine
  // document in that case (e.g. the initial right-hand session picker).
  private static let trackInteraction = WKUserScript(
    source: """
      (() => {
        let untouched = true;
        for (const kind of ['pointerdown', 'click', 'keydown', 'input', 'change', 'paste', 'drop']) {
          window.addEventListener(kind, () => { untouched = false }, { capture: true, once: true });
        }
        window.canDiscard = () => {
          const page = document.querySelector('.workbench[data-ready="true"]');
          if (!page || document.querySelector('[role="dialog"], dialog[open]')) return false;
          const safe = page.dataset.miniDiscardable;
          return safe === undefined ? untouched : safe === 'true';
        };
      })();
      """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

  private func hidden(_ i: Int) -> Bool {
    i != index || (self === app.right && !app.isSplit)
  }

  func scheduleHiddenPages(after delay: Duration? = nil) {
    for i in webs.keys where hidden(i) {
      // Switching between other hosts must not extend this page's lifetime.
      if delay == nil && eviction[i] != nil { continue }
      scheduleEviction(i, after: delay ?? .seconds(300))
    }
  }

  private func scheduleEviction(_ i: Int, after delay: Duration) {
    eviction[i]?.cancel()
    eviction[i] = Task { [weak self] in
      if delay != .zero { try? await Task.sleep(for: delay) }
      guard !Task.isCancelled else { return }
      await self?.releaseIfIdle(i)
    }
  }

  private func releaseIfIdle(_ i: Int) async {
    guard hidden(i), let view = webs[i] else { eviction[i] = nil; return }
    // A download or a pressure event during navigation shouldn't strand
    // a hidden page. Don't periodically wake pages known to have drafts.
    if view.isLoading || app.downloads.isBusy || app.window.attachedSheet != nil {
      scheduleEviction(i, after: .seconds(60))
      return
    }
    defer {
      if !Task.isCancelled { eviction[i] = nil }
    }
    guard let url = view.url, isHostPage(url, for: hosts[i]) else { return }
    let safe = try? await view.evaluateJavaScript("window.canDiscard()", contentWorld: .defaultClient)
    // A host may have been shown, replaced or signed out during the probe.
    guard !Task.isCancelled, safe as? Bool == true, hidden(i), webs[i] === view,
      !view.isLoading, view.url == url, !app.downloads.isBusy, app.window.attachedSheet == nil
    else { return }
    dispose(i)
    savedFragments[i] = url.fragment(percentEncoded: true) ?? ""
  }

  #if SMOKE
    func waitForEvictions() async {
      for task in Array(eviction.values) { await task.value }
    }
  #endif

  func dispose(_ i: Int) {
    eviction.removeValue(forKey: i)?.cancel()
    savedFragments[i] = nil
    retries[i]?.cancel()
    retries.removeValue(forKey: i)
    offline.remove(i)
    guard let view = webs.removeValue(forKey: i) else { return }
    if !hosts[i].isLocal { sessions.scheduleSave() }
    view.navigationDelegate = nil
    view.uiDelegate = nil
    view.stopLoading()
    view.removeFromSuperview()
  }

  func dispose() {
    for i in Array(webs.keys) { dispose(i) }
    savedFragments.removeAll()
  }

  #if SMOKE
    var fixtureAttachments: [URL]?
  #endif

  // Without this delegate WebKit cancels file inputs on macOS.
  func webView(
    _ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
    initiatedByFrame frame: WKFrameInfo
  ) async -> [URL]? {
    guard frame.isMainFrame, view === web, !hidden(index),
      isHostPage(view.url, for: hosts[index]), let window = view.window,
      window.attachedSheet == nil, let page = view.url
    else { return nil }

    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    #if SMOKE
      if let fixtureAttachments { return fixtureAttachments }
      panel.directoryURL = app.routes.directory.appendingPathComponent("Uploads")
    #endif
    guard await panel.beginSheetModal(for: window) == .OK,
      view === web, view.url == page, !hidden(index)
    else { return nil }
    return panel.urls
  }

  // The web client opens external conversation links with window.open.
  // Mini has no tab bar. Hand user-initiated web links to the default browser.
  func webView(
    _ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    guard action.targetFrame == nil, let i = hostIndex(for: view),
      isHostPage(view.url, for: hosts[i]), let url = action.request.url,
      ["http", "https"].contains(url.scheme), action.request.httpMethod == "GET"
    else { return nil }
    if sameOrigin(url, hosts[i].url)
      && (url.path.hasSuffix("/__workspace/download")
        || url.path.contains("/__attachments/") || url.path == "/download/Splash-Mini.dmg")
    {
      view.load(action.request)
    } else {
      NSWorkspace.shared.open(url)
    }
    return nil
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
    } else if action.shouldPerformDownload
      && (sameOrigin(url, host.url)
        || (url.scheme == "blob" && isHostPage(view.url, for: host)))
    {
      decisionHandler(.download)
    } else if action.targetFrame == nil && ["http", "https"].contains(url.scheme) {
      // Dispatch new-window interactions to the UI delegate.
      decisionHandler(.allow)
    } else if sameOrigin(url, host.url) || (remote && main && sameOrigin(url, routes.issuer)) {
      decisionHandler(.allow)
    } else {
      decisionHandler(.cancel)
      if action.navigationType == .linkActivated && ["http", "https"].contains(url.scheme) {
        NSWorkspace.shared.open(url)
      }
    }
  }

  func webView(
    _ view: WKWebView, decidePolicyFor navigation: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    guard let i = hostIndex(for: view), let url = navigation.response.url,
      sameOrigin(url, hosts[i].url)
    else {
      decisionHandler(.allow)
      return
    }
    let disposition = (navigation.response as? HTTPURLResponse)?
      .value(forHTTPHeaderField: "Content-Disposition")?.lowercased()
    decisionHandler(
      disposition?.hasPrefix("attachment") == true || !navigation.canShowMIMEType
        ? .download : .allow)
  }

  func webView(
    _ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload
  ) {
    download.delegate = app.downloads
  }

  func webView(
    _ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
  ) {
    download.delegate = app.downloads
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
      app.routeMac(from: self, fallback: true)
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
          let cookies = await app.gateway.store.httpCookieStore.allCookies()
          let signedIn = cookies.contains {
            $0.name == Host.gatewayCookie && $0.domain == gatewayHost && $0.path == "/"
              && ($0.expiresDate ?? .distantFuture) > Date()
          }
          if !signedIn {
            app.clearGatewayViews(except: view)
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
  private func reconnect(_ i: Int) {
    offline.insert(i)
    if i == index { updateChrome() }
    retries[i]?.cancel()
    retries[i] = Task {
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled, webs[i] != nil { reloadHost(i) }
    }
  }
}

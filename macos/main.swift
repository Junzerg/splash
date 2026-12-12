import Combine
import SwiftUI
import UserNotifications
import WebKit

struct Header: View {
  @ObservedObject var host: Host
  let select: (Int) -> Void
  let reload: () -> Void
  var body: some View {
    HStack(spacing: 14) {
      Picker("Server", selection: Binding(get: { host.name == "MacBook" ? 0 : 1 }, set: select)) {
        Label("MacBook", systemImage: "laptopcomputer").tag(0)
        Label("peng-nuc", systemImage: "server.rack").tag(1)
      }.labelsHidden().pickerStyle(.segmented).fixedSize()
      Label(host.routeLabel, systemImage: host.isLocal ? "laptopcomputer" : "network")
        .foregroundStyle(.secondary)
      Spacer()
      Text(host.summary).foregroundStyle(.secondary).monospacedDigit()
      Button(action: reload) { Image(systemName: "arrow.clockwise") }
        .buttonStyle(.borderless).help("Reconnect (⌘R)")
    }.padding(.horizontal, 16).frame(height: 44)
  }
}

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate {
  let routes = Routes.current
  lazy var hosts: [Host] = {
    let gateway = WKWebsiteDataStore.nonPersistent()
    return [
      Host("MacBook", routes.mac, gateway: gateway),
      Host("peng-nuc", routes.nuc, gateway: gateway),
    ]
  }()
  private var routing: Task<Void, Never>?
  private var ready = false
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1150, height: 760),
    styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  var index = 0
  var web: WKWebView?
  var retry: Task<Void, Never>?
  var labels: [NSMenuItem] = []
  var observers = Set<AnyCancellable>()
  let defaults = UserDefaults.standard

  func applicationDidFinishLaunching(_ notification: Notification) {
    window.center()
    window.minSize = NSSize(width: 650, height: 460)
    window.isReleasedWhenClosed = false
    window.delegate = self
    if !routes.verifying { window.setFrameAutosaveName("Workbench") }
    let menu = NSMenu()
    status.menu = menu
    for (i, host) in hosts.enumerated() {
      let item = menu.addItem(
        withTitle: host.name, action: #selector(choose), keyEquivalent: String(i + 1))
      item.tag = i
      labels.append(item)
      host.$summary.receive(on: RunLoop.main).sink { [weak self] summary in
        item.title = "\(host.name)    \(summary)"
        self?.updateIcon()
        NSApp.mainMenu?.items.first?.submenu?.items[i].title = item.title
      }.store(in: &observers)
    }
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Notify when attention is needed", action: #selector(alerts), keyEquivalent: ""
    )
    .state = defaults.bool(forKey: "alerts") ? .on : .off
    menu.addItem(withTitle: "Reconnect", action: #selector(reload), keyEquivalent: "r")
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
    Task {
      if !routes.verifying { for host in hosts { await host.restore() } }
      let local = await routes.local()
      await hosts[0].connect(local)
      await hosts[1].connect()
      ready = true
      show(!routes.verifying && defaults.integer(forKey: "host") == 1 ? 1 : 0)
      #if SMOKE
        await smoke(self)
      #endif
    }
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
  @objc func close() { window.performClose(nil) }
  @objc func reload() {
    guard ready, index == 0 else {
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

  func show(_ i: Int) {
    guard ready else { return }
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
      let header = NSHostingView(rootView: Header(host: hosts[i], select: show, reload: reload))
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
    web?.navigationDelegate = nil
    web?.stopLoading()
    web?.removeFromSuperview()
    web = nil
    window.contentView?.subviews.forEach { $0.removeFromSuperview() }
  }

  func windowWillClose(_ notification: Notification) {
    routing?.cancel()
    dispose()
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
    let base = hosts[index].url
    if url.scheme == base.scheme && url.host == base.host && url.port == base.port {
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
    guard (error as NSError).code != NSURLErrorCancelled else { return }
    if hosts[index].isLocal {
      routeMac(fallback: true)
    } else {
      reconnect()
    }
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    let host = hosts[index]
    host.syncCookies()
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

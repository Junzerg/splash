import AppKit
import UserNotifications
import WebKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let routes = Routes.current
  let gateway = BrowserSession()
  let downloads = Downloads()
  lazy var sessions = GatewaySessions.live(routes)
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
  private let memoryPressure = DispatchSource.makeMemoryPressureSource(
    eventMask: [.warning, .critical], queue: .main)
  lazy var window: NSWindow = {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1150, height: 760),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    window.center()
    window.minSize = NSSize(width: 650, height: 460)
    window.isReleasedWhenClosed = false
    window.delegate = self
    split.splitView.isVertical = true
    split.splitView.dividerStyle = .thin
    split.addSplitViewItem(item(for: left))
    let size = window.contentLayoutRect.size
    window.contentViewController = split
    window.setContentSize(size)
    if !routes.verifying { window.setFrameAutosaveName("Workbench") }
    return window
  }()
  private var labels: [NSMenuItem] = []
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let split = NSSplitViewController()
  lazy var left = WorkbenchPane(app: self)
  private(set) var right: WorkbenchPane?
  private var panes: [WorkbenchPane] { [left] + [right].compactMap { $0 } }
  private var focused: WorkbenchPane {
    if let right, isSplit, let responder = window.firstResponder as? NSView,
      responder.isDescendant(of: right.view)
    {
      return right
    }
    return left
  }
  var isSplit: Bool { split.splitViewItems.count == 2 }
  let defaults = UserDefaults.standard

  func applicationDidFinishLaunching(_ notification: Notification) {
    memoryPressure.setEventHandler { [weak self] in
      self?.trimHiddenPages()
    }
    memoryPressure.activate()
    let menu = NSMenu()
    status.menu = menu
    let icon = NSApp.applicationIconImage.copy() as! NSImage
    icon.size = NSSize(width: 18, height: 18)
    icon.accessibilityDescription = "Splash Mini"
    status.button?.image = icon
    for (i, host) in hosts.enumerated() {
      let item = menu.addItem(
        withTitle: host.name, action: #selector(choose), keyEquivalent: String(i + 1))
      item.tag = i
      labels.append(item)
      host.summaryChanged = { [weak self] summary in
        guard let self else { return }
        item.title = "\(self.hosts[i].name)    \(summary)"
        for pane in self.panes where pane.isViewLoaded && pane.index == i { pane.updateChrome() }
        self.updateStatus()
        NSApp.mainMenu?.items.first?.submenu?.items[i].title = item.title
      }
    }
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Notify when attention is needed", action: #selector(alerts), keyEquivalent: ""
    )
    .state = defaults.bool(forKey: "alerts") ? .on : .off
    menu.addItem(withTitle: "Split Right", action: #selector(toggleSplit), keyEquivalent: "\\")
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
    left.index = !routes.verifying && hosts.indices.contains(saved) ? saved : 0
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
        await startBrowser(left.index)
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

  func updateStatus() {
    let waiting = hosts.reduce(0) { $0 + $1.waiting }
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
      wake(left.index, logout: true)
      return
    }
    let pane = focused
    let target = hosts[pane.index].isLocal ? 1 : pane.index
    hideRight()
    show(target)
    left.logout(target)
  }

  @objc func close() { if !asleep && ready && window.isVisible { window.performClose(nil) } }
  @objc func reload() {
    guard ready else { return }
    if asleep {
      wake(left.index)
      return
    }
    if left.web == nil { show(left.index) } else { focused.reload() }
  }

  private func item(for pane: WorkbenchPane) -> NSSplitViewItem {
    let item = NSSplitViewItem(viewController: pane)
    item.minimumThickness = 440
    return item
  }

  func trimHiddenPages() {
    for pane in panes { pane.scheduleHiddenPages(after: .zero) }
  }

  @objc func toggleSplit() {
    guard ready, !asleep, window.isVisible else { return }
    if isSplit {
      hideRight()
      return
    }
    let width = max(window.frame.width, 1000)
    window.minSize.width = 900
    if window.frame.width < width {
      window.setFrame(
        window.constrainFrameRect(
          NSRect(
            origin: window.frame.origin, size: NSSize(width: width, height: window.frame.height)),
          to: window.screen), display: true)
    }
    let selection = right?.index ?? left.index
    let pane = right ?? WorkbenchPane(app: self)
    right = pane
    split.addSplitViewItem(item(for: pane))
    split.view.layoutSubtreeIfNeeded()
    split.splitView.setPosition(split.view.bounds.width / 2, ofDividerAt: 0)
    pane.show(selection)
    updateSplitControls()
  }

  private func hideRight() {
    guard isSplit else { return }
    split.removeSplitViewItem(split.splitViewItems[1])
    right?.scheduleHiddenPages()
    window.minSize.width = 650
    window.makeFirstResponder(left.web)
    updateSplitControls()
  }

  private func updateSplitControls() {
    let title = isSplit ? "Hide Right Pane" : "Split Right"
    for menu in [status.menu, NSApp.mainMenu?.items.first?.submenu] {
      menu?.items.first { $0.action == #selector(toggleSplit) }?.title = title
    }
    left.splitButton?.toolTip = title + " (⌘\\)"
    left.splitButton?.setAccessibilityLabel(title)
    left.splitButton?.contentTintColor = isSplit ? .controlAccentColor : .labelColor
    updateTitle()
  }

  func updateTitle() {
    let visible = isSplit ? panes : [left]
    window.title = "Splash Mini — " + visible.map(\.titleText).joined(separator: "  |  ")
  }

  func show(_ i: Int) {
    guard ready, hosts.indices.contains(i) else { return }
    standby?.cancel()
    if asleep {
      wake(i)
      return
    }
    #if SMOKE
      if ProcessInfo.processInfo.environment["SPLASH_MINI_MATH_ONLY"] == "1" {
        window.alphaValue = 0
      }
      // QA needs a rendered window for WebKit and captures. Keep the user's
      // current app in front on launch, host changes and standby wake.
      if !window.isVisible { window.orderBack(nil) }
      focused.show(i)
    #else
      if routes.verifying {
        let hidden = ProcessInfo.processInfo.environment["SPLASH_MINI_SKIP_CAPTURE"] == "1"
        if hidden { window.alphaValue = 0 }
        window.orderBack(nil)
        focused.show(i)
        if hidden, let view = focused.web {
          Task {
            for _ in 0..<100 {
              let result = try? await view.evaluateJavaScript(
                "window.canDiscard()", contentWorld: .defaultClient)
              if result as? Bool == true {
                print("Verified Mini workbench ready")
                fflush(stdout)
                return
              }
              try? await Task.sleep(for: .milliseconds(200))
            }
          }
        }
        return
      }
      window.makeKeyAndOrderFront(nil)
      focused.show(i)
      NSApp.activate(ignoringOtherApps: true)
    #endif
  }

  func dispose() {
    routing?.cancel()
    hideRight()
    for pane in panes { pane.dispose() }
    right = nil
  }

  // Both panes use the same verified Mac route and cookie store. Only a
  // route change invalidates the other pane's cached Mac workbench.
  func routeMac(from pane: WorkbenchPane, fallback: Bool = false) {
    routing?.cancel()
    routing = Task {
      let local = fallback ? nil : await routes.local()
      guard !Task.isCancelled else { return }
      let mac = hosts[0]
      if mac.url == (local?.url ?? mac.remote) && mac.isLocal == (local != nil) {
        if let local { await mac.store.httpCookieStore.setCookie(local.cookie) }
        if !Task.isCancelled { pane.loadPage(for: 0) }
        return
      }
      await mac.connect(local)
      guard !Task.isCancelled else { return }
      for current in panes { current.dispose(0) }
      for current in panes where current.index == 0 {
        current.display(0)
      }
    }
  }

  func clearGatewayViews(except logout: WKWebView) {
    for pane in panes {
      for i in hosts.indices where !hosts[i].isLocal && pane.webs[i] !== logout {
        pane.dispose(i)
      }
    }
    hideRight()
  }

  func windowWillClose(_ notification: Notification) {
    dispose()
    standby?.cancel()
    standby = Task {
      do {
        try await Task.sleep(for: .seconds(10))
        while downloads.isBusy { try await Task.sleep(for: .seconds(1)) }
        guard left.webs.isEmpty, !Task.isCancelled else { return }
        // Never discard a temporary login or a cookie not recoverable from Keychain.
        let current = await gateway.store.httpCookieStore.allCookies()
        let saved = sessions.savedCookies()
        guard sessions.available, StandbyState.canRestore(current, from: saved), !Task.isCancelled
        else { return }
        let state = StandbyState(local: hosts[0].isLocal, counts: hosts.map(\.previous))
        let next = try await state.launch()
        guard next.processIdentifier != getpid() else { return }
        if !Task.isCancelled && left.webs.isEmpty && !next.isTerminated && next.isFinishedLaunching
        {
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
    show(focused.index)
    return true
  }

}

MainActor.assumeIsolated {
  let application = NSApplication.shared
  #if SMOKE
    if ProcessInfo.processInfo.environment["SPLASH_MINI_MATH_ONLY"] == "1" {
      application.setActivationPolicy(.accessory)
    }
  #endif
  let delegate = App()
  if delegate.routes.verifying { application.setActivationPolicy(.accessory) }
  application.delegate = delegate
  withExtendedLifetime(delegate) { application.run() }
}

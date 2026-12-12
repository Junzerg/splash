import SwiftUI
import SwiftTerm

private struct ShellRequest: Encodable {
    let kind = "terminal"
    let session: String
    let action: Action

    struct Action: Encodable {
        let kind: String
        var token: String?
        var cols, rows: Int?
        var offset: UInt64?
        var data: Data?
    }
}

private struct ShellPage: Decodable {
    let token: String
    let offset: UInt64
    let reset: Bool
    let data: Data
}

@MainActor
private final class ShellClient: ObservableObject, @preconcurrency TerminalViewDelegate {
    let terminal = TerminalView(frame: .zero, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
    @Published var ready = false
    @Published var issue: String?
    @Published var sending = false
    @Published var closing = false
    private var pending = Data()
    private var token: String?
    private var offset: UInt64 = 0
    private var size = [Int]()
    private var replaying = false
    private let session: String
    private let operations: Operations

    init(session: String, operations: Operations) {
        self.session = session
        self.operations = operations
        terminal.terminalDelegate = self
        terminal.getTerminal().setCursorStyle(.steadyBlock)
        terminal.nativeBackgroundColor = .black
        terminal.nativeForegroundColor = .white
        terminal.accessibilityIdentifier = "ios-terminal-view"
    }

    private func request(_ action: ShellRequest.Action) async throws -> Data {
        let envelope = ShellRequest(session: session, action: action)
        return try await operations.perform(JSONEncoder().encode(envelope), false)
    }

    private var dimensions: [Int] {
        let screen = terminal.getTerminal()
        return [min(max(2, screen.cols), 500), min(max(2, screen.rows), 300)]
    }

    func connect() async {
        ready = false
        issue = nil
        // Wait for the sheet's actual width before resizing a shared shell.
        while terminal.bounds.width < 10 && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        var retries = 0
        while !Task.isCancelled && !closing {
            do {
                let current = dimensions
                let action: ShellRequest.Action
                if let token {
                    if size != current {
                        _ = try await request(.init(kind: "resize", token: token, cols: current[0], rows: current[1]))
                        try Task.checkCancellation()
                        size = current
                    }
                    action = .init(kind: "read", token: token, offset: offset)
                } else {
                    size = current
                    action = .init(kind: "open", cols: current[0], rows: current[1])
                }
                let page = try JSONDecoder().decode(ShellPage.self, from: try await request(action))
                try Task.checkCancellation()
                guard !closing, issue == nil else { return }
                token = page.token
                offset = page.offset
                replaying = page.reset
                if page.reset {
                    terminal.getTerminal().resetToInitialState()
                    terminal.getTerminal().setCursorStyle(.steadyBlock)
                }
                if !page.data.isEmpty { terminal.feed(byteArray: Array(page.data)[...]) }
                replaying = false
                retries = 0
                if !ready { ready = true }
                try await Task.sleep(for: .milliseconds(page.data.isEmpty ? 800 : 110))
            } catch {
                guard !Task.isCancelled && !closing else { return }
                ready = false
                if error is URLError, token != nil, retries < 3 {
                    retries += 1
                    try? await Task.sleep(for: .seconds(retries))
                    continue
                }
                issue = error.localizedDescription
                return
            }
        }
    }

    func detach() {
        ready = false
        pending.removeAll()
        _ = terminal.resignFirstResponder()
    }

    func reattach() {
        token = nil
        offset = 0
        issue = nil
    }

    func close() async -> Bool {
        guard let token, !sending else { return false }
        closing = true
        detach()
        do {
            _ = try await request(.init(kind: "close", token: token))
            return true
        } catch {
            issue = error.localizedDescription
            closing = false
            return false
        }
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard !replaying, ready, let token, !closing, issue == nil else { return }
        pending.append(contentsOf: data)
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            while ready && self.token == token && !pending.isEmpty {
                let chunk = Data(pending.prefix(32768))
                pending.removeFirst(chunk.count)
                do {
                    _ = try await request(.init(kind: "write", token: token, data: chunk))
                } catch {
                    // Never replay shell input after an ambiguous delivery.
                    detach()
                    issue = "Input may not have arrived. Check the shell before trying again. " + error.localizedDescription
                    return
                }
            }
        }
    }

    // The read loop coalesces transient keyboard sizes. Remote control sequences
    // cannot open links, read the clipboard or replace its contents.
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

private struct TerminalSurface: UIViewRepresentable {
    let view: TerminalView
    func makeUIView(context: Context) -> TerminalView { view }
    func updateUIView(_ uiView: TerminalView, context: Context) {}
    static func dismantleUIView(_ uiView: TerminalView, coordinator: ()) {
        uiView.terminalDelegate = nil
        uiView.updateUiClosed()
    }
}

struct ShellView: View {
    @StateObject private var client: ShellClient
    let host: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var attempt = 0
    @State private var confirm = false
    @State private var text: String?

    init(session: String, host: String, operations: Operations) {
        self.host = host
        _client = StateObject(wrappedValue: ShellClient(session: session, operations: operations))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let issue = client.issue {
                    Text(issue).font(.callout).padding(8)
                    Button("Reconnect") { client.reattach(); attempt += 1 }.padding(.bottom)
                        .disabled(client.sending)
                } else if !client.ready {
                    ProgressView().padding(8)
                }
                TerminalSurface(view: client.terminal).padding(.horizontal, 8).background(.black)
                    .allowsHitTesting(client.ready)
                HStack {
                    Button("Interrupt", systemImage: "stop.circle") {
                        client.send(source: client.terminal, data: [3])
                    }
                    Spacer()
                    Button("Read output", systemImage: "text.alignleft") {
                        _ = client.terminal.resignFirstResponder()
                        let bytes = client.terminal.getTerminal().getBufferAsData()
                        text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    }.accessibilityIdentifier("ios-terminal-output")
                }.font(.subheadline).padding().disabled(!client.ready)
            }
            .navigationTitle(host).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(client.sending || client.closing)
                        .accessibilityIdentifier("ios-terminal-done")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("End shell", systemImage: "power", role: .destructive) { confirm = true }
                        .disabled(!client.ready || client.sending).accessibilityIdentifier("ios-terminal-end")
                }
            }
            .confirmationDialog("End this session’s shared shell?", isPresented: $confirm, titleVisibility: .visible) {
                Button("End shell", role: .destructive) {
                    Task { if await client.close() { dismiss() } }
                }.accessibilityIdentifier("ios-terminal-confirm")
            } message: { Text("This stops shell processes for every connected client. Done leaves them running.") }
            .sheet(isPresented: Binding(get: { text != nil }, set: { if !$0 { text = nil } })) {
                NavigationStack {
                    ScrollView { Text(text ?? "").font(.footnote.monospaced()).textSelection(.enabled).padding() }
                        .navigationTitle("Terminal output").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Done") { text = nil }.accessibilityIdentifier("ios-terminal-output-done") }
                }
            }
        }
        .interactiveDismissDisabled(client.sending || client.closing)
        .task(id: phase == .active ? attempt : -1) {
            if phase == .active { await client.connect() } else { client.detach() }
        }
        .onDisappear { client.detach() }
    }
}

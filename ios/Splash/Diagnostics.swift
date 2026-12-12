import SwiftUI

struct ProtocolLog: View {
    private struct Line: Decodable, Identifiable, Equatable {
        let id, dir, kind, method: String
        let at: Double
        let number, code: Int64?
        let update: String?

        var title: String {
            [method.isEmpty ? kind.capitalized : method, update].compactMap { $0 }.joined(separator: " · ")
        }
        var summary: String {
            [dir, kind, title, number.map { "#\($0)" }, code.map { "Error \($0)" }]
                .compactMap { $0 }.joined(separator: " ")
        }
    }

    private struct Page: Decodable {
        let rows: [Line]
        let cursor: String?
        let reset: Bool
    }

    let session: String
    let operations: Operations
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var lines: [Line] = []
    @State private var cursor: String?
    @State private var issue: String?
    @State private var filter = ""
    @State private var follow = true
    @State private var ready = false

    var body: some View {
        let shown = (filter.isEmpty ? lines : lines.filter { $0.summary.localizedCaseInsensitiveContains(filter) }).suffix(2000)
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    TextField("Filter protocol events", text: $filter)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("ios-rpc-filter")
                    Text("\(shown.count)/\(lines.count)").font(.caption.monospacedDigit())
                }.padding(.horizontal)
                Toggle("Follow latest", isOn: $follow).padding(.horizontal)
                    .accessibilityIdentifier("ios-rpc-follow")
                if let issue { Text(issue).foregroundStyle(.red).font(.caption) }
                ScrollViewReader { proxy in
                    List {
                        Section {
                            ForEach(shown) { line in
                                DisclosureGroup {
                                    LabeledContent("Direction", value: line.dir == "out" ? "To agent" : "From agent")
                                    LabeledContent("Event", value: line.kind)
                                    if let number = line.number { LabeledContent("Request ID", value: String(number)) }
                                    if let code = line.code { LabeledContent("Error code", value: String(code)) }
                                    Button("Copy summary", systemImage: "doc.on.doc") {
                                        UIPasteboard.general.string = line.summary
                                    }.accessibilityIdentifier("ios-rpc-copy")
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Image(systemName: line.dir == "out" ? "arrow.up.right" : "arrow.down.left")
                                            Text(Date(timeIntervalSince1970: line.at), format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                                            Text(line.kind)
                                            if let number = line.number { Text("#\(number)") }
                                        }.foregroundStyle(line.kind == "error" ? Color.red : Color.secondary)
                                        Text(line.title).font(.subheadline.monospaced())
                                    }
                                }.font(.caption).accessibilityIdentifier("ios-rpc-row").id(line.id)
                            }
                        } header: {
                            Text("Protocol metadata only. Message contents and credentials are omitted.")
                                .textCase(nil)
                        }
                    }
                    .onChange(of: follow ? shown.last?.id : nil, initial: true) {
                        if follow, let last = shown.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                    .overlay {
                        if !ready && issue == nil { ProgressView() }
                        else if shown.isEmpty {
                            Text(lines.isEmpty ? "No traffic yet" : "No matching events").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Agent protocol").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.accessibilityIdentifier("ios-rpc-done") }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do {
                    let page: Page = try await operations.read(.init(kind: "diagnostics", session: session, cursor: cursor))
                    try Task.checkCancellation()
                    if page.reset && !lines.isEmpty { lines.removeAll() }
                    if !page.rows.isEmpty {
                        lines.append(contentsOf: page.rows)
                        if lines.count > 5000 { lines.removeFirst(lines.count - 5000) }
                    }
                    let advanced = page.cursor != cursor
                    cursor = page.cursor
                    ready = true
                    issue = nil
                    if advanced { continue }
                } catch {
                    guard !Task.isCancelled else { return }
                    issue = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(issue == nil ? 2 : 6))
            }
        }
    }
}

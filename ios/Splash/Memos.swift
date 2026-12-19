import SwiftUI

struct MemoSheet: Identifiable {
    let id = UUID()
    let text: String?
}

private struct Memo: Decodable, Identifiable {
    let id, content, visibility: String
    let updated: String?
    let tags: [String]
}

private struct MemoRequest: Encodable {
    let action: String
    var search, cursor, id, content, previous, visibility: String?
    var confirmed: Bool?
}

struct MemoClient {
    let base: URL
    let session: String

    fileprivate func send(_ body: MemoRequest) async throws -> Data {
        let origin = base.deletingLastPathComponent().deletingLastPathComponent()
        var request = operationRequest(base.appending(path: "__mobile/v1/auth/memos"),
                                       try JSONEncoder().encode(body))
        request.timeoutInterval = 20
        request.setValue(String(origin.absoluteString.dropLast()), forHTTPHeaderField: "Origin")
        request.setValue(session, forHTTPHeaderField: "X-Splash-Gateway-Session")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let client = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401: throw ConnectionError.sessionExpired
        case 403: throw ConnectionError.messageRejected("Memos is not linked to this account.")
        case 404: throw ConnectionError.messageRejected("This gateway does not support mobile Memos yet.")
        case 409: throw ConnectionError.messageRejected("This memo changed. Copy your draft and refresh before editing.")
        case 413: throw ConnectionError.messageRejected("This memo is too long.")
        case 424: throw ConnectionError.messageRejected("The gateway needs a valid Memos access token.")
        default: throw ConnectionError.messageRejected("Memos is unavailable. Refresh to check the latest changes.")
        }
    }
}

struct MemosView: View {
    private struct Page: Decodable {
        let items: [Memo]
        let next: String?
    }

    let client: MemoClient
    let initial: String?
    let quote: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Memo] = []
    @State private var next: String?
    @State private var query = ""
    @State private var loadedQuery = ""
    @State private var editing = false
    @State private var original: Memo?
    @State private var text = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var confirmEdit = false
    @State private var confirmDelete = false
    @State private var confirmDiscard = false

    private func edit(_ item: Memo?, content: String = "") {
        original = item
        text = item?.content ?? content
        issue = nil
        editing = true
    }

    private func load(more: Bool = false) async {
        guard !busy else { return }
        let search = query
        busy = true
        defer { busy = false }
        do {
            let data = try await client.send(.init(action: "list", search: search, cursor: more ? next : nil))
            let page = try JSONDecoder().decode(Page.self, from: data)
            var seen = Set<String>()
            items = ((more ? items : []) + page.items).filter { seen.insert($0.id).inserted }
            next = page.next
            loadedQuery = search
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func save(delete: Bool = false, confirmed: Bool = false) {
        guard !busy else { return }
        busy = true
        let body = MemoRequest(action: delete ? "delete" : original == nil ? "create" : "edit",
                               id: original?.id, content: delete ? nil : text, previous: original?.content,
                               visibility: original?.visibility, confirmed: confirmed)
        Task {
            do {
                _ = try await client.send(body)
                busy = false
                if initial != nil { dismiss(); return }
                editing = false
                query = ""
                items = []
                next = nil
                await load()
            } catch {
                busy = false
                issue = error.localizedDescription
            }
        }
    }

    private func closeEditor() {
        if initial != nil { dismiss() } else { editing = false; issue = nil }
    }

    var body: some View {
        NavigationStack {
            Group {
                if editing { editor } else { library }
            }
            .disabled(busy)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editing ? "Cancel" : "Done") {
                        if !editing { dismiss() }
                        else if text != (original?.content ?? initial ?? "") { confirmDiscard = true }
                        else { closeEditor() }
                    }.disabled(busy)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if busy { ProgressView() }
                    else if editing {
                        Button("Save") {
                            if let original, original.visibility != "PRIVATE" { confirmEdit = true }
                            else { save() }
                        }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == original?.content)
                            .accessibilityIdentifier("ios-memo-save")
                    } else {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                        Button("New memo", systemImage: "square.and.pencil") { edit(nil) }
                            .accessibilityIdentifier("ios-memo-new")
                    }
                }
            }
            .alert("Discard changes?", isPresented: $confirmDiscard) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard", role: .destructive) { closeEditor() }
            }
        }
        .interactiveDismissDisabled(busy || editing)
        .task {
            if let initial { edit(nil, content: initial) } else { await load() }
        }
    }

    private var library: some View {
        List {
            if let issue { Text(issue).foregroundStyle(.red) }
            if !busy && items.isEmpty && issue == nil {
                ContentUnavailableView(loadedQuery.isEmpty ? "No memos" : "No results", systemImage: "note.text")
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(item.visibility.capitalized, systemImage: item.visibility == "PRIVATE" ? "lock" : "person.2")
                        Spacer()
                        if let stamp = item.updated, let date = try? Date(stamp, strategy: .iso8601) {
                            Text(date, style: .date)
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                    Button { edit(item) } label: {
                        Text(item.content).lineLimit(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("ios-memo-item")
                    HStack {
                        Button("Edit", systemImage: "pencil") { edit(item) }
                        Spacer()
                        Button("Quote in chat", systemImage: "text.quote") {
                            quote(item.content.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"))
                        }.accessibilityIdentifier("ios-memo-quote")
                    }.buttonStyle(.borderless).font(.subheadline)
                }.padding(.vertical, 4).listRowBackground(Color("WorkspaceSurface"))
            }
            if let next, !next.isEmpty, loadedQuery == query {
                Button("More") { Task { await load(more: true) } }
            }
        }
        .scrollContentBackground(.hidden).background(Color("WorkspaceBackground"))
        .navigationTitle("Memos")
        .searchable(text: $query, prompt: "Search text or #tag")
        .onSubmit(of: .search) { Task { await load() } }
        .onChange(of: query) { _, value in
            if value.isEmpty && !loadedQuery.isEmpty { Task { await load() } }
        }
        .refreshable { await load() }
    }

    private var editor: some View {
        Form {
            if let issue { Text(issue).foregroundStyle(.red) }
            Section {
                TextEditor(text: $text).frame(minHeight: 180).accessibilityIdentifier("ios-memo-content")
            } header: { Text(original?.visibility ?? "Private") }
            footer: { Text("Use #tags to organize your memo.") }
            if original != nil {
                Button("Delete memo", role: .destructive) { confirmDelete = true }
                    .accessibilityIdentifier("ios-memo-delete")
            }
        }
        .navigationTitle(original == nil ? "New memo" : "Edit memo")
        .alert("Save changes to this \(original?.visibility.lowercased() ?? "") memo?", isPresented: $confirmEdit) {
            Button("Cancel", role: .cancel) {}
            Button("Save changes") { save(confirmed: true) }
        }
        .alert("Permanently delete this memo?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { save(delete: true) }
        }
    }
}

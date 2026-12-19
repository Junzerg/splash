import SwiftUI

func operationRequest(_ url: URL, _ body: Data) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 205)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    return request
}

func operationResult(_ data: Data, _ status: Int?) throws -> Data {
    if status != 200 { try checkPromptReply(data, status: status) }
    return data
}

struct RemoteHistory: Codable {
    let session_id: String
    let cwd: String
    let title, updated_at, metadata_json: String?
    let additional_directories: [String]?
}

struct OperationBody: Encodable {
    let kind: String
    var project, session, agent, path, title, isolation, cursor, token: String?
    var item: RemoteHistory?
    var option, value, request, answer, queue_item: String?
    struct QueueChange: Encodable {
        let kind: String
        var item, token, text: String?
        var remove_attachments: [String]?
    }
    var action: QueueChange?
    var host: String?
    var finished, pending: Bool?
    var command, objective: String?
    struct GoalCondition: Encodable { let goal: SessionGoal? }
    var expected: GoalCondition?
    var refresh, enabled: Bool?
    var args, method, expected_version: String?
    var sessions: [String]?
    var query, native_id: String?
    var additional_directories: [String]?
}

@MainActor
struct Operations {
    let workspaceWatch, diagnostics, terminal: Bool
    let perform: (Data, Bool) async throws -> Data
    let download: (RemoteFile) async throws -> LocalCopy

    func read<T: Decodable>(_ body: OperationBody) async throws -> T {
        let data = try await perform(JSONEncoder().encode(body), false)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func write(_ body: OperationBody) async throws {
        _ = try await perform(JSONEncoder().encode(body), false)
    }
}

struct StartSession: View {
    struct Agent: Decodable, Identifiable {
        let id, name: String
    }
    struct Page: Decodable {
        let sessions: [RemoteHistory]
        let next_cursor: String?
    }
    struct Preview: Decodable {
        let title, token, cwd: String
        let entries: [ConversationEntry]
    }
    struct Imported: Decodable {
        let project: String
        let session: ProjectSession
    }
    private struct Catalog: Decodable { let agents: [HostAgent] }
    @State private var statuses: [HostAgent] = []
    @State private var unavailable = false
    let project: ProjectList.Project
    let agentManagement: Bool
    let preferences: Bool
    let extraFolders: Bool
    @State private var folders = ""
    private var directories: [String]? {
        guard extraFolders else { return nil }
        var seen: Set<String> = []
        return folders.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    let operations: Operations
    let open: (ProjectSession) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var agents: [Agent]?
    @State private var agent = ""
    @State private var worktree = false
    @State private var history: [RemoteHistory]?
    @State private var cursor: String?
    @State private var preview: Preview?
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                if let issue { Text(issue).foregroundStyle(.red) }
                if let preview {
                    Section(preview.title) {
                        Text(preview.cwd).font(.caption)
                        ForEach(preview.entries.indices, id: \.self) { index in
                            let entry = preview.entries[index]
                            if ["user", "agent"].contains(entry.kind), let text = entry.text {
                                Text(text).font(entry.kind == "user" ? .headline : .body)
                            }
                        }
                    }
                    Button("Restore session") {
                        run {
                            let result: Imported = try await operations.read(.init(kind: "import", token: preview.token))
                            guard result.project == project.id else {
                                throw ConnectionError.messageRejected("Restored in a different project. Return to Projects to open it.")
                            }
                            open(result.session)
                        }
                    }
                    .accessibilityIdentifier("ios-history-restore")
                    Button("Back to history") { self.preview = nil }
                } else if let agents {
                    if agents.isEmpty {
                        ContentUnavailableView("No available agents", systemImage: "person.crop.circle.badge.exclamationmark")
                    } else {
                        Section(project.name) {
                            Picker("Agent", selection: $agent) {
                                ForEach(agents) { Text($0.name).tag($0.id) }
                            }.accessibilityIdentifier("ios-agent-picker").onChange(of: agent) { history = nil; cursor = nil }
                            if let status = statuses.first(where: { $0.id == agent }) {
                                Text([status.version, status.state].compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("ios-agent-readiness")
                            }
                            if project.is_git == true { Toggle("New Git worktree", isOn: $worktree) }
                            if extraFolders {
                                DisclosureGroup("Workspace folders") {
                                    TextField("Absolute paths, one per line", text: $folders, axis: .vertical)
                                        .lineLimit(2...6).autocorrectionDisabled().textInputAutocapitalization(.never)
                                        .accessibilityIdentifier("ios-extra-folders")
                                    Text("These host folders are restored on reconnect. The agent must support extra folders.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Button("Start session") {
                                run {
                                    let created: ProjectSession = try await operations.read(.init(kind: "create", project: project.id, agent: agent, isolation: worktree ? "worktree" : "in_place", additional_directories: directories))
                                    open(created)
                                }
                            }.accessibilityIdentifier("ios-start-session")
                        }
                        Section("Agent history") {
                            if let history {
                                if history.isEmpty { Text("No history in this project") }
                                ForEach(history, id: \.session_id) { item in
                                    Button(item.title ?? item.session_id) {
                                        run { preview = try await operations.read(.init(kind: "preview", agent: agent, item: item)) }
                                    }.accessibilityIdentifier("ios-history-item")
                                }
                            }
                            if history == nil || cursor != nil {
                                Button(history == nil ? "Find sessions" : "Load more") {
                                    run {
                                        let page: Page = try await operations.read(.init(kind: "history", project: project.id, agent: agent, cursor: cursor))
                                        history = (history ?? []) + page.sessions
                                        cursor = page.next_cursor
                                    }
                                }.accessibilityIdentifier("ios-find-sessions")
                            }
                        }
                    }
                }
                if agentManagement && preview == nil {
                    Section {
                        Button("Check installed agents", systemImage: "arrow.clockwise") { loadAgents(refresh: true) }
                            .accessibilityIdentifier("ios-start-refresh")
                        let other = statuses.filter { status in agents?.contains(where: { $0.id == status.id }) == false }
                        if !other.isEmpty {
                            DisclosureGroup("Unavailable agents", isExpanded: $unavailable) {
                                ForEach(other) { item in
                                    LabeledContent(item.name, value: item.state)
                                }
                            }.accessibilityIdentifier("ios-start-unavailable")
                        }
                    }
                } else if agents == nil && issue != nil {
                    Button("Retry") { loadAgents(refresh: false) }
                }
                if busy { ProgressView() }
            }
            .disabled(busy)
            .navigationTitle("New session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .onAppear { if agents == nil { loadAgents(refresh: false) } }
        }
    }

    private func loadAgents(refresh: Bool) {
        run {
            // The host remains authoritative for which agents can start.
            if agentManagement {
                let catalog: Catalog = try await operations.read(.init(kind: "agent_catalog", refresh: refresh))
                statuses = catalog.agents
            }
            let list: [Agent] = try await operations.read(.init(kind: "agents"))
            if agents == nil {
                var prefs: [String: String] = [:]
                if preferences { prefs = try await operations.read(.init(kind: "preferences")) }
                agent = prefs["default_agent"] ?? "claude"
                worktree = preferences && project.is_git == true && prefs["default_isolation"] != "in_place"
            }
            if !list.contains(where: { $0.id == agent }) { agent = list.first?.id ?? "" }
            agents = list
            if list.isEmpty { unavailable = true }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do { try await operation() } catch { issue = error.localizedDescription }
        }
    }
}

struct AddHostProject: View {
    private struct Listing: Decodable {
        let path: String
        let parent: String?
        let folders: [String]
        let truncated: Bool
    }
    let host: String
    let browse: Bool
    let operations: Operations
    let added: (ProjectList.Project) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var listing: Listing?
    @State private var busy = false
    @State private var error: String?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section(host) {
                    TextField("Folder on host", text: $path, axis: .vertical)
                        .accessibilityIdentifier("ios-project-folder")
                        .focused($editing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if browse {
                        Button(path.isEmpty ? "Browse home folder" : "Browse folder") { open(path) }
                            .accessibilityIdentifier("ios-folder-open")
                    }
                }
                if busy { ProgressView() }
                if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                if let listing, listing.path == path {
                    Section("On this host") {
                        if let parent = listing.parent {
                            Button("Parent folder", systemImage: "arrow.up") { open(parent) }
                        }
                        ForEach(listing.folders, id: \.self) { child in
                            Button {
                                open(child)
                            } label: {
                                let name = child.dropFirst(listing.path.count).drop(while: { $0 == "/" || $0 == "\\" })
                                Label(String(name), systemImage: "folder").foregroundStyle(.primary)
                            }
                        }
                        if listing.truncated { Text("Showing 1,000 folders. Enter a path to open another folder.") }
                        if listing.folders.isEmpty { Text("No subfolders").foregroundStyle(.secondary) }
                    }
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Add project").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        busy = true
                        editing = false
                        Task {
                            do {
                                let project: ProjectList.Project = try await operations.read(.init(kind: "add", path: path))
                                await added(project)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }.disabled(busy || path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("ios-folder-add")
                }
            }
        }.interactiveDismissDisabled(busy)
    }

    private func open(_ folder: String) {
        editing = false
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let result: Listing = try await operations.read(.init(kind: "folders", path: folder))
                listing = result
                path = result.path
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct SessionManagement {
    let project: String
    let archive: Bool
    let navigate: (String?, Bool) async throws -> Void
}

struct ManageSession: View {
    private struct Details: Decodable {
        struct Parent: Decodable { let id, title: String }
        struct Support: Decodable { let load, resume, fork: Bool }
        let session: ProjectSession
        let directory: String
        let folders: [String]?
        let native_id, updated_at, synced_version: String?
        let synced: Double?
        let deleted, owns_worktree: Bool
        let local_bytes: Int64?
        let parent: Parent?
        let capabilities: Support?
        var disconnected: Bool { ["exited", "error"].contains(session.status) }
    }
    private struct Result: Decodable {
        let details: Details?
        let child: ProjectSession?
        let removed, dirty: Bool?
    }
    private enum Removal: String, Identifiable {
        case archive = "Archive session"
        case local = "Remove local copy"
        case dirty = "Discard changes and delete"
        var id: String { rawValue }
    }
    let session: ProjectSession
    let host: String
    let context: SessionManagement
    let operations: Operations
    @Environment(\.dismiss) private var dismiss
    @State private var details: Details?
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @State private var confirmation: Removal?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(error)
                            .accessibilityIdentifier("ios-history-error")
                        Button("Reload session details") { run("inspect") }
                            .accessibilityIdentifier("ios-history-reload")
                    }
                }
                if let notice { Text(notice).foregroundStyle(.secondary) }
                if busy { ProgressView() }
                if let info = details {
                    Section(host) {
                        Text(info.session.title).font(.headline)
                        LabeledContent(info.session.agentName, value: info.session.statusLabel)
                        if let bytes = info.local_bytes {
                            LabeledContent("Splash storage", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        }
                        Text(info.directory).font(.caption).textSelection(.enabled)
                        ForEach(info.folders ?? [], id: \.self) { path in
                            Label(path, systemImage: "folder").font(.caption).textSelection(.enabled)
                        }
                        if let parent = info.parent {
                            Button("Parent · " + parent.title) { navigate(parent.id) }
                        }
                    }
                    if !info.deleted {
                        Section {
                            if info.disconnected {
                                Button("Reconnect", systemImage: "arrow.triangle.2.circlepath") { run("restart") }
                            } else if info.session.status == "starting" {
                                ProgressView("Connecting to the agent…")
                            } else if info.session.status == "idle" {
                                Button("Disconnect agent", systemImage: "bolt.slash") { run("disconnect") }
                            } else {
                                Text("Finish the current turn before disconnecting.")
                            }
                        }
                    }
                    history(info)
                    Section {
                        if context.archive && !info.deleted {
                            Button("Archive session", systemImage: "archivebox") { confirmation = .archive }
                                .accessibilityIdentifier("ios-history-archive")
                        }
                        Button(info.owns_worktree ? "Delete local session" : "Remove local copy", role: .destructive) {
                            confirmation = .local
                        }
                    } footer: {
                        if !info.disconnected { Text("Disconnect the agent before removing history.") }
                    }.disabled(!info.disconnected)
                }
            }
            .disabled(busy)
            .navigationTitle("Manage session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .primaryAction) {
                    Button("Reload", systemImage: "arrow.clockwise") { run("inspect") }.disabled(busy)
                }
            }
            .task { run("inspect") }
            .task(id: details?.session.status) {
                // Restart returns before the ACP handshake. Keep this sheet current
                // even if the conversation already observed the terminal status.
                while details?.session.status == "starting" {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard !Task.isCancelled, error == nil, confirmation == nil else { return }
                    if !busy { run("inspect") }
                }
            }
            .onChange(of: session.status) { _, current in
                if let details, details.session.status != current, confirmation == nil, !busy {
                    run("inspect")
                }
            }
            .alert(confirmation == .archive ? "Archive session?" : "Confirm removal", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), presenting: confirmation) { choice in
                Button("Cancel", role: .cancel) {}
                Button(choice.rawValue, role: .destructive) {
                    switch choice {
                    case .archive: run("archive")
                    case .local: run("remove")
                    case .dirty: run("discard")
                    }
                }
            } message: { choice in
                Text("\(session.title) · \(host)\n\n" + impact(choice))
            }
        }.interactiveDismissDisabled(busy)
    }

    private func impact(_ choice: Removal) -> String {
        switch choice {
        case .archive: details?.owns_worktree == true
            ? "Remove the clean worktree and keep the branch. The transcript moves to Archived sessions. Agent history stays intact."
            : "Move the Splash copy to Archived sessions. Project files and agent history stay intact."
        case .local: details?.owns_worktree == true
            ? "Remove this worktree and local transcript. The branch and agent history remain."
            : "Remove the Splash transcript and its attachments. Files and any saved agent history remain."
        case .dirty: "Uncommitted work in \(details?.directory ?? "this worktree") will be permanently lost."
        }
    }

    @ViewBuilder private func history(_ info: Details) -> some View {
        if info.deleted {
            Text("Agent history deleted. The local transcript is read-only.")
        } else if let id = info.native_id {
            Section("Agent history") {
                Text(id).font(.caption.monospaced()).textSelection(.enabled)
                if let date = info.synced { LabeledContent("Last sync", value: Date(timeIntervalSince1970: date).formatted()) }
                if let stamp = info.updated_at, stamp != info.synced_version {
                    LabeledContent("Agent update", value: stamp)
                }
                Button("Recheck support") { run("probe") }
                if info.capabilities?.load == true {
                    Button("Refresh history") { run("refresh") }.disabled(!info.disconnected)
                        .accessibilityIdentifier("ios-history-refresh")
                }
            }
            if info.capabilities?.fork == true {
                Section {
                    Button("Try another approach") { run("fork") }.accessibilityIdentifier("ios-history-fork")
                    Button("Fork for review") { run("fork", review: true) }
                } header: { Text("Fork session") } footer: {
                    Text(info.disconnected ? "Forks share the working folder. Review starts with an unsent draft." : "Disconnect before forking.")
                }.disabled(!info.disconnected)
            }
        }
    }

    private func navigate(_ id: String?) {
        busy = true
        Task {
            defer { busy = false }
            do { try await context.navigate(id, false); dismiss() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func run(_ command: String, review: Bool = false) {
        guard !busy else { return }
        busy = true
        error = nil
        notice = nil
        let body = OperationBody(kind: "lifecycle", project: context.project, session: session.id,
                                 command: command, native_id: details?.native_id)
        Task {
            defer { busy = false }
            do {
                let result: Result = try await operations.read(body)
                if let info = result.details {
                    details = info
                    if command == "refresh" { notice = "History refreshed." }
                    if command == "probe" { notice = "History support checked." }
                } else if result.dirty == true {
                    confirmation = .dirty
                } else if result.child != nil || result.removed == true {
                    try await context.navigate(result.child?.id, review)
                    dismiss()
                } else { throw ConnectionError.unexpectedResponse }
            } catch {
                // A peer can change the connection while this request is in flight.
                // Require a fresh inspection before offering another history action.
                details = nil
                self.error = error.localizedDescription
            }
        }
    }
}

struct ArchivedSessions: View {
    struct Page: Decodable {
        let items: [ProjectSession]
        let bytes: Int64
    }

    let project: ProjectList.Project
    let operations: Operations
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var selection: Set<String> = []
    @State private var confirming = false
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                if let issue {
                    Text(issue).foregroundStyle(.red)
                    Button("Reload") { Task { await load() } }
                } else if let page {
                    if page.items.isEmpty {
                        ContentUnavailableView("No archived sessions", systemImage: "archivebox")
                            .accessibilityIdentifier("ios-archive-empty")
                    } else {
                        Section {
                            ForEach(page.items) { item in
                                Button {
                                    if !selection.insert(item.id).inserted { selection.remove(item.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        VStack(alignment: .leading) {
                                            Text(item.title).foregroundStyle(.primary)
                                            Text(item.agentName).font(.caption).foregroundStyle(.secondary)
                                        }.foregroundStyle(Color.primary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("ios-archive-item")
                                .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
                            }
                        } header: {
                            Text(project.name + " · " + ByteCountFormatter.string(fromByteCount: page.bytes, countStyle: .file))
                        } footer: {
                            Text("Deleting local copies removes their transcripts, queues and attachment copies from this host. Agent history and project files stay intact.")
                        }
                        Button("Delete selected (\(selection.count))", role: .destructive) { confirming = true }
                            .disabled(selection.isEmpty).accessibilityIdentifier("ios-archive-delete")
                    }
                } else { ProgressView() }
            }
            .disabled(busy)
            .navigationTitle("Archived sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .primaryAction) {
                    if let page, !page.items.isEmpty {
                        Button(selection.count == page.items.count ? "Deselect all" : "Select all") {
                            selection = selection.count == page.items.count ? [] : Set(page.items.map(\.id))
                        }.disabled(busy)
                    }
                }
            }
            .alert("Permanently delete \(selection.count) local copies?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Delete local copies", role: .destructive) {
                    let ids = Array(selection)
                    Task { await load(removing: ids) }
                }
            } message: { Text("Only the selected Splash copies in \(project.name) will be deleted. This cannot be undone.") }
            .task { await load() }
        }.interactiveDismissDisabled(busy)
    }

    private func load(removing ids: [String] = []) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if !ids.isEmpty {
                try await operations.write(.init(kind: "delete_archived", project: project.id, sessions: ids))
            }
            page = try await operations.read(.init(kind: "archived", project: project.id))
            selection = []
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

import SwiftUI

struct HostAgent: Decodable, Identifiable {
    struct Probe: Decodable {
        let ok, image, audio, embedded_context, load_session: Bool
        let list_sessions, resume_session: Bool?
        let error, agent_name, agent_version: String?
        let protocol_version: Double?
        struct Login: Decodable {
            let name: String
            let description, command: String?
        }
        struct Failure: Decodable {
            let message: String
            let code: Int?
            let auth_required: Bool
        }
        let failure: Failure?
        let sign_in: [Login]?
        let options: [Controls.Option]?
        let commands: [Controls.Command]?
        let duration_ms, probed_at: Double?
        let auth_methods: [String]?
    }
    let id, name, transport, launch, auth, extra_args: String
    let installed, runner_ok, experimental: Bool
    let cli_path, version, auth_detail: String?
    let probe: Probe?
    var state: String {
        if !installed { return "Not installed" }
        if !runner_ok { return "Runner unavailable" }
        if auth == "logged_out" { return "Sign in on host" }
        if let probe { return probe.ok ? "Ready" : probe.failure?.auth_required == true ? "Sign in on host" : "Check failed" }
        return "Not checked"
    }
}

private struct AgentRelease: Decodable {
    let id, status, guide: String
    let installed_version, latest_version, method: String?
}

private struct AgentConnection: Decodable, Identifiable {
    let session: ProjectSession
    let project: String
    var id: String { session.id }
}

private struct AgentInstall: Identifiable {
    let id, name, method, version: String
    let latest: String?

    var summary: String {
        name + " · v" + version + (latest.map { " → v" + $0 } ?? "")
    }

    var source: String {
        switch method {
        case "claude_installer": "Claude Code installer"
        case "homebrew": "Homebrew"
        default: method
        }
    }
}

@MainActor
private final class AgentManager: ObservableObject {
    struct Catalog: Decodable {
        let agents: [HostAgent]
        let connections: [AgentConnection]
        let resources: Bool?
    }
    struct Upgrade: Decodable {
        let agent: HostAgent
        let update: AgentRelease?
        let failed: Bool
        let message: String?
    }
    let operations: Operations
    @Published var catalog = Catalog(agents: [], connections: [], resources: nil)
    @Published var updates: [String: AgentRelease] = [:]
    @Published var results: [String: String] = [:]
    @Published var progress: String?
    @Published var issue: String?

    init(_ operations: Operations) { self.operations = operations }
    func connections(_ id: String) -> [AgentConnection] {
        catalog.connections.filter { $0.session.agentID == id }
    }
    func target(_ agent: HostAgent) -> AgentInstall? {
        guard agent.installed, let version = agent.version, let release = updates[agent.id],
              release.installed_version == version, let method = release.method,
              release.status == "available" || method == "claude_installer" else { return nil }
        return AgentInstall(id: agent.id, name: agent.name, method: method, version: version,
                            latest: release.status == "available" ? release.latest_version : nil)
    }
    func run(_ label: String, _ job: @escaping @MainActor () async throws -> Void) {
        guard progress == nil else { return }
        progress = label
        issue = nil
        Task {
            defer { progress = nil }
            do { try await job() }
            catch { issue = error.localizedDescription }
        }
    }
    func load(refresh: Bool = false) async throws {
        catalog = try await operations.read(.init(kind: "agent_catalog", refresh: refresh))
    }
    func check(_ id: String? = nil) {
        run("Checking agents…") { [self] in
            if let id { updates[id] = nil; results[id] = nil }
            else { updates.removeAll(); results.removeAll() }
            try await load(refresh: true)
            let releases: [AgentRelease] = try await operations.read(.init(kind: "agent_check", agent: id))
            for release in releases { updates[release.id] = release }
            for agent in catalog.agents where agent.installed && agent.runner_ok && (id == nil || id == agent.id) {
                progress = "Checking " + agent.name + "…"
                do {
                    let _: HostAgent = try await operations.read(.init(kind: "agent_probe", agent: agent.id))
                } catch { results[agent.id] = error.localizedDescription }
            }
            try await load()
        }
    }
    func disconnect(_ id: String, _ ids: [String]) {
        run("Disconnecting idle sessions…") { [self] in
            do { try await operations.write(.init(kind: "agent_disconnect", agent: id, sessions: ids)) }
            catch { try? await load(); throw error }
            try await load()
        }
    }
    func install(_ batch: [AgentInstall]) {
        run("Preparing update…") { [self] in
            for item in batch { results[item.id] = "Waiting to update…" }
            for (index, item) in batch.enumerated() {
                progress = "Updating \(item.name) · \(index + 1)/\(batch.count)"
                do { try await load() }
                catch {
                    results[item.id] = "Skipped. Could not verify connected sessions. " + error.localizedDescription
                    continue
                }
                guard connections(item.id).isEmpty else {
                    results[item.id] = "Skipped because sessions are connected."
                    continue
                }
                results[item.id] = "Updating on the host…"
                do {
                    let result: Upgrade = try await operations.read(.init(kind: "agent_upgrade", agent: item.id,
                        method: item.method, expected_version: item.version))
                    updates[item.id] = result.update
                    results[item.id] = result.message ?? (result.failed ? "Update failed." : "Updated to v" + (result.agent.version ?? "unknown"))
                } catch {
                    updates[item.id] = nil
                    results[item.id] = "Check the host version before retrying. " + error.localizedDescription
                }
            }
            try await load()
        }
    }
}

struct AgentSettings: View {
    let host: String
    let open: (String, ProjectSession) -> Void
    @StateObject private var manager: AgentManager
    @State private var batch = [AgentInstall]()

    init(host: String, operations: Operations, open: @escaping (String, ProjectSession) -> Void) {
        self.host = host
        self.open = open
        _manager = StateObject(wrappedValue: AgentManager(operations))
    }

    var body: some View {
        List {
            Section(host) {
                Button("Check all agents", systemImage: "arrow.clockwise") { manager.check() }
                    .accessibilityIdentifier("ios-agents-check")
                let targets = manager.catalog.agents.compactMap { manager.target($0) }
                    .filter { manager.updates[$0.id]?.status == "available" && manager.connections($0.id).isEmpty }
                if !targets.isEmpty {
                    Button("Update available CLIs (\(targets.count))") { batch = targets }
                        .accessibilityIdentifier("ios-agents-batch")
                }
            }.disabled(manager.progress != nil)
            AgentFeedback(manager: manager)
            ForEach([true, false], id: \.self) { installed in
                Section(installed ? "Installed" : "Not installed") {
                    ForEach(manager.catalog.agents.filter { $0.installed == installed }) { agent in
                        NavigationLink {
                            AgentDetail(id: agent.id, host: host, manager: manager, open: open, arguments: agent.extra_args)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(agent.name).font(.headline)
                                Text([agent.version, agent.state].compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let update = manager.updates[agent.id], update.status == "available", let version = update.latest_version {
                                    Text("v\(version) available").foregroundStyle(.tint)
                                }
                                if let result = manager.results[agent.id] { Text(result).font(.footnote) }
                            }
                        }.accessibilityIdentifier("ios-host-agent-" + agent.id)
                    }
                }
            }
        }
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.run("Loading agents…") { try await manager.load() } }
        .confirmationDialog("Update on " + host + "?", isPresented: Binding(get: { !batch.isEmpty }, set: { if !$0 { batch = [] } }),
                            titleVisibility: .visible, presenting: batch) { selected in
            Button("Update CLIs") { manager.install(selected) }
        } message: { selected in Text(selected.map(\.summary).joined(separator: "\n")) }
    }
}

private struct AgentFeedback: View {
    @ObservedObject var manager: AgentManager
    var body: some View {
        if let progress = manager.progress {
            HStack { ProgressView(); Text(progress) }.accessibilityIdentifier("ios-agent-progress")
        }
        if let issue = manager.issue {
            Text(issue).foregroundStyle(.red)
            Button("Retry loading agents") { manager.run("Loading agents…") { try await manager.load() } }
        }
    }
}

private struct AgentDetail: View {
    let id, host: String
    @ObservedObject var manager: AgentManager
    let open: (String, ProjectSession) -> Void
    @State var arguments: String
    @State private var install: AgentInstall?
    @State private var selection = [String]()

    var body: some View {
        List {
            AgentFeedback(manager: manager)
            if let agent = manager.catalog.agents.first(where: { $0.id == id }) {
                let live = manager.connections(id)
                Section(host) {
                    LabeledContent(agent.name, value: agent.version ?? agent.state)
                    Button("Check version and connection", systemImage: "arrow.clockwise") { manager.check(id) }
                        .accessibilityIdentifier("ios-agent-check")
                    if let update = manager.updates[id] {
                        LabeledContent("Latest version", value: update.latest_version ?? "Unavailable")
                        if let target = manager.target(agent) {
                            LabeledContent("Installation", value: target.source)
                            Button(update.status == "available" ? "Update CLI" : "Check and update CLI", systemImage: "arrow.down.circle") { install = target }
                                .disabled(!live.isEmpty).accessibilityIdentifier("ios-agent-install")
                        } else if update.status == "current" { Label("Up to date", systemImage: "checkmark") }
                        else if let url = URL(string: update.guide), url.scheme == "https" { Link("Installation guide", destination: url) }
                    }
                    if let result = manager.results[id] { Text(result).textSelection(.enabled) }
                }.disabled(manager.progress != nil)
                if !live.isEmpty {
                    Section {
                        ForEach(live) { link in
                            Button { open(link.project, link.session) } label: {
                                VStack(alignment: .leading) {
                                    Text(link.session.title)
                                    Text(link.session.statusLabel).font(.caption).foregroundStyle(.secondary)
                                }
                            }.accessibilityIdentifier("ios-agent-connected")
                        }
                        if live.allSatisfy({ $0.session.status == "idle" }) {
                            Button("Disconnect idle sessions") { selection = live.map(\.id) }
                                .accessibilityIdentifier("ios-agent-disconnect")
                        }
                    } header: { Text("Connected sessions") } footer: {
                        Text("Finish busy sessions and disconnect idle sessions before updating.")
                    }.disabled(manager.progress != nil)
                }
                if manager.catalog.resources == true {
                    NavigationLink {
                        AgentResources(agent: agent, operations: manager.operations)
                    } label: {
                        Label("Skills, commands and MCP", systemImage: "books.vertical")
                    }.accessibilityIdentifier("ios-agent-resources")
                }
                Section("Connection") {
                    LabeledContent("Status", value: agent.state)
                    LabeledContent("Transport", value: agent.transport)
                    LabeledContent("Login", value: agent.auth == "ok" ? "Signed in" : agent.auth == "logged_out" ? "Signed out" : "Unknown")
                    if agent.experimental { Label("Experimental", systemImage: "flask") }
                    if let auth = agent.auth_detail { Text(auth).font(.footnote) }
                    if let probe = agent.probe {
                        if let error = probe.failure?.message ?? probe.error {
                            Text(error).foregroundStyle(.red).textSelection(.enabled)
                        }
                        if let checked = probe.probed_at {
                            LabeledContent("Last checked") { Text(Date(timeIntervalSince1970: checked), style: .relative) }
                        }
                        if let name = probe.agent_name {
                            LabeledContent("Reports as", value: [name, probe.agent_version].compactMap { $0 }.joined(separator: " "))
                        }
                        if let methods = probe.auth_methods, !methods.isEmpty {
                            LabeledContent("Authentication", value: methods.joined(separator: ", "))
                        }
                        if let duration = probe.duration_ms {
                            LabeledContent("Handshake", value: "\(Int(duration)) ms")
                        }
                        if let version = probe.protocol_version {
                            LabeledContent("Protocol", value: "ACP " + version.formatted())
                        }
                        if let methods = probe.sign_in, !methods.isEmpty {
                            DisclosureGroup("Sign-in options") {
                                ForEach(Array(methods.enumerated()), id: \.offset) { _, login in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(login.name)
                                        if let text = login.description { Text(text).font(.footnote) }
                                        if let command = login.command {
                                            Text(command).font(.footnote.monospaced()).textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                        }
                        if probe.ok {
                            if probe.agent_name == nil, let version = probe.agent_version { LabeledContent("ACP agent", value: version) }
                            ForEach(capabilities(probe), id: \.self) { Text($0) }
                            if let options = probe.options, !options.isEmpty {
                                DisclosureGroup("Configuration") {
                                    ForEach(options) { option in LabeledContent(option.name, value: option.selectedName) }
                                }
                            }
                            if let commands = probe.commands, !commands.isEmpty {
                                DisclosureGroup("Commands") {
                                    ForEach(commands, id: \.name) { command in
                                        VStack(alignment: .leading) {
                                            Text("/" + command.name).font(.body.monospaced())
                                            Text(command.description).font(.footnote)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Launch command") {
                    DisclosureGroup("Command and path") {
                        Text(agent.launch).font(.footnote.monospaced()).textSelection(.enabled)
                        if let path = agent.cli_path { Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                    TextField("Extra arguments", text: $arguments, axis: .vertical)
                        .accessibilityIdentifier("ios-agent-args")
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Save arguments") {
                        let value = arguments
                        manager.run("Saving arguments…") {
                            try await manager.operations.write(.init(kind: "agent_args", agent: id, args: value))
                            try await manager.load()
                            arguments = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }.disabled(arguments == agent.extra_args)
                    .accessibilityIdentifier("ios-agent-save-args")
                }.disabled(manager.progress != nil)
            }
        }
        .navigationTitle(manager.catalog.agents.first(where: { $0.id == id })?.name ?? "Agent")
        .confirmationDialog("Update CLI on " + host + "?", isPresented: Binding(get: { install != nil }, set: { if !$0 { install = nil } }),
                            titleVisibility: .visible, presenting: install) { item in
            Button("Update now") { manager.install([item]) }
        } message: { item in Text(item.summary + " · " + item.source) }
        .confirmationDialog("Disconnect idle sessions on " + host + "?", isPresented: Binding(get: { !selection.isEmpty }, set: { if !$0 { selection = [] } }),
                            titleVisibility: .visible, presenting: selection) { ids in
            Button("Disconnect") { manager.disconnect(id, ids) }
        }
    }

    private func capabilities(_ probe: HostAgent.Probe) -> [String] {
        [(probe.load_session, "Load history"), (probe.list_sessions == true, "Find sessions"),
         (probe.resume_session == true, "Resume"), (probe.image, "Images"), (probe.audio, "Audio"),
         (probe.embedded_context, "Embedded context")].compactMap { $0.0 ? $0.1 : nil }
    }
}

struct AttentionInbox: View {
    private struct Item: Decodable, Identifiable {
        let session: ProjectSession
        let project, kind, detail, version: String
        let native_id: String?
        let at: Double
        var id: String { session.id }
    }
    let workspace: ProjectList
    let operations: Operations
    let open: (String, ProjectSession, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var items: [Item]?
    @State private var error: String?
    @State private var notice: String?
    @State private var busy = false
    @State private var revision = 0

    var body: some View {
        NavigationStack {
            List {
                if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                if let notice { Text(notice) }
                if busy || (items == nil && error == nil) { ProgressView() }
                if let items {
                    if items.isEmpty {
                        ContentUnavailableView("Nothing needs attention", systemImage: "checkmark.circle",
                                               description: Text(workspace.host))
                    }
                    group("Waiting for you", items.filter { $0.kind == "permission" })
                    group("Needs recovery", items.filter { $0.kind == "failed" })
                    group("Ready to review", items.filter { $0.kind == "review" })
                }
            }
            .buttonStyle(.borderless)
            .disabled(busy)
            .navigationTitle("Needs attention")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .refreshable { await refresh() }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    if !busy { await refresh() }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }.interactiveDismissDisabled(busy)
    }

    @ViewBuilder private func group(_ title: String, _ entries: [Item]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { item in
                    let session = item.session
                    let name = workspace.projects.first(where: { $0.id == item.project })?.name ?? workspace.host
                    VStack(alignment: .leading, spacing: 8) {
                        Button { open(item.project, session, item.kind == "review") } label: {
                            Text(session.title).font(.headline).multilineTextAlignment(.leading)
                        }.accessibilityIdentifier("ios-inbox-" + item.kind)
                        Text(name + " · " + session.agentName + " · " + Date(timeIntervalSince1970: item.at).formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { actions(item) }.fixedSize()
                            VStack(alignment: .leading, spacing: 4) { actions(item) }
                        }.controlSize(.regular).buttonStyle(.bordered).font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ item: Item) -> some View {
        if ["error", "exited"].contains(item.session.status) {
            Button("Reconnect") { act(item, "restart") }
        }
        if item.kind != "review" { Button("Recheck") { act(item, "probe") } }
        if item.session.status != "awaiting_permission" {
            Button(item.kind == "review" ? "Mark reviewed" : "Dismiss") { act(item, "ack") }
        }
    }

    private func refresh() async {
        revision += 1
        let key = revision
        do {
            let list: [Item] = try await operations.read(.init(kind: "attention"))
            guard !Task.isCancelled, key == revision else { return }
            items = list.sorted { $0.at > $1.at }
            error = nil
        } catch { if !Task.isCancelled && key == revision { self.error = error.localizedDescription } }
    }

    private func act(_ item: Item, _ command: String) {
        guard !busy else { return }
        busy = true
        revision += 1
        error = nil
        notice = nil
        Task {
            defer { busy = false }
            let session = item.session
            do {
                switch command {
                case "restart":
                    try await operations.write(.init(kind: "lifecycle", project: item.project, session: session.id,
                                                     command: command, native_id: item.native_id))
                    open(item.project, session, false)
                case "probe":
                    let agent: HostAgent = try await operations.read(.init(kind: "agent_probe", agent: session.agentID))
                    if agent.probe?.ok == true { notice = session.agentName + " connected successfully." }
                    else { self.error = agent.probe?.failure?.message ?? agent.probe?.error ?? "Connection failed." }
                default:
                    try await operations.write(.init(kind: "acknowledge", session: session.id, value: item.version))
                    await refresh()
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct AgentResources: View {
    struct Skill: Decodable {
        let name, description, path, source: String
        let user_invocable, manual_only: Bool
    }
    struct File: Decodable {
        let name, path: String
        let project: String?
    }
    struct MCP: Decodable {
        struct Server: Decodable {
            let name, transport, target, source: String
            let enabled: Bool
            let project: String?
            let env_keys, header_keys: [String]
        }
        struct Failure: Decodable { let source, error: String }
        let servers: [Server]
        let errors: [Failure]
    }
    struct Catalog: Decodable {
        let skills: [Skill]
        let files: [File]
        let mcp: MCP
    }
    enum Page: String, CaseIterable { case skills = "Skills", commands = "Commands", mcp = "MCP" }
    let agent: HostAgent
    let operations: Operations
    @State private var catalog: Catalog?
    @State private var issue: String?
    @State private var query = ""
    @State private var page = Page.skills
    @State private var projects = false

    var body: some View {
        List {
            Picker("Show", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if let issue { Text(issue).foregroundStyle(.red) }
            if let catalog {
                switch page {
                case .skills: skills(catalog)
                case .commands: commands(catalog)
                case .mcp: servers(catalog.mcp)
                }
            } else if issue == nil { ProgressView() }
        }
        .navigationTitle(agent.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Filter " + page.rawValue)
        .onChange(of: page) { query = "" }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            catalog = try await operations.read(.init(kind: "resources", agent: agent.id))
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func matches(_ values: String...) -> Bool {
        query.isEmpty || values.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private func skills(_ catalog: Catalog) -> some View {
        let shown = catalog.skills.filter { matches($0.name, $0.description, $0.source) }
        if shown.isEmpty { Text("No matching skills").foregroundStyle(.secondary) }
        ForEach(shown, id: \.path) { skill in
            NavigationLink {
                ResourceDocument(name: skill.name, path: skill.path, operations: operations)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(skill.name).font(.headline)
                    Text(skill.description).font(.subheadline)
                    Text(skill.source).font(.caption).foregroundStyle(.secondary)
                    if skill.manual_only { Text("Manual only").font(.caption) }
                    if !skill.user_invocable { Text("Hidden from slash menu").font(.caption) }
                }
            }.accessibilityIdentifier("ios-resource-skill")
        }
    }

    @ViewBuilder private func commands(_ catalog: Catalog) -> some View {
        let reported = (agent.probe?.commands ?? []).filter { matches($0.name, $0.description) }
        let files = catalog.files.filter { matches($0.name, $0.path) }
        if files.isEmpty && reported.isEmpty { Text("No matching commands").foregroundStyle(.secondary) }
        if !reported.isEmpty {
            Section("Reported by the agent") {
                ForEach(reported, id: \.name) { command in
                    let source = catalog.files.first(where: { $0.name == command.name })?.path
                        ?? catalog.skills.first(where: { $0.name == command.name })?.path
                    NavigationLink("/" + command.name) {
                        if let source {
                            ResourceDocument(name: command.name, path: source, operations: operations)
                        } else {
                            List {
                                Text("/" + command.name).font(.headline.monospaced())
                                Text(command.description).textSelection(.enabled)
                                if let hint = command.hint { Text(hint).foregroundStyle(.secondary) }
                            }.navigationTitle("Built-in command")
                        }
                    }
                }
            }
        }
        if !files.isEmpty {
            Section("Command files") {
                ForEach(files, id: \.path) { file in
                    NavigationLink {
                        ResourceDocument(name: file.name, path: file.path, operations: operations)
                    } label: {
                        LabeledContent("/" + file.name, value: file.project ?? "Personal")
                    }.accessibilityIdentifier("ios-resource-command")
                }
            }
        }
    }

    @ViewBuilder private func servers(_ mcp: MCP) -> some View {
        let shown = mcp.servers.filter { (projects || $0.project == nil) && matches($0.name, $0.transport, $0.target, $0.project ?? "") }
        if mcp.servers.contains(where: { $0.project != nil }) { Toggle("Include project servers", isOn: $projects) }
        ForEach(mcp.errors.indices, id: \.self) { index in
            let failure = mcp.errors[index]
            Label(failure.source + "\n" + failure.error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
        }
        if shown.isEmpty { Text("No matching servers").foregroundStyle(.secondary) }
        ForEach(shown.indices, id: \.self) { index in
            let server = shown[index]
            Section(server.project ?? "Personal") {
                LabeledContent(server.name, value: server.enabled ? server.transport : "Disabled")
                Text(server.target).font(.callout.monospaced()).textSelection(.enabled)
                if !server.env_keys.isEmpty { LabeledContent("Environment", value: server.env_keys.joined(separator: ", ")) }
                if !server.header_keys.isEmpty { LabeledContent("Headers", value: server.header_keys.joined(separator: ", ")) }
                Text(server.source).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ResourceDocument: View {
    struct Document: Decodable {
        struct Field: Decodable { let key, value: String }
        let path, body: String
        let fields: [Field]
    }
    let name, path: String
    let operations: Operations
    @State private var doc: Document?
    @State private var issue: String?
    @State private var raw = false
    var body: some View {
        List {
            if let issue { Text(issue).foregroundStyle(.red) }
            if let doc {
                Text(doc.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if !doc.fields.isEmpty {
                    Section("Frontmatter") {
                        ForEach(doc.fields, id: \.key) { field in LabeledContent(field.key, value: field.value) }
                    }
                }
                Toggle("Show Markdown source", isOn: $raw)
                if raw { Text(doc.body).font(.callout.monospaced()).textSelection(.enabled) }
                else { ReplyMarkdown(source: doc.body) }
            } else if issue == nil { ProgressView() }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .task(id: path) {
            do { doc = try await operations.read(.init(kind: "document", path: path)) }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}

struct AppearancePreferences: ViewModifier {
    @Environment(\.dynamicTypeSize) private var systemSize
    @AppStorage("appearance") private var theme = "system"
    @AppStorage("textOffset") private var offset = 0
    func body(content: Content) -> some View {
        let sizes = DynamicTypeSize.allCases.sorted()
        let index = sizes.firstIndex(of: systemSize) ?? 0
        content.preferredColorScheme(theme == "system" ? nil : theme == "dark" ? .dark : .light)
            .environment(\.dynamicTypeSize, sizes[min(sizes.count - 1, max(0, index + offset))])
    }
}

struct HostPreferences: View {
    let host: String
    let operations: Operations
    let hostInfo: Bool
    @AppStorage("appearance") private var theme = "system"
    @AppStorage("textOffset") private var offset = 0
    @State private var settings: [String: String]?
    @State private var agents: [HostAgent] = []
    @State private var issue: String?
    @State private var saving = false

    var body: some View {
        Form {
            Section("On this iPhone") {
                Picker("Appearance", selection: $theme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }.pickerStyle(.segmented)
                Stepper(value: $offset, in: -3...4) {
                    LabeledContent("Text size", value: offset == 0 ? "System" : String(format: "%+d", offset))
                }.accessibilityIdentifier("ios-preference-text")
                if offset != 0 { Button("Use system text size") { offset = 0 } }
                NavigationLink("About Splash") {
                    AboutSplash(host: host, operations: hostInfo ? operations : nil)
                }.accessibilityIdentifier("ios-host-about")
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            if let values = settings {
                Section {
                    let preferred = values["default_agent"] ?? "claude"
                    Picker("Default agent", selection: preference("default_agent", preferred)) {
                        if !agents.contains(where: { $0.id == preferred }) { Text(preferred).tag(preferred) }
                        ForEach(agents) { agent in Text(agent.name).tag(agent.id) }
                    }
                    Picker("New Git sessions", selection: preference("default_isolation", "worktree")) {
                        Text("New worktree").tag("worktree")
                        Text("In place").tag("in_place")
                    }.accessibilityIdentifier("ios-preference-isolation")
                    Toggle("Background alerts on host", isOn: Binding(get: { values["notify"] != "off" },
                        set: { save("notify", $0 ? "on" : "off") }))
                } header: { Text(host) } footer: {
                    Text("These preferences are shared with other Splash clients. Manage iPhone push separately in Notifications.")
                }.disabled(saving)
                if saving { ProgressView() }
                Section("Host folders") {
                    if let dir = values["data_dir"] { LabeledContent("Splash data", value: dir) }
                    if let dir = values["worktrees_dir"] { LabeledContent("Worktrees", value: dir) }
                }.textSelection(.enabled).font(.footnote)
            } else if issue == nil { ProgressView() }
        }
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { if !saving { await load() } }
    }

    private func preference(_ name: String, _ fallback: String) -> Binding<String> {
        Binding(get: { settings?[name] ?? fallback }, set: { save(name, $0) })
    }

    private func load() async {
        do {
            let catalog: AgentManager.Catalog = try await operations.read(.init(kind: "agent_catalog", refresh: false))
            agents = catalog.agents.filter(\.installed)
            settings = try await operations.read(.init(kind: "preferences"))
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func save(_ option: String, _ value: String) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await operations.write(.init(kind: "set_preference", option: option, value: value))
                settings?[option] = value
                issue = nil
            } catch { issue = error.localizedDescription }
        }
    }
}

private struct AboutSplash: View {
    struct HostInfo: Decodable {
        let version, description, author, repository, license, host_os, host_arch, shell: String
        let home_dir: String?
    }
    let host: String
    let operations: Operations?
    @State private var info: HostInfo?
    @State private var issue: String?
    @State private var revision = 0

    var body: some View {
        List {
            Section("On this iPhone") {
                let release = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                LabeledContent("Splash", value: [release, build].compactMap { $0 }.joined(separator: " · "))
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
            }
            if let info {
                Section(host) {
                    LabeledContent("Server", value: info.version)
                    LabeledContent("Platform", value: info.host_os + " · " + info.host_arch)
                    LabeledContent("Shell", value: info.shell)
                    if let home = info.home_dir { LabeledContent("Home", value: home) }
                    Text(info.description).font(.footnote)
                    if !info.author.isEmpty { Text(info.author) }
                    LabeledContent("License", value: info.license)
                    GitHubLink(title: "Source code", url: info.repository)
                }.textSelection(.enabled)
            } else if let issue {
                Text(issue).foregroundStyle(.red)
                Button("Retry") { revision += 1 }
            } else if operations != nil { ProgressView() }
            Section("Open source licenses") {
                ForEach(["SwiftTerm", "Mermaid"], id: \.self) { library in
                    if let url = Bundle.main.url(forResource: library + "-LICENSE", withExtension: "txt"),
                       let license = try? String(contentsOf: url, encoding: .utf8) {
                        NavigationLink(library) {
                            ScrollView { Text(license).font(.footnote).textSelection(.enabled).padding() }
                                .navigationTitle(library)
                        }
                    }
                }
            }
        }
        .navigationTitle("About Splash")
        .task(id: revision) {
            issue = nil
            do { info = try await operations?.read(.init(kind: "host_info")) }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}

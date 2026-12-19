import SwiftUI

@main
struct SplashApp: App {
    @UIApplicationDelegateAdaptor(Alerts.self) private var alerts
    var body: some Scene {
        WindowGroup {
            WorkspaceView().environmentObject(alerts).modifier(AppearancePreferences())
        }
    }
}

private struct WorkspaceView: View {
    private enum Destination: Hashable {
        case project(ProjectList.Project)
        case conversation(ProjectList.Project, ProjectSession, Int? = nil, changes: Bool = false)
    }
    private struct DraftKey: Hashable {
        let server: String?
        let session: String
    }

    @EnvironmentObject private var alerts: Alerts
    @State private var settings = false
    @State private var notificationNavigation = 0
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("directServerAddress") private var directAddress = ""
    @AppStorage("customGateway") private var customGateway = ""
    private var selectedGateway: GatewayServer? {
        selectedHost == .custom ? GatewayServer(customGateway) : selectedHost.server
    }
    @AppStorage("gatewayHost") private var selectedHost = GatewayHost.mac
    @AppStorage("useTinyauthGateway") private var useGateway = true
    @State private var token = ""
    @State private var workspace: ProjectList?
    @State private var ordering = ProjectOrder()
    @State private var orderRevision = 0
    @State private var savingOrder = false

    private func changeOrder(pin: ProjectList.Project? = nil, sort: String? = nil) {
        guard !savingOrder, let owner = currentHost?.id else { return }
        let api = operations
        savingOrder = true
        orderRevision += 1
        let revision = orderRevision
        Task {
            defer {
                if revision == orderRevision { savingOrder = false }
            }
            do {
                var order = try await ProjectOrder.load(api)
                guard revision == orderRevision, owner == currentHost?.id else { return }
                if let pin {
                    // Preserve unrelated pins added by Web since our last refresh.
                    let add = !ordering.pins.contains(pin.id)
                    if add != order.pins.contains(pin.id) {
                        if add { order.pins.append(pin.id) }
                        else { order.pins.removeAll { $0 == pin.id } }
                        let value = String(decoding: try JSONEncoder().encode(order.pins), as: UTF8.self)
                        try await api.write(.init(kind: "set_preference", option: "sidebar_pinned_projects", value: value))
                    }
                } else if let sort {
                    try await api.write(.init(kind: "set_preference", option: "sidebar_project_sort", value: sort))
                    order.sort = sort
                }
                guard revision == orderRevision, owner == currentHost?.id else { return }
                ordering = order
                error = nil
            } catch {
                if revision == orderRevision, owner == currentHost?.id { self.error = error.localizedDescription }
            }
        }
    }

    private func pinButton(_ project: ProjectList.Project) -> some View {
        let pinned = ordering.pins.contains(project.id)
        return Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
            changeOrder(pin: project)
        }.disabled(savingOrder).accessibilityIdentifier("ios-project-pin")
    }
    @State private var path: [Destination] = []
    @State private var issueDrafts: [GitIssueDraft.Owner: GitIssueDraft] = [:]
    @State private var drafts: [DraftKey: ConversationDraft] = [:]
    @State private var directConnection: DirectServer?
    @State private var gatewayCredentials: GatewayCredentials?
    @State private var credentialHost: URL?
    @State private var needsGatewaySignIn = false
    @State private var isConnecting = false
    @State private var error: String?
    @FocusState private var tokenFocused: Bool

    private struct SavedHost: Codable, Identifiable {
        let url: URL
        let name: String
        let gateway: String?
        var route: String {
            let key = "notificationHost." + id
            if let value = UserDefaults.standard.string(forKey: key) { return value }
            let value = UUID().uuidString
            UserDefaults.standard.set(value, forKey: key)
            return value
        }
        var id: String { gateway == nil ? "direct:" + url.absoluteString : url.absoluteString }
    }
    @AppStorage("savedHosts") private var hostData = Data()
    @State private var manageHosts = false
    @State private var removing: SavedHost?
    @State private var pendingProject: (host: String, project: String)?
    @State private var attemptedRestore = false
    @State private var library = false
    @State private var inbox = false
    @State private var adding = false
    @State private var removal: ProjectList.Project?
    @State private var extended = false

    private var hosts: [SavedHost] {
        (try? JSONDecoder().decode([SavedHost].self, from: hostData)) ?? []
    }

    private var currentHost: SavedHost? {
        guard let workspace, let url = directConnection?.url ?? credentialHost else { return nil }
        return SavedHost(url: url, name: workspace.host, gateway: directConnection == nil ? selectedHost.rawValue : nil)
    }

    private func remember() {
        guard let host = currentHost else { return }
        hostData = (try? JSONEncoder().encode([host] + hosts.filter { $0.id != host.id })) ?? hostData
    }

    private func openPendingProject() {
        if let next = pendingProject, next.host == currentHost?.id {
            pendingProject = nil
            if let project = workspace?.projects.first(where: { $0.id == next.project }) {
                path = [.project(project)]
            }
        }
    }

    private func switchHost(_ host: SavedHost, project: String? = nil) {
        guard !isConnecting else { return }
        manageHosts = false
        clearConnection()
        pendingProject = project.map { (host.id, $0) }
        if let raw = host.gateway, let choice = GatewayHost(rawValue: raw),
           choice == .custom || choice.server?.url == host.url {
            if choice == .custom { customGateway = host.url.absoluteString }
            selectedHost = choice
            useGateway = true
            credentialHost = host.url
            gatewayCredentials = GatewayCredentials.load(account: host.id)
            Task { await refreshGateway() }
        } else if host.gateway == nil {
            useGateway = false
            directAddress = host.url.absoluteString
            if let saved = GatewayCredentials.load(account: host.id) {
                connect(using: saved.hostToken)
            }
        }
    }

    private func forget(_ host: SavedHost) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: host.route + ".done") || defaults.bool(forKey: host.route + ".pending") {
            guard host.id == currentHost?.id else {
                manageHosts = false
                error = "Connect to this host and turn off notifications before forgetting it."
                return
            }
            let client = operations
            Task {
                do {
                    try await client.write(.init(kind: "notifications", token: "", host: host.route, finished: false, pending: false))
                    defaults.removeObject(forKey: host.route + ".done")
                    defaults.removeObject(forKey: host.route + ".pending")
                    removeHost(host)
                } catch { manageHosts = false; self.error = error.localizedDescription }
            }
        } else { removeHost(host) }
    }

    private func removeHost(_ host: SavedHost) {
        UserDefaults.standard.removeObject(forKey: "notificationHost." + host.id)
        if let credentials = GatewayCredentials.load(account: host.id), host.gateway != nil,
           let server = GatewayServer(host.url.absoluteString) {
            Task { await server.revoke(credentials) }
        }
        GatewayCredentials.remove(account: host.id)
        hostData = (try? JSONEncoder().encode(hosts.filter { $0.id != host.id })) ?? hostData
        if currentHost?.id == host.id { clearConnection(); manageHosts = false }
    }

    private struct OtherProjects: View {
        let host: SavedHost
        let select: (String?) -> Void
        @Environment(\.scenePhase) private var scenePhase
        @State private var projects: [ProjectList.Project]?
        @State private var ordering = ProjectOrder()
        @State private var offline = false

        var body: some View {
            Section {
                if let projects {
                    ForEach(ordering.sorted(projects)) { project in
                        Button { select(project.id) } label: {
                            Label(project.name, systemImage: ordering.pins.contains(project.id) ? "pin.fill" : "folder")
                                .foregroundStyle(.primary)
                        }.accessibilityIdentifier("ios-secondary-project")
                    }
                }
                if offline || projects?.isEmpty == true {
                    Button(offline ? "Reconnect" : "Open host") { select(nil) }
                } else if projects == nil { ProgressView() }
            } header: {
                VStack(alignment: .leading) {
                    Text(host.name + (offline ? " · Offline" : ""))
                    Text(host.url.absoluteString).font(.caption).textCase(nil)
                }
            }
            .listRowBackground(Color("WorkspaceSurface"))
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                guard let saved = GatewayCredentials.load(account: host.id) else { offline = true; return }
                do {
                    let list: ProjectList
                    let read: (Data) async throws -> Data
                    if host.gateway == nil, let server = DirectServer(host.url.absoluteString) {
                        list = try await server.signIn(token: saved.hostToken)
                        read = { try await server.operation($0, delivery: false) }
                    } else if host.gateway != nil, let server = GatewayServer(host.url.absoluteString), saved.session != nil {
                        list = try await server.projects(credentials: saved)
                        read = { try await server.operation($0, delivery: false, credentials: saved) }
                    } else { offline = true; return }
                    try Task.checkCancellation()
                    projects = list.projects
                    offline = false
                    // Legacy hosts may only provide the basic list. Never reuse
                    // the active connection to fetch another host's preferences.
                    if list.features?.contains("preferences") == true {
                        let overview = try JSONEncoder().encode(OperationBody(kind: "overview"))
                        let settings = try JSONEncoder().encode(OperationBody(kind: "preferences"))
                        guard let items = try? await JSONDecoder().decode([ProjectList.Project].self, from: read(overview)),
                              let prefs = try? await JSONDecoder().decode([String: String].self, from: read(settings)),
                              !Task.isCancelled else { return }
                        projects = items
                        ordering = ProjectOrder.from(prefs)
                    }
                } catch { if !Task.isCancelled { offline = true } }
            }
        }
    }

    private var unsavedPresets: [GatewayHost] {
        // A gateway saved via Custom gateway is the same host as its preset.
        let saved = Set(hosts.filter { $0.gateway != nil }.map(\.url))
        return GatewayHost.allCases.filter { preset in
            guard let url = preset.server?.url else { return false }
            return !saved.contains(url)
        }
    }

    private func addHost(_ preset: GatewayHost) {
        guard !isConnecting else { return }
        manageHosts = false
        clearConnection()
        directAddress = ""
        selectedHost = preset
        if preset == .custom { customGateway = "" }
        useGateway = true
    }

    private var hostList: some View {
        let presets = unsavedPresets
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(hosts) { host in
                        HStack {
                            Button { switchHost(host) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(host.name).font(.headline)
                                        Text(host.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                                        Text(host.gateway == nil ? "Direct" : "Tinyauth").font(.caption)
                                    }
                                    Spacer()
                                    if currentHost?.id == host.id { Image(systemName: "checkmark") }
                                }
                            }.foregroundStyle(.primary)
                            .accessibilityIdentifier("ios-host")
                            Button("Forget", systemImage: "minus.circle", role: .destructive) { removing = host }
                                .labelStyle(.iconOnly)
                                .frame(width: 44, height: 44)
                                .accessibilityIdentifier("ios-host-forget")
                        }
                        Divider()
                    }
                    if !presets.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Not connected").font(.subheadline).foregroundStyle(.secondary)
                            ForEach(presets) { preset in
                                Button { addHost(preset) } label: {
                                    HStack {
                                        Label(preset.name, systemImage: preset.icon)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption).foregroundStyle(.secondary)
                                            .accessibilityHidden(true)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("ios-host-preset-\(preset.rawValue)")
                            }
                        }
                        Divider()
                    }
                    if extended, workspace?.features?.contains("agent_management") == true, let owner = currentHost {
                        NavigationLink {
                            AgentSettings(host: owner.name, operations: operations) { projectID, session in
                                guard owner.id == currentHost?.id,
                                      let project = workspace?.projects.first(where: { $0.id == projectID }) else { return }
                                manageHosts = false
                                path = [.project(project), .conversation(project, session)]
                            }
                            .id(owner.id)
                        } label: {
                            Label("Agents", systemImage: "cpu")
                        }.accessibilityIdentifier("ios-host-agents")
                    }
                    if extended, let workspace, workspace.features?.contains("github") == true, let owner = currentHost {
                        NavigationLink {
                            GitHubHome(host: owner.id, projects: workspace.projects, drafts: $issueDrafts, operations: operations,
                                       folders: .init(host: workspace.host, browse: workspace.features?.contains("project_management") == true) { added in
                                guard owner.id == currentHost?.id, let latest = self.workspace else { return false }
                                if !latest.projects.contains(where: { $0.id == added.id }) {
                                    self.workspace = ProjectList(host: latest.host, projects: latest.projects + [added], features: latest.features)
                                }
                                return true
                            }) { projectID, session, prompt in
                                guard owner.id == currentHost?.id,
                                      let project = self.workspace?.projects.first(where: { $0.id == projectID }) else { return }
                                let key = DraftKey(server: owner.id, session: session.id)
                                var draft = drafts[key] ?? ConversationDraft.load(server: owner.id, session: session.id)
                                if draft.isEmpty {
                                    draft.text = prompt
                                    drafts[key] = draft
                                    draft.persist(server: owner.id, session: session.id)
                                }
                                manageHosts = false
                                path = [.project(project), .conversation(project, session)]
                            }.id(owner.id)
                        } label: { Label("GitHub", systemImage: "point.3.connected.trianglepath.dotted") }
                        .accessibilityIdentifier("ios-host-github")
                    }
                    if extended, workspace?.features?.contains("preferences") == true, let owner = currentHost {
                        NavigationLink {
                            HostPreferences(host: owner.name, operations: operations, hostInfo: workspace?.features?.contains("host_info") == true).id(owner.id)
                        } label: { Label("Settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("ios-host-settings")
                    }
                    if extended {
                        Button("Notifications", systemImage: "bell") { manageHosts = false; settings = true }
                            .accessibilityIdentifier("ios-notifications")
                    }
                    Button("Add host", systemImage: "plus") {
                        addHost(presets.first ?? .custom)
                    }.accessibilityIdentifier("ios-add-host")
                }
                .padding()
                .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 18))
                .padding()
            }
            .background(Color("WorkspaceBackground"))
            .confirmationDialog("Forget this host?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { host in
                Button("Forget host", role: .destructive) { forget(host) }
            } message: { Text($0.url.absoluteString) }
            .navigationTitle("Hosts")
            .toolbar { Button("Done") { manageHosts = false } }
        }
    }

    private var memos: MemoClient? {
        #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if let value = env["SPLASH_IOS_MEMOS_URL"], let url = URL(string: value),
           url.scheme == "http", url.host == "localhost", let token = env["SPLASH_IOS_MEMOS_TOKEN"] {
            return MemoClient(base: url, session: token)
        }
        #endif
        guard useGateway, let server = selectedGateway, server.url == credentialHost,
              let session = gatewayCredentials?.session else { return nil }
        return MemoClient(base: server.url, session: session)
    }

    private var operations: Operations {
        let owner = currentHost?.id
        let connection = directConnection
        let ticket = gatewayCredentials?.session
        return Operations(workspaceWatch: workspace?.features?.contains("workspace_watch") == true,
                          diagnostics: workspace?.features?.contains("rpc_metadata") == true,
                          terminal: workspace?.features?.contains("terminal") == true) { data, delivery in
            guard owner != nil, owner == currentHost?.id, connection === directConnection,
                  ticket == gatewayCredentials?.session else { throw ConnectionError.sessionExpired }
            let response = try await withConnection { direct in
                try await direct.operation(data, delivery: delivery)
            } gateway: { server, credentials in
                try await server.operation(data, delivery: delivery, credentials: credentials)
            }
            guard owner == currentHost?.id else { throw CancellationError() }
            return response
        } download: { file in
            guard owner != nil, owner == currentHost?.id, connection === directConnection,
                  ticket == gatewayCredentials?.session else { throw ConnectionError.sessionExpired }
            let copy = try await withConnection { direct in
                try await direct.download(file)
            } gateway: { server, credentials in
                try await server.download(file, credentials: credentials)
            }
            guard owner == currentHost?.id else { throw CancellationError() }
            return copy
        }
    }

    private func management(_ project: ProjectList.Project) -> SessionManagement? {
        guard let owner = currentHost?.id, workspace?.features?.contains("lifecycle") == true else { return nil }
        return SessionManagement(project: project.id, archive: workspace?.features?.contains("local_archive") == true) { target, review in
            guard owner == currentHost?.id else { throw CancellationError() }
            guard let target else {
                path = [.project(project)]
                return
            }
            let sessions = try await loadSessions(project: project.id)
            guard owner == currentHost?.id, let session = sessions.first(where: { $0.id == target }) else {
                throw ConnectionError.conversationUnavailable
            }
            if review {
                let key = DraftKey(server: owner, session: target)
                var draft = drafts[key] ?? ConversationDraft.load(server: owner, session: target)
                if draft.isEmpty {
                    draft.text = "Review the work in the parent conversation. Check the current changes for correctness, regressions, and missing validation. Report concrete findings with file locations and explain what you verified. Do not change files during this review."
                    drafts[key] = draft
                    draft.persist(server: owner, session: target)
                }
            }
            path = [.project(project), .conversation(project, session)]
        }
    }

    private func overview() async {
        let scope = currentHost?.id
        defer {
            if !Task.isCancelled, scope == currentHost?.id { openPendingProject() }
        }
        do {
            let projects: [ProjectList.Project] = try await operations.read(.init(kind: "overview"))
            guard !Task.isCancelled, scope == currentHost?.id, let workspace else { return }
            self.workspace = ProjectList(host: workspace.host, projects: projects, features: workspace.features)
            extended = true
            if workspace.features?.contains("preferences") == true, !savingOrder {
                let revision = orderRevision
                let value = try await ProjectOrder.load(operations)
                guard !Task.isCancelled, scope == currentHost?.id, revision == orderRevision else { return }
                ordering = value
            }
        } catch {
            if !Task.isCancelled && extended && scope == currentHost?.id { self.error = error.localizedDescription }
        }
    }

    private var savedHostToken: String? {
        guard useGateway, let server = selectedGateway, credentialHost == server.url else { return nil }
        return gatewayCredentials?.hostToken
    }

    private var hostToken: String {
        savedHostToken ?? token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack(path: $path) {
            if let workspace {
                List {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .listRowBackground(Color("WorkspaceSurface"))
                    }
                    if hosts.count > 1, let currentHost {
                        Label(currentHost.url.absoluteString, systemImage: "server.rack")
                            .font(.caption).foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                    if workspace.projects.isEmpty {
                        ContentUnavailableView("No projects", systemImage: "folder")
                            .listRowBackground(Color("WorkspaceSurface"))
                    } else {
                        let editable = extended && workspace.features?.contains("preferences") == true
                        if editable {
                            Picker("Sort unpinned projects", selection: Binding(
                                get: { ordering.sort }, set: { changeOrder(sort: $0) }
                            )) {
                                Text("Recent activity").tag("recent")
                                Text("Name").tag("name")
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("ios-project-sort")
                            .disabled(savingOrder)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                        ForEach(ordering.sorted(workspace.projects)) { project in
                            NavigationLink(value: Destination.project(project)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(project.name, systemImage: ordering.pins.contains(project.id) ? "pin.fill" : "folder")
                                    if (project.running ?? 0) + (project.pending ?? 0) > 0 {
                                        Text("\(project.running ?? 0) running · \(project.pending ?? 0) pending")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityLabel(project.name)
                            .accessibilityIdentifier("ios-project-row")
                            .accessibilityValue(ordering.pins.contains(project.id) ? "Pinned" : "")
                            .swipeActions(edge: .leading) {
                                if editable { pinButton(project).tint(.accentColor) }
                            }
                            .contextMenu {
                                if editable { pinButton(project) }
                                if workspace.features?.contains("project_management") == true, project.path != nil {
                                    Button("Remove from Splash", systemImage: "trash", role: .destructive) { removal = project }
                                }
                            }
                            .listRowBackground(Color("WorkspaceSurface"))
                        }
                    }
                    ForEach(hosts.filter { $0.id != currentHost?.id }) { host in
                        OtherProjects(host: host) { switchHost(host, project: $0) }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color("WorkspaceBackground"))
                .navigationTitle("Projects")
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    repeat {
                        await overview()
                        if !extended { break }
                        try? await Task.sleep(for: .seconds(6))
                    } while !Task.isCancelled
                }
                .sheet(isPresented: $library) {
                    if let owner = currentHost?.id {
                        SessionLibrary(workspace: workspace, operations: operations) { projectID, session, entry in
                            guard owner == currentHost?.id else { return }
                            library = false
                            guard let project = self.workspace?.projects.first(where: { $0.id == projectID }) else {
                                error = "Project unavailable. Refresh projects."
                                return
                            }
                            path = [.project(project), .conversation(project, session, entry)]
                        }.id(owner)
                    }
                }
                .sheet(isPresented: $inbox) {
                    if let owner = currentHost?.id {
                        AttentionInbox(workspace: workspace, operations: operations) { projectID, session, changes in
                            guard owner == currentHost?.id else { return }
                            inbox = false
                            guard let project = self.workspace?.projects.first(where: { $0.id == projectID }) else {
                                error = "Project unavailable. Refresh projects."
                                return
                            }
                            path = [.project(project), .conversation(project, session, changes: changes)]
                        }.id(owner)
                    }
                }
                .sheet(isPresented: $adding) {
                    AddHostProject(host: workspace.host, browse: workspace.features?.contains("project_management") == true, operations: operations) { _ in
                        self.error = nil
                        await overview()
                    }.id(currentHost?.id)
                }
                .confirmationDialog("Remove project?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible, presenting: removal) { project in
                    Button("Remove project", role: .destructive) {
                        guard let folder = project.path else { return }
                        let client = operations
                        let owner = currentHost?.id
                        Task {
                            do {
                                try await client.write(.init(kind: "remove_project", project: project.id, path: folder))
                                guard owner == currentHost?.id else { return }
                                self.error = nil
                                await overview()
                            } catch { if owner == currentHost?.id { self.error = error.localizedDescription } }
                        }
                    }
                } message: { project in
                    Text("This stops all sessions and deletes their Splash history, queues and attachment copies on \(workspace.host). Your project folder stays on disk.\n\n\(project.path ?? project.name)")
                }
                .navigationDestination(for: Destination.self) { destination in
                    switch destination {
                    case .project(let project):
                        let owner = currentHost?.id
                        ProjectSessionsView(project: project, localArchive: workspace.features?.contains("local_archive") == true, agentManagement: workspace.features?.contains("agent_management") == true, preferences: workspace.features?.contains("preferences") == true, extraFolders: workspace.features?.contains("additional_directories") == true, searchableHistory: workspace.features?.contains("search") == true, operations: extended ? operations : nil, load: {
                            guard owner == currentHost?.id else { throw ConnectionError.sessionExpired }
                            return try await loadSessions(project: project.id)
                        }, open: { session, entry in
                            guard owner == currentHost?.id else { return }
                            path.append(.conversation(project, session, entry))
                        })
                    case .conversation(let project, let session, let entry, let changes):
                        let owner = currentHost?.id
                        let key = DraftKey(server: owner, session: session.id)
                        ConversationView(session: session, memos: memos, management: management(project), initialEntry: entry, showChanges: changes, gitDetails: workspace.features?.contains("git_info") == true, project: project.name, host: workspace.host, operations: extended ? operations : nil, draft: Binding {
                            drafts[key] ?? ConversationDraft.load(server: key.server, session: key.session)
                        } set: { value in
                            drafts[key] = value
                            value.persist(server: key.server, session: key.session)
                        }) { cursor in
                            guard owner == currentHost?.id else { throw ConnectionError.sessionExpired }
                            return try await loadConversation(id: session.id, cursor: cursor)
                        } send: { text in
                            guard owner == currentHost?.id else { throw ConnectionError.sessionExpired }
                            try await sendPrompt(id: session.id, text: text)
                        } stop: {
                            guard owner == currentHost?.id else { throw ConnectionError.sessionExpired }
                            try await withConnection { direct in
                                try await direct.cancel(session: session.id)
                            } gateway: { server, credentials in
                                try await server.cancel(session: session.id, credentials: credentials)
                            }
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 2) {
                            Text("Projects").font(.headline)
                            Text(workspace.host).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                    ToolbarItemGroup(placement: .topBarLeading) {
                        if extended, workspace.features?.contains("session_library") == true {
                            Button("All sessions", systemImage: "magnifyingglass") { library = true }
                                .accessibilityIdentifier("ios-host-library")
                        }
                        if extended, workspace.features?.contains("attention") == true {
                            Button("Needs attention", systemImage: "tray") { inbox = true }
                                .accessibilityIdentifier("ios-attention")
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if extended {
                            Button("Add project", systemImage: "folder.badge.plus") { adding = true }
                                .accessibilityIdentifier("ios-add-project")
                        }
                        if gatewayCredentials != nil {
                            Button("Refresh Projects", systemImage: "arrow.clockwise") {
                                Task { await refreshGateway() }
                            }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("ios-project-refresh")
                            .disabled(isConnecting)
                        }
                        Button("Hosts", systemImage: "server.rack") { manageHosts = true }
                        .disabled(isConnecting)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("ios-project-server")
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
            } else {
                Form {
                    if useGateway {
                        Section("Host") {
                            ForEach(GatewayHost.allCases) { host in
                                Button {
                                    selectedHost = host
                                } label: {
                                    HStack {
                                        Label(host.name, systemImage: host.icon)
                                        Spacer()
                                        if selectedHost == host {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.accentColor)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                }
                                .foregroundStyle(Color.primary)
                                .accessibilityIdentifier("ios-connect-host-\(host.rawValue)")
                                .accessibilityAddTraits(selectedHost == host ? .isSelected : [])
                                .disabled(isConnecting)
                            }
                        }
                        .listRowBackground(Color("WorkspaceSurface"))
                    }

                    Section {
                        if useGateway && selectedHost == .custom {
                            TextField("https://example.com/hosts/mac", text: $customGateway)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("ios-custom-gateway")
                                .onChange(of: customGateway) { if !isConnecting { resetConnectionForm() } }
                        }
                        if !useGateway {
                            TextField(
                                "Server URL",
                                text: $directAddress,
                                prompt: Text(verbatim: "https://splash.example.com")
                                    .foregroundColor(Color(uiColor: .secondaryLabel))
                            )
                            .accessibilityLabel("Server URL")
                            .accessibilityIdentifier("ios-connect-address")
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        }

                        if savedHostToken != nil {
                            Button("Forget saved server token", action: forgetSavedToken)
                                .accessibilityIdentifier("ios-connect-forget-token")
                        } else {
                            SecureField(
                                "Server token",
                                text: $token,
                                prompt: Text("Server token").foregroundColor(Color(uiColor: .secondaryLabel))
                            )
                            .accessibilityIdentifier("ios-connect-token")
                            .textContentType(.oneTimeCode)
                            .focused($tokenFocused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit(connect)
                        }
                    } header: {
                        Text(useGateway ? "Host access" : "Direct server")
                    }
                    .disabled(isConnecting)
                    .listRowBackground(Color("WorkspaceSurface"))

                    if let error {
                        Section {
                            Label(error, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.red)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(error)
                                .accessibilityIdentifier("ios-connect-error")
                        }
                        .listRowBackground(Color("WorkspaceSurface"))
                    }

                    Section {
                        Button(action: connect) {
                            if isConnecting {
                                ProgressView().accessibilityLabel("Connecting")
                            } else {
                                Text(useGateway ? (needsGatewaySignIn ? "Sign in again" : "Sign in with Tinyauth") : "Connect")
                            }
                        }
                        .accessibilityIdentifier("ios-connect-submit")
                        .disabled(isConnecting || hostToken.isEmpty || (useGateway && selectedGateway == nil))
                    }
                    .listRowBackground(Color("WorkspaceSurface"))

                    Section {
                        Button(useGateway ? "Connect directly" : "Choose a host") {
                            useGateway.toggle()
                        }
                        .accessibilityIdentifier(useGateway ? "ios-connect-direct" : "ios-connect-gateway")
                        .disabled(isConnecting)
                    }
                    .listRowBackground(Color("WorkspaceSurface"))
                }
                .scrollContentBackground(.hidden)
                .background(Color("WorkspaceBackground"))
                .navigationTitle("Connect")
                .toolbar {
                    if !hosts.isEmpty {
                        Button("Hosts", systemImage: "server.rack") { manageHosts = true }.disabled(isConnecting)
                            .accessibilityIdentifier("ios-saved-hosts")
                    }
                }
            }
        }
        .id(notificationNavigation)
        .sheet(isPresented: $manageHosts) { hostList }
        .sheet(isPresented: $settings) {
            if let host = currentHost { AlertSettings(host: host.route, name: host.name, operations: operations) }
        }
        .onChange(of: alerts.route, initial: true) { Task { await openAlert() } }
        .onChange(of: currentHost?.id) { Task { await openAlert() } }
        .onChange(of: isConnecting) { if !isConnecting && currentHost != nil { Task { await openAlert() } } }
        .task(id: (currentHost?.id ?? "") + alerts.token) {
            guard let host = currentHost else { return }
            let finished = UserDefaults.standard.bool(forKey: host.route + ".done")
            let pending = UserDefaults.standard.bool(forKey: host.route + ".pending")
            guard finished || pending else { return }
            if alerts.token.isEmpty { UIApplication.shared.registerForRemoteNotifications() }
            else {
                do { try await operations.write(.init(kind: "notifications", token: alerts.token, host: host.route, finished: finished, pending: pending)) }
                catch { self.error = error.localizedDescription }
            }
        }
        .task(id: useGateway ? selectedGateway?.url : nil) {
            if !attemptedRestore {
                attemptedRestore = true
                if !useGateway, let first = hosts.first, first.gateway == nil, first.url.absoluteString == directAddress {
                    switchHost(first)
                    return
                }
            }
            let server = useGateway ? selectedGateway : nil
            credentialHost = server?.url
            gatewayCredentials = server.flatMap(GatewayCredentials.load(for:))
            await refreshGateway()
        }
        .onChange(of: selectedHost, resetConnectionForm)
        .onChange(of: useGateway) { if !isConnecting { resetConnectionForm() } }
        .onChange(of: scenePhase) {
            guard scenePhase == .active, workspace != nil else { return }
            Task { await refreshGateway() }
        }
    }

    private func openAlert() async {
        guard let route = alerts.route else { return }
        manageHosts = false
        settings = false
        library = false
        inbox = false
        adding = false
        removal = nil
        guard let target = hosts.first(where: { $0.route == route.host }) else {
            alerts.route = nil
            error = "This host has been removed."
            return
        }
        guard currentHost?.id == target.id else {
            if !isConnecting { switchHost(target) }
            return
        }
        do {
            await overview()
            guard currentHost?.id == target.id, alerts.route == route else { return }
            let sessions = try await loadSessions(project: route.project)
            guard currentHost?.id == target.id, alerts.route == route else { return }
            guard let project = workspace?.projects.first(where: { $0.id == route.project }),
                  let session = sessions.first(where: { $0.id == route.session }) else { throw ConnectionError.conversationUnavailable }
            // Release any old conversation sheet, even when two hosts share session IDs.
            notificationNavigation += 1
            path = [.project(project), .conversation(project, session)]
            alerts.route = nil
        } catch {
            guard currentHost?.id == target.id, alerts.route == route else { return }
            self.error = error.localizedDescription
        }
    }

    private func connect() { connect(using: hostToken) }

    private func connect(using hostToken: String) {
        guard !isConnecting, !hostToken.isEmpty else { return }
        let gateway = useGateway ? selectedGateway : nil
        let direct = useGateway ? nil : DirectServer(directAddress)
        guard gateway != nil || direct != nil else {
            error = useGateway ? "Choose an available host." : "Enter a complete HTTPS server URL."
            return
        }

        isConnecting = true
        tokenFocused = false
        error = nil
        Task {
            defer { isConnecting = false }
            do {
                if let gateway {
                    let credentials = try await gateway.signIn(hostToken: hostToken)
                    do {
                        let projects = try await gateway.projects(credentials: credentials)
                        try credentials.save(for: gateway)
                        credentialHost = gateway.url
                        gatewayCredentials = credentials
                        workspace = projects
                    } catch {
                        await gateway.revoke(credentials)
                        throw error
                    }
                } else if let direct {
                    let projects = try await direct.signIn(token: hostToken)
                    try GatewayCredentials(session: nil, hostToken: hostToken).save(account: "direct:" + direct.url.absoluteString)
                    workspace = projects
                    directConnection = direct
                    directAddress = direct.url.absoluteString
                }
                remember()
                needsGatewaySignIn = false
                token = ""
            } catch is CancellationError {
                return
            } catch let failure as ConnectionError {
                error = failure.localizedDescription
                needsGatewaySignIn = failure == .sessionExpired
                if failure == .tokenRejected, let direct {
                    GatewayCredentials.remove(account: "direct:" + direct.url.absoluteString)
                }
                if failure == .tokenRejected, let gateway, savedHostToken != nil {
                    GatewayCredentials.remove(for: gateway)
                    gatewayCredentials = nil
                }
            } catch {
                self.error = "Could not reach the Splash Server. Check the address and connection."
            }
        }
    }

    private func refreshGateway() async {
        guard !isConnecting, useGateway, let server = selectedGateway, credentialHost == server.url,
              let credentials = gatewayCredentials, credentials.session != nil else { return }
        isConnecting = true
        defer { isConnecting = false }
        do {
            let refreshed = try await server.projects(credentials: credentials)
            guard credentialHost == server.url, gatewayCredentials?.session == credentials.session else { return }
            workspace = refreshed
            remember()
            error = nil
        } catch let failure as ConnectionError {
            applyGatewayFailure(failure, server: server, credentials: credentials)
        } catch {
            self.error = "Could not reach the Splash Server. Check the address and connection."
        }
    }

    private func loadSessions(project: String) async throws -> [ProjectSession] {
        try await withConnection { direct in
            try await direct.sessions(project: project)
        } gateway: { server, credentials in
            try await server.sessions(project: project, credentials: credentials)
        }
    }

    private func loadConversation(id: String, cursor: String?) async throws -> ConversationUpdate? {
        try await withConnection { direct in
            try await direct.conversation(session: id, cursor: cursor)
        } gateway: { server, credentials in
            try await server.conversation(session: id, cursor: cursor, credentials: credentials)
        }
    }

    private func sendPrompt(id: String, text: String) async throws {
        try await withConnection { direct in
            try await direct.prompt(session: id, text: text)
        } gateway: { server, credentials in
            try await server.prompt(session: id, text: text, credentials: credentials)
        }
    }

    private func withConnection<Value>(
        _ direct: (DirectServer) async throws -> Value,
        gateway: (GatewayServer, GatewayCredentials) async throws -> Value
    ) async throws -> Value {
        if let directConnection {
            do {
                return try await direct(directConnection)
            } catch ConnectionError.sessionExpired {
                if !Task.isCancelled && self.directConnection === directConnection {
                    let account = "direct:" + directConnection.url.absoluteString
                    if let saved = GatewayCredentials.load(account: account) {
                        do {
                            _ = try await directConnection.signIn(token: saved.hostToken)
                            guard self.directConnection === directConnection else { throw CancellationError() }
                            return try await direct(directConnection)
                        } catch ConnectionError.tokenRejected {
                            GatewayCredentials.remove(account: account)
                        }
                    }
                    guard self.directConnection === directConnection else { throw CancellationError() }
                    clearConnection()
                    error = ConnectionError.sessionExpired.localizedDescription
                }
                throw ConnectionError.sessionExpired
            }
        }
        guard let server = selectedGateway, credentialHost == server.url, let credentials = gatewayCredentials else {
            throw ConnectionError.sessionExpired
        }
        do {
            return try await gateway(server, credentials)
        } catch let failure as ConnectionError {
            if !Task.isCancelled, credentialHost == server.url, gatewayCredentials?.session == credentials.session,
               failure == .sessionExpired || failure == .tokenRejected {
                applyGatewayFailure(failure, server: server, credentials: credentials)
            }
            throw failure
        }
    }

    private func applyGatewayFailure(
        _ failure: ConnectionError,
        server: GatewayServer,
        credentials: GatewayCredentials
    ) {
        error = failure.localizedDescription
        if failure == .sessionExpired || failure == .tokenRejected {
            if failure == .sessionExpired {
                retainHostToken(for: server, credentials: credentials)
            } else {
                GatewayCredentials.remove(for: server)
                gatewayCredentials = nil
            }
            path = []
            extended = false
            orderRevision += 1
            savingOrder = false
            ordering = ProjectOrder()
            workspace = nil
            needsGatewaySignIn = failure == .sessionExpired
        }
    }

    private func resetConnectionForm() {
        token = ""
        error = nil
        needsGatewaySignIn = false
    }

    private func retainHostToken(for server: GatewayServer, credentials: GatewayCredentials) {
        let saved = GatewayCredentials(session: nil, hostToken: credentials.hostToken)
        gatewayCredentials = saved
        try? saved.save(for: server)
    }

    private func forgetSavedToken() {
        guard let server = selectedGateway, credentialHost == server.url,
              let credentials = gatewayCredentials else { return }
        GatewayCredentials.remove(for: server)
        gatewayCredentials = nil
        resetConnectionForm()
        Task { await server.revoke(credentials) }
    }

    private func clearConnection() {
        adding = false
        library = false
        inbox = false
        pendingProject = nil
        gatewayCredentials = nil
        credentialHost = nil
        token = ""
        removal = nil
        path = []
        extended = false
        orderRevision += 1
        savingOrder = false
        ordering = ProjectOrder()
        workspace = nil
        directConnection = nil
        needsGatewaySignIn = false
        error = nil
    }
}

private struct ProjectSessionsView: View {
    @State private var limit = 5
    @State private var showingArchive = false
    struct Hit: Decodable {
        let session_id: String
        let entry_index: Int
        let excerpt: String
    }
    @State private var matches: [String: Hit] = [:]
    @State private var matchedQuery = ""
    @State private var searchError: String?
    private func hit(_ session: ProjectSession) -> Hit? {
        query == matchedQuery ? matches[session.id] : nil
    }
    private func searchHistory() async {
        let text = query
        searchError = nil
        guard searchableHistory, let operations, !text.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(280))
            let results: [Hit] = try await operations.read(.init(kind: "search", project: project.id, query: text))
            guard !Task.isCancelled, text == query else { return }
            matches = Dictionary(uniqueKeysWithValues: results.map { ($0.session_id, $0) })
            matchedQuery = text
        } catch { if !Task.isCancelled { searchError = error.localizedDescription } }
    }
    let project: ProjectList.Project
    let localArchive: Bool
    let agentManagement: Bool
    let preferences: Bool
    let extraFolders: Bool
    let searchableHistory: Bool
    let operations: Operations?
    @State private var query = ""
    @State private var starting = false
    @State private var renaming: ProjectSession?
    @State private var title = ""
    let load: @MainActor () async throws -> [ProjectSession]
    let open: (ProjectSession, Int?) -> Void
    @State private var sessions: [ProjectSession]?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                ContentUnavailableView {
                    Label("Could not load sessions", systemImage: "exclamationmark.circle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await reload() } }
                }
                .listRowBackground(Color("WorkspaceSurface"))
            } else if let sessions {
                if sessions.isEmpty {
                    ContentUnavailableView("No sessions", systemImage: "bubble.left")
                        .accessibilityIdentifier("ios-session-empty")
                        .listRowBackground(Color("WorkspaceSurface"))
                } else {
                    if let searchError { Text(searchError).foregroundStyle(.red) }
                    let visible = query.isEmpty ? Array(sessions.prefix(limit)) : sessions.filter { session in
                        hit(session) != nil || [session.title, session.agentID, session.agentName, session.id]
                            .contains { $0.localizedCaseInsensitiveContains(query) }
                    }
                    ForEach(visible) { session in
                        Button {
                            open(session, hit(session)?.entry_index)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.title)
                                    if let result = hit(session) {
                                        Text(result.excerpt).font(.subheadline).lineLimit(3)
                                            .foregroundStyle(.secondary)
                                            .accessibilityIdentifier("ios-search-excerpt")
                                    }
                                    if let status = session.goal_status {
                                        Label(SessionGoal.label(status), systemImage: "target")
                                            .font(.caption.weight(.medium)).foregroundStyle(.tint)
                                    }
                                    Text("\(session.agentName) · \(session.statusLabel)")
                                        .font(.subheadline)
                                        .foregroundStyle(Color("WorkspaceMuted"))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Color("WorkspaceMuted"))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(Color.primary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ios-session-row")
                        .contextMenu {
                            Button("Copy session ID", systemImage: "doc.on.doc") { UIPasteboard.general.string = session.id }
                            if operations != nil {
                                Button("Rename", systemImage: "pencil") { title = session.title; renaming = session }
                            }
                        }
                        .listRowBackground(Color("WorkspaceSurface"))
                    }
                    if query.isEmpty && sessions.count > 5 {
                        HStack {
                            if limit < sessions.count {
                                Button("More (\(sessions.count - limit))", systemImage: "chevron.down") { limit += 5 }
                                    .accessibilityIdentifier("ios-sessions-more")
                            }
                            if limit > 5 {
                                Spacer()
                                Button("Less", systemImage: "chevron.up") { limit = 5 }
                                    .accessibilityIdentifier("ios-sessions-less")
                            }
                        }
                        .buttonStyle(.borderless)
                        .listRowBackground(Color("WorkspaceSurface"))
                    }
                }
            } else {
                ProgressView("Loading sessions")
                    .listRowBackground(Color("WorkspaceSurface"))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color("WorkspaceBackground"))
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search sessions")
        .task(id: query) { await searchHistory() }
        .toolbar {
            if localArchive, operations != nil {
                Button("Archived sessions", systemImage: "archivebox") { showingArchive = true }
                    .accessibilityIdentifier("ios-archive-open")
            }
            if operations != nil {
                Button("New session", systemImage: "square.and.pencil") { starting = true }
                    .accessibilityIdentifier("ios-new-session")
            }
        }
        .sheet(isPresented: $showingArchive) {
            if let operations { ArchivedSessions(project: project, operations: operations) }
        }
        .sheet(isPresented: $starting) {
            if let operations {
                StartSession(project: project, agentManagement: agentManagement, preferences: preferences, extraFolders: extraFolders, operations: operations) { session in
                    starting = false
                    open(session, nil)
                }
            }
        }
        .alert("Rename session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { session in
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                Task {
                    do {
                        try await operations?.write(.init(kind: "rename", session: session.id, title: title))
                        await reload()
                    } catch { self.error = error.localizedDescription }
                }
            }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .refreshable { await reload() }
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func reload() async {
        error = nil
        do {
            sessions = try await load()
        } catch is CancellationError {
            return
        } catch let failure as ConnectionError {
            error = failure.localizedDescription
        } catch {
            self.error = "Check the server connection and try again."
        }
    }
}

private enum GatewayHost: String, CaseIterable, Identifiable {
    case mac
    case nuc
    case goRich2 = "go-rich-2"
    case custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .mac: "MacBook"
        case .nuc: "NUC"
        case .goRich2: "Go Rich 2"
        case .custom: "Custom gateway"
        }
    }

    var icon: String {
        switch self {
        case .mac: "laptopcomputer"
        case .nuc: "desktopcomputer"
        case .goRich2: "server.rack"
        case .custom: "network"
        }
    }


    var server: GatewayServer? {
        guard self != .custom else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if self == .mac, let fixture = ProcessInfo.processInfo.environment["SPLASH_IOS_GATEWAY"] {
            return GatewayServer(fixture)
        }
        #endif
        return GatewayServer("https://splash.junzerg.cn/hosts/\(rawValue)")
    }
}

private struct SessionLibrary: View {
    struct Row: Decodable, Identifiable {
        let project, directory: String
        let session: ProjectSession
        let updated: Double
        let hit: ProjectSessionsView.Hit?
        var id: String { session.id }
    }
    let workspace: ProjectList
    let operations: Operations
    let open: (String, ProjectSession, Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var project = ""
    @State private var agent = ""
    @State private var status = ""
    @State private var matches: [Row]?
    @State private var agents: [String: String] = [:]
    @State private var matched = ""
    @State private var issue: String?
    @State private var start: ProjectList.Project?
    @State private var choosing = false

    private var filtered: [Row] {
        guard query == matched else { return [] }
        return (matches ?? []).filter { row in
            (project.isEmpty || project == row.project) && (agent.isEmpty || agent == row.session.agentID)
                && (status.isEmpty || status == row.session.status)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let issue {
                    Text(issue).foregroundStyle(.red)
                    Button("Retry") { Task { await search(query) } }
                }
                Section {
                    DisclosureGroup("Filters") {
                        Picker("Project", selection: $project) {
                            Text("All projects").tag("")
                            ForEach(workspace.projects) { Text($0.name).tag($0.id) }
                        }
                        Picker("Agent", selection: $agent) {
                            Text("All agents").tag("")
                            ForEach(agents.keys.sorted(), id: \.self) { id in Text(agents[id] ?? id).tag(id) }
                        }
                        Picker("Status", selection: $status) {
                            Text("All statuses").tag("")
                            ForEach(["running", "awaiting_permission", "starting", "idle", "exited", "error"], id: \.self) {
                                Text($0.replacingOccurrences(of: "_", with: " ").capitalized)
                            }
                        }
                    }
                }
                let rows = filtered
                if matches == nil || matched != query {
                    if issue == nil { ProgressView() }
                } else if rows.isEmpty {
                    ContentUnavailableView("No matching sessions", systemImage: "magnifyingglass")
                }
                ForEach(rows) { row in
                    Button {
                        open(row.project, row.session, row.hit?.entry_index)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(workspace.projects.first { $0.id == row.project }?.name ?? row.directory)
                                Spacer()
                                Text(Date(timeIntervalSince1970: row.updated), style: .relative)
                            }.font(.caption).foregroundStyle(.secondary)
                            Text(row.session.title).font(.headline)
                            if let hit = row.hit { Text(hit.excerpt).lineLimit(3).font(.subheadline) }
                            Text(row.session.agentName + " · " + row.session.statusLabel).font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("ios-library-row")
                }
            }
            .searchable(text: $query, prompt: "Title, path, agent or message")
            .navigationTitle("Sessions").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("New session", systemImage: "square.and.pencil") { choosing = true }
                        .disabled(workspace.projects.isEmpty).accessibilityIdentifier("ios-library-create")
                }
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    List(workspace.projects) { item in
                        Button(item.name) { choosing = false; start = item }.accessibilityIdentifier("ios-library-project")
                    }.navigationTitle("Choose project")
                }
            }
            .sheet(item: $start) { item in
                StartSession(project: item, agentManagement: workspace.features?.contains("agent_management") == true, preferences: workspace.features?.contains("preferences") == true,
                             extraFolders: workspace.features?.contains("additional_directories") == true,
                             operations: operations) { session in
                    start = nil
                    open(item.id, session, nil)
                }
            }
            .refreshable { await search(query) }
            .task(id: [query, String(phase == .active)]) {
                guard phase == .active else { return }
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(280)) }
                while !Task.isCancelled {
                    await search(query)
                    if !query.isEmpty { return }
                    try? await Task.sleep(for: .seconds(8))
                }
            }
        }
    }

    private func search(_ text: String) async {
        do {
            let result: [Row] = try await operations.read(.init(kind: "library", query: text))
            guard !Task.isCancelled, query == text else { return }
            for row in result { agents[row.session.agentID] = row.session.agentName }
            matches = result
            matched = text
            issue = nil
        } catch { if !Task.isCancelled && query == text { issue = error.localizedDescription } }
    }
}

private struct ProjectOrder {
    var sort = "recent"
    var pins: [String] = []

    static func load(_ api: Operations) async throws -> Self {
        try await from(api.read(.init(kind: "preferences")))
    }

    static func from(_ prefs: [String: String]) -> Self {
        let data = Data((prefs["sidebar_pinned_projects"] ?? "[]").utf8)
        let ids = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        var seen = Set<String>()
        return Self(sort: prefs["sidebar_project_sort"] == "name" ? "name" : "recent",
                    pins: ids.filter { seen.insert($0).inserted })
    }

    func sorted(_ projects: [ProjectList.Project]) -> [ProjectList.Project] {
        let ranks = Dictionary(uniqueKeysWithValues: pins.enumerated().map { ($1, $0) })
        // The host returns name order. Swift's stable sort preserves ties.
        return projects.sorted {
            let a = ranks[$0.id] ?? pins.count
            let b = ranks[$1.id] ?? pins.count
            if a != b { return a < b }
            return sort == "recent" && ($0.latest ?? -.infinity) > ($1.latest ?? -.infinity)
        }
    }
}

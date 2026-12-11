import SwiftUI

@main
struct SplashApp: App {
    var body: some Scene {
        WindowGroup {
            WorkspaceView()
        }
    }
}

private struct WorkspaceView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("directServerAddress") private var directAddress = ""
    @AppStorage("gatewayHost") private var selectedHost = GatewayHost.mac
    @AppStorage("useTinyauthGateway") private var useGateway = true
    @State private var token = ""
    @State private var workspace: ProjectList?
    @State private var gatewayCredentials: GatewayCredentials?
    @State private var credentialHost: URL?
    @State private var needsGatewaySignIn = false
    @State private var isConnecting = false
    @State private var error: String?
    @FocusState private var tokenFocused: Bool

    private var savedHostToken: String? {
        guard useGateway, let server = selectedHost.server, credentialHost == server.url else { return nil }
        return gatewayCredentials?.hostToken
    }

    private var hostToken: String {
        savedHostToken ?? token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            if let workspace {
                List {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .listRowBackground(Color("WorkspaceSurface"))
                    }
                    if workspace.projects.isEmpty {
                        ContentUnavailableView("No projects", systemImage: "folder")
                            .listRowBackground(Color("WorkspaceSurface"))
                    } else {
                        ForEach(workspace.projects) { project in
                            Label(project.name, systemImage: "folder")
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(project.name)
                                .accessibilityIdentifier("ios-project-row")
                                .listRowBackground(Color("WorkspaceSurface"))
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color("WorkspaceBackground"))
                .navigationTitle("Projects")
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 2) {
                            Text("Projects").font(.headline)
                            Text(workspace.host).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if gatewayCredentials != nil {
                            Button("Refresh Projects", systemImage: "arrow.clockwise") {
                                Task { await refreshGateway() }
                            }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("ios-project-refresh")
                            .disabled(isConnecting)
                        }
                        Button("Change Server", systemImage: "server.rack", action: changeServer)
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
                                        if !host.isAvailable {
                                            Text("Unavailable")
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        } else if selectedHost == host {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.accentColor)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                }
                                .foregroundStyle(host.isAvailable ? Color.primary : Color.secondary)
                                .accessibilityIdentifier("ios-connect-host-\(host.rawValue)")
                                .accessibilityAddTraits(selectedHost == host ? .isSelected : [])
                                .disabled(!host.isAvailable || isConnecting)
                            }
                        }
                        .listRowBackground(Color("WorkspaceSurface"))
                    }

                    Section {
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
                        .disabled(isConnecting || hostToken.isEmpty || (useGateway && !selectedHost.isAvailable))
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
            }
        }
        .task(id: useGateway ? selectedHost.server?.url : nil) {
            let server = useGateway ? selectedHost.server : nil
            credentialHost = server?.url
            gatewayCredentials = server.flatMap(GatewayCredentials.load(for:))
            await refreshGateway()
        }
        .onChange(of: selectedHost, resetConnectionForm)
        .onChange(of: useGateway, resetConnectionForm)
        .onChange(of: scenePhase) {
            guard scenePhase == .active, workspace != nil else { return }
            Task { await refreshGateway() }
        }
    }

    private func connect() {
        let hostToken = self.hostToken
        guard !isConnecting, !hostToken.isEmpty else { return }
        let gateway = useGateway ? selectedHost.server : nil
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
                    workspace = try await direct.signIn(token: hostToken)
                    directAddress = direct.url.absoluteString
                }
                needsGatewaySignIn = false
                token = ""
            } catch is CancellationError {
                return
            } catch let failure as ConnectionError {
                error = failure.localizedDescription
                needsGatewaySignIn = failure == .sessionExpired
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
        guard !isConnecting, useGateway, let server = selectedHost.server, credentialHost == server.url,
              let credentials = gatewayCredentials, credentials.session != nil else { return }
        isConnecting = true
        defer { isConnecting = false }
        do {
            workspace = try await server.projects(credentials: credentials)
            error = nil
        } catch let failure as ConnectionError {
            error = failure.localizedDescription
            if failure == .sessionExpired || failure == .tokenRejected {
                if failure == .sessionExpired {
                    retainHostToken(for: server, credentials: credentials)
                } else {
                    GatewayCredentials.remove(for: server)
                    gatewayCredentials = nil
                }
                workspace = nil
                needsGatewaySignIn = failure == .sessionExpired
            }
        } catch {
            self.error = "Could not reach the Splash Server. Check the address and connection."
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
        guard let server = selectedHost.server, credentialHost == server.url,
              let credentials = gatewayCredentials else { return }
        GatewayCredentials.remove(for: server)
        gatewayCredentials = nil
        resetConnectionForm()
        Task { await server.revoke(credentials) }
    }

    private func changeServer() {
        if let server = selectedHost.server, credentialHost == server.url, let credentials = gatewayCredentials {
            retainHostToken(for: server, credentials: credentials)
            Task { await server.revoke(credentials) }
        }
        workspace = nil
        needsGatewaySignIn = false
        error = nil
    }
}

private enum GatewayHost: String, CaseIterable, Identifiable {
    case mac
    case nuc
    case goRich = "go-rich-2"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .mac: "MacBook"
        case .nuc: "NUC"
        case .goRich: "Go Rich"
        }
    }

    var icon: String {
        switch self {
        case .mac: "laptopcomputer"
        case .nuc, .goRich: "desktopcomputer"
        }
    }

    var isAvailable: Bool { self == .mac }

    var server: GatewayServer? {
        guard isAvailable else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["SPLASH_IOS_GATEWAY"] {
            return GatewayServer(fixture)
        }
        #endif
        return GatewayServer("https://splash.junzerg.cn/hosts/\(rawValue)")
    }
}

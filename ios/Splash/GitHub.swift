import SwiftUI

struct GitHubAPI {
    struct Request: Encodable {
        let kind = "github"
        let action: Action
    }
    struct Action: Encodable {
        let kind: String
        var repository, feed, cursor: String?
        var repositories: [String]?
        var filters: [String: String]?
        var page, number, attempt: Int?
        var run_id, job_id, title, body, project, agent, key, value, previous: String?
    }

    let operations: Operations

    @MainActor func call(_ action: Action) async throws -> Data {
        let response = try await operations.perform(JSONEncoder().encode(Request(action: action)), false)
        try Task.checkCancellation()
        return response
    }

    @MainActor func read<T: Decodable>(_ action: Action) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await call(action))
    }
}

struct GitRepository: Decodable, Identifiable {
    let full_name, owner: String
    let archived, has_issues: Bool
    let project_ids: [String]
    let has_manual_links: Bool?
    var id: String { full_name }
}

private struct GitItem: Decodable, Identifiable {
    let id, repository, kind, title, body, url, state, updated_at, author: String
    let number: Int?
    let assignees, reviewers, labels: [String]
    let branch, checks, review_decision: String?
    var key: String { repository + ":" + id }
    var caption: String {
        let numberLabel = number.map { " · #" + String($0) } ?? ""
        return repository + numberLabel + " · " + kind.replacingOccurrences(of: "_", with: " ")
    }
    var subtitle: String {
        [state, author, checks ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var open: Bool { ["OPEN", "DRAFT"].contains(state) }

    func needs(_ user: String) -> Bool {
        let involved = (assignees + reviewers).contains { $0.lowercased() == user }
        let failed = review_decision == "CHANGES_REQUESTED" || ["FAILURE", "ERROR"].contains(checks ?? "")
        return open && (involved || (author.lowercased() == user && failed))
    }
}

private struct GitScope: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name = ""
    var repositories: [String]?
    var owner = "", linked = false, feed = "all", query = "", status = "all", mode = "loaded"
    var author = "", assignee = "", label = "", review = "", inbox = "inbox"

    // Web distinguishes an unrestricted repository list (null) from [].
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(repositories, forKey: .repositories)
        try c.encode(owner, forKey: .owner)
        try c.encode(linked, forKey: .linked)
        try c.encode(feed, forKey: .feed)
        try c.encode(query, forKey: .query)
        try c.encode(status, forKey: .status)
        try c.encode(mode, forKey: .mode)
        try c.encode(author, forKey: .author)
        try c.encode(assignee, forKey: .assignee)
        try c.encode(label, forKey: .label)
        try c.encode(review, forKey: .review)
        try c.encode(inbox, forKey: .inbox)
    }
}

private struct InboxMarks: Codable {
    struct Mark: Codable {
        struct Snooze: Codable {
            let revision: String
            let until: Double?

            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(revision, forKey: .revision)
                try c.encode(until, forKey: .until)
            }
        }
        var read: String?
        var unread: Bool?
        var snooze: Snooze?
    }
    var baseline = Date.now.ISO8601Format()
    var marks: [String: Mark] = [:]
    func unread(_ item: GitItem) -> Bool {
        let mark = marks[item.key]
        return mark?.unread == true || item.updated_at > (mark?.read ?? baseline)
    }
    func snoozed(_ item: GitItem) -> Bool {
        guard let snooze = marks[item.key]?.snooze, item.updated_at <= snooze.revision else { return false }
        return snooze.until.map { $0 > Date.now.timeIntervalSince1970 * 1000 } ?? true
    }
}

@MainActor
private final class GitInbox: ObservableObject {
    struct Catalog: Decodable { let login: String; let repositories: [GitRepository] }
    struct Page: Decodable { let items: [GitItem]; let next_cursor: String? }
    struct Source: Hashable { let names: [String]; let kind: String }
    let api: GitHubAPI
    @Published var catalog: Catalog?
    @Published var scope = GitScope()
    @Published var marks = InboxMarks()
    @Published var saved: [GitScope] = []
    @Published var items: [GitItem] = []
    @Published var loading = false
    @Published var saving = false
    @Published var error: String?
    @Published var next: [Source: String] = [:]
    @Published private(set) var pending: [Source] = []
    @Published private(set) var failures: [Source: String] = [:]
    @Published private(set) var total = 0
    private var submittedQuery = ""
    var queryChanged: Bool { scope.mode == "github" && submittedQuery != scope.query }
    var failedSources: [Source] { sources.filter { failures[$0] != nil } }
    var done: Int { total - pending.count - failures.count }

    private var settings: [String: String] = [:]
    private var version = UUID()
    private var user: String { catalog?.login.lowercased() ?? "" }
    private func key(_ name: String) -> String { "github." + user + "." + name }

    init(api: GitHubAPI) { self.api = api }

    var repositories: [GitRepository] {
        (catalog?.repositories ?? []).filter { repo in
            (scope.owner.isEmpty || repo.owner == scope.owner) &&
            (!scope.linked || !repo.project_ids.isEmpty) &&
            (scope.repositories?.contains(repo.id) ?? true)
        }
    }

    var visible: [GitItem] {
        let q = scope.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if scope.mode == "loaded" {
                if scope.feed == "needs_me" && !item.needs(user) { return false }
                let text = [item.title, item.repository, item.author, item.number.map(String.init) ?? ""] + item.labels
                if !q.isEmpty && !text.joined(separator: " ").localizedCaseInsensitiveContains(q) { return false }
            }
            if scope.status == "open" && !item.open { return false }
            if scope.status == "closed" && !["CLOSED", "MERGED"].contains(item.state) { return false }
            switch scope.inbox {
            case "all": return true
            case "snoozed": return marks.snoozed(item)
            case "unread": return marks.unread(item) && !marks.snoozed(item)
            default: return !marks.snoozed(item)
            }
        }
    }

    private func value<T: Decodable>(_ key: String) -> T? {
        guard let string = settings[key] else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(string.utf8))
    }

    private func save(_ key: String, _ string: String) async throws {
        if settings[key] == string { return }
        _ = try await api.call(.init(kind: "save", key: key, value: string, previous: settings[key]))
        settings[key] = string
    }

    private func store<T: Encodable>(_ name: String, _ object: T) async throws {
        try await save(name, String(decoding: JSONEncoder().encode(object), as: UTF8.self))
    }

    func refresh() async {
        guard !saving else { return }
        version = UUID()
        loading = true
        error = nil
        do {
            let data: Catalog = try await api.read(.init(kind: "catalog"))
            settings = try await api.read(.init(kind: "settings"))
            catalog = data
            var initial = GitScope()
            initial.repositories = value("github.repositories")
            initial.owner = settings["github.owner"] ?? ""
            initial.linked = settings["github.linked"] == "true"
            initial.feed = settings["github.feed"] ?? "all"
            scope = initial
            saved = value(key("views")) ?? []
            marks = value(key("inbox")) ?? InboxMarks()
            if settings[key("inbox")] == nil { try await store(key("inbox"), marks) }
            await load()
        } catch {
            loading = false
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func apply(_ candidate: GitScope) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await save("github.feed", candidate.feed)
            try await save("github.owner", candidate.owner)
            try await save("github.linked", String(candidate.linked))
            try await store("github.repositories", candidate.repositories)
            scope = candidate
            await load()
        } catch { self.error = error.localizedDescription }
    }

    var activeView: GitScope? { saved.first { $0.id == scope.id } }

    func saveView(named name: String, replacing id: String?) async {
        var view = scope
        view.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !view.name.isEmpty, view.name.utf16.count <= 80 else { return }
        if let id, !saved.contains(where: { $0.id == id }) { return }
        view.id = id ?? UUID().uuidString
        await updateViews(saved.filter { $0.id != view.id } + [view], selecting: view)
    }

    func updateViews(_ list: [GitScope], selecting view: GitScope? = nil) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await store(key("views"), list)
            saved = list
            if let view {
                scope.id = view.id
                scope.name = view.name
            } else if activeView == nil {
                scope.id = UUID().uuidString
                scope.name = ""
            }
        } catch { self.error = error.localizedDescription }
    }

    func mark(_ entries: [GitItem], read: Bool? = nil, snooze: Double? = nil) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var updated = marks
        for item in entries {
            var mark = updated.marks[item.key] ?? .init()
            if let read {
                mark.read = item.updated_at
                mark.unread = !read
            } else if let snooze {
                mark.snooze = .init(revision: item.updated_at, until: snooze == 0 ? nil : Date.now.timeIntervalSince1970 * 1000 + snooze)
            } else { mark.snooze = nil }
            updated.marks[item.key] = mark
        }
        do {
            try await store(key("inbox"), updated)
            marks = updated
        } catch { self.error = error.localizedDescription }
    }

    private var sources: [Source] {
        let search = scope.mode == "github"
        let kinds: [String]
        switch scope.feed {
        case "issue", "pull_request": kinds = [scope.feed]
        case "needs_me": kinds = ["issue", "pull_request"]
        case "branch" where !search: kinds = ["branch"]
        default: kinds = search ? ["issue", "pull_request"] : ["issue", "pull_request", "branch", "activity"]
        }
        return kinds.flatMap { kind -> [Source] in
            let names = repositories.filter { kind != "issue" || $0.has_issues }.map(\.id).sorted()
            let count = search ? 10 : 1
            return stride(from: 0, to: names.count, by: count).map { index in
                Source(names: Array(names.dropFirst(index).prefix(count)), kind: kind)
            }
        }
    }

    func pause() {
        guard loading, !pending.isEmpty else { return }
        version = UUID()
        loading = false
    }

    enum Batch { case fresh, older, resume, retry }

    func load(_ mode: Batch = .fresh) async {
        let batch = UUID()
        version = batch
        loading = true
        error = nil
        defer { if batch == version { loading = false } }
        switch mode {
        case .fresh:
            submittedQuery = scope.query
            items = []
            next = [:]
            failures = [:]
            pending = sources
            total = pending.count
        case .older:
            pending = sources.filter { next[$0] != nil }
            total = pending.count
        case .retry:
            pending = failedSources + pending
            failures = [:]
        case .resume: break
        }
        let query = scope
        let filters = ["text": query.query, "author": query.author, "assignee": query.assignee,
                       "label": query.label, "review": query.review, "state": query.status]
        var seen = Set(items.map(\.key))
        while let source = pending.first {
            guard batch == version, !Task.isCancelled else { return }
            do {
                let cursor = next[source]
                let request: GitHubAPI.Action = query.mode == "github"
                    ? .init(kind: "search", feed: source.kind, cursor: cursor, repositories: source.names, filters: filters)
                    : .init(kind: "page", repository: source.names.first, feed: source.kind, cursor: cursor)
                let page: Page = try await api.read(request)
                guard version == batch, !Task.isCancelled else { return }
                pending.removeFirst()
                next[source] = page.next_cursor
                items.append(contentsOf: page.items.filter { seen.insert($0.key).inserted })
                items.sort { $0.updated_at == $1.updated_at ? $0.id < $1.id : $0.updated_at > $1.updated_at }
            } catch {
                guard !Task.isCancelled, version == batch else { return }
                let reason = error.localizedDescription
                pending.removeFirst()
                failures[source] = reason
                if ["rate limit", "authenticate", "gh auth", "HTTP 401"].contains(where: reason.localizedCaseInsensitiveContains) { break }
            }
        }
    }
}

typealias OpenGitSession = (String, ProjectSession, String) -> Void

struct GitIssueDraft {
    struct Owner: Hashable { let host, login: String }
    var repository = "", title = "", details = ""
    var unknown = false
}

struct LinkedProjectFolders {
    let host: String
    let browse: Bool
    let accept: (ProjectList.Project) -> Bool
}

struct GitHubHome: View {
    let host: String
    @Binding var drafts: [GitIssueDraft.Owner: GitIssueDraft]
    let projects: [ProjectList.Project]
    let folders: LinkedProjectFolders
    let open: OpenGitSession
    @StateObject private var model: GitInbox
    @State private var scopeSheet = false
    @State private var savingView = false
    @State private var replacing: String?
    @State private var name = ""
    @State private var newIssue = false

    init(host: String, projects: [ProjectList.Project], drafts: Binding<[GitIssueDraft.Owner: GitIssueDraft]>, operations: Operations, folders: LinkedProjectFolders, open: @escaping OpenGitSession) {
        self.host = host
        _drafts = drafts
        self.projects = projects
        self.folders = folders
        self.open = open
        _model = StateObject(wrappedValue: GitInbox(api: .init(operations: operations)))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    Text(error).foregroundStyle(.red)
                    Button("Refresh") { Task { await model.refresh() } }
                        .accessibilityIdentifier("ios-github-recover")
                }
            }
            if let catalog = model.catalog {
                Section {
                    Button { scopeSheet = true } label: {
                        Label("Filters · \(model.repositories.count) of \(catalog.repositories.count) repositories", systemImage: "line.3.horizontal.decrease")
                    }.accessibilityIdentifier("ios-github-filters")
                    NavigationLink {
                        GitActions(api: model.api, repositories: model.repositories, projects: projects, open: open)
                    } label: { Label("Actions", systemImage: "play.circle") }
                    .accessibilityIdentifier("ios-github-actions")
                    .disabled(model.repositories.isEmpty)
                    Button("New issue", systemImage: "plus") { newIssue = true }
                        .accessibilityIdentifier("ios-github-new")
                        .disabled(!catalog.repositories.contains { $0.has_issues && !$0.archived })
                } header: { Text("@" + catalog.login) }
                Section {
                    TextField(model.scope.mode == "github" ? "Search GitHub" : "Filter loaded items", text: $model.scope.query)
                        .submitLabel(.search).onSubmit { if model.scope.mode == "github" { Task { await model.load() } } }
                        .accessibilityIdentifier("ios-github-query")
                    HStack {
                        Text(model.scope.feed.replacingOccurrences(of: "_", with: " ").capitalized)
                        Spacer()
                        Menu {
                            if let active = model.activeView {
                                Button("Update saved view") {
                                    replacing = active.id
                                    name = active.name
                                    savingView = true
                                }
                            }
                            Button(model.activeView == nil ? "Save view" : "Save as new view") {
                                replacing = nil
                                name = ""
                                savingView = true
                            }
                            ForEach(model.saved) { view in
                                Menu(view.name) {
                                    Button("Open") { Task { await model.apply(view) } }
                                    Button("Delete", role: .destructive) { Task { await model.updateViews(model.saved.filter { $0.id != view.id }) } }
                                }
                            }
                            Button("Mark visible as read") { Task { await model.mark(model.visible, read: true) } }
                                .disabled(model.visible.isEmpty)
                        } label: {
                            Label(model.activeView?.name ?? "Views", systemImage: "bookmark")
                                .lineLimit(1)
                        }.disabled(model.saving || model.loading)
                        .accessibilityIdentifier("ios-github-views")
                    }
                }
                if model.queryChanged {
                    Button("Search GitHub") { Task { await model.load() } }
                        .accessibilityIdentifier("ios-github-submit")
                } else if model.total > 0 {
                    Section {
                        HStack {
                            Text("\(model.done) of \(model.total) feeds loaded")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .accessibilityIdentifier("ios-github-progress")
                            Spacer()
                            if !model.pending.isEmpty {
                                if model.loading {
                                    Button("Pause") { model.pause() }.accessibilityIdentifier("ios-github-pause")
                                } else {
                                    Button("Resume") { Task { await model.load(.resume) } }
                                        .accessibilityIdentifier("ios-github-resume")
                                }
                            }
                        }
                        if !model.failures.isEmpty {
                            DisclosureGroup("Some results are missing (\(model.failures.count))") {
                                ForEach(model.failedSources, id: \.self) { source in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(source.names.joined(separator: ", ") + " · " + source.kind.replacingOccurrences(of: "_", with: " "))
                                        Text(model.failures[source] ?? "").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.accessibilityIdentifier("ios-github-failures")
                            Button("Retry failed requests") { Task { await model.load(.retry) } }
                                .disabled(model.loading).accessibilityIdentifier("ios-github-retry")
                        }
                    }
                }
                let visible = model.visible
                Section {
                    ForEach(visible, id: \.key) { item in
                        NavigationLink {
                            GitItemDetail(model: model, item: item, projects: projects, folders: folders, open: open)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.caption)
                                    .font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    if model.marks.unread(item) { Circle().fill(Color.accentColor).frame(width: 8, height: 8) }
                                    Text(item.title).font(.headline).lineLimit(3)
                                }
                                Text(item.subtitle)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("ios-github-" + item.kind + "-" + String(item.number ?? 0))
                            .swipeActions { markMenu(item) }
                    }
                    if model.loading { ProgressView() }
                    else if visible.isEmpty && model.failures.isEmpty && model.pending.isEmpty && !model.queryChanged { Text("No matches").foregroundStyle(.secondary) }
                    if !model.next.isEmpty && model.pending.isEmpty && model.failures.isEmpty && !model.queryChanged {
                        Button("Load older items") { Task { await model.load(.older) } }.disabled(model.loading)
                    }
                } header: { Text("\(visible.count) shown · \(model.items.count) loaded") }
            } else if model.loading { ProgressView() }
        }
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.catalog == nil { await model.refresh() } }
        .refreshable { await model.refresh() }
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.load() } }.disabled(model.loading || model.catalog == nil) }
        .sheet(isPresented: $scopeSheet) {
            GitScopeEditor(scope: model.scope, repositories: model.catalog?.repositories ?? []) { candidate in
                Task { await model.apply(candidate) }
            }
        }
        .sheet(isPresented: $newIssue) {
            if let login = model.catalog?.login {
                let owner = GitIssueDraft.Owner(host: host, login: login)
                IssueEditor(model: model, draft: Binding(get: { drafts[owner] ?? GitIssueDraft() }, set: { drafts[owner] = $0 }))
            }
        }
        .alert(replacing == nil ? "Save view" : "Update saved view", isPresented: $savingView) {
            TextField("View name", text: $name)
            Button("Save") {
                let title = name, id = replacing
                Task { await model.saveView(named: title, replacing: id) }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.utf16.count > 80)
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func markMenu(_ item: GitItem) -> some View {
        let unread = model.marks.unread(item)
        Button(unread ? "Read" : "Unread") { Task { await model.mark([item], read: unread) } }.tint(.blue)
        if model.marks.snoozed(item) {
            Button("Wake") { Task { await model.mark([item]) } }.tint(.orange)
        } else {
            Button("Snooze") { Task { await model.mark([item], snooze: 0) } }.tint(.orange)
        }
    }
}

private struct GitScopeEditor: View {
    @State var scope: GitScope
    let repositories: [GitRepository]
    let apply: (GitScope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    private func change(_ matches: [GitRepository], selected: Bool) {
        var names = Set(scope.repositories ?? repositories.map(\.id))
        if selected { names.formUnion(matches.map(\.id)) }
        else { names.subtract(matches.map(\.id)) }
        scope.repositories = names.sorted()
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Source", selection: $scope.mode) {
                        Text("Loaded").tag("loaded")
                        Text("GitHub search").tag("github")
                    }.pickerStyle(.segmented)
                    Picker("Feed", selection: $scope.feed) {
                        Text("All activity").tag("all")
                        Text("Issues").tag("issue")
                        Text("Pull requests").tag("pull_request")
                        if scope.mode == "loaded" {
                            Text("Needs me").tag("needs_me")
                            Text("Branches").tag("branch")
                        }
                    }.onChange(of: scope.mode) {
                        if scope.mode == "github" && ["needs_me", "branch"].contains(scope.feed) { scope.feed = "all" }
                    }
                    Picker("Inbox", selection: $scope.inbox) {
                        ForEach(["inbox", "unread", "snoozed", "all"], id: \.self) { Text($0.capitalized) }
                    }
                    Picker("State", selection: $scope.status) {
                        ForEach(["all", "open", "closed"], id: \.self) { Text($0.capitalized) }
                    }
                }
                if scope.mode == "github" {
                    Section("Search") {
                        TextField("Text", text: $scope.query).accessibilityIdentifier("ios-github-search-text")
                        TextField("Author", text: $scope.author)
                        TextField("Assignee", text: $scope.assignee)
                        TextField("Label", text: $scope.label)
                        Picker("Review", selection: $scope.review) {
                            Text("Any").tag("")
                            ForEach(["required", "approved", "changes_requested", "requested"], id: \.self) {
                                Text($0.replacingOccurrences(of: "_", with: " ").capitalized)
                            }
                        }
                    }.textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Repositories") {
                    Picker("Owner", selection: $scope.owner) {
                        Text("All").tag("")
                        ForEach(Set(repositories.map(\.owner)).sorted(), id: \.self) { Text($0) }
                    }
                    Toggle("Linked projects only", isOn: $scope.linked)
                    TextField("Filter repositories", text: $filter).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .accessibilityIdentifier("ios-github-repo-filter")
                    let selected = repositories.filter { scope.repositories?.contains($0.id) ?? true }
                    Text("\(selected.count) of \(repositories.count) selected")
                        .foregroundStyle(.secondary).accessibilityIdentifier("ios-github-selected")
                    let shown = repositories.filter { filter.isEmpty || $0.id.localizedCaseInsensitiveContains(filter) }
                    Button("All repositories") { scope.repositories = nil }
                    Button("Only matching repositories") { scope.repositories = shown.map(\.id) }
                        .disabled(shown.isEmpty)
                    if !filter.isEmpty && !shown.isEmpty {
                        Button("Select matching") { change(shown, selected: true) }
                        Button("Deselect matching") { change(shown, selected: false) }
                    }
                    ForEach(shown) { repo in
                        Toggle(repo.id, isOn: Binding(get: { scope.repositories?.contains(repo.id) ?? true }, set: { selected in
                            var names = Set(scope.repositories ?? repositories.map(\.id))
                            if selected { names.insert(repo.id) } else { names.remove(repo.id) }
                            scope.repositories = names.sorted()
                        }))
                    }
                }
            }
            .navigationTitle("Filters").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(scope); dismiss() }.accessibilityIdentifier("ios-github-apply") }
            }
        }
    }
}

struct GitHubLink: View {
    let title: String
    let url: String
    var body: some View {
        if let link = URL(string: url), link.scheme == "https", link.host == "github.com" {
            Link(destination: link) { Label(title, systemImage: "arrow.up.right.square") }
        }
    }
}

private struct GitItemDetail: View {
    struct Discussion: Decodable {
        struct Comment: Decodable { let author, body, url, created_at: String }
        let comments: [Comment]
        let has_more: Bool
    }
    @ObservedObject var model: GitInbox
    let item: GitItem
    let projects: [ProjectList.Project]
    let folders: LinkedProjectFolders
    let open: OpenGitSession
    @State private var discussion: Discussion?
    @State private var agents: [StartSession.Agent] = []
    @State private var project = ""
    @State private var agent = ""
    @State private var issue: String?
    @State private var processing = false
    @State private var worktree = true
    @State private var draft = ""
    @State private var retry = 0
    @State private var links: [String] = []
    @State private var addingFolder = false
    @State private var removingLinks = false
    @State private var additions: [ProjectList.Project] = []
    private var choices: [ProjectList.Project] {
        projects + additions.filter { added in !projects.contains { $0.id == added.id } }
    }
    @State private var unknown = false
    private var hasManualLinks: Bool {
        model.catalog?.repositories.first { $0.id == item.repository }?.has_manual_links ?? !links.isEmpty
    }
    private var actionable: Bool { item.number != nil && ["issue", "pull_request"].contains(item.kind) }
    private var pull: Bool { item.kind == "pull_request" }

    var body: some View {
        List {
            Section(item.repository) {
                Text(item.title).font(.title3.bold()).textSelection(.enabled)
                Text([item.state, item.author, item.branch, item.review_decision, item.checks]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline)
                Text(item.updated_at).font(.caption).foregroundStyle(.secondary)
                if !item.labels.isEmpty { Text(item.labels.joined(separator: " · ")) }
                if !item.assignees.isEmpty { LabeledContent("Assigned", value: item.assignees.joined(separator: ", ")) }
                if !item.reviewers.isEmpty { LabeledContent("Reviewers", value: item.reviewers.joined(separator: ", ")) }
                if !item.body.isEmpty { ReplyMarkdown(source: item.body) }
                GitHubLink(title: "Open on GitHub", url: item.url)
                Button("Copy link", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.url }
            }
            if let issue {
                Text(issue).foregroundStyle(.red)
                Button("Refresh details") { retry += 1 }
            }
            if let error = model.error { Text(error).foregroundStyle(.red) }
            if actionable {
                Section("Discussion") {
                    if let discussion {
                        if discussion.comments.isEmpty { Text("No comments").foregroundStyle(.secondary) }
                        ForEach(discussion.comments.indices, id: \.self) { index in
                            let comment = discussion.comments[index]
                            VStack(alignment: .leading, spacing: 8) {
                                Text(comment.author).bold()
                                Text(comment.created_at).font(.caption).foregroundStyle(.secondary)
                                ReplyMarkdown(source: comment.body)
                                GitHubLink(title: "Open comment", url: comment.url)
                            }
                        }
                        if discussion.has_more { GitHubLink(title: "Older comments", url: item.url) }
                    } else if issue == nil { ProgressView() }
                }
                work
            }
            Section {
                Menu("Link project") {
                    ForEach(choices) { entry in
                        Button(entry.name) { link(entry.id) }.disabled(links.contains(entry.id))
                    }
                    Button("Add a project folder…") { addingFolder = true }
                        .accessibilityIdentifier("ios-github-add-project")
                    if hasManualLinks {
                        Button("Remove manual links", role: .destructive) { removingLinks = true }
                    }
                }.accessibilityIdentifier("ios-github-link")
                ForEach(choices.filter { links.contains($0.id) }) { entry in
                    Text(entry.name).foregroundStyle(.secondary)
                        .accessibilityIdentifier("ios-github-linked-" + entry.name)
                }
            }
        }
        .disabled(processing)
        .sheet(isPresented: $addingFolder) {
            AddHostProject(host: folders.host, browse: folders.browse, operations: model.api.operations) { added in
                guard folders.accept(added) else { return }
                if !choices.contains(where: { $0.id == added.id }) { additions.append(added) }
                link(added.id)
            }
        }
        .confirmationDialog("Remove manual links for " + item.repository + "?", isPresented: $removingLinks, titleVisibility: .visible) {
            Button("Remove links", role: .destructive) { link(nil) }
        } message: {
            Text("All manual links for this repository will be removed. Projects detected through Git remotes stay linked.")
        }
        .navigationTitle(item.number.map { "#\($0)" } ?? item.kind.capitalized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                let unread = model.marks.unread(item)
                Button(unread ? "Mark read" : "Mark unread") { Task { await model.mark([item], read: unread) } }
                if model.marks.snoozed(item) {
                    Button("Wake") { Task { await model.mark([item]) } }
                } else {
                    Button("Snooze until activity") { Task { await model.mark([item], snooze: 0) } }
                    Button("Tomorrow at 9 AM") {
                        let day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                        let time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
                        Task { await model.mark([item], snooze: time.timeIntervalSinceNow * 1000) }
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }.disabled(model.saving)
        }
        .task(id: retry) {
            issue = nil
            links = model.catalog?.repositories.first { $0.id == item.repository }?.project_ids ?? []
            if project.isEmpty { project = links.first ?? "" }
            if model.marks.unread(item) { await model.mark([item], read: true) }
            guard actionable else { return }
            if retry == 0 { draft = "Work on \(item.repository) #\(item.number ?? 0) · \(item.title)\n\(item.url)" }
            do {
                discussion = try await model.api.read(.init(kind: "comments", repository: item.repository, feed: item.kind, number: item.number))
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            do {
                agents = try await model.api.operations.read(.init(kind: "agents"))
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    private var work: some View {
        Section {
            Picker("Project", selection: $project) {
                Text("Choose").tag("")
                ForEach(choices) { Text($0.name).tag($0.id) }
            }
            Picker("Agent", selection: $agent) {
                Text("Choose").tag("")
                ForEach(agents) { Text($0.name).tag($0.id) }
            }.accessibilityIdentifier("ios-github-agent")
            if !pull && choices.first(where: { $0.id == project })?.is_git == true {
                Toggle("New Git worktree", isOn: $worktree)
            }
            TextField("Draft", text: $draft, axis: .vertical)
            Button(pull ? "Start from PR revision" : "Start session") {
                processing = true
                Task {
                    defer { processing = false }
                    do {
                        let session: ProjectSession
                        if pull {
                            session = try await model.api.read(.init(kind: "work", repository: item.repository, number: item.number,
                                                                    title: item.title, project: project, agent: agent))
                        } else {
                            let isolated = worktree && choices.first(where: { $0.id == project })?.is_git == true
                            session = try await model.api.operations.read(.init(kind: "create", project: project, agent: agent,
                                                                                 isolation: isolated ? "worktree" : "in_place"))
                        }
                        open(project, session, draft)
                    } catch ConnectionError.messageRejected(let message) { issue = message }
                    catch {
                        unknown = true
                        issue = "Creation unconfirmed. Check project sessions before trying again."
                    }
                }
            }.disabled(agent.isEmpty || project.isEmpty || processing || unknown).accessibilityIdentifier("ios-github-work")
            if processing { ProgressView() }
        } header: { Text("Work on this") } footer: { Text("The session opens with an editable draft. Send it when ready.") }
    }

    private func link(_ selected: String?) {
        processing = true
        Task {
            defer { processing = false }
            do {
                _ = try await model.api.call(.init(kind: "link", repository: item.repository, project: selected))
                model.catalog = try await model.api.read(.init(kind: "catalog"))
                links = model.catalog?.repositories.first { $0.id == item.repository }?.project_ids ?? []
                project = selected ?? links.first ?? ""
            } catch { issue = error.localizedDescription }
        }
    }
}

private struct IssueEditor: View {
    @ObservedObject var model: GitInbox
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: GitIssueDraft
    @State private var preview = false
    @State private var filter = ""
    private var choices: [GitRepository] {
        (model.catalog?.repositories ?? []).filter { $0.has_issues && !$0.archived }
    }
    @State private var confirm = false
    @State private var saving = false
    @State private var issue: String?
    @State private var created: GitItem?

    var body: some View {
        NavigationStack {
            Form {
                if let created {
                    Label("Created #\(created.number ?? 0)", systemImage: "checkmark.circle")
                    Text(created.title)
                    GitHubLink(title: "Open on GitHub", url: created.url)
                } else {
                    TextField("Filter repositories", text: $filter).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Picker("Repository", selection: $draft.repository) {
                        Text("Choose").tag("")
                        ForEach(choices.filter { filter.isEmpty || $0.id == draft.repository || $0.id.localizedCaseInsensitiveContains(filter) }) { Text($0.id).tag($0.id) }
                    }.accessibilityIdentifier("ios-github-repo")
                    TextField("Title", text: $draft.title, axis: .vertical).accessibilityIdentifier("ios-github-title")
                    Picker("Description", selection: $preview) {
                        Text("Write").tag(false)
                        Text("Preview").tag(true)
                    }.pickerStyle(.segmented)
                    if preview {
                        if draft.details.isEmpty { Text("Nothing to preview").foregroundStyle(.secondary) }
                        else { ReplyMarkdown(source: draft.details) }
                    } else {
                        TextField("Description", text: $draft.details, axis: .vertical).lineLimit(3...14)
                            .accessibilityIdentifier("ios-github-body")
                    }
                    if draft.unknown {
                        Text("Publication unconfirmed. Check GitHub before submitting again.").foregroundStyle(.red)
                        Button("I checked · Allow a new submission") { draft.unknown = false }
                    }
                    if let issue { Text(issue).foregroundStyle(.red) }
                    if saving { ProgressView() }
                    Button("Create issue") { confirm = true }
                        .disabled(!choices.contains(where: { $0.id == draft.repository }) || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.title.unicodeScalars.count > 256 || draft.details.unicodeScalars.count > 65536 || draft.unknown)
                        .accessibilityIdentifier("ios-github-create")
                }
            }.disabled(saving)
            .navigationTitle("New issue").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(created == nil ? "Cancel" : "Done") { dismiss() }.disabled(saving) }
            .confirmationDialog("Publish to \(draft.repository)?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Publish issue") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let repository = draft.repository
                            let result: GitItem = try await model.api.read(.init(kind: "create_issue", repository: repository, title: draft.title, body: draft.details))
                            draft = GitIssueDraft()
                            created = result
                            if model.repositories.contains(where: { $0.id == repository }) && ["issue","all"].contains(model.scope.feed) {
                                model.items.insert(result, at: 0)
                            }
                        } catch ConnectionError.messageRejected(let message) { issue = message }
                        catch {
                            draft.unknown = true
                        }
                    }
                }
            }
        }.interactiveDismissDisabled(saving)
    }
}

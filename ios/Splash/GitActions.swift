import SwiftUI

private struct Workflow: Decodable, Identifiable {
    let id, repository, name, path, state, url: String
}

private struct BuildRun: Decodable, Identifiable {
    let id, repository, workflow_id, workflow, title, status, branch, sha, event, actor, updated_at, url: String
    let number, attempt: Int
    let conclusion: String?
}

private struct BuildJob: Decodable, Identifiable {
    struct Step: Decodable { let number: Int; let name, status: String; let conclusion: String? }
    let id, name, status, runner, url: String
    let conclusion: String?
    let steps: [Step]
}

struct GitActions: View {
    private struct Runs: Decodable { let runs: [BuildRun]; let next_page: Int? }
    private struct Workflows: Decodable { let workflows: [Workflow]; let next_page: Int? }
    let api: GitHubAPI
    let repositories: [GitRepository]
    let projects: [ProjectList.Project]
    let open: OpenGitSession
    @State private var runs: [BuildRun] = []
    @State private var workflows: [Workflow] = []
    @State private var repository = ""
    @State private var query = ""
    @State private var branch = ""
    @State private var event = ""
    @State private var status = ""
    @State private var workflow: Workflow?
    @State private var days = 0
    @State private var showWorkflows = false
    @State private var loading = false
    @State private var filters = false
    @State private var next: [String: Int] = [:]
    @State private var issue: String?
    @State private var revision = 0
    @State private var more = false

    private func reload(older: Bool = false) {
        more = older
        revision += 1
    }

    var body: some View {
        List {
            Picker("View", selection: $showWorkflows) {
                Text("Runs").tag(false)
                Text("Workflows").tag(true)
            }.pickerStyle(.segmented).onChange(of: showWorkflows) { reload() }
            if let workflow, !showWorkflows {
                Button("Clear workflow · " + workflow.name) { self.workflow = nil; reload() }
            }
            DisclosureGroup("Filters", isExpanded: $filters) {
                Picker("Repository", selection: $repository) {
                    Text("All in scope").tag("")
                    ForEach(repositories) { Text($0.id).tag($0.id) }
                }
                if !showWorkflows {
                    Picker("Status", selection: $status) {
                        Text("Any").tag("")
                        ForEach(["completed","in_progress","queued","requested","waiting","pending","success","failure","cancelled","timed_out","action_required","neutral","skipped","stale"], id: \.self) {
                            Text($0.replacingOccurrences(of: "_", with: " ").capitalized)
                        }
                    }
                    TextField("Branch", text: $branch)
                    TextField("Event", text: $event)
                    Picker("Created", selection: $days) {
                        Text("Any time").tag(0)
                        ForEach([1, 7, 14, 30, 90], id: \.self) { Text("Last \($0) days") }
                    }
                }
                Button("Apply") { filters = false; workflow = nil; reload() }
            }.autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField("Filter loaded results", text: $query)
            if let issue {
                Text(issue).foregroundStyle(.red)
                Button("Retry") { reload() }
            }
            if showWorkflows {
                ForEach(workflows.filter { matches([$0.name, $0.repository, $0.path]) }) { flow in
                    Section {
                        Button {
                            workflow = flow
                            showWorkflows = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(flow.name).font(.headline)
                                Text(flow.repository + " · " + flow.state.replacingOccurrences(of: "_", with: " ")).font(.caption)
                                Text(flow.path).font(.caption.monospaced())
                            }
                        }
                        .accessibilityIdentifier("ios-github-workflow-" + flow.id)
                        GitHubLink(title: "Open workflow", url: flow.url)
                    }
                }
            } else {
                ForEach(runs.filter { matches([$0.repository,$0.title,$0.workflow,$0.actor,$0.branch,$0.sha,String($0.number)]) }) { run in
                    NavigationLink {
                        let ids = repositories.first { $0.id == run.repository }?.project_ids ?? []
                        RunDetails(api: api, run: run, projects: projects.filter { ids.contains($0.id) }, open: open)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(run.repository + " · " + run.workflow + " #\(run.number)").font(.caption).foregroundStyle(.secondary)
                            Text(run.title).font(.headline)
                            Text([run.conclusion ?? run.status, run.branch, run.actor].joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(run.conclusion == "failure" ? Color.red : Color.secondary)
                        }
                    }.accessibilityIdentifier("ios-github-run-" + run.id)
                }
            }
            if loading { ProgressView() }
            else if !next.isEmpty { Button("Load more") { reload(older: true) } }
            else if showWorkflows ? workflows.isEmpty : runs.isEmpty { Text("No results").foregroundStyle(.secondary) }
        }
        .navigationTitle("Actions").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise") { reload() } }
        .task(id: revision) { await fetch() }
    }

    private func matches(_ values: [String]) -> Bool {
        query.isEmpty || values.joined(separator: " ").localizedCaseInsensitiveContains(query)
    }

    private func fetch() async {
        loading = true
        issue = nil
        if !more { next = [:]; runs = []; workflows = [] }
        let scope = (showWorkflows ? nil : workflow?.repository) ?? repository
        let names = repositories.map(\.id).filter { (scope.isEmpty || $0 == scope) && (!more || next[$0] != nil) }
        let since = Date.now.addingTimeInterval(-Double(days) * 86400).ISO8601Format().prefix(10)
        var filter = ["status": status, "branch": branch, "event": event, "created": days == 0 ? "" : ">=" + String(since)]
        filter["workflow_id"] = workflow?.id
        for name in names {
            if Task.isCancelled { return }
            let page = next[name] ?? 1
            do {
                if showWorkflows {
                    let data: Workflows = try await api.read(.init(kind: "workflows", repository: name, page: page))
                    guard !Task.isCancelled else { return }
                    next[name] = data.next_page
                    workflows += data.workflows
                } else {
                    let data: Runs = try await api.read(.init(kind: "runs", repository: name, filters: filter, page: page))
                    guard !Task.isCancelled else { return }
                    next[name] = data.next_page
                    runs += data.runs
                    runs.sort { $0.updated_at > $1.updated_at }
                }
            } catch {
                guard !Task.isCancelled else { return }
                issue = name + " · " + error.localizedDescription
                if issue?.localizedCaseInsensitiveContains("rate limit") == true { break }
            }
        }
        loading = false
    }
}

private struct RunDetails: View {
    struct Jobs: Decodable { let jobs: [BuildJob]; let next_page: Int? }
    let api: GitHubAPI
    let run: BuildRun
    let projects: [ProjectList.Project]
    let open: OpenGitSession
    struct Linked: Decodable {
        let project: String
        let branch: String?
        let session: ProjectSession
    }
    @State private var links: [Linked] = []
    @State private var attempt = 0
    @State private var jobsRequest = UUID()
    @State private var jobs: [BuildJob] = []
    @State private var next: Int? = 1
    @State private var issue: String?
    @State private var loading = false

    var body: some View {
        List {
            Section(run.repository) {
                Text(run.title).font(.headline)
                LabeledContent(attempt == 0 ? "Result" : "Latest result", value: run.conclusion ?? run.status)
                    .accessibilityIdentifier("ios-github-run-result")
                if run.attempt > 1 {
                    Picker("Attempt", selection: $attempt) {
                        Text("Latest · \(run.attempt)").tag(0)
                        ForEach(1..<run.attempt, id: \.self) { Text(String($0)) }
                    }.accessibilityIdentifier("ios-github-attempt")
                } else { LabeledContent("Attempt", value: String(run.attempt)) }
                LabeledContent("Branch", value: run.branch)
                Text(run.sha).font(.caption.monospaced()).textSelection(.enabled)
                Text(run.actor + " · " + run.event.replacingOccurrences(of: "_", with: " ") + " · " + run.updated_at).font(.caption)
                GitHubLink(title: "Open run", url: run.url)
            }
            if !projects.isEmpty {
                Section("Splash workspaces") {
                    ForEach(projects) { project in
                        Text(project.name).font(.headline)
                        ForEach(links.filter { $0.project == project.id && $0.branch == run.branch }, id: \.session.id) { row in
                            Button(row.session.title) { open(row.project, row.session, "") }
                        }
                    }
                }
            }
            ForEach(jobs) { job in
                Section(job.name) {
                    LabeledContent(job.runner.isEmpty ? "Job" : job.runner, value: job.conclusion ?? job.status)
                    if job.status == "completed" {
                        NavigationLink("View log") { JobLog(api: api, repository: run.repository, job: job) }
                            .accessibilityIdentifier("ios-github-log-" + job.id)
                    }
                    GitHubLink(title: "Open job", url: job.url)
                    ForEach(job.steps, id: \.number) { step in
                        LabeledContent(step.name, value: step.conclusion ?? step.status)
                    }
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            if loading { ProgressView() }
            else if next != nil { Button(issue == nil ? "More jobs" : "Retry") { Task { await load() } } }
        }
        .navigationTitle(run.workflow + " #\(run.number)")
        .task(id: attempt) {
            jobs = []
            next = 1
            await load()
        }
        .task {
            if !projects.isEmpty {
                do { links = try await api.operations.read(.init(kind: "library", query: "")) }
                catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
        }
        .refreshable { if !loading { next = 1; jobs = []; await load() } }
    }

    private func load() async {
        guard let page = next else { return }
        loading = true
        let request = UUID()
        jobsRequest = request
        let selected = attempt
        defer { if jobsRequest == request { loading = false } }
        do {
            let data: Jobs = try await api.read(.init(kind: "jobs", repository: run.repository, page: page, attempt: attempt == 0 ? run.attempt : attempt, run_id: run.id))
            guard jobsRequest == request, attempt == selected, !Task.isCancelled else { return }
            jobs += data.jobs
            next = data.next_page
            issue = nil
        } catch {
            guard jobsRequest == request, attempt == selected, !Task.isCancelled else { return }
            issue = error.localizedDescription
        }
    }
}

private struct JobLog: View {
    struct Log: Decodable { let text: String; let truncated: Bool }
    let api: GitHubAPI
    let repository: String
    let job: BuildJob
    @State private var lines: [String] = []
    @State private var query = ""
    @State private var retry = 0
    @State private var issue: String?
    @State private var loaded = false
    @State private var truncated = false

    var body: some View {
        let visible = query.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(query) }
        VStack {
            TextField("Find lines", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal)
                .accessibilityIdentifier("ios-github-log-query")
            if let issue {
                Text(issue).foregroundStyle(.red)
                Button("Retry") { retry += 1 }
            } else if !loaded { ProgressView() }
            if truncated { Text("GitHub returned a partial log").font(.caption) }
            if loaded && visible.isEmpty { Text("No matching lines") }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(visible.indices, id: \.self) { index in
                        Text(visible[index]).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }.padding()
            }
        }
        .navigationTitle(job.name)
        .toolbar { Button("Copy lines", systemImage: "doc.on.doc") { UIPasteboard.general.string = visible.joined(separator: "\n") }.disabled(visible.isEmpty) }
        .task(id: retry) {
            issue = nil
            do {
                let value: Log = try await api.read(.init(kind: "log", repository: repository, job_id: job.id))
                let clean = value.text.replacingOccurrences(of: "\u{1b}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
                lines = clean.components(separatedBy: .newlines)
                truncated = value.truncated
                loaded = true
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}

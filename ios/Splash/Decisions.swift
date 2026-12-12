import SwiftUI

struct Controls: Decodable {
    struct Option: Decodable, Identifiable {
        struct Choice: Decodable { let value, name: String }
        let id, name, current: String
        let category: String?
        var selectedName: String { choices.first { $0.value == current }?.name ?? current }
        var role: String { category ?? id }
        let choices: [Choice]
    }
    struct Command: Decodable { let name, description: String; let hint: String? }
    struct Queue: Decodable {
        struct Message: Decodable, Identifiable {
            struct File: Decodable, Identifiable { let id, name: String }
            let id, text: String
            let attachments: [File]?
        }
        struct Edit: Decodable { let id, token: String }
        let items: [Message]
        let phase: String
        let editing: Edit?
        let steering: String?
    }
    let options: [Option]
    var configurable: [Option] { options.filter { !$0.choices.isEmpty } }
    var modelLabel: String {
        let text = configurable.filter { ["model", "thought_level"].contains($0.role) }
            .map(\.selectedName).filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? "Settings" : text
    }
    let goal: SessionGoal?
    let goal_actions: [String]?
    let usage: SessionUsage?
    let can_check_quota, can_download: Bool?
    let goal_elapsed_ms: Double?
    let commands: [Command]
    let queue: Queue
    let can_steer, image_input: Bool
}

extension Controls.Queue {
    var changing: Bool { phase == "sending" || steering != nil }

    func canSteer(_ item: Message, controls: Controls, session: ProjectSession) -> Bool {
        phase != "unconfirmed" && controls.can_steer && session.status == "running" && item.attachments?.isEmpty != false
    }
}

extension Operations {
    func changeQueue(_ action: OperationBody.QueueChange, session: String) async throws {
        if action.kind == "up" {
            try await write(.init(kind: "move_up", session: session, queue_item: action.item))
        } else {
            try await write(.init(kind: "queue", session: session, action: action))
        }
    }
}

private struct QueueActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

struct PendingMessages: View {
    let controls: Controls
    let session: ProjectSession
    let operations: Operations
    let offline: Bool
    let open: (String?) -> Void
    @State private var selected: String?
    @State private var busy = false
    let reportError: (String) -> Void
    private var queue: Controls.Queue { controls.queue }

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            ForEach(queue.items) { item in
                VStack(alignment: .trailing, spacing: 0) {
                    Button {
                        selected = item.id
                    } label: {
                        HStack(spacing: 6) {
                            Label(status(item), systemImage: "text.line.first.and.arrowtriangle.forward")
                            Image(systemName: "ellipsis")
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .foregroundStyle(Color("WorkspaceMuted"))
                    .accessibilityIdentifier("ios-pending-menu")
                    .disabled(offline || busy || queue.changing)
                    .popover(isPresented: Binding(
                        get: { selected == item.id },
                        set: { if !$0 { selected = nil } }
                    )) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.text).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                            Divider().padding(.vertical, 6)
                            if queue.editing == nil {
                                Button("Edit message", systemImage: "pencil") { selected = nil; open(item.id) }
                                if queue.canSteer(item, controls: controls, session: session) {
                                    Button("Steer now", systemImage: "arrow.turn.up.right") { selected = nil; update("steer", item) }
                                }
                                if queue.items.first?.id != item.id && queue.phase != "unconfirmed" {
                                    Button("Move up", systemImage: "arrow.up") { selected = nil; update("up", item) }
                                }
                                Button("Cancel message", systemImage: "trash", role: .destructive) { selected = nil; update("withdraw", item) }
                            }
                            Button("Manage queue", systemImage: "list.bullet") { selected = nil; open(nil) }
                        }
                        .buttonStyle(QueueActionStyle())
                        .disabled(offline || busy || queue.changing)
                        .padding()
                        .frame(idealWidth: 260, maxWidth: 320)
                        .presentationCompactAdaptation(.popover)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if !item.text.isEmpty { Text(item.text).lineLimit(6) }
                        ForEach(item.attachments ?? []) { Label($0.name, systemImage: "paperclip").font(.footnote) }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).stroke(.primary.opacity(0.13)))
                    .padding(.leading, 32)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func status(_ item: Controls.Queue.Message) -> String {
        if queue.editing?.id == item.id { return "Editing" }
        if queue.steering == item.id { return "Steering" }
        if queue.phase == "paused" { return "Paused" }
        // A restart can leave the whole batch unconfirmed, including a steer.
        // Never describe an uncertain delivery as safely waiting.
        if queue.phase == "unconfirmed" { return "Delivery unconfirmed" }
        if queue.phase == "sending" { return "Queue sending" }
        return "Queued"
    }

    private func update(_ kind: String, _ item: Controls.Queue.Message) {
        guard !busy, !offline, !queue.changing else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operations.changeQueue(.init(kind: kind, item: item.id), session: session.id) }
            catch { reportError(error.localizedDescription) }
        }
    }
}

struct QueueView: View {
    let controls: Controls
    let session: ProjectSession
    let operations: Operations
    let offline: Bool
    var initialEdit: String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var issue: String?
    @State private var busy = false
    @State private var editing: String?
    @State private var removed: Set<String> = []
    private var queue: Controls.Queue { controls.queue }

    var body: some View {
        NavigationStack {
            List {
                if offline { Text("Disconnected. Changes are paused.") }
                if let issue { Text(issue).foregroundStyle(.red) }
                if queue.items.isEmpty { Text("No queued messages") }
                if queue.phase == "unconfirmed" {
                    Text("Delivery unknown. Check the conversation before resuming.")
                }
                ForEach(queue.items) { item in
                    VStack(alignment: .leading, spacing: 12) {
                        if let files = item.attachments {
                            ForEach(files) { file in
                                if editing == item.id, queue.editing?.id == item.id {
                                    Toggle(file.name, isOn: Binding(
                                        get: { !removed.contains(file.id) },
                                        set: { keep in
                                            if keep { removed.remove(file.id) } else { removed.insert(file.id) }
                                        }
                                    ))
                                } else { Label(file.name, systemImage: "paperclip") }
                            }
                        }
                        if let edit = queue.editing, edit.id == item.id, editing == item.id {
                            TextField("Message", text: $text, axis: .vertical)
                            HStack {
                                Button("Save") { update(.init(kind: "save", token: edit.token, text: text, remove_attachments: Array(removed))) }
                                Button("Cancel") { update(.init(kind: "cancel_edit", token: edit.token)) }
                            }
                        } else {
                            Text(item.text)
                            if queue.editing == nil {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 94))], alignment: .leading, spacing: 8) {
                                    Button("Edit") {
                                        beginEdit(item)
                                    }
                                    if queue.items.first?.id != item.id && queue.phase != "unconfirmed" {
                                        Button("Move up") { update(.init(kind: "up", item: item.id)) }
                                    }
                                    if queue.canSteer(item, controls: controls, session: session) {
                                        Button("Steer") { update(.init(kind: "steer", item: item.id)) }
                                    }
                                    Button("Remove", role: .destructive) { update(.init(kind: "withdraw", item: item.id)) }
                                }
                            } else if let edit = queue.editing, edit.id == item.id {
                                Text("An edit is open on another screen.")
                                Button("Cancel open edit", role: .destructive) { update(.init(kind: "cancel_edit", token: edit.token)) }
                            }
                        }
                    }.buttonStyle(.bordered)
                }
                if ["paused", "unconfirmed"].contains(queue.phase) && session.status == "idle" {
                    Button("Resume queue") { update(.init(kind: "resume")) }
                }
            }
            .disabled(offline || busy || queue.changing)
            .task {
                if let initialEdit, let item = queue.items.first(where: { $0.id == initialEdit }) {
                    beginEdit(item)
                }
            }
            .navigationTitle("Queue · " + queue.phase)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled((editing != nil || busy) && !offline)
            .toolbar { Button("Done") { dismiss() }.disabled((editing != nil || busy) && !offline) }
            .onChange(of: queue.editing?.id) { if queue.editing?.id != editing { editing = nil } }
            .onChange(of: queue.items.map(\.id)) {
                if let editing, !queue.items.contains(where: { $0.id == editing }) { self.editing = nil }
            }
        }
    }

    private func beginEdit(_ item: Controls.Queue.Message) {
        guard !offline, !busy, queue.editing == nil, !queue.changing else { return }
        removed = []
        text = item.text
        editing = item.id
        update(.init(kind: "edit", item: item.id))
    }

    private func update(_ action: OperationBody.QueueChange) {
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                try await operations.changeQueue(action, session: session.id)
            }
            catch { issue = error.localizedDescription; if queue.editing == nil { editing = nil } }
        }
    }
}

// Render only an exact single replacement. Extra fields can change the
// meaning of the request, so keep other formats visible in full.
private struct EditRequest {
    let path, before, after: String

    init?(_ input: String) {
        guard input.utf8.count <= 32_000,
              let fields = try? JSONDecoder().decode([String: String].self, from: Data(input.utf8)),
              fields.count == 3, let path = fields["Path"], !path.isEmpty,
              let before = fields["Target"], let after = fields["Replacement"] else { return nil }
        self.path = path
        self.before = before
        self.after = after
    }
}

struct DecisionView: View {
    let entry: ConversationEntry
    let tool: ConversationEntry?
    let session: String
    let host: String
    let agent: String
    let operations: Operations
    @State private var busy = false
    @State private var issue: String?
    @State private var answers: [String: String] = [:]
    @State private var selections: [String: [String]] = [:]

    private struct Schema: Decodable {
        struct Choice: Decodable { let const: String; let title, description: String? }
        struct Items: Decodable { let anyOf: [Choice]?; let `enum`: [String]? }
        struct Field: Decodable {
            struct Meta: Decodable {
                struct Codex: Decodable { let isSecret: Bool? }
                let codex: Codex?
            }
            let type: String
            let title, description: String?
            let oneOf: [Choice]?
            let `enum`, enumNames: [String]?
            let items: Items?
            let minItems, maxItems, minLength, maxLength: Int?
            let minimum, maximum: Double?
            let _meta: Meta?
            var choices: [Choice] {
                if let choices = oneOf ?? items?.anyOf { return choices }
                let values = self.enum ?? items?.enum ?? (type == "boolean" ? ["true", "false"] : [])
                return values.enumerated().map { index, value in
                    let title = enumNames.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                    return Choice(const: value, title: title, description: nil)
                }
            }
        }
        let properties: [String: Field]
        let required: [String]?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(agent) · \(host)").font(.caption)
            Text(entry.title ?? entry.message ?? "Request").font(.headline)
            if entry.kind == "permission" {
                if let command = tool?.input, !command.isEmpty, command != entry.title {
                    if tool?.tool_kind == "edit", let change = EditRequest(command) {
                        Text(verbatim: change.path).font(.caption.monospaced()).textSelection(.enabled)
                        CodePanel(language: "Before", source: change.before)
                        CodePanel(language: "After", source: change.after)
                        DisclosureGroup("Full input") {
                            CodePanel(language: "Input", source: command)
                        }
                    } else {
                        CodePanel(language: "Input", source: command)
                    }
                }
                ForEach(entry.options ?? [], id: \.id) { choice in
                    Button(choice.name, role: choice.kind.hasPrefix("reject") ? .destructive : nil) {
                        submit(option: choice.id)
                    }.buttonStyle(.bordered).accessibilityIdentifier("ios-permission-option")
                }
            } else {
                if let json = entry.schema_json, let schema = try? JSONDecoder().decode(Schema.self, from: Data(json.utf8)) {
                    ForEach(schema.properties.keys.sorted(), id: \.self) { key in
                        if let field = schema.properties[key] { input(key, field) }
                    }
                    Button("Send answer") { answer(schema) }.buttonStyle(.borderedProminent).accessibilityIdentifier("ios-answer")
                } else { Text("Unsupported question format") }
                Button("Decline", role: .destructive) { submit() }
            }
            if busy { ProgressView() }
            if let issue { Text(issue).foregroundStyle(.red) }
        }
        .disabled(busy)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private func input(_ key: String, _ field: Schema.Field) -> some View {
        Text(field.title ?? key).font(.subheadline.bold())
        if let description = field.description { Text(description).font(.caption) }
        if !field.choices.isEmpty {
            ForEach(field.choices, id: \.const) { choice in
                let multi = field.type == "array"
                let chosen = multi ? selections[key, default: []].contains(choice.const) : answers[key] == choice.const
                Button {
                    if !multi { answers[key] = choice.const }
                    else if chosen { selections[key]?.removeAll { $0 == choice.const } }
                    else { selections[key, default: []].append(choice.const) }
                } label: {
                    Label(choice.title ?? choice.const, systemImage: chosen ? "checkmark.circle.fill" : "circle")
                }.buttonStyle(.plain).accessibilityIdentifier("ios-choice-" + choice.const)
                if let note = choice.description { Text(note).font(.caption) }
            }
        } else if field._meta?.codex?.isSecret == true {
            SecureField("Answer", text: Binding(get: { answers[key] ?? "" }, set: { answers[key] = $0 })).textFieldStyle(.roundedBorder)
        } else {
            TextField("Answer", text: Binding(get: { answers[key] ?? "" }, set: { answers[key] = $0 }), axis: .vertical).textFieldStyle(.roundedBorder).accessibilityIdentifier("ios-answer-" + key)
        }
    }

    private func answer(_ schema: Schema) {
        var result: [String: Any] = [:]
        for (key, field) in schema.properties {
            let required = schema.required?.contains(key) == true
            issue = "Check " + (field.title ?? key)
            if field.type == "array" {
                let values = selections[key] ?? []
                guard values.count >= (field.minItems ?? (required ? 1 : 0)), values.count <= (field.maxItems ?? Int.max) else { return }
                if required || !values.isEmpty { result[key] = values }
            } else if let text = answers[key], !text.isEmpty {
                switch field.type {
                case "integer", "number":
                    guard let value = Double(text), value.isFinite, value >= (field.minimum ?? -.infinity),
                          value <= (field.maximum ?? .infinity), field.type != "integer" || value.rounded() == value else { return }
                    result[key] = value
                case "boolean": result[key] = text == "true"
                default:
                    guard text.count >= (field.minLength ?? 0), text.count <= (field.maxLength ?? Int.max) else { return }
                    result[key] = text
                }
            } else if required { return }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: result) else { return }
        submit(answer: String(decoding: data, as: UTF8.self))
    }

    private func submit(option: String? = nil, answer: String? = nil) {
        guard let request = entry.request_id, !busy else { return }
        busy = true
        issue = nil
        Task {
            do {
                try await operations.write(.init(kind: entry.kind, session: session, option: option, request: request, answer: answer))
            } catch { busy = false; issue = error.localizedDescription }
        }
    }
}

struct SessionGoal: Codable {
    let objective, status: String
    let timeUsedSeconds, tokensUsed, tokenBudget, iterations: Int?
    let lastReason: String?

    static func label(_ state: String) -> String {
        switch state {
        case "active": "Pursuing goal"
        case "blocked": "Goal blocked"
        case "paused": "Goal paused"
        case "complete": "Goal complete"
        case "limited": "Goal limited"
        default: "Goal"
        }
    }
}

struct GoalPanel: View {
    let controls: Controls
    let session: ProjectSession
    let operations: Operations
    let offline: Bool
    @Binding var showing: Bool
    @Binding var draft: ConversationDraft
    @State private var original: SessionGoal?
    @State private var objective = ""
    @State private var editing = false
    @State private var deleting = false
    @State private var pending = false
    @State private var issue: String?
    @State private var elapsed: Double = 0
    @State private var since: ContinuousClock.Instant?
    @State private var timedGoal: String?

    private var goal: SessionGoal? { controls.goal }
    private var actions: [String] { controls.goal_actions ?? [] }
    private var unavailable: Bool { offline || ["starting", "exited", "error"].contains(session.status) }
    private var ticking: Bool { !unavailable && session.status == "running" && goal?.status == "active" }
    private var stale: Bool { original?.objective != goal?.objective || original?.status != goal?.status }
    private var trimmed: String { objective.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var clarification: String { draft.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAppend: Bool {
        session.status == "idle" && goal?.status == "blocked" && actions.contains("resume") &&
        actions.contains("set") && draft.files.isEmpty && !draft.sending && !draft.deliveryUnknown &&
        !clarification.isEmpty && controls.queue.items.isEmpty
    }

    private func seconds() -> Double {
        guard let since else { return elapsed }
        let interval = since.duration(to: .now).components
        return elapsed + Double(interval.seconds) + Double(interval.attoseconds) / 1e18
    }

    private func observe() {
        let previous = timedGoal == goal?.objective ? seconds() : 0
        timedGoal = goal?.objective
        elapsed = max(previous, Double(goal?.timeUsedSeconds ?? 0), (controls.goal_elapsed_ms ?? 0) / 1000)
        since = ticking ? .now : nil
    }

    private func reset() {
        original = goal
        objective = goal?.objective ?? ""
        issue = nil
    }

    private func apply(_ command: String, append: Bool = false) {
        guard !pending, !unavailable, actions.contains(command), !stale else { return }
        let message = draft.text
        let value = append ? (original?.objective ?? "") + "\n\n" + clarification : trimmed
        if command == "set", value.unicodeScalars.count > 4000 {
            issue = "The updated goal exceeds 4,000 characters."
            return
        }
        pending = true
        issue = nil
        Task { @MainActor in
            defer { pending = false }
            do {
                try await operations.write(.init(kind: "goal", session: session.id, command: command,
                                                 objective: command == "set" ? value : nil,
                                                 expected: .init(goal: original)))
                if append && draft.text == message && !draft.sending && !draft.deliveryUnknown {
                    draft.text = ""
                    draft.request = nil
                }
                showing = false
            } catch { issue = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let goal {
                Button { showing = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: goal.status == "complete" ? "checkmark.circle.fill" : "target")
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(unavailable ? "Last goal" : SessionGoal.label(goal.status)).font(.subheadline.weight(.medium))
                            if goal.status != "complete" {
                                Text(goal.objective).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        TimelineView(.periodic(from: .now, by: ticking ? 1 : 3600)) { _ in
                            let time = Int(seconds())
                            Text(String(format: "%d:%02d", time / 60, time % 60))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).background(.regularMaterial)
                .accessibilityIdentifier("ios-goal-bar")
            }
        }
        .onChange(of: ticking, initial: true) { observe() }
        .onChange(of: goal?.objective) { observe() }
        .onChange(of: goal?.timeUsedSeconds) { observe() }
        .onChange(of: controls.goal_elapsed_ms) { observe() }
        .sheet(isPresented: $showing) {
            NavigationStack {
                Form {
                    if let issue { Text(issue).foregroundStyle(.red) }
                    if stale {
                        Section {
                            Text("The goal changed on another screen. Your draft has been kept.")
                            if let goal { Text(goal.objective).textSelection(.enabled) }
                            Button("Load latest goal") { reset(); editing = goal == nil }
                        }
                    }
                    if editing {
                        Section("Objective") {
                            TextField("What should the agent accomplish?", text: $objective, axis: .vertical)
                                .lineLimit(3...12).disabled(pending)
                                .accessibilityIdentifier("ios-goal-objective")
                            Text("\(trimmed.unicodeScalars.count) / 4,000").font(.caption).foregroundStyle(.secondary)
                            if trimmed == "clear" { Text("Choose an objective other than “clear”.") }
                            Button("Save goal") { apply("set") }
                                .disabled(stale || trimmed.isEmpty || trimmed == "clear" || trimmed.unicodeScalars.count > 4000 ||
                                          trimmed == original?.objective || !actions.contains("set") || unavailable || pending)
                                .accessibilityIdentifier("ios-goal-save")
                            Button("Reset") { reset() }.disabled(pending || stale)
                        }
                    } else if let goal {
                        Section(SessionGoal.label(goal.status)) {
                            Text(goal.objective).textSelection(.enabled)
                            if let reason = goal.lastReason { Text(reason).foregroundStyle(.secondary) }
                            if let time = goal.timeUsedSeconds { LabeledContent("Agent time", value: "\(time)s") }
                            if let tokens = goal.tokensUsed {
                                LabeledContent("Tokens", value: tokens.formatted() + (goal.tokenBudget.map { " / " + $0.formatted() } ?? ""))
                            }
                            if let count = goal.iterations { LabeledContent("Iterations", value: count.formatted()) }
                        }
                        Section {
                            if goal.status == "active" && actions.contains("pause") {
                                Button("Pause goal", systemImage: "pause") { apply("pause") }.accessibilityIdentifier("ios-goal-pause")
                            }
                            if ["blocked", "paused"].contains(goal.status) && actions.contains("resume") {
                                Button("Resume goal", systemImage: "play") { apply("resume") }.accessibilityIdentifier("ios-goal-resume")
                                if canAppend {
                                    Text(clarification).font(.subheadline)
                                    Button("Append message and resume") { apply("set", append: true) }
                                        .accessibilityIdentifier("ios-goal-append")
                                }
                            }
                            if actions.contains("set") {
                                Button("Edit goal", systemImage: "pencil") { editing = true }.accessibilityIdentifier("ios-goal-edit")
                            }
                            if actions.contains("clear") {
                                Button("Delete goal", role: .destructive) { deleting = true }.accessibilityIdentifier("ios-goal-clear")
                            }
                        }.disabled(stale || unavailable || pending)
                    }
                    if pending { ProgressView() }
                }
                .navigationTitle(editing ? "Set goal" : "Goal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Close") { showing = false }.disabled(pending) }
                .interactiveDismissDisabled(pending)
                .onAppear { reset(); editing = goal == nil }
                .alert("Delete goal?", isPresented: $deleting) {
                    Button("Cancel", role: .cancel) {}
                    Button("Delete", role: .destructive) { apply("clear") }
                } message: { Text("The conversation will stay in Splash.") }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct SessionUsage: Decodable {
    struct Number: Decodable { let label: String; let value: Double }
    let used, size: Double
    let cost_usd: Double?
    let extra: [Number]
    var fraction: Double { size > 0 ? min(1, max(0, used / size)) : 0 }
}

struct AccountUsageView: View {
    struct Quota: Decodable {
        struct Window: Decodable {
            let label: String
            let group, resets_at: String?
            let remaining_percent: Double
        }
        let windows: [Window]
        let credits: String?
    }
    let session: ProjectSession
    let controls: Controls
    let operations: Operations
    @Environment(\.dismiss) private var dismiss
    @State private var quota: Quota?
    @State private var loading = false
    @State private var failed = false
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            List {
                if controls.can_check_quota == true {
                    Section("Subscription quota") {
                        if let quota {
                            ForEach(Array(quota.windows.enumerated()), id: \.offset) { _, window in
                                VStack(alignment: .leading, spacing: 8) {
                                    if let group = window.group { Text(group).font(.caption).foregroundStyle(.secondary) }
                                    LabeledContent(window.label, value: "\(Int(window.remaining_percent.rounded()))% left")
                                    ProgressView(value: min(100, max(0, window.remaining_percent)), total: 100)
                                    if let raw = window.resets_at,
                                       let date = (try? Date(raw, strategy: .iso8601)) ??
                                        (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true))) {
                                        Text("Resets \(date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical, 5)
                            }
                            if let credits = quota.credits { LabeledContent("Extra credits", value: credits) }
                        } else if loading {
                            ProgressView("Checking quota on the agent host…")
                        } else {
                            Text(failed ? "Quota check failed. Try refreshing." : "Quota is unavailable for this agent or account.")
                            if session.agentID == "claude", let url = URL(string: "https://claude.ai/settings/usage") {
                                Link("Claude usage settings", destination: url)
                            }
                        }
                    }
                }
                Section("Session context") {
                    if let usage = controls.usage, usage.size > 0 {
                        LabeledContent("Context", value: usage.fraction.formatted(.percent.precision(.fractionLength(0))))
                        ProgressView(value: usage.fraction)
                        LabeledContent("Tokens", value: usage.used.formatted() + " / " + usage.size.formatted())
                        if let cost = usage.cost_usd { LabeledContent("Cost", value: cost.formatted(.currency(code: "USD"))) }
                        ForEach(Array(usage.extra.enumerated()), id: \.offset) { _, number in
                            LabeledContent(number.label, value: number.value.formatted())
                        }
                    } else { Text("Context usage appears when the agent reports it.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(session.agentName + " usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if controls.can_check_quota == true {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Refresh quota", systemImage: "arrow.clockwise") { refresh += 1 }
                            .disabled(loading).accessibilityIdentifier("ios-quota-refresh")
                    }
                }
            }
            .task(id: refresh) {
                guard controls.can_check_quota == true else { return }
                loading = true
                failed = false
                defer { loading = false }
                do {
                    let result: Quota? = try await operations.read(.init(kind: "quota", session: session.id))
                    if !Task.isCancelled { quota = result }
                } catch {
                    if !Task.isCancelled { quota = nil; failed = true }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

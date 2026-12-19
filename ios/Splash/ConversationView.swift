import SwiftUI
import PhotosUI
import QuickLook

func conversationQuery(session: String, cursor: String?) -> [URLQueryItem] {
    var query = [URLQueryItem(name: "session", value: session)]
    if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
    return query
}

func conversationPrompt(_ url: URL, session: String, text: String) throws -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 205)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(["session": session, "text": text])
    return request
}

func conversationCancel(_ url: URL, session: String) throws -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(["session": session])
    return request
}

func checkPromptReply(_ body: Data, status: Int?) throws {
    switch status {
    case 204: return
    case 401: throw ConnectionError.sessionExpired
    case 403: throw ConnectionError.tokenRejected
    case 400, 404, 409, 429, 503:
        let message = String(decoding: body, as: UTF8.self)
        throw ConnectionError.messageRejected(message.isEmpty ? "Splash could not accept the message. Try again." : message)
    default: throw ConnectionError.unexpectedResponse
    }
}

struct ConversationDraft: Codable {
    var reviewDraft: ReviewDraft?
    var files: [DraftFile] = []
    var request: String?
    var steering = false
    var text = ""
    var sending = false
    var deliveryUnknown = false
    var isEmpty: Bool { text.isEmpty && files.isEmpty && !sending && !deliveryUnknown }
}

struct ConversationUpdate: Decodable {
    let cursor: String
    let replaceFrom: Int
    var conversation: Conversation

    enum CodingKeys: String, CodingKey {
        case cursor, conversation
        case replaceFrom = "replace_from"
    }
}

struct Conversation: Decodable {
    let session: ProjectSession
    let readOnly: Bool
    let queued: Int
    let canCancel: Bool?
    let controls: Controls?
    var entries: [ConversationEntry]

    enum CodingKeys: String, CodingKey {
        case session, entries, queued, controls
        case canCancel = "can_cancel"
        case readOnly = "read_only"
    }
}

struct ConversationEntry: Decodable {
    struct PlanItem: Decodable {
        let content: String
        let status: String
    }

    struct Content: Decodable { let type: String; let path, text, old, new: String? }
    struct Attachment: Decodable, Identifiable { let id, name: String }
    let content: [Content]?
    let attachments: [Attachment]?
    let tool_kind: String?
    struct Location: Decodable, Hashable {
        let path: String
        let line: Int?
        var label: String { path + (line.flatMap { $0 > 0 ? ":\($0)" : nil } ?? "") }
    }
    struct Permission: Decodable { let id, name, kind: String }
    let request_id, schema_json, id, tool_id: String?
    let options: [Permission]?
    let locations: [Location]?
    let kind: String
    let text: String?
    let title: String?
    let message: String?
    let input: String?
    let output: String?
    let status: String?
    let resolution: String?
    let items: [PlanItem]?
    let streaming: Bool?
    let durationMs: Double?
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
        case streaming, request_id, schema_json, id, tool_id, options, locations, content, attachments, tool_kind, kind, text, title, message, input, output, status, resolution, items
        case stopReason = "stop_reason"
        case durationMs = "duration_ms"
    }
}

// Snapshot the message so incoming tokens cannot reset a selection in progress.
private struct MessageSelection: Identifiable, UIViewRepresentable {
    let id = UUID()
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 15, bottom: 24, right: 15)
        view.text = text
        view.accessibilityIdentifier = "ios-message-text"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}
}

struct ConversationView: View {
    @State private var messageSelection: MessageSelection?
    @Environment(\.scenePhase) private var scenePhase
    let session: ProjectSession
    let memos: MemoClient?
    @State private var memoSheet: MemoSheet?
    let management: SessionManagement?
    @State private var managing = false
    let initialEntry: Int?
    let showChanges: Bool
    let gitDetails: Bool
    let project: String
    let host: String
    let operations: Operations?
    @State private var photo: PhotosPickerItem?
    @State private var pickPhoto = false
    @State private var camera = false
    @State private var importer = false
    @State private var preview: URL?
    @State private var settings = false
    @State private var showQueue = false
    @State private var initialEdit: String?
    @State private var review: ReviewTarget?
    @Binding var draft: ConversationDraft
    let load: @MainActor (String?) async throws -> ConversationUpdate?
    let send: @MainActor (String) async throws -> Void
    let stop: @MainActor () async throws -> Void

    @State private var showShell = false
    @State private var showProtocol = false
    @State private var showQuota = false
    @State private var showGoal = false
    @State private var stopping = false
    @State private var renaming = false
    @State private var title = ""
    @State private var blocks: [TranscriptBlock] = []
    @State private var conversation: Conversation?
    @State private var activity: TurnActivity?
    @State private var cursor: String?
    @State private var connectionIssue: String?
    @State private var retry = 0
    @State private var follow = true
    @State private var scrollRevision = 0
    @State private var selectedBlock: Int?
    @State private var located = false
    @State private var finding = false
    @State private var term = ""
    @State private var hit: FindHit?
    private var markedBlock: Int? { finding ? hit?.block : selectedBlock }
    @State private var sendIssue: String?
    @State private var confirmRetry = false
    @State private var queueIssue: String?
    @FocusState private var composing: Bool

    private struct SyncIdentity: Equatable {
        let scenePhase: ScenePhase
        let retry: Int
    }

    private static func paths(_ text: String) -> [String] {
        let spans = text.split(separator: "`", omittingEmptySubsequences: false)
        return Array(Set(spans.indices.filter { !$0.isMultiple(of: 2) }.map { String(spans[$0]) }
            .filter { $0.count < 300 && !$0.contains("\n") && ($0.contains(".") || $0.contains("/")) })).sorted()
    }

    private var current: ProjectSession { conversation?.session ?? session }

    var body: some View {
        GeometryReader { viewport in
            let height = viewport.size.height
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if conversation != nil {
                            if blocks.isEmpty {
                                ContentUnavailableView("No messages", systemImage: "bubble.left")
                            }
                            ForEach(blocks) { block in
                                if block.activity {
                                    ActivitySummary(block: block, review: $review, workspace: replyWorkspace, canReview: operations != nil, isMatch: markedBlock == block.id, findEntry: hit?.block == block.id ? hit?.entry : nil)
                                        .background(matchBackground(block))
                                } else if let entry = block.entries.first {
                                    row(entry)
                                        .background(matchBackground(block))
                                        .contextMenu {
                                            if let text = entry.text {
                                                if !text.isEmpty {
                                                    Button("Select text", systemImage: "selection.pin.in.out") {
                                                        messageSelection = MessageSelection(text: text)
                                                    }
                                                    .accessibilityIdentifier("ios-message-select")
                                                }
                                                if memos != nil, entry.kind == "agent", entry.streaming != true, !text.isEmpty {
                                                    Button("Save to Memos", systemImage: "note.text.badge.plus") {
                                                        memoSheet = MemoSheet(text: text)
                                                    }.accessibilityIdentifier("ios-memo-save-reply")
                                                }
                                                Button("Copy message", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                                                if operations != nil {
                                                    ForEach(Self.paths(text), id: \.self) { path in
                                                        Button(path, systemImage: "doc") { review = .file(path) }
                                                    }
                                                }
                                            }
                                        }
                                }
                            }
                            if let controls = conversation?.controls, let operations, !controls.queue.items.isEmpty,
                               conversation?.readOnly == false {
                                PendingMessages(controls: controls, session: current, operations: operations,
                                                offline: connectionIssue != nil) { item in
                                    initialEdit = item
                                    showQueue = true
                                } reportError: { message in
                                    queueIssue = message
                                }
                            }
                        } else if connectionIssue == nil {
                            ProgressView("Loading conversation")
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding()
                        }
                        Color.clear.frame(height: 1)
                            .onGeometryChange(for: Bool.self) { marker in
                                marker.frame(in: .named("conversation")).maxY <= height + 16
                            } action: { visible in
                                if #unavailable(iOS 18), visible { follow = true }
                            }
                            .id("latest")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
                .environment(\.findTerm, finding ? term : "")
                .coordinateSpace(name: "conversation")
                .onChange(of: hit) {
                    if let hit {
                        follow = false
                        scroll.scrollTo(hit.block, anchor: .top)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .modifier(ReadingPosition(follow: $follow))
                .onChange(of: scrollRevision) {
                    if !located, let selectedBlock {
                        located = true
                        follow = false
                        scroll.scrollTo(selectedBlock, anchor: .top)
                        return
                    }
                    if follow && !finding { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: viewport.size.height) {
                    if follow && !finding { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .overlay(alignment: .bottom) {
                    if !follow && !finding && conversation != nil {
                        Button {
                            follow = true
                            scroll.scrollTo("latest", anchor: .bottom)
                        } label: {
                            Label("Jump to latest", systemImage: "arrow.down").labelStyle(.iconOnly)
                                .font(.headline)
                                .padding(10)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(.regularMaterial, in: Circle())
                        }
                        .accessibilityIdentifier("ios-conversation-latest")
                        .padding(12)
                    }
                }
            }
        }
        .background(Color("WorkspaceBackground"))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !finding, let activity, activity.live || !activity.members.isEmpty {
                AgentActivity(turn: activity, revision: cursor)
                    .id("\(host)/\(session.id)/\(activity.start)/\(activity.live)")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if finding {
                TranscriptFind(blocks: blocks, cursor: cursor, term: $term, hit: $hit) {
                    finding = false
                    term = ""
                    hit = nil
                }
            }
            if let conversation, !conversation.readOnly {
                if let operations, let pending = conversation.entries.first(where: {
                    ($0.kind == "permission" || $0.kind == "question") && $0.resolution == nil && $0.request_id != nil
                }) {
                    let tool = conversation.entries.last {
                        $0.kind == "tool" && $0.tool_kind != "think" && $0.id != nil && $0.id == pending.tool_id
                    }
                    let card = DecisionView(entry: pending, tool: tool, session: session.id, host: host, agent: current.agentName, operations: operations)
                        .id(pending.request_id)
                        .disabled(connectionIssue != nil)
                    ViewThatFits(in: .vertical) {
                        card.fixedSize(horizontal: false, vertical: true)
                        ScrollView { card }.frame(maxHeight: 440)
                    }
                    .background(.regularMaterial)
                } else if !finding {
                    composer(queued: conversation.queued)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let controls = conversation?.controls, let operations {
                GoalPanel(controls: controls, session: current, operations: operations,
                          offline: connectionIssue != nil || conversation?.readOnly == true,
                          showing: $showGoal, draft: $draft)
                    .id(host + "/" + session.id)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let connectionIssue {
                HStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                    Text(connectionIssue).font(.footnote)
                    Spacer(minLength: 0)
                    Button("Retry") { retry += 1 }.font(.footnote.weight(.semibold))
                }
                .padding(12)
                .background(Color("WorkspaceSurface"))
                .accessibilityIdentifier("ios-conversation-disconnected")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color("WorkspaceBackground"), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .photosPicker(isPresented: $pickPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let photo else { return }
            Task {
                defer { self.photo = nil }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else { throw ConnectionError.messageRejected("Cannot read photo.") }
                    attachPhoto(image)
                } catch { sendIssue = error.localizedDescription }
            }
        }
        .fullScreenCover(isPresented: $camera) { Camera { if let image = $0 { attachPhoto(image) }; camera = false } }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 20 * 1024 * 1024 else {
                    throw ConnectionError.messageRejected("Files must be 20 MiB or smaller.")
                }
                try attach(url.lastPathComponent, Data(contentsOf: url))
            } catch { sendIssue = error.localizedDescription }
        }
        .quickLookPreview($preview)
        .alert("Rename session", isPresented: $renaming) {
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                Task {
                    do { try await operations?.write(.init(kind: "rename", session: session.id, title: title)) }
                    catch { sendIssue = error.localizedDescription }
                }
            }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(item: $messageSelection) { selection in
            NavigationStack {
                selection
                    .navigationTitle("Select text")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Done") { messageSelection = nil }
                            .accessibilityIdentifier("ios-message-done")
                    }
            }
        }
        .sheet(item: $memoSheet) { sheet in
            if let memos {
                MemosView(client: memos, initial: sheet.text) { text in
                    draft.text += (draft.text.isEmpty ? "" : "\n\n") + text
                    memoSheet = nil
                }
            }
        }
        .sheet(isPresented: $managing) {
            if let management, let operations {
                ManageSession(session: current, host: host, context: management, operations: operations)
                    .id(host + "/" + session.id)
            }
        }
        .sheet(isPresented: $showShell) {
            if let operations {
                ShellView(session: session.id, host: host, operations: operations).id(host + "/" + session.id)
            }
        }
        .sheet(isPresented: $showProtocol) {
            if let operations {
                ProtocolLog(session: session.id, operations: operations).id(host + "/" + session.id)
            }
        }
        .sheet(isPresented: $showQuota) {
            if let operations, let controls = conversation?.controls {
                AccountUsageView(session: current, controls: controls, operations: operations)
                    .id(host + "/" + current.id)
            }
        }
        .sheet(isPresented: $settings) {
            if let controls = conversation?.controls, let operations {
                InputSettings(controls: controls, agent: current.agentName, operations: operations, session: session.id, offline: connectionIssue != nil)
            }
        }
        .sheet(isPresented: $showQueue) {
            if let operations, let controls = conversation?.controls {
                QueueView(controls: controls, session: current, operations: operations, offline: connectionIssue != nil, initialEdit: initialEdit)
            }
        }
        .sheet(item: $review) { target in
            if let operations {
                Review(target: target, operations: operations, session: session.id, gitDetails: gitDetails,
                       conversation: conversation, online: connectionIssue == nil,
                       feedback: Binding(get: { draft.reviewDraft ?? ReviewDraft() },
                                         set: { draft.reviewDraft = $0.isEmpty ? nil : $0 }))
                    .id(host + "/" + session.id)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if operations != nil {
                        if let controls = conversation?.controls, controls.goal == nil,
                           controls.goal_actions?.contains("set") == true, conversation?.readOnly == false {
                            Button("Set goal", systemImage: "target") { showGoal = true }
                                .accessibilityIdentifier("ios-goal-new")
                        }
                        if conversation?.controls?.can_check_quota == true || conversation?.controls?.usage != nil {
                            Button("Agent usage", systemImage: "gauge.with.dots.needle.50percent") { showQuota = true }
                                .accessibilityIdentifier("ios-usage-menu")
                        }
                        if management != nil {
                            Button("Manage session", systemImage: "clock.arrow.circlepath") { managing = true }
                                .accessibilityIdentifier("ios-session-manage")
                        }
                        Button("Rename", systemImage: "pencil") { title = current.title; renaming = true }
                        Button("Files", systemImage: "folder") { review = .directory("") }.accessibilityIdentifier("ios-files")
                        if gitDetails {
                            Button("Review", systemImage: "checklist") { review = .summary }
                                .accessibilityIdentifier("ios-session-review")
                        }
                        Button("Changes", systemImage: "plus.forwardslash.minus") { review = .changes }.accessibilityIdentifier("ios-changes")
                    }
                    Button("Find in conversation", systemImage: "magnifyingglass") {
                        composing = false
                        selectedBlock = nil
                        finding = true
                    }.accessibilityIdentifier("ios-find-open").keyboardShortcut("f")
                    if memos != nil {
                        Button("Memos", systemImage: "note.text") { memoSheet = MemoSheet(text: nil) }
                            .accessibilityIdentifier("ios-memos")
                    }
                    if operations?.terminal == true {
                        Button("Terminal", systemImage: "terminal") { showShell = true }
                            .accessibilityIdentifier("ios-terminal-open")
                    }
                    if operations?.diagnostics == true {
                        Button("Agent protocol", systemImage: "arrow.left.arrow.right") { showProtocol = true }
                            .accessibilityIdentifier("ios-rpc-open")
                    }
                    Button("Copy session ID", systemImage: "doc.on.doc") { UIPasteboard.general.string = session.id }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("Session menu")
                .accessibilityIdentifier("ios-session-menu")
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(current.title).font(.headline).lineLimit(1)
                    HStack(spacing: 4) {
                        Text("\(project) · \(host)").lineLimit(1)
                        Text("·")
                        Text(connectionIssue == nil ? current.statusLabel : "Offline").lineLimit(1).layoutPriority(1)
                    }
                    .font(.caption)
                    .foregroundStyle(Color("WorkspaceMuted"))
                }
                .accessibilityAddTraits(.isHeader)
            }
        }
        .task(id: SyncIdentity(scenePhase: scenePhase, retry: retry)) {
            if scenePhase == .active { await synchronize() }
        }
        .alert("Queue update failed", isPresented: Binding(
            get: { queueIssue != nil }, set: { if !$0 { queueIssue = nil } }
        )) {
            Button("OK") { queueIssue = nil }
        } message: {
            Text(queueIssue ?? "")
        }
        .confirmationDialog("Send this message again?", isPresented: $confirmRetry, titleVisibility: .visible) {
            Button("Retry delivery") { Task { await submit() } }
            Button("Already received · Clear draft") {
                draft.files.forEach { $0.remove() }
                draft = ConversationDraft(reviewDraft: draft.reviewDraft)
            }
        } message: {
            Text("Check the conversation first. Splash could not confirm whether the original message arrived.")
        }
    }

    private func attachPhoto(_ image: UIImage) {
        do {
            guard let data = image.jpegData(compressionQuality: 0.9) else { throw ConnectionError.messageRejected("Cannot encode photo.") }
            try attach("Photo-\(draft.files.count + 1).jpg", data)
        } catch { sendIssue = error.localizedDescription }
    }

    private func attach(_ name: String, _ data: Data) throws {
        guard !draft.sending && !draft.deliveryUnknown else { return }
        let total = draft.files.reduce(data.count) { $0 + $1.size }
        guard draft.files.count < 4, data.count <= 20 * 1024 * 1024, total <= 40 * 1024 * 1024 else {
            throw ConnectionError.messageRejected("Attach up to four files, 20 MiB each and 40 MiB total.")
        }
        draft.files.append(try DraftFile(name: name, data: data))
        sendIssue = nil
    }

    private func composer(queued: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if draft.deliveryUnknown || sendIssue != nil {
                Text(draft.deliveryUnknown ? "Delivery unconfirmed. Check the conversation before sending again." : sendIssue ?? "")
                    .font(.footnote)
                    .foregroundStyle(Color("WorkspaceMuted"))
                    .accessibilityIdentifier("ios-conversation-send-feedback")
            }
            if queued > 0 {
                if conversation?.controls != nil && operations != nil {
                    Button("\(queued) queued · Manage") { initialEdit = nil; showQueue = true }.font(.footnote)
                        .accessibilityIdentifier("ios-queue")
                } else { Text("\(queued) queued").font(.footnote) }
            }
            ForEach(draft.files) { file in
                HStack {
                    Button(file.name, systemImage: "paperclip") { preview = file.url }.lineLimit(1)
                    Spacer()
                    Button("Remove", systemImage: "xmark.circle") {
                        draft.files.removeAll { $0.id == file.id }
                        file.remove()
                    }.labelStyle(.iconOnly).accessibilityIdentifier("ios-remove-file").disabled(draft.sending || draft.deliveryUnknown)
                }.font(.footnote)
            }
            let expanded = composing || !draft.text.isEmpty || !draft.files.isEmpty
            VStack(spacing: 0) {
                TextField("Message", text: $draft.text,
                          prompt: Text(conversation?.canCancel == true ? "Follow up" : "Message").foregroundStyle(Color("WorkspaceMuted")), axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .padding(.leading, expanded || operations == nil || conversation?.controls == nil ? 12 : 48)
                    .padding(.trailing, expanded ? 12 : 50)
                    .padding(.vertical, 11)
                    .disabled(draft.sending || draft.deliveryUnknown)
                    .focused($composing)
                    .accessibilityIdentifier("ios-conversation-draft")
                    .frame(minHeight: 44)
                    .padding(.bottom, expanded ? 44 : 0)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 4) {
                    if operations != nil, let controls = conversation?.controls {
                        Menu {
                            Section(controls.image_input ? "Attachments" : "Attachments as host files") {
                                Button("Photo library", systemImage: "photo") { pickPhoto = true }.accessibilityIdentifier("ios-photo-library")
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    Button("Camera", systemImage: "camera") { camera = true }
                                }
                                Button("Choose file", systemImage: "paperclip") { importer = true }
                            }.disabled(draft.files.count >= 4)
                            if !controls.configurable.isEmpty {
                                Button("Input settings", systemImage: "slider.horizontal.3") { settings = true }
                            }
                            if !controls.commands.isEmpty {
                                Menu("Commands") {
                                    ForEach(controls.commands, id: \.name) { command in
                                        Button("/" + command.name) { draft.text = "/" + command.name + " " + draft.text; composing = true }
                                    }
                                }
                            }
                            if controls.can_steer && current.status == "running" && !draft.text.isEmpty && draft.files.isEmpty {
                                Button("Steer now", systemImage: "arrow.turn.up.right") { Task { await submit(steer: true) } }
                            }
                        } label: {
                            Image(systemName: "plus").frame(width: 40, height: 44)
                        }.accessibilityIdentifier("ios-composer-options")
                        .disabled(connectionIssue != nil || draft.sending || draft.deliveryUnknown)
                        if expanded && !controls.configurable.isEmpty {
                            Button { settings = true } label: {
                                HStack(spacing: 4) {
                                    Text(controls.modelLabel).lineLimit(1).truncationMode(.middle)
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("ios-input-settings")
                            .disabled(connectionIssue != nil || draft.sending || draft.deliveryUnknown)
                        }
                    }
                    Spacer(minLength: 0)
                    if expanded, let controls = conversation?.controls, operations != nil,
                       controls.can_check_quota == true || controls.usage != nil {
                        Button { showQuota = true } label: {
                            ZStack {
                                Circle().stroke(.secondary.opacity(0.3), lineWidth: 3)
                                if let usage = controls.usage, usage.size > 0 {
                                    Circle().trim(from: 0, to: CGFloat(usage.fraction))
                                        .stroke(usage.fraction > 0.85 ? Color.red : Color.accentColor,
                                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                } else {
                                    Image(systemName: "gauge.with.dots.needle.50percent").font(.caption2)
                                }
                            }.frame(width: 19, height: 19).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Agent usage")
                        .accessibilityIdentifier("ios-usage")
                    }
                    if conversation?.canCancel == true {
                        Button {
                            stopping = true
                            Task {
                                defer { stopping = false }
                                do {
                                    try await stop()
                                } catch {
                                    sendIssue = "Could not confirm stop. Check the current status."
                                }
                            }
                        } label: {
                            Image(systemName: "stop.circle.fill").font(.system(size: 31))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Stop generating")
                        .accessibilityIdentifier("ios-conversation-stop")
                        .disabled(stopping || connectionIssue != nil || cursor == nil)
                    }
                    if conversation?.canCancel != true || !draft.text.isEmpty || !draft.files.isEmpty {
                        Button {
                            if draft.deliveryUnknown {
                                confirmRetry = true
                            } else {
                                Task { await submit() }
                            }
                        } label: {
                            if draft.sending {
                                ProgressView().frame(width: 44, height: 44)
                            } else {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 31))
                                    .frame(width: 44, height: 44)
                            }
                        }
                        .accessibilityLabel(draft.sending ? "Sending" : "Send message")
                        .accessibilityIdentifier("ios-conversation-send")
                        .disabled(draft.sending || connectionIssue != nil || cursor == nil ||
                                  (draft.files.isEmpty && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || draft.text.utf8.count > 32_000)
                    }
                }
            }
            .padding(4)
            .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(composing ? Color.accentColor.opacity(0.55) : .primary.opacity(0.12)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private func submit(steer: Bool = false) async {
        guard !draft.sending, connectionIssue == nil, cursor != nil else { return }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !draft.files.isEmpty, text.utf8.count <= 32_000 else { return }
        if draft.request == nil {
            draft.request = UUID().uuidString
            draft.steering = steer
        }
        draft.sending = true
        draft.deliveryUnknown = false
        sendIssue = nil
        defer { draft.sending = false }
        do {
            if let operations, conversation?.controls != nil, let request = draft.request {
                let payload = try await Delivery.encode(session.id, request, text, draft.files, draft.steering)
                _ = try await operations.perform(payload, true)
            } else {
                guard draft.files.isEmpty, !draft.steering else { throw ConnectionError.messageRejected("Update the server before sending attachments.") }
                try await send(text)
            }
            let files = draft.files
            draft = ConversationDraft(reviewDraft: draft.reviewDraft)
            files.forEach { $0.remove() }
            sendIssue = "Accepted"
            Task {
                try? await Task.sleep(for: .seconds(2))
                if sendIssue == "Accepted" { sendIssue = nil }
            }
            follow = true
            scrollRevision += 1
        } catch let failure as ConnectionError {
            switch failure {
            case .messageRejected, .sessionExpired, .tokenRejected:
                draft.request = nil
                sendIssue = failure.localizedDescription
            default:
                draft.deliveryUnknown = true
            }
        } catch {
            draft.deliveryUnknown = true
        }
        if draft.deliveryUnknown {
            cursor = nil
            retry += 1
        }
    }

    private func matchBackground(_ block: TranscriptBlock) -> some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.accentColor.opacity(markedBlock == block.id ? 0.12 : 0))
            .padding(-4)
    }

    private func synchronize() async {
        var delay: UInt64 = 1
        while !Task.isCancelled {
            do {
                let update = try await load(cursor)
                try Task.checkCancellation()
                connectionIssue = nil
                delay = 1
                if var update {
                    let previous = conversation?.entries ?? []
                    guard (0...previous.count).contains(update.replaceFrom), update.conversation.session.id == session.id else {
                        cursor = nil
                        throw ConnectionError.unexpectedResponse
                    }
                    let shouldFollow = follow || conversation == nil
                    cursor = update.cursor
                    update.conversation.entries = Array(previous.prefix(update.replaceFrom)) + update.conversation.entries
                    blocks = TranscriptBlock.make(from: update.conversation.entries)
                    if conversation == nil && showChanges { review = .changes }
                    if conversation == nil, let initialEntry, update.conversation.entries.indices.contains(initialEntry) {
                        selectedBlock = blocks.last(where: { $0.id <= initialEntry })?.id
                    }
                    activity = TurnActivity(update.conversation, connected: true)
                    conversation = update.conversation
                    if shouldFollow { scrollRevision += 1 }
                    // Coalesce streamed text updates without flooding the gateway.
                    try await Task.sleep(for: .milliseconds(250))
                }
            } catch {
                if Task.isCancelled { return }
                if let conversation { activity = TurnActivity(conversation, connected: false) }
                if let failure = error as? ConnectionError, failure == .conversationUnavailable {
                    connectionIssue = failure.localizedDescription
                    return
                }
                // An unchanged cursor can block for the full 12-second poll.
                // Request an immediate snapshot before restoring live states.
                cursor = nil
                connectionIssue = conversation == nil ? "Could not connect to Splash." : "Disconnected. Reconnecting…"
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 8)
            }
        }
    }

    private func replyWorkspace(_ entry: ConversationEntry) -> ReplyWorkspace? {
        operations.map { api in
            ReplyWorkspace(host: host, session: session.id, operations: api,
                           ready: entry.streaming != true && connectionIssue == nil,
                           open: { review = .file($0) })
        }
    }

    @ViewBuilder
    private func row(_ entry: ConversationEntry) -> some View {
        switch entry.kind {
        case "plan":
            if let steps = entry.items, !steps.isEmpty { RunningPlan(steps: steps) }
        case "user":
            HStack {
                Spacer(minLength: 28)
                VStack(alignment: .leading) {
                    ForEach(entry.attachments ?? []) { file in
                        if conversation?.controls?.can_download == true, let operations {
                            DownloadFile(file: .attachment(session.id, file.id, file.name), operations: operations)
                                .id(file.id)
                        } else {
                            Label(file.name, systemImage: "paperclip").font(.caption)
                        }
                    }
                    if let text = entry.text, !text.isEmpty {
                        Text(markingMatches(AttributedString(text), finding ? term : ""))
                            .accessibilityIdentifier("ios-conversation-user")
                    }
                }
                    .padding(12)
                    .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 16))
            }
        case "agent":
            if let text = entry.text, !text.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ReplyMarkdown(source: text, workspace: replyWorkspace(entry))
                    CopyButton(value: text, kind: "reply")
                }
            }
        case "turn_end":
            Label("Generation stopped", systemImage: "stop.circle")
                .font(.footnote)
                .foregroundStyle(Color("WorkspaceMuted"))
                .accessibilityIdentifier("ios-generation-stopped")
        case "permission", "question":
            if entry.resolution != nil || operations == nil || conversation?.readOnly == true {
                VStack(alignment: .leading, spacing: 8) {
                    Label(entry.kind == "permission" ? "Permission request" : "Question", systemImage: "exclamationmark.bubble")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                    Text(entry.title ?? entry.message ?? "")
                    Text(entry.options?.first { $0.id == entry.resolution }?.name ?? entry.resolution?.capitalized ?? "Waiting for a response")
                        .font(.footnote)
                        .foregroundStyle(Color("WorkspaceMuted"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 14))
            }
        case "error":
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.text ?? "Generation failed").foregroundStyle(.red)
                if let last = conversation?.entries.last, last.kind == "error",
                   last.text == entry.text, let user = conversation?.entries.last(where: { $0.kind == "user" }),
                   user.attachments?.isEmpty != false, let message = user.text, !message.isEmpty, draft.isEmpty {
                    Button("Edit and retry") { draft.text = message; composing = true }
                }
            }.font(.footnote)
        default:
            if let text = entry.text, !text.isEmpty {
                Text(text).font(.footnote).foregroundStyle(Color("WorkspaceMuted"))
            }
        }
    }
}

private struct InputSettings: View {
    let controls: Controls
    let agent: String
    let operations: Operations
    let session: String
    let offline: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                if let issue { Text(issue).foregroundStyle(.red) }
                if offline { Text("Disconnected. Settings are unavailable.") }
                Section(agent) {
                    ForEach(controls.configurable) { option in
                        if option.role == "thought_level", (2...4).contains(option.choices.count) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(option.name)
                                picker(option).pickerStyle(.segmented)
                            }
                        } else {
                            picker(option).pickerStyle(.menu)
                        }
                    }
                }
                if saving { ProgressView("Saving") }
            }
            .disabled(offline || saving)
            .navigationTitle("Input settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(saving) }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(saving)
    }

    private func picker(_ option: Controls.Option) -> some View {
        Picker(option.name, selection: Binding(get: { option.current }, set: { value in
            guard !saving, !offline, value != option.current else { return }
            saving = true
            issue = nil
            Task {
                defer { saving = false }
                do {
                    try await operations.write(.init(kind: "configure", session: session, option: option.id, value: value))
                } catch { issue = error.localizedDescription }
            }
        })) {
            ForEach(option.choices, id: \.value) { choice in Text(choice.name).tag(choice.value) }
        }
        .accessibilityIdentifier("ios-option-" + option.id)
    }
}

private struct TranscriptBlock: Identifiable {
    let id: Int
    var entries: [ConversationEntry]
    var activity = false
    var duration: Double?

    // Only the last assistant message is the answer. Keep requests and failures
    // outside disclosures, even when they interrupt a series of tool calls.
    static func make(from entries: [ConversationEntry]) -> [Self] {
        var blocks: [Self] = []
        var start = 0
        func appendTurn(until end: Int, duration: Double?) {
            let turn = entries[start..<end]
            let answer = turn.lastIndex { $0.kind == "agent" && $0.text?.isEmpty == false }
            var summary: Int?
            for index in turn.indices {
                let entry = entries[index]
                switch entry.kind {
                case "thought", "unknown": continue
                case "tool" where entry.tool_kind == "think": continue
                case "plan" where duration == nil:
                    summary = nil
                    blocks.append(Self(id: index, entries: [entry]))
                case "agent" where index != answer, "tool", "plan":
                    if summary == nil {
                        summary = blocks.count
                        blocks.append(Self(id: index, entries: [], activity: true, duration: duration))
                    }
                    if let summary { blocks[summary].entries.append(entry) }
                default:
                    blocks.append(Self(id: index, entries: [entry]))
                }
            }
        }
        for (index, entry) in entries.enumerated() {
            if entry.kind == "user" || entry.kind == "turn_end" {
                appendTurn(until: index, duration: entry.durationMs)
                if entry.kind == "user" || entry.stopReason == "cancelled" {
                    blocks.append(Self(id: index, entries: [entry]))
                }
                start = index + 1
            }
        }
        appendTurn(until: entries.count, duration: nil)
        return blocks
    }
}

/// Commands and their public result only. ACP may supply the same output as
/// both structured text and a raw string. Prefer the structured presentation.
private struct CommandResult: View {
    private struct Segment {
        let language: String
        let source: String
    }

    let entry: ConversationEntry
    @State private var selection: Int?
    @Environment(\.findTerm) private var term

    private static func segments(_ text: String) -> [Segment] {
        if !text.contains("```") && !text.contains("~~~") {
            return [Segment(language: "Output", source: text)]
        }
        var result: [Segment] = []
        var lines: [String] = []
        var fence = "", opening = "", language = ""
        func flush(_ label: String) {
            let body = lines.joined(separator: "\n")
            if !body.isEmpty { result.append(Segment(language: label, source: body)) }
            lines.removeAll(keepingCapacity: true)
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if fence.isEmpty, let marker = trimmed.first, marker == "`" || marker == "~" {
                let prefix = trimmed.prefix { $0 == marker }
                if prefix.count >= 3 {
                    flush("Output")
                    fence = String(prefix)
                    opening = line
                    let hint = trimmed.dropFirst(prefix.count).split(whereSeparator: \.isWhitespace).first
                    language = hint.map(String.init) ?? "Output"
                    continue
                }
            } else if !fence.isEmpty, trimmed.hasPrefix(fence), trimmed.allSatisfy({ $0 == fence.first }) {
                flush(language)
                fence = ""
                continue
            }
            lines.append(line)
        }
        if !fence.isEmpty { lines.insert(opening, at: 0) }
        flush("Output")
        return result
    }

    private var panels: [Segment] {
        let text = (entry.content ?? []).filter { $0.type == "text" }.compactMap(\.text).filter { !$0.isEmpty }
        let output = text.isEmpty ? [entry.output].compactMap { $0 } : text
        var values: [Segment] = []
        if let command = entry.input, !command.isEmpty {
            values.append(Segment(language: "Command", source: command))
        }
        return values + output.flatMap(Self.segments)
    }

    var body: some View {
        let values = panels
        if !values.isEmpty {
            HStack {
                Text(entry.status?.capitalized ?? "Command").font(.subheadline.weight(.medium))
                    .foregroundStyle(entry.status == "failed" ? Color.red : Color.secondary)
                Spacer()
                CopyButton(value: values.map(\.source).joined(separator: "\n\n"), kind: "transcript")
            }
            ForEach(values.indices, id: \.self) { index in
                let item = values[index]
                let sample = item.source.prefix(1800).split(separator: "\n", omittingEmptySubsequences: false).prefix(12).joined(separator: "\n")
                if sample == item.source {
                    CodePanel(language: item.language, source: item.source)
                } else {
                    CodePanel(language: item.language, source: sample + "\n…", copySource: item.source)
                    Button("Show full output") { selection = index }
                        .accessibilityIdentifier("ios-tool-full")
                        .sheet(isPresented: Binding(get: { selection == index }, set: { if !$0 { selection = nil } })) {
                            NavigationStack {
                                let lines = item.source.components(separatedBy: "\n")
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 3) {
                                        ForEach(lines.indices, id: \.self) { i in
                                            Text(markingMatches(AttributedString(lines[i].isEmpty ? " " : lines[i]), term))
                                                .font(.system(.footnote, design: .monospaced))
                                                .textSelection(.enabled)
                                        }
                                    }.padding()
                                }
                                .navigationTitle("\(lines.count) lines")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Done") { selection = nil }.accessibilityIdentifier("ios-tool-done")
                                    }
                                    ToolbarItem(placement: .primaryAction) { CopyButton(value: item.source, kind: "output") }
                                }
                            }
                        }
                }
            }
        }
    }
}

private struct ActivitySummary: View {
    let block: TranscriptBlock
    @Binding var review: ReviewTarget?
    let workspace: (ConversationEntry) -> ReplyWorkspace?
    let canReview: Bool
    let isMatch: Bool
    let findEntry: Int?
    @State private var openGroups: Set<Int> = []
    @State private var openCalls: Set<Int> = []

    private func revealMatch() {
        guard isMatch else { return }
        expanded = true
        if let index = findEntry, let run = runs.last(where: { $0.id <= index }) {
            openGroups.insert(run.id)
            openCalls.insert(index)
        }
    }

    private func disclosure(_ set: Binding<Set<Int>>, _ index: Int) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(index) }, set: { value in
            if value { set.wrappedValue.insert(index) } else { set.wrappedValue.remove(index) }
        })
    }
    @State private var expanded = false

    private func locations(for entry: ConversationEntry) -> [ConversationEntry.Location] {
        var seen = Set<ConversationEntry.Location>()
        let locations = (entry.locations ?? []).filter { !$0.path.isEmpty && seen.insert($0).inserted }
        if locations.isEmpty, ["read", "edit"].contains(entry.tool_kind ?? ""),
           let input = entry.input, !input.isEmpty, !input.contains("\n"), !input.hasPrefix("{") {
            return [.init(path: input, line: nil)]
        }
        return locations
    }

    private var title: String {
        let count = block.entries.filter { $0.kind == "tool" }.count
        let tools = count == 0 ? "" : count == 1 ? " · 1 tool" : " · \(count) tools"
        if let plan = block.entries.last(where: { $0.kind == "plan" })?.items, block.duration == nil {
            let done = plan.filter { $0.status == "completed" }.count
            let current = plan.first { $0.status == "in_progress" }?.content ?? "Plan"
            return "\(current) · \(done)/\(plan.count)" + tools
        }
        guard let ms = block.duration, ms.isFinite else {
            return block.entries.last(where: { $0.kind == "tool" && ["pending", "in_progress"].contains($0.status) })?.title ?? ("Activity" + tools)
        }
        let time = Duration.seconds(max(0, ms / 1000)).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return "Worked for \(time)" + tools
    }

    // Consecutive calls share a disclosure. Progress text and plan updates
    // break the group so their positions in the transcript stay intact.
    private struct ActivityRun: Identifiable {
        let id: Int
        var entries: [ConversationEntry]
    }

    private var runs: [ActivityRun] {
        var result: [ActivityRun] = []
        for (index, entry) in block.entries.enumerated() {
            if entry.kind == "tool", result.last?.entries.last?.kind == "tool" {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(ActivityRun(id: index, entries: [entry]))
            }
        }
        return result
    }

    private func tool(_ entry: ConversationEntry, index: Int) -> some View {
        DisclosureGroup(isExpanded: disclosure($openCalls, index)) {
            if canReview {
                ForEach(locations(for: entry), id: \.self) { location in
                    Button(location.label) { review = .file(location.path, line: location.line) }
                        .accessibilityIdentifier("ios-tool-location")
                    Button("View changes") { review = .diff(location.path) }
                }
            }
            if entry.tool_kind == "execute" {
                CommandResult(entry: entry)
            } else {
                if let input = entry.input { CodePanel(language: "Input", source: input) }
                if let output = entry.output { CodePanel(language: "Output", source: output) }
            }
            ForEach(Array((entry.content ?? []).enumerated()), id: \.offset) { _, content in
                if entry.tool_kind != "execute", let text = content.text, text != entry.output { CodePanel(language: "Output", source: text) }
                if content.type == "diff", let path = content.path {
                    if canReview { Button(path) { review = .diff(path) } }
                    if let old = content.old { CodePanel(language: "Before", source: old) }
                    if let new = content.new { CodePanel(language: "After", source: new) }
                }
            }
            if entry.input == nil && entry.output == nil && entry.content?.isEmpty != false { Text("No additional details") }
        } label: {
            Label(entry.title ?? "Tool", systemImage: entry.status == "failed" ? "exclamationmark.circle" :
                  entry.status == "completed" ? "checkmark.circle" : "clock")
                .foregroundStyle(Color.primary)
                .frame(minHeight: 44)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Image(systemName: "waveform.path")
                    Text(title)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .foregroundStyle(Color("WorkspaceMuted"))
            .accessibilityIdentifier("ios-conversation-activity")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                ForEach(runs) { run in
                    let entry = run.entries[0]
                    if run.entries.count > 1 {
                        let failed = run.entries.filter { $0.status == "failed" }.count
                        DisclosureGroup(isExpanded: disclosure($openGroups, run.id)) {
                            ForEach(Array(run.entries.enumerated()), id: \.offset) { offset, call in
                                tool(call, index: run.id + offset)
                            }
                        } label: {
                            Label("\(run.entries.count) tools" + (failed == 0 ? "" : " · \(failed) failed"),
                                  systemImage: failed == 0 ? "wrench.and.screwdriver" : "exclamationmark.triangle")
                                .frame(minHeight: 44)
                                .foregroundStyle(failed == 0 ? Color("WorkspaceMuted") : Color.red)
                        }
                    } else if entry.kind == "tool" {
                        tool(entry, index: run.id)
                    } else if let text = entry.text {
                        ReplyMarkdown(source: text, workspace: workspace(entry))
                    } else if let items = entry.items {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            Label(item.content, systemImage: item.status == "completed" ? "checkmark.circle" : item.status == "in_progress" ? "clock" : "circle")
                        }
                    }
                }
                .padding(.leading, 12)
            }
        }
        .font(.subheadline)
        .onAppear { revealMatch() }
        .onChange(of: findEntry) { revealMatch() }
    }
}

// A growing reply and a shrinking keyboard viewport both change the distance
// to the bottom. Only a reader's scroll should turn automatic following off.
private struct ReadingPosition: ViewModifier {
    @Binding var follow: Bool
    @State private var scrolling = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content
                .onScrollPhaseChange { _, phase, context in
                    scrolling = phase == .interacting || phase == .decelerating
                    if phase == .tracking || phase == .interacting {
                        follow = false
                    } else if phase == .idle && atBottom(context.geometry) {
                        follow = true
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    atBottom(geometry)
                } action: { _, nearEnd in
                    if scrolling { follow = nearEnd }
                }
        } else {
            content.simultaneousGesture(DragGesture().onChanged { drag in
                if drag.translation.height > 12 { follow = false }
            })
        }
    }

    @available(iOS 18, *)
    private func atBottom(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentSize.height + geometry.contentInsets.bottom - geometry.contentOffset.y - geometry.containerSize.height <= 16
    }
}

private struct RunningPlan: View {
    let steps: [ConversationEntry.PlanItem]
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    let active = step.status == "in_progress"
                    let done = step.status == "completed"
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: done ? "checkmark.circle.fill" : active ? "circle.inset.filled" : "circle")
                            .foregroundStyle(active ? Color.accentColor : .secondary)
                            .accessibilityLabel(done ? "Completed" : active ? "In progress" : "Pending")
                        Text(step.content).fontWeight(active ? .medium : .regular)
                            .foregroundStyle(done ? .secondary : .primary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        } label: {
            let completed = steps.filter { $0.status == "completed" }.count
            Text("Plan · \(completed)/\(steps.count)").font(.subheadline.weight(.semibold))
        }
        .font(.subheadline)
        .padding(14)
        .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("ios-live-plan")
    }
}

private struct FindHit: Equatable, Sendable {
    let block, entry, field, offset: Int
    let prefix, match, suffix: String

    static func scan(_ blocks: [TranscriptBlock], _ term: String) throws -> [Self] {
        var results = [Self]()
        for block in blocks {
            try Task.checkCancellation()
            for (index, item) in block.entries.enumerated() {
                var fields = [String]()
                if item.kind == "agent" { fields = ReplyMarkdown.searchable(item.text ?? "") }
                else if item.kind == "tool" {
                    fields = [item.title, item.input, item.output].compactMap { $0 }
                    for content in item.content ?? [] {
                        if let text = content.text, text != item.output { fields.append(text) }
                        if content.type == "diff" { fields += [content.path, content.old, content.new].compactMap { $0 } }
                    }
                } else {
                    fields = [item.text, item.title ?? item.message].compactMap { $0 }
                    fields += item.items?.map(\.content) ?? []
                    fields += item.attachments?.map(\.name) ?? []
                }
                for (part, value) in fields.enumerated() {
                    var start = value.startIndex
                    var offset = 0
                    while let range = value.range(of: term, options: .caseInsensitive, range: start..<value.endIndex),
                          !range.isEmpty {
                        try Task.checkCancellation()
                        offset += value.distance(from: start, to: range.lowerBound)
                        results.append(Self(block: block.id, entry: index, field: part, offset: offset,
                                            prefix: String(value[..<range.lowerBound].suffix(30)),
                                            match: String(value[range]), suffix: String(value[range.upperBound...].prefix(44))))
                        offset += value[range].count
                        start = range.upperBound
                    }
                }
            }
        }
        return results
    }
}

private struct TranscriptFind: View {
    let blocks: [TranscriptBlock]
    let cursor: String?
    @Binding var term: String
    @Binding var hit: FindHit?
    let close: () -> Void
    @State private var query = ""
    @State private var hits: [FindHit] = []
    @State private var index = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let hit {
                (Text(hit.prefix) + Text(hit.match).bold().foregroundColor(.accentColor) + Text(hit.suffix))
                    .font(.footnote).lineLimit(2).accessibilityIdentifier("ios-find-excerpt")
            }
            HStack(spacing: 3) {
                TextField("Find", text: $query)
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).onSubmit { move(1) }
                    .accessibilityIdentifier("ios-find-field")
                Text(hits.isEmpty ? "0" : "\(index + 1)/\(hits.count)").font(.caption.monospacedDigit())
                    .accessibilityIdentifier("ios-find-count")
                Button { move(-1) } label: { Image(systemName: "chevron.up").frame(width: 42, height: 44) }
                    .disabled(hits.isEmpty).accessibilityLabel("Previous result").accessibilityIdentifier("ios-find-prev")
                Button { move(1) } label: { Image(systemName: "chevron.down").frame(width: 42, height: 44) }
                    .disabled(hits.isEmpty).accessibilityLabel("Next result").accessibilityIdentifier("ios-find-next")
                Button(action: close) { Image(systemName: "xmark").frame(width: 42, height: 44) }
                    .accessibilityLabel("Close search").accessibilityIdentifier("ios-find-close").keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6).background(.regularMaterial)
        .onAppear { focused = true }
        .task(id: [query, cursor ?? ""]) {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let changed = text != term
            if changed { hits = []; hit = nil; index = 0 }
            if text.isEmpty { term = ""; return }
            if changed { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let job = Task.detached(priority: .userInitiated) { [blocks] in try FindHit.scan(blocks, text) }
            let result = await withTaskCancellationHandler { try? await job.value } onCancel: { job.cancel() }
            guard let result, !Task.isCancelled else { return }
            term = text
            hits = result
            index = min(index, max(0, hits.count - 1))
            hit = hits.isEmpty ? nil : hits[index]
        }
    }

    private func move(_ step: Int) {
        guard !hits.isEmpty else { return }
        index = (index + hits.count + step) % hits.count
        hit = hits[index]
    }
}

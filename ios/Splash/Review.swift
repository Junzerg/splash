import SwiftUI
import QuickLook
import ImageIO

enum ReviewTarget: Hashable, Identifiable {
    case directory(String), changes, summary, file(String, line: Int? = nil), diff(String)
    var id: Self { self }
    var title: String {
        switch self {
        case .changes: "Changes"
        case .summary: "Review"
        case .directory(let path): path.isEmpty ? "Files" : path
        case .file(let path, _), .diff(let path): path
        }
    }
}

private struct WorkspaceRevision: EnvironmentKey {
    static let defaultValue = ""
}

private extension EnvironmentValues {
    var workspaceRevision: String {
        get { self[WorkspaceRevision.self] }
        set { self[WorkspaceRevision.self] = newValue }
    }
}

struct Review: View {
    @Environment(\.scenePhase) private var phase
    @State private var revision = ""
    @State private var delayed = false
    let target: ReviewTarget
    let operations: Operations
    let session: String
    let gitDetails: Bool
    let conversation: Conversation?
    let online: Bool
    @Binding var feedback: ReviewDraft
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch target {
                case .summary:
                    if let conversation {
                        TurnReview(operations: operations, conversation: conversation, online: online,
                                   draft: $feedback, sending: $sending, done: { dismiss() })
                    }
                case .directory, .changes:
                    ReviewBrowser(operations: operations, session: session, gitDetails: gitDetails, changes: target == .changes)
                default: page(target)
                }
            }
                .navigationDestination(for: ReviewTarget.self) { page($0) }
                .toolbar { Button("Done") { dismiss() }.disabled(sending).accessibilityIdentifier("ios-review-done") }
        }
        .environment(\.workspaceRevision, revision)
        .interactiveDismissDisabled(sending)
        .safeAreaInset(edge: .top) {
            if delayed { Text("Live updates unavailable · Retrying…").font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: phase == .active && operations.workspaceWatch) {
            guard phase == .active, operations.workspaceWatch else { return }
            let client = UUID().uuidString
            let api = operations
            defer {
                Task { try? await api.write(.init(kind: "watch", session: session, token: client, enabled: false)) }
            }
            while !Task.isCancelled {
                do {
                    let version: String = try await api.read(.init(kind: "watch", session: session, token: client, enabled: true))
                    try Task.checkCancellation()
                    revision = version
                    delayed = false
                } catch {
                    guard !Task.isCancelled else { return }
                    delayed = true
                }
                try? await Task.sleep(for: .seconds(delayed ? 6 : 2))
            }
        }
    }

    private func page(_ target: ReviewTarget) -> some View {
        ReviewPage(target: target, operations: operations, session: session)
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReviewBrowser: View {
    @Environment(\.workspaceRevision) private var revision
    typealias Item = ReviewPage.Item
    let operations: Operations
    let session: String
    let gitDetails: Bool
    @State private var git: RepositoryInfo?
    @State var changes: Bool
    @State private var folders: [String: [Item]] = [:]
    @State private var expanded: Set<String> = []
    @State private var modified: [Item]?
    @State private var failures: [String: String] = [:]
    @State private var search = ""
    private let changeKey = "\0git"

    private struct Row: Identifiable {
        let item: Item
        let level: Int
        var id: String { item.path }
    }

    private func rows(_ path: String, depth: Int = 0) -> [Row] {
        var result: [Row] = []
        for item in folders[path] ?? [] {
            result.append(Row(item: item, level: depth))
            if item.is_dir == true && expanded.contains(item.path) && item.path != path {
                result += rows(item.path, depth: depth + 1)
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Review", selection: $changes) {
                Text("Changed").tag(true)
                Text("All files").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.bottom, 8)
            .accessibilityIdentifier("ios-review-scope")
            let key = changes ? changeKey : ""
            if let error = failures[key] {
                ContentUnavailableView {
                    Label("Cannot open", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: {
                    Button("Retry") { Task { await load(key) } }
                }
            } else if changes ? modified == nil : folders[""] == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let all = changes ? (modified ?? []).map { Row(item: $0, level: 0) } : rows("")
                let shown = search.isEmpty ? all : all.filter { $0.id.localizedCaseInsensitiveContains(search) }
                List {
                    if changes, let git, git.branch != nil || git.repo != nil || git.pr != nil {
                        RepositoryLinks(info: git)
                    }
                    if changes, !all.isEmpty {
                        let added = all.reduce(0) { $0 + ($1.item.additions ?? 0) }
                        let removed = all.reduce(0) { $0 + ($1.item.deletions ?? 0) }
                        HStack {
                            Text("\(all.count) changed").font(.subheadline)
                            Spacer()
                            counts(added, removed)
                        }
                    }
                    if changes && all.isEmpty && git?.branch != nil { Text("No changes").foregroundStyle(.secondary) }
                    ForEach(shown) { row in
                        entry(row.item)
                            .padding(.leading, CGFloat(min(row.level, 8)) * 14)
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if shown.isEmpty && (!changes || !search.isEmpty || git?.branch == nil) {
                        ContentUnavailableView(search.isEmpty ? (changes ? "No changes" : "Empty folder") : "No matches in loaded files", systemImage: "folder")
                    }
                }
                .refreshable {
                    if changes {
                        await load(changeKey, refresh: true)
                    } else {
                        folders = [:]
                        failures = [:]
                        await load("")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Filter loaded files", text: $search)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .accessibilityIdentifier("ios-review-filter")
                        if !search.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly)
                        }
                    }
                    .padding(.horizontal).frame(minHeight: 46)
                    .background(.regularMaterial, in: Capsule()).padding(12)
                }
            }
        }
        .navigationTitle(changes ? "Changes" : "Files")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: changes) { search = "" }
        .task(id: [revision, changes ? "changes" : "files"]) {
            if changes { await load(changeKey) }
            else {
                await load("", refresh: true)
                for path in expanded.sorted() where !Task.isCancelled {
                    await load(path, refresh: true)
                }
            }
        }
    }

    private func counts(_ added: Int, _ removed: Int) -> some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(.green)
            Text("−\(removed)").foregroundStyle(.red)
        }.font(.caption.monospacedDigit())
    }

    @ViewBuilder private func entry(_ item: Item) -> some View {
        if changes {
            NavigationLink(value: ReviewTarget.diff(item.path)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.path)
                    HStack {
                        if let status = item.status { Text(status).font(.caption) }
                        counts(item.additions ?? 0, item.deletions ?? 0)
                    }
                }
            }.accessibilityIdentifier("ios-review-item")
        } else if item.is_dir == true {
            let open = expanded.contains(item.path)
            Button {
                if open { expanded.remove(item.path) }
                else { expanded.insert(item.path) }
            } label: {
                HStack {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.secondary)
                    Label(item.name ?? item.path, systemImage: open ? "folder.fill" : "folder")
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.borderless).tint(.primary)
            .accessibilityIdentifier("ios-review-folder")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                if let error = failures[item.path] {
                    Button("Retry · " + error) { Task { await load(item.path) } }.buttonStyle(.borderless)
                } else if folders[item.path] == nil {
                    ProgressView().task { await load(item.path) }
                } else if folders[item.path]?.isEmpty == true {
                    Text("Empty folder").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else {
            NavigationLink(value: ReviewTarget.file(item.path)) {
                Label(item.name ?? item.path, systemImage: "doc").padding(.leading, 18)
            }.accessibilityIdentifier("ios-review-item")
        }
    }

    private func load(_ key: String, refresh: Bool = false) async {
        failures[key] = nil
        do {
            if key == changeKey {
                let items: [Item] = try await operations.read(.init(kind: "changes", session: session))
                try Task.checkCancellation()
                modified = items
                if gitDetails {
                    let info: RepositoryInfo? = try? await operations.read(.init(kind: "git", session: session, refresh: refresh))
                    try Task.checkCancellation()
                    git = info
                }
            } else if refresh || folders[key] == nil {
                let items: [Item] = try await operations.read(.init(kind: "directory", session: session, path: key))
                try Task.checkCancellation()
                folders[key] = items
            }
        } catch {
            if !Task.isCancelled { failures[key] = error.localizedDescription }
        }
    }
}

struct WorkspaceImage: View {
    let dataURL: String
    let path: String
    @State private var preview: UIImage?
    @State private var invalid = false
    @State private var actual = false

    var body: some View {
        VStack(alignment: .leading) {
            if let preview {
                Button(actual ? "Fit to screen" : "Actual size") { actual.toggle() }
                    .accessibilityIdentifier("ios-file-zoom")
                    .frame(minHeight: 44)
                if actual {
                    ScrollView(.horizontal) {
                        Image(uiImage: preview).accessibilityLabel(path)
                    }
                } else {
                    Image(uiImage: preview).resizable().scaledToFit().accessibilityLabel(path)
                }
            } else if invalid {
                Text("Image preview unavailable. Download the original to open it in another app.")
            } else { ProgressView("Loading image…") }
        }
        .task(id: dataURL) {
            invalid = false
            preview = nil
            let picture = await Task.detached(priority: .userInitiated) { Self.decode(dataURL) }.value
            guard !Task.isCancelled else { return }
            preview = picture
            invalid = picture == nil
        }
    }

    nonisolated static func decode(_ url: String, maxPixelSize: Int = 3072) -> UIImage? {
        guard url.hasPrefix("data:image/"), let comma = url.firstIndex(of: ","),
              url[..<comma].hasSuffix(";base64"),
              let data = Data(base64Encoded: String(url[url.index(after: comma)...])),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Bound decoded memory even for a small compressed file with a huge canvas.
        let limits: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, limits as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

private struct LocatedSource: View {
    let path: String
    let text: String
    let line: Int

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        if line > 0 && line <= lines.count {
            HStack {
                Text("Line \(line) of \(lines.count)").font(.footnote)
                    .accessibilityIdentifier("ios-source-position")
                Spacer()
                CopyButton(value: text, kind: "code")
            }
            ScrollViewReader { reader in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline) {
                                Text(String(index + 1)).foregroundStyle(.secondary)
                                    .frame(minWidth: 36, alignment: .trailing)
                                Text(CodePanel(language: path, source: lines[index]).highlighted)
                                    .textSelection(.enabled)
                            }
                            .font(.system(.footnote, design: .monospaced))
                            .fixedSize()
                            .padding(.vertical, 3).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(index + 1 == line ? Color.accentColor.opacity(0.16) : .clear)
                            .id(index)
                        }
                    }
                }
                .frame(height: min(450, max(96, CGFloat(lines.count) * 28)))
                .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 12))
                .task(id: line) { reader.scrollTo(line - 1, anchor: .center) }
            }
        } else {
            Text("The referenced line is no longer in this file.").font(.footnote)
            CodePanel(language: path, source: text)
        }
    }
}

private struct ReviewPage: View {
    struct Item: Decodable {
        let path: String
        let name, status: String?
        let is_dir: Bool?
        let additions, deletions: Int?
    }
    struct Contents: Decodable, Sendable {
        let text, old, new, image_data_url: String?
        let size: Double?
        let binary, too_large, exists_on_disk, can_download: Bool?
    }
    let target: ReviewTarget
    let operations: Operations
    let session: String
    @Environment(\.workspaceRevision) private var revision
    @State private var contents: Contents?
    @State private var difference: [DiffLine]? = []
    @State private var whole = false
    @State private var split = false
    @State private var pairs: [DiffLine.Pair] = []
    @State private var issue: String?

    var body: some View {
        Group {
            if let issue {
                ContentUnavailableView {
                    Label("Cannot open", systemImage: "exclamationmark.triangle")
                } description: { Text(issue) } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else if let contents {
                ScrollView {
                    VStack(alignment: .leading) {
                        if case .file(let path, _) = target {
                            NavigationLink("View changes", value: ReviewTarget.diff(path)).accessibilityIdentifier("ios-file-diff")
                        } else {
                            if contents.exists_on_disk == true {
                                NavigationLink("Open file", value: ReviewTarget.file(target.title))
                            }
                            if contents.binary != true && contents.too_large != true {
                                if contents.new == nil { Text("Deleted file").foregroundStyle(.red) }
                                else if contents.old == nil { Text("New file").foregroundStyle(.green) }
                                if difference?.isEmpty == false {
                                    Picker("Layout", selection: $split) {
                                        Text("Unified").tag(false)
                                        Text("Side by side").tag(true)
                                    }.pickerStyle(.segmented).accessibilityIdentifier("ios-diff-layout")
                                    Toggle("Whole file", isOn: $whole).accessibilityIdentifier("ios-diff-whole")
                                }
                            }
                        }
                        if contents.can_download == true && contents.exists_on_disk != false {
                            DownloadFile(file: .workspace(session, target.title), operations: operations)
                        }
                        if let size = contents.size, size >= 0, size < Double(Int64.max) {
                            let bytes = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                            let count = contents.text.map { $0.isEmpty ? 0 : 1 + $0.utf8.lazy.filter { $0 == 10 }.count }
                            Text((count.map { "\($0) lines · " } ?? "") + bytes)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let image = contents.image_data_url {
                            WorkspaceImage(dataURL: image, path: target.title)
                        } else if contents.binary == true || contents.too_large == true {
                            Text(contents.too_large == true ? "File exceeds the preview limit" : "Binary file")
                        } else if let text = contents.text {
                            if case .file(let path, let line?) = target, line > 0 {
                                LocatedSource(path: path, text: text, line: line)
                            } else {
                                CodePanel(language: target.title, source: text)
                            }
                        } else if let difference {
                            if difference.isEmpty { Text("No text changes") }
                            else if split {
                                SplitChanges(rows: pairs)
                            } else {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(difference.indices, id: \.self) { index in
                                        let line = difference[index]
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(line.number).foregroundStyle(.secondary)
                                                .frame(minWidth: 28, alignment: .trailing)
                                            Text(line.text).textSelection(.enabled)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .font(.footnote.monospaced())
                                        .padding(.vertical, 3).padding(.horizontal, 6)
                                        .background(line.tint)
                                    }
                                }
                                .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        } else {
                            Text("Too many changes for a line comparison. Review each version below.")
                                .font(.footnote).foregroundStyle(.secondary)
                            if let old = contents.old { CodePanel(language: "Before", source: old) }
                            if let new = contents.new { CodePanel(language: "After", source: new) }
                        }
                    }.padding()
                }
            } else { ProgressView() }
        }
        .background(Color("WorkspaceBackground"))
        .task(id: revision) { await load() }
        .task(id: whole) {
            guard case .diff = target, let contents else { return }
            await compare(contents)
        }
    }

    private func compare(_ value: Contents) async {
        let full = whole
        let result = await Task.detached {
            let lines = DiffLine.compare(value.old ?? "", value.new ?? "", whole: full)
            return (lines, DiffLine.paired(lines ?? []))
        }.value
        guard !Task.isCancelled, full == whole, value.old == contents?.old, value.new == contents?.new else { return }
        difference = result.0
        pairs = result.1
    }

    private func load() async {
        issue = nil
        do {
            switch target {
            case .directory, .changes, .summary: return
            case .file(let path, _):
                let value: Contents = try await operations.read(.init(kind: "file", session: session, path: path))
                try Task.checkCancellation()
                contents = value
            case .diff(let path):
                let value: Contents = try await operations.read(.init(kind: "diff", session: session, path: path))
                try Task.checkCancellation()
                contents = value
                await compare(value)
            }
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

}

private struct SplitChanges: View {
    let rows: [DiffLine.Pair]

    var body: some View {
        LazyVStack(spacing: 0) {
            HStack {
                Text("Before").frame(maxWidth: .infinity)
                Text("After").frame(maxWidth: .infinity)
            }.font(.caption.bold()).padding(.vertical, 6)
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: 1) {
                    cell(rows[index].old, left: true)
                    cell(rows[index].new, left: false)
                }
            }
        }
        .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 10))
    }

    private func cell(_ line: DiffLine?, left: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let line {
                Text((left ? line.oldNumber : line.newNumber) ?? "").foregroundStyle(.secondary)
                Text(line.number.isEmpty ? line.text : String(line.text.dropFirst(2)))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .font(.footnote.monospaced())
        .padding(4).frame(maxWidth: .infinity, alignment: .leading)
        .background(line?.tint ?? .clear)
    }
}

private extension DiffLine {
    var tint: Color {
        if text.hasPrefix("+") { return .green.opacity(0.16) }
        if text.hasPrefix("-") { return .red.opacity(0.16) }
        return .clear
    }
}

enum RemoteFile: Sendable {
    case workspace(String, String)
    case attachment(String, String, String)

    var name: String {
        switch self {
        case .workspace(_, let path): (path as NSString).lastPathComponent
        case .attachment(_, _, let name): (name as NSString).lastPathComponent
        }
    }

    func request(_ endpoint: URL) throws -> URLRequest {
        let items: [URLQueryItem]
        switch self {
        case .workspace(let session, let path):
            items = [.init(name: "session", value: session), .init(name: "path", value: path)]
        case .attachment(let session, let id, _):
            items = [.init(name: "session", value: session), .init(name: "attachment", value: id)]
        }
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw ConnectionError.unexpectedResponse
        }
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ConnectionError.unexpectedResponse }
        return URLRequest(url: url, timeoutInterval: 180)
    }

    func fetch(_ request: URLRequest, using session: URLSession) async throws -> LocalCopy {
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 401: throw ConnectionError.sessionExpired
        case 403: throw ConnectionError.tokenRejected
        case 404: throw ConnectionError.messageRejected("File unavailable on this host.")
        case 200 where response.mimeType == "application/octet-stream":
            return try LocalCopy(temporary, name: name)
        default: throw ConnectionError.messageRejected("Download failed. Check your connection and retry.")
        }
    }
}

final class LocalCopy: Identifiable, Sendable {
    let url: URL
    private let folder: URL
    init(_ source: URL, name: String) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let leaf = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\0", with: "_")
        url = folder.appending(component: ["", ".", ".."].contains(leaf) ? "Download" : leaf)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try FileManager.default.moveItem(at: source, to: url)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

struct DownloadFile: View {
    let file: RemoteFile
    let operations: Operations
    @State private var loading = false
    @State private var issue: String?
    @State private var copy: LocalCopy?
    @State private var preview: URL?

    var body: some View {
        Button {
            loading = true
        } label: {
            if loading { ProgressView("Downloading…") }
            else if case .attachment = file { Label(file.name, systemImage: "paperclip") }
            else { Label("Download original", systemImage: "arrow.down.circle") }
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("ios-download")
        .disabled(loading)
        .task(id: loading) {
            guard loading else { return }
            defer { loading = false }
            do {
                let value = try await operations.download(file)
                try Task.checkCancellation()
                copy = value
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
        .alert("Cannot download", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("Retry") { loading = true }
            Button("Cancel", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .sheet(item: $copy) { value in
            NavigationStack {
                List {
                    Label(value.url.lastPathComponent, systemImage: "doc").textSelection(.enabled)
                    if QLPreviewController.canPreview(value.url as NSURL) {
                        Button("Preview", systemImage: "eye") { preview = value.url }
                    }
                    ShareLink(item: value.url) { Label("Save or share", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("ios-download-share")
                }
                .navigationTitle("Downloaded file").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { copy = nil } }
                .quickLookPreview($preview)
            }.presentationDetents([.medium, .large])
        }
    }
}

private struct RepositoryInfo: Decodable {
    struct PullRequest: Decodable { let number: Int; let url, state, title: String }
    let branch, repo, web_url, branch_url: String?
    let pr: PullRequest?
}

private struct RepositoryLinks: View {
    let info: RepositoryInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let repo = info.repo { destination(repo, "folder", info.web_url) }
            if let branch = info.branch {
                destination(branch, "arrow.triangle.branch", info.branch_url)
                    .accessibilityIdentifier("ios-git-branch")
            }
            if let pr = info.pr { destination("#\(pr.number) · \(pr.title) · \(pr.state)", "arrow.triangle.merge", pr.url) }
        }.buttonStyle(.borderless).font(.subheadline)
    }

    @ViewBuilder private func destination(_ name: String, _ icon: String, _ raw: String?) -> some View {
        if let raw, let url = URL(string: raw), url.scheme == "https", url.host != nil {
            Link(destination: url) { Label(name, systemImage: icon) }
        } else { Label(name, systemImage: icon).textSelection(.enabled) }
    }
}

struct ReviewDraft: Codable {
    var text = ""
    var request: String?
    var asking = false
    var isEmpty: Bool { text.isEmpty && request == nil }
    var prompt: String {
        asking
            ? "Review the changes you made in this conversation. Check for correctness, regressions, and missing validation. Report concrete findings with file locations, and explain what you verified before making further changes."
            : "Review feedback for this conversation:\n\n" + text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct TurnReview: View {
    @Environment(\.workspaceRevision) private var revision
    struct Attention: Decodable {
        let kind, version: String
        let session: ProjectSession
    }
    let operations: Operations
    let conversation: Conversation
    let online: Bool
    @Binding var draft: ReviewDraft
    @Binding var sending: Bool
    let done: () -> Void
    @State private var files: [ReviewPage.Item]?
    @State private var git: RepositoryInfo?
    @State private var attention: String?
    @State private var marked = false
    @State private var issue: String?
    @State private var loadError: String?
    @State private var confirm = false
    @FocusState private var editing: Bool

    private var id: String { conversation.session.id }
    private var available: Bool {
        online && !conversation.readOnly && !["starting", "running", "awaiting_permission"].contains(conversation.session.status)
    }

    var body: some View {
        let entries = conversation.entries
        let turn = entries[(entries.lastIndex(where: { $0.kind == "user" }) ?? 0)...]
        let failures = turn.filter { $0.kind == "error" || ($0.kind == "tool" && $0.tool_kind != "think" && $0.status == "failed") }
        List {
            if let loadError {
                Section {
                    Text(loadError).foregroundStyle(.red)
                    Button("Retry") { Task { await load() } }
                }
            }
            if let git, git.branch != nil || git.repo != nil || git.pr != nil { RepositoryLinks(info: git) }
            if let files {
                Section("Changes · \(files.count)") {
                    if files.isEmpty { Text("No changes").foregroundStyle(.secondary) }
                    else {
                        NavigationLink {
                            AllChanges(files: files, operations: operations, session: id)
                        } label: { Label("Review all changes", systemImage: "square.stack") }
                        .accessibilityIdentifier("ios-review-all")
                    }
                    ForEach(files, id: \.path) { file in
                        NavigationLink(value: ReviewTarget.diff(file.path)) {
                            LabeledContent(file.path) {
                                Text("+\(file.additions ?? 0)").foregroundStyle(.green)
                                Text("−\(file.deletions ?? 0)").foregroundStyle(.red)
                            }
                        }
                    }
                }
            } else if loadError == nil { ProgressView() }
            Section("Latest response") {
                if let answer = turn.last(where: { $0.kind == "agent" })?.text {
                    ReplyMarkdown(source: answer)
                    CopyButton(value: answer, kind: "review")
                } else { Text("No response yet").foregroundStyle(.secondary) }
            }
            if !failures.isEmpty {
                Section("Errors and failed tools · \(failures.count)") {
                    ForEach(failures.indices, id: \.self) { i in
                        let failure = failures[i]
                        Label(failure.title ?? failure.text ?? "Failed", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                        if let output = failure.output { CodePanel(language: "Output", source: output) }
                    }
                }
            }
            if let attention {
                Button("Mark reviewed", systemImage: "checkmark") { acknowledge(attention) }
                    .disabled(!online).accessibilityIdentifier("ios-review-mark")
            } else if marked { Label("Reviewed", systemImage: "checkmark") }
        }
        .disabled(sending)
        .navigationTitle("Review").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load(refresh: true) }
        .task(id: [id, revision]) { await load() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !conversation.readOnly || draft.request != nil { compose }
        }
        .confirmationDialog("Check the conversation before retrying", isPresented: $confirm, titleVisibility: .visible) {
            Button("Retry delivery") { submit(asking: draft.asking) }
            Button("Already received", role: .destructive) { accepted() }
        } message: { Text("Retry uses the same request ID to prevent duplicate messages.") }
    }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
            if sending { ProgressView("Working…") }
            else if draft.request != nil {
                Label("Delivery unknown", systemImage: "questionmark.circle")
                Text(draft.prompt).font(.footnote).lineLimit(3)
                Button("Check delivery") { confirm = true }.disabled(!online).accessibilityIdentifier("ios-review-retry")
            } else {
                TextField("Feedback for the agent", text: $draft.text, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4).focused($editing)
                    .accessibilityIdentifier("ios-review-feedback")
                if !available { Text(online ? "Wait for the current turn to finish." : "Waiting for connection.").font(.footnote) }
                HStack {
                    Button("Ask agent to review") { submit(asking: true) }.disabled(!available)
                        .accessibilityIdentifier("ios-review-ask")
                    Spacer()
                    Button("Send feedback") { submit(asking: false) }
                        .disabled(!available || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("ios-review-submit")
                }
            }
        }.padding(12).background(.regularMaterial)
    }

    private func load(refresh: Bool = false) async {
        do {
            let result: [ReviewPage.Item] = try await operations.read(.init(kind: "changes", session: id))
            try Task.checkCancellation()
            files = result
            let list: [Attention] = try await operations.read(.init(kind: "attention"))
            let info: RepositoryInfo = try await operations.read(.init(kind: "git", session: id, refresh: refresh))
            try Task.checkCancellation()
            attention = list.first(where: { $0.session.id == id && $0.kind == "review" })?.version
            git = info
            loadError = nil
        } catch { if !Task.isCancelled { loadError = error.localizedDescription } }
    }

    private func acknowledge(_ version: String) {
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await operations.write(.init(kind: "acknowledge", session: id, value: version))
                attention = nil
                marked = true
                issue = nil
            } catch { loadError = error.localizedDescription }
        }
    }

    private func accepted() {
        if !draft.asking { draft.text = "" }
        draft.request = nil
        draft.asking = false
        done()
    }

    private func submit(asking: Bool) {
        guard !sending, online, available || draft.request != nil else { return }
        editing = false
        var message = draft
        message.asking = asking
        guard message.prompt.utf8.count <= 32_000 else { issue = "Feedback is too long."; return }
        let request = message.request ?? UUID().uuidString
        message.request = request
        draft = message
        sending = true
        issue = nil
        Task {
            defer { sending = false }
            do {
                let payload = try await Delivery.encode(id, request, message.prompt, [], false)
                _ = try await operations.perform(payload, true)
                accepted()
            } catch let failure as ConnectionError {
                switch failure {
                case .messageRejected, .sessionExpired, .tokenRejected:
                    draft.request = nil
                    issue = failure.localizedDescription
                default: break
                }
            } catch { /* The request ID stays with the draft until receipt is known. */ }
        }
    }
}

private struct AllChanges: View {
    let files: [ReviewPage.Item]
    let operations: Operations
    let session: String
    @State private var selected: String?

    var body: some View {
        let index = files.firstIndex { $0.path == selected } ?? 0
        if files.indices.contains(index) {
            let file = files[index]
            VStack {
                HStack {
                    Button("Previous file", systemImage: "chevron.left") {
                        if index > 0 { selected = files[index - 1].path }
                    }.disabled(index == 0).accessibilityIdentifier("ios-review-previous")
                    Spacer()
                    Text("\(index + 1) / \(files.count)").monospacedDigit()
                    Spacer()
                    Button("Next file", systemImage: "chevron.right") {
                        if index + 1 < files.count { selected = files[index + 1].path }
                    }.disabled(index + 1 >= files.count).accessibilityIdentifier("ios-review-next")
                }.labelStyle(.iconOnly).padding(.horizontal)
                ReviewPage(target: .diff(file.path), operations: operations, session: session)
                    .id(file.path)
            }
            .navigationTitle(file.path).navigationBarTitleDisplayMode(.inline)
            .onAppear { if selected == nil { selected = file.path } }
        } else {
            ContentUnavailableView("No changes", systemImage: "checkmark.circle")
        }
    }
}

import SwiftUI

struct CopyButton: View {
    let value: String
    let kind: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .font(.subheadline)
        .foregroundStyle(copied ? Color.accentColor : Color("WorkspaceMuted"))
        .accessibilityLabel(copied ? "Copied" : "Copy \(kind)")
        .accessibilityIdentifier("ios-copy-\(kind)")
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }
}

private struct FindTerm: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    var findTerm: String {
        get { self[FindTerm.self] }
        set { self[FindTerm.self] = newValue }
    }
}

func markingMatches(_ value: AttributedString, _ term: String) -> AttributedString {
    guard !term.isEmpty else { return value }
    var marked = value
    let source = String(value.characters)
    var start = source.startIndex
    while let match = source.range(of: term, options: .caseInsensitive, range: start..<source.endIndex), !match.isEmpty {
        start = match.upperBound
        if let range = Range(match, in: marked) { marked[range].backgroundColor = Color.yellow.opacity(0.5) }
    }
    return marked
}

struct CodePanel: View {
    @Environment(\.findTerm) private var term
    let language: String
    let source: String
    var copySource: String? = nil

    // A lightweight lexer for common snippets. Always preserve the exact source for copying.
    private static let tokens = try! NSRegularExpression(
        pattern: ##"("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(//[^\n]*|#[^\n]*)|\b(\d+(?:\.\d+)?)\b|\b(def|func|fn|let|var|const|class|struct|enum|import|from|return|if|else|for|in|while|async|await|try|catch|throw|true|false|True|False|null|None|pub|use|export|function|print|echo)\b"##
    )

    var highlighted: AttributedString {
        var text = AttributedString(source)
        guard source.utf8.count < 32_000, !["text", "output", "input"].contains(language.lowercased()) else { return text }
        let colors: [Color] = [Color(uiColor: .systemGreen), Color("WorkspaceMuted"), .accentColor, Color(uiColor: .systemIndigo)]
        for match in Self.tokens.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let group = (1...4).first(where: { match.range(at: $0).location != NSNotFound }),
                  let range = Range(match.range, in: source),
                  let span = Range(range, in: text) else { continue }
            text[span].foregroundColor = colors[group - 1]
        }
        return text
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "Code" : language)
                    .font(.caption.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(Color("WorkspaceMuted"))
                Spacer()
                CopyButton(value: copySource ?? source, kind: "code")
            }
            .padding(.leading, 14)
            Divider()
            ScrollView(.horizontal) {
                Text(markingMatches(highlighted, term))
                    .font(.system(.footnote, design: .monospaced))
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(14)
            }
        }
        .background(Color("WorkspaceSurface"), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.09)))
    }
}

struct ReplyMarkdown: View {
    let source: String
    var workspace: ReplyWorkspace? = nil

    private enum Block {
        case prose(String), heading(String, Int), list(String, String), quote(String), code(String, String), diagram(String), rule
        case table([[String]], [HorizontalAlignment])

        // Only convert complete rectangular tables. A partially streamed row
        // must remain readable, including any unfinished inline Markdown.
        private static func tableBlock(_ lines: [String]) -> Self? {
            guard (2...200).contains(lines.count), lines[0].contains("|"), lines[1].contains("-") else { return nil }
            func cells(_ line: String) -> [String] {
                var parts: [String] = []
                var value = ""
                var escaped = false
                var inCode = false
                for c in line.trimmingCharacters(in: .whitespaces) {
                    if escaped {
                        if c != "|" { value.append("\\") }
                        value.append(c)
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == "|" && !inCode {
                        parts.append(value.trimmingCharacters(in: .whitespaces))
                        value = ""
                    } else {
                        if c == "`" { inCode.toggle() }
                        value.append(c)
                    }
                }
                if escaped { value.append("\\") }
                if !value.isEmpty { parts.append(value.trimmingCharacters(in: .whitespaces)) }
                if parts.first == "" && line.trimmingCharacters(in: .whitespaces).first == "|" { parts.removeFirst() }
                return parts
            }
            let headings = cells(lines[0])
            let columns = cells(lines[1])
            guard columns.count == headings.count, (2...16).contains(columns.count) else { return nil }
            var alignment: [HorizontalAlignment] = []
            for column in columns {
                var separator = column[...]
                if separator.first == ":" { separator = separator.dropFirst() }
                if separator.last == ":" { separator = separator.dropLast() }
                guard !separator.isEmpty, separator.allSatisfy({ $0 == "-" }) else { return nil }
                alignment.append(column.last == ":" ? (column.first == ":" ? .center : .trailing) : .leading)
            }
            var rows = [headings]
            for line in lines.dropFirst(2) {
                let row = cells(line)
                guard row.count == columns.count else { return nil }
                rows.append(row)
            }
            return .table(rows, alignment)
        }

        static func parse(_ source: String) -> [Self] {
            var blocks: [Self] = []
            var lines: [String] = []
            var fence = ""
            var language = ""
            func flush(closed: Bool = false) {
                if !fence.isEmpty {
                    let source = lines.joined(separator: "\n")
                    let diagram = closed && language.lowercased().prefix { $0 != "{" } == "mermaid"
                    blocks.append(diagram ? .diagram(source) : .code(language, source))
                } else if let table = tableBlock(lines) {
                    blocks.append(table)
                } else if !lines.isEmpty {
                    blocks.append(.prose(lines.joined(separator: "\n")))
                }
                lines.removeAll()
            }
            for line in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !fence.isEmpty {
                    if trimmed.hasPrefix(fence), trimmed.allSatisfy({ $0 == fence.first }) {
                        flush(closed: true)
                        fence = ""
                    } else {
                        lines.append(line)
                    }
                } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    flush()
                    fence = String(trimmed.prefix { $0 == trimmed.first })
                    language = String(trimmed.dropFirst(fence.count).split(separator: " ").first ?? "")
                } else if trimmed.isEmpty {
                    flush()
                } else if ["---", "***", "___"].contains(trimmed) {
                    flush()
                    blocks.append(.rule)
                } else if trimmed.hasPrefix(">") {
                    flush()
                    blocks.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
                } else if let split = trimmed.firstIndex(of: " ") {
                    let prefix = trimmed[..<split]
                    let rest = String(trimmed[trimmed.index(after: split)...])
                    if prefix.count <= 6 && prefix.allSatisfy({ $0 == "#" }) {
                        flush()
                        blocks.append(.heading(rest, prefix.count))
                    } else if ["-", "*", "+"].contains(String(prefix)) {
                        flush()
                        blocks.append(.list("•", rest))
                    } else if prefix.last == ".", Int(prefix.dropLast()) != nil {
                        flush()
                        blocks.append(.list(String(prefix), rest))
                    } else {
                        lines.append(line)
                    }
                } else {
                    lines.append(line)
                }
            }
            flush()
            return blocks
        }
    }

    @Environment(\.findTerm) private var term

    nonisolated private static func rendered(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
    }

    nonisolated static func searchable(_ source: String) -> [String] {
        Block.parse(source).flatMap { block -> [String] in
            switch block {
            case .code(_, let code), .diagram(let code): return [code]
            case .prose(let text), .heading(let text, _), .list(_, let text), .quote(let text):
                return [String(rendered(text).characters)]
            case .table(let rows, _): return rows.flatMap { $0.map { String(rendered($0).characters) } }
            case .rule: return []
            }
        }
    }

    @ViewBuilder
    private func inline(_ value: String) -> some View {
        let text = markingMatches(Self.rendered(value), term)
        if let workspace, text.runs.contains(where: { $0.imageURL != nil }) {
            let parts = ReplyPart.split(text)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(parts.indices, id: \.self) { index in
                    switch parts[index] {
                    case .text(let content): Text(content)
                    case .image(let path, let label):
                        ReplyPicture(workspace: workspace, path: path, label: label)
                            .id([workspace.host, workspace.session, path])
                    }
                }
            }
        } else { Text(text) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Block.parse(source).enumerated()), id: \.offset) { _, block in
                switch block {
                case .table(let rows, let columns):
                    ScrollView(.horizontal) {
                        Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 9) {
                            ForEach(rows.indices, id: \.self) { i in
                                GridRow {
                                    ForEach(columns.indices, id: \.self) { j in
                                        inline(rows[i][j])
                                            .fontWeight(i == 0 ? .semibold : .regular)
                                            .gridCellAnchor(columns[j] == .trailing ? .topTrailing : columns[j] == .center ? .top : .topLeading)
                                            .accessibilityLabel(i == 0 ? rows[i][j] : "\(rows[0][j]), \(rows[i][j])")
                                    }
                                }
                                if i + 1 < rows.count { Divider().gridCellUnsizedAxes(.horizontal) }
                            }
                        }
                        .font(.subheadline)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 2)
                    }
                    .accessibilityIdentifier("ios-reply-table")
                case .prose(let text): inline(text)
                case .heading(let text, let level):
                    inline(text).font(level <= 2 ? .title3.bold() : .headline).accessibilityAddTraits(.isHeader)
                case .list(let marker, let text):
                    HStack(alignment: .firstTextBaseline) { Text(marker); inline(text) }
                case .quote(let text):
                    inline(text).foregroundStyle(Color("WorkspaceMuted")).padding(.leading, 12)
                        .overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: 3) }
                case .diagram(let text): Diagram(source: text)
                case .code(let language, let text): CodePanel(language: language, source: text)
                case .rule: Divider()
                }
            }
        }
        .lineSpacing(3)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReplyWorkspace {
    let host, session: String
    let operations: Operations
    let ready: Bool
    let open: (String) -> Void
}

private enum ReplyPart {
    case text(AttributedString)
    case image(String, String)

    // Use Foundation's Markdown runs so escaped syntax and code stay literal.
    static func split(_ value: AttributedString) -> [Self] {
        var parts: [Self] = []
        var start = value.startIndex
        for run in value.runs {
            guard let url = run.imageURL, let path = workspacePath(url) else { continue }
            if start < run.range.lowerBound {
                parts.append(.text(AttributedString(value[start..<run.range.lowerBound])))
            }
            let label = String(value[run.range].characters)
            parts.append(.image(path, label.isEmpty || label == "\u{fffc}" ? path : label))
            start = run.range.upperBound
        }
        if start < value.endIndex { parts.append(.text(AttributedString(value[start...]))) }
        return parts
    }

    private static func workspacePath(_ url: URL) -> String? {
        var raw = url.relativeString
        if raw.hasPrefix("//") { return nil }
        if url.isFileURL {
            guard (url.host ?? "").isEmpty || url.host?.lowercased() == "localhost" else { return nil }
            raw = url.path(percentEncoded: true)
            if raw.range(of: "^/[a-zA-Z]:/", options: .regularExpression) != nil { raw.removeFirst() }
        } else if url.scheme != nil && raw.range(of: "^[a-zA-Z]:(/|%5[Cc])", options: .regularExpression) == nil {
            return nil
        }
        return raw.removingPercentEncoding
    }
}

private struct ReplyPicture: View {
    struct File: Decodable { let image_data_url: String? }
    let workspace: ReplyWorkspace
    let path, label: String
    @State private var picture: UIImage?

    var body: some View {
        Button { workspace.open(path) } label: {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .frame(maxWidth: 460, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Label(label, systemImage: "photo").multilineTextAlignment(.leading)
            }
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(picture == nil ? "ios-reply-file" : "ios-reply-image")
        .task(id: workspace.ready) {
            guard workspace.ready, picture == nil,
                  ["png", "jpg", "jpeg", "gif", "webp"].contains((path as NSString).pathExtension.lowercased()),
                  let file: File = try? await workspace.operations.read(.init(kind: "file", session: workspace.session, path: path)),
                  let data = file.image_data_url, !Task.isCancelled else { return }
            let decoded = await Task.detached(priority: .utility) {
                WorkspaceImage.decode(data, maxPixelSize: 1024)
            }.value
            if !Task.isCancelled { picture = decoded }
        }
    }
}

import SwiftUI

// Rebuilt from the merged mobile snapshot. A successful spawn acknowledges
// startup only. Neither a disconnect nor the end of a turn completes a child.
struct TurnActivity {
    struct Member: Identifiable {
        let id, path: String
        var state = "Unknown"
        var events: [String] = []
    }

    private struct Event: Decodable {
        let agentThreadId, agentPath: String
        let activityKind: Kind
        enum Kind: String, Decodable { case started, interacted, completed, failed }
    }

    let start: Int
    let live: Bool
    let operation: String
    let duration: Double?
    var members: [Member] = []

    init(_ conversation: Conversation, connected: Bool) {
        let entries = conversation.entries
        let tail = entries.lastIndex { $0.kind != "error" && $0.kind != "notice" }
        let end = tail.map { entries[$0] }
        let status = conversation.session.status
        live = connected && ["running", "awaiting_permission"].contains(status) && end?.kind != "turn_end"
        duration = end?.kind == "turn_end" ? end?.durationMs : nil
        let boundary = entries.indices.last { i in
            i <= (tail ?? -1) && (entries[i].kind == "divider" || (entries[i].kind == "turn_end" && i != tail))
        }
        start = (boundary ?? -1) + 1
        let turn = entries[start...]
        if status == "awaiting_permission" { operation = "Waiting for approval" }
        else if turn.contains(where: { $0.kind == "question" && $0.resolution == nil }) {
            operation = "Waiting for your answer"
        } else if let tool = turn.last(where: { $0.kind == "tool" && ["pending", "in_progress"].contains($0.status) }) {
            let title = tool.title ?? "Working"
            if tool.tool_kind == "execute" {
                let command = tool.input.flatMap { $0.isEmpty ? nil : $0 } ?? title
                operation = (tool.status == "pending" ? "Pending " : "Running ") + command
            } else { operation = title }
        } else if end?.streaming == true && end?.kind == "agent" { operation = "Writing a reply" }
        else if end?.streaming == true && end?.kind == "thought" { operation = "Thinking" }
        else { operation = "Working" }

        var positions: [String: Int] = [:]
        for tool in turn where tool.kind == "tool" && tool.tool_kind == "other" {
            guard let input = tool.input, input.first == "{",
                  let event = try? JSONDecoder().decode(Event.self, from: Data(input.utf8)),
                  !event.agentThreadId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !event.agentPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let id = event.agentThreadId
            let index = positions[id] ?? members.count
            if index == members.count {
                positions[id] = index
                members.append(Member(id: id, path: event.agentPath))
            }
            let kind = event.activityKind
            let title = tool.title ?? "Tool"
            switch tool.status {
            case "failed":
                members[index].events.append(title + " failed")
                if kind == .started { members[index].state = "Failed" }
            case "completed":
                members[index].events.append(kind == .interacted ? "Interaction with main agent" : kind.rawValue.capitalized)
                switch kind {
                case .started: members[index].state = live ? "Running" : "Unknown"
                case .completed: members[index].state = "Completed"
                case .failed: members[index].state = "Failed"
                case .interacted: break
                }
            default:
                members[index].events.append(title)
                if kind == .started && live { members[index].state = "Starting" }
            }
        }
    }

    var summary: String {
        var seen = Set<String>()
        let counts = Dictionary(grouping: members, by: \.state)
        return members.map(\.state).filter { seen.insert($0).inserted }
            .map { "\(counts[$0]?.count ?? 0) \($0.lowercased())" }.joined(separator: " · ")
    }
}

struct AgentActivity: View {
    let turn: TurnActivity
    let revision: String?
    @State private var expanded: Bool?
    @State private var selected: String?
    @State private var since = Date()
    @State private var last = Date()
    private var open: Bool { expanded ?? turn.live }

    private func duration(_ ms: Double) -> String {
        if ms < 1000 { return "\(Int(ms.rounded()))ms" }
        if ms < 60000 { return String(format: "%.1fs", ms / 1000) }
        return "\(Int(ms / 60000))m \(Int(ms.truncatingRemainder(dividingBy: 60000) / 1000))s"
    }

    private var main: some View {
        TimelineView(.periodic(from: since, by: 1)) { tick in
            let seconds = max(0, Int(tick.date.timeIntervalSince(since)))
            let quiet = tick.date.timeIntervalSince(last)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(Color.accentColor)
                    if !turn.members.isEmpty { Text("Main").bold() }
                    Text(turn.operation).lineLimit(2)
                    Spacer(minLength: 0)
                    Text(String(format: "Watching %d:%02d", seconds / 60, seconds % 60))
                        .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                if quiet >= 15 { Text("No update for " + duration(quiet * 1000)).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ios-main-activity")
        }
    }

    private func member(_ item: TurnActivity.Member) -> some View {
        let detail = item.id == selected
        return VStack(alignment: .leading, spacing: 4) {
            Button { selected = detail ? nil : item.id } label: {
                HStack {
                    Image(systemName: item.state == "Completed" ? "checkmark.circle.fill" : "circle.fill")
                        .font(.caption2).foregroundStyle(color(item.state))
                    Text(item.path.split(separator: "/").last.map(String.init) ?? item.path).bold().lineLimit(1)
                    Spacer()
                    Text(item.state).foregroundStyle(.secondary)
                    Image(systemName: detail ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                }.frame(minHeight: 32).contentShape(Rectangle())
            }.accessibilityIdentifier("ios-team-member-" + item.id)
            if detail {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.path).monospaced().foregroundStyle(.secondary)
                    ForEach(item.events.indices, id: \.self) { i in Text("\(i + 1). " + item.events[i]) }
                }.padding(.leading, 20).accessibilityElement(children: .combine)
                    .accessibilityIdentifier("ios-team-history")
            }
        }
    }

    private func color(_ state: String) -> Color {
        switch state {
        case "Failed": .red
        case "Completed": .green
        case "Unknown": .secondary
        default: .accentColor
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            if !turn.members.isEmpty {
                Button { expanded = !open } label: {
                    HStack {
                        Image(systemName: "person.2.fill").foregroundStyle(Color.accentColor)
                        Text("Agent team").bold()
                        Text(turn.summary).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        if let ms = turn.duration { Text(duration(ms)).monospacedDigit() }
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                    }.frame(minHeight: 36).contentShape(Rectangle())
                }.accessibilityIdentifier("ios-team-toggle")
            }
            if open {
                if turn.live { main }
                if !turn.members.isEmpty {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(turn.members) { item in member(item) }
                        }
                    }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 186)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption).buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.vertical, 5)
        .background(.regularMaterial)
        .onChange(of: revision) { last = Date() }
    }
}

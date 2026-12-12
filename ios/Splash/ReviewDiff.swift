struct DiffLine: Sendable {
    let number: String
    let text: String
    let oldNumber: String?
    let newNumber: String?

    struct Pair: Sendable {
        let old: DiffLine?
        let new: DiffLine?
    }

    nonisolated static func paired(_ lines: [DiffLine]) -> [Pair] {
        var rows: [Pair] = []
        var removed: [DiffLine] = [], added: [DiffLine] = []
        func flush() {
            for index in 0..<max(removed.count, added.count) {
                rows.append(Pair(old: index < removed.count ? removed[index] : nil,
                                 new: index < added.count ? added[index] : nil))
            }
            removed.removeAll(keepingCapacity: true)
            added.removeAll(keepingCapacity: true)
        }
        for line in lines {
            if line.newNumber == nil { removed.append(line) }
            else if line.oldNumber == nil { added.append(line) }
            else {
                flush()
                rows.append(Pair(old: line, new: line))
            }
        }
        flush()
        return rows
    }

    // Keep line endings for comparison. Trim shared edges before the quadratic
    // worst case, and show the two versions if the middle is still too big.
    nonisolated static func compare(_ before: String, _ after: String, whole: Bool = false) -> [DiffLine]? {
        guard !before.utf8.elementsEqual(after.utf8) else { return [] }
        func split(_ source: String) -> [Substring] {
            var lines: [Substring] = []
            var start = source.startIndex
            for index in source.indices where source[index] == "\n" || source[index] == "\r\n" {
                lines.append(source[start...index])
                start = source.index(after: index)
            }
            if start < source.endIndex { lines.append(source[start...]) }
            return lines
        }
        let a = split(before), b = split(after)
        let limit = min(a.count, b.count)
        var prefix = 0, suffix = 0
        while prefix < limit, a[prefix].utf8.elementsEqual(b[prefix].utf8) { prefix += 1 }
        while suffix < limit - prefix,
              a[a.count - 1 - suffix].utf8.elementsEqual(b[b.count - 1 - suffix].utf8) { suffix += 1 }
        let left = a[prefix..<(a.count - suffix)], right = b[prefix..<(b.count - suffix)]
        guard left.count + right.count < 4000 else { return nil }
        let changes = right.difference(from: left, by: { $0.utf8.elementsEqual($1.utf8) })
        var removed = Set<Int>(), added = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let i, _, _): removed.insert(prefix + i)
            case .insert(let i, _, _): added.insert(prefix + i)
            }
        }
        var result: [DiffLine] = []
        var i = whole ? 0 : max(0, prefix - 3), j = i
        func append(_ sign: String, _ line: Substring, _ index: Int) {
            let terminated = line.last == "\n" || line.last == "\r\n"
            let value = terminated ? String(line.dropLast()) : String(line)
            result.append(DiffLine(number: String(index + 1), text: sign + value,
                                   oldNumber: sign == "+ " ? nil : String(i + 1),
                                   newNumber: sign == "- " ? nil : String(j + 1)))
            if !terminated {
                result.append(DiffLine(number: "", text: "No newline at end of file",
                                       oldNumber: sign == "+ " ? nil : "",
                                       newNumber: sign == "- " ? nil : ""))
            }
        }
        let skipped = whole ? 0 : max(0, suffix - 3)
        while i < a.count - skipped || j < b.count - skipped {
            if removed.contains(i) { append("- ", a[i], i); i += 1 }
            else if added.contains(j) { append("+ ", b[j], j); j += 1 }
            else {
                guard i < a.count, j < b.count else { return nil }
                append("  ", b[j], j)
                i += 1
                j += 1
            }
        }
        return result
    }
}

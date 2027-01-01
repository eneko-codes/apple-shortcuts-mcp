import Foundation

public struct Format: Sendable {

    public init() {}

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    static func block(_ rows: [(String, String?)]) -> String {
        let present = rows.compactMap { label, value -> (String, String)? in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return (label, value)
        }
        guard let width = present.map(\.0.count).max() else { return "" }
        return present.map { label, value in
            "  " + label + String(repeating: " ", count: width - label.count) + " " + value
        }.joined(separator: "\n")
    }

    static func text(_ text: String?) -> Value { text.map(Value.string) ?? .null }

    static func value(_ color: ColorComponents?) -> Value {
        guard let color else { return .null }
        return [
            "red": .double(color.red), "green": .double(color.green), "blue": .double(color.blue),
            "alpha": .double(color.alpha),
        ]
    }

    static func value(_ folder: FolderRecord) -> Value {
        ["id": .string(folder.id), "name": .string(folder.name)]
    }

    struct Clipping {
        private(set) var fields: [String] = []

        mutating func clip(_ text: String, to width: Int, field: String) -> String {
            let oneLine = text.split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            guard oneLine.count > width else { return oneLine }
            if !fields.contains(field) { fields.append(field) }
            return String(oneLine.prefix(width - 1)) + "…"
        }

        func notices() -> [String] {
            ["name", "folder.name", "subtitle"].filter(fields.contains).map {
                Notice.clipped(field: $0, width: width(of: $0), tool: ToolCatalog.getName)
            }
        }

        private func width(of field: String) -> Int {
            switch field {
            case "name": return Configuration.nameWidth
            case "folder.name": return Configuration.folderWidth
            default: return Configuration.subtitleWidth
            }
        }
    }

    static func value(_ shortcut: ShortcutRecord) -> Value {
        [
            "id": .string(shortcut.id), "name": .string(shortcut.name),
            "subtitle": text(shortcut.subtitle),
            "folder": shortcut.folder.map { value($0) } ?? .null,
            "color": value(shortcut.color),
            "acceptsInput": .bool(shortcut.acceptsInput),
            "actionCount": .int(shortcut.actionCount),
        ]
    }

    static func row(_ shortcut: ShortcutRecord, clipping: inout Clipping) -> Value {
        [
            "id": .string(shortcut.id),
            "name": .string(clipping.clip(shortcut.name, to: Configuration.nameWidth, field: "name")),
            "subtitle": text(
                shortcut.subtitle.map {
                    clipping.clip($0, to: Configuration.subtitleWidth, field: "subtitle")
                }),
            "folder": shortcut.folder.map {
                [
                    "id": .string($0.id),
                    "name": .string(
                        clipping.clip($0.name, to: Configuration.folderWidth, field: "folder.name")),
                ]
            } ?? .null,
            "color": value(shortcut.color),
            "acceptsInput": .bool(shortcut.acceptsInput),
            "actionCount": .int(shortcut.actionCount),
        ]
    }

    public struct ListScope: Sendable, Equatable {
        public let folder: String?
        public let query: String?

        public init(folder: String? = nil, query: String? = nil) {
            self.folder = folder
            self.query = query
        }

        var sentence: String {
            var parts: [String] = []
            if let query { parts.append("name contains '\(ToolStandard.echo(query))'") }
            if let folder { parts.append("folder id '\(ToolStandard.echo(folder))'") }
            return parts.isEmpty ? "the whole library" : parts.joined(separator: " and ")
        }
    }

    public func shortcutList(
        _ page: ShortcutPage, offset: Int, notices: [String], scope: ListScope
    ) -> String {
        guard !page.shortcuts.isEmpty else {
            let position = Notice.page(
                offset: offset, count: 0, total: page.total, things: "shortcuts")
            let empty =
                page.total == 0
                ? "No shortcut matched: \(scope.sentence). The search covers each shortcut's name, not its subtitle; leave out query and folder to see the whole library."
                : nil
            return ToolStandard.withNotices(
                notices + [position, empty].compactMap { $0 },
                Self.json(["shortcuts": .array([])]))
        }
        return ToolStandard.fitting(page.shortcuts.count) { size in
            let shown = Array(page.shortcuts.prefix(size))
            var clipping = Clipping()
            let rows = shown.map { Self.row($0, clipping: &clipping) }
            let position = Notice.page(
                offset: offset, count: shown.count, total: page.total, things: "shortcuts")
            return ToolStandard.withNotices(
                notices + [position].compactMap { $0 } + clipping.notices(),
                Self.json(["shortcuts": .array(rows)]))
        }
    }

    public func folderList(
        _ page: FolderPage, offset: Int, notices: [String], query: String?
    ) -> String {
        let empty =
            page.total == 0
            ? "No folder matched: " + (query.map { "name contains '\(ToolStandard.echo($0))'" } ?? "the whole library")
                + ". Leave out query to see every folder."
            : nil
        return ToolStandard.fitting(page.folders.count) { size in
            let shown = Array(page.folders.prefix(size))
            let position = Notice.page(
                offset: offset, count: shown.count, total: page.total, things: "folders")
            return ToolStandard.withNotices(
                notices + [position, empty].compactMap { $0 },
                Self.json(["folders": .array(shown.map { Self.value($0) })]))
        }
    }

    public func detail(_ shortcut: ShortcutRecord) -> String {
        Self.json(Self.value(shortcut))
    }

    public func receipt(_ done: String, shortcut: ShortcutRecord) -> String {
        var clipping = Clipping()
        let row = Self.row(shortcut, clipping: &clipping)
        return ToolStandard.withNotices(clipping.notices(), Self.json(["done": .string(done), "result": row]))
    }

    public func receipt(_ done: String, folder: FolderRecord) -> String {
        Self.json(["done": .string(done), "result": Self.value(folder)])
    }

    public func deleted(_ done: String, id: String, name: String) -> String {
        Self.json(["done": .string(done), "result": ["id": .string(id), "name": .string(name)]])
    }

    public func exported(_ done: String, path: String, bytes: Int) -> String {
        Self.json(
            [
                "done": .string(done),
                "result": ["path": .string(path), "bytes": .int(bytes), "format": "TIFF"],
            ])
    }

    static func json(_ output: ShortcutOutput) -> Value {
        switch output {
        case .nothing: return .null
        case .text(let text): return .string(text)
        case .integer(let number): return .int(number)
        case .real(let number): return .double(number)
        case .boolean(let flag): return .bool(flag)
        case .date(let moment): return .string(ISO8601DateFormatter().string(from: moment))
        case .file(let path): return .string(path)
        case .list(let items): return .array(items.map { json($0) })
        case .record(let fields):
            var seen: [String: Int] = [:]
            var members: [String: Value] = [:]
            for field in fields {
                seen[field.key, default: 0] += 1
                members[seen[field.key] == 1 ? field.key : "\(field.key)#\(seen[field.key]!)"] = json(field.value)
            }
            return .object(members)
        case .unshowable(let description): return ["unshowable": .string(description)]
        }
    }

    static func kind(_ output: ShortcutOutput) -> String {
        switch output {
        case .nothing: return "nothing"
        case .text: return "text"
        case .integer: return "an integer"
        case .real: return "a real number"
        case .boolean: return "a boolean"
        case .date: return "a date"
        case .file: return "a file path"
        case .list(let items): return "a list of \(items.count) item\(items.count == 1 ? "" : "s")"
        case .record(let fields): return "a record of \(fields.count) field\(fields.count == 1 ? "" : "s")"
        case .unshowable(let description): return description
        }
    }

    public func runResult(shortcut: ShortcutRecord, run: ShortcutRun, resultLimit: Int) -> String {
        let title = "Ran the shortcut '\(shortcut.name)' (id \(shortcut.id)).\n"

        let body: String
        let heading: String
        switch run.output {
        case .nothing:
            return title + "\nIt completed and returned no output."
        case .unshowable(let description):
            return title
                + """

                It completed and returned a value with no textual form (\(description)): an image, \
                a file or a media item. Apple events can carry it, but not into a conversation. \
                Have the shortcut end with a text or JSON output if the contents are what matter.
                """
        case .text(let text):
            guard !text.isEmpty else { return title + "\nIt completed and returned empty text." }
            heading = "Output:\n"
            body = text
        case let other:
            heading = "Output (\(Self.kind(other)), as JSON):\n"
            body = Self.json(Self.json(other))
        }

        return ToolStandard.fitting(resultLimit) { size in
            let shown = Self.bounded(run.output, body: body, size: size)
            guard shown.text.count < body.count else { return title + "\n" + heading + body }
            let left = shown.leftOut.map { " \($0) are not shown." } ?? ""
            return ToolStandard.withNotices(
                [Notice.cutForGood(limit: shown.text.count, total: body.count) + left],
                title + "\n" + heading + shown.text)
        }
    }

    static func bounded(_ output: ShortcutOutput, body: String, size: Int) -> (text: String, leftOut: String?) {
        guard body.count > size else { return (body, nil) }
        switch output {
        case .list(let items):
            let count = most(items.count, within: size) { json(.list(Array(items.prefix($0)))) }
            let text = Self.json(json(.list(Array(items.prefix(count)))))
            return (text, "\(items.count - count) of \(items.count) items")
        case .record(let fields):
            let count = most(fields.count, within: size) { json(.record(Array(fields.prefix($0)))) }
            let text = Self.json(json(.record(Array(fields.prefix(count)))))
            return (text, "\(fields.count - count) of \(fields.count) fields")
        default:
            return (String(body.prefix(size)), nil)
        }
    }

    private static func most(_ total: Int, within size: Int, render: (Int) -> Value) -> Int {
        var low = 0
        var high = total
        while low < high {
            let middle = (low + high + 1) / 2
            if Self.json(render(middle)).count <= size { low = middle } else { high = middle - 1 }
        }
        return low
    }

    public func status(_ availability: ShortcutsAvailability, binaryPath: String, folders: ChosenFolders = .shared) -> String {
        let headline: String
        switch availability {
        case .ready: headline = "Shortcuts automation: GRANTED."
        case .notInstalled: headline = "Shortcuts automation: UNAVAILABLE — no Shortcuts Events."
        case .automationDenied: headline = "Shortcuts automation: DENIED."
        case .consentNotGranted: headline = "Shortcuts automation: not settled yet."
        }

        var text = headline + "\n\n"
        text += Self.block([
            ("binary", binaryPath),
            ("target", "Shortcuts Events (\(SystemShortcutsConnection.bundleIdentifier))"),
            ("process", "pid \(ProcessInfo.processInfo.processIdentifier)"),
            ("access", "run and organize: the whole library is visible, runnable and changeable; each tool has its own permission switch in Claude Desktop"),
            ("run timeout", "\(Configuration.runTimeoutSeconds) s"),
            ("result limit", "\(Configuration.resultLimit) characters"),
        ])
        text += "\n\n" + folders.summary + " \(ToolCatalog.prefix)\(ChosenFolders.toolSuffix) lets the person choose one."
        if availability != .ready {
            text += "\n\n" + ToolError.availabilityMessage(availability)
        }
        return text
    }
}

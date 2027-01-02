import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var text: String
    public var objects: [TouchedObject]
    public var count: Int?

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct ShortcutsTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    private let store: any ShortcutsStore
    private let format: Format
    private let timeout: Duration
    private let iconExport: IconExport

    public static let defaultTimeout = Configuration.callDeadline

    public init(
        store: any ShortcutsStore, timeout: Duration = ShortcutsTools.defaultTimeout,
        iconExport: IconExport = IconExport()
    ) {
        self.store = store
        self.format = Format()
        self.timeout = timeout
        self.iconExport = iconExport
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let outcome = await Self.$subject.withValue(subject) {
            await Deadline.run(within: timeout) {
                do {
                    return Result<ToolReply, any Error>.success(try await run(parameters))
                } catch {
                    return .failure(error)
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            Diagnostics.toolSucceeded(parameters.name, since: started)
            return ToolOutput(text: reply.text, objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started, objects: subject.objects)
        case nil:
            let readOnly =
                ToolCatalog.all().first { $0.name == parameters.name }?
                .annotations.readOnlyHint ?? false
            return failure(
                ToolError.callTimedOut(seconds: Int(timeout.components.seconds), readOnly: readOnly),
                tool: parameters.name, since: started, objects: subject.objects)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .storeFailure(error.localizedDescription)
        return ToolOutput(failure: Diagnostics.kind(of: known), text: known.message, objects: objects)
    }

    private var budget: Int { Configuration.eventBudgetSeconds }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        let arguments = Arguments(parameters.arguments)

        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name })
        else { throw ToolError.unknownTool(parameters.name) }
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }

        if parameters.name == ToolCatalog.statusName {
            return ToolReply(format.status(
                store.availability(), binaryPath: Self.binaryPath, folders: iconExport.folders), objects: [])
        }

        switch parameters.name {
        case ToolCatalog.listName: return try await list(arguments)
        case ToolCatalog.getName: return try await get(arguments)
        case ToolCatalog.listFoldersName: return try await listFolders(arguments)
        case ToolCatalog.runName: return try await runShortcut(arguments)
        case ToolCatalog.moveName: return try await move(arguments)
        case ToolCatalog.createFolderName: return try await createFolder(arguments)
        case ToolCatalog.renameFolderName: return try await renameFolder(arguments)
        case ToolCatalog.exportIconName: return try await exportIcon(arguments)
        case ToolCatalog.deleteName: return try await delete(arguments)
        case ToolCatalog.deleteFolderName: return try await deleteFolder(arguments)
        default: throw ToolError.unknownTool(parameters.name)
        }
    }

    private func requireAvailable() throws {
        let state = store.availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
    }

    private func requireConfirmation(_ arguments: Arguments, action: String) throws {
        guard try arguments.bool("confirm") else {
            throw ToolError.confirmationRequired(action: action)
        }
    }

    private func requireName(_ expected: String, is present: String, kind: ToolError.Kind) throws {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed(expected).caseInsensitiveCompare(trimmed(present)) == .orderedSame else {
            throw ToolError.nameMismatch(kind: kind, expected: expected, present: present)
        }
    }

    private func concerning(_ objects: TouchedObject...) {
        Self.subject?.set(objects)
    }

    private func object(_ shortcut: ShortcutRecord) -> TouchedObject {
        TouchedObject(name: shortcut.name, identifier: shortcut.id)
    }

    private func object(_ folder: FolderRecord) -> TouchedObject {
        TouchedObject(name: folder.name, identifier: folder.id)
    }

    private func quoted(_ name: String) -> String { "'\(name)'" }

    private func named(_ id: String, expected: String) async throws -> ShortcutRecord {
        let record = try await store.shortcut(id: id, timeBudgetSeconds: budget)
        concerning(object(record))
        try requireName(expected, is: record.name, kind: .shortcut)
        return record
    }

    private func list(_ arguments: Arguments) async throws -> ToolReply {
        let folder = try arguments.nonBlankString("folder")
        let query = try arguments.nonBlankString("query")
        let (limit, offset) = try arguments.page(
            defaultLimit: Configuration.defaultListLimit, limits: Configuration.listLimitRange)
        try requireAvailable()
        let page = try await store.shortcuts(
            inFolder: folder, matching: query, limit: limit, offset: offset,
            timeBudgetSeconds: budget)
        return ToolReply(
            format.shortcutList(
                page, offset: offset, notices: arguments.notices,
                scope: .init(folder: folder, query: query)),
            objects: page.shortcuts.map(object))
    }

    private func listFolders(_ arguments: Arguments) async throws -> ToolReply {
        let query = try arguments.nonBlankString("query")
        let (limit, offset) = try arguments.page(
            defaultLimit: Configuration.defaultFolderLimit, limits: Configuration.folderLimitRange)
        try requireAvailable()
        let page = try await store.folders(
            matching: query, limit: limit, offset: offset, timeBudgetSeconds: budget)
        return ToolReply(
            format.folderList(page, offset: offset, notices: arguments.notices, query: query),
            objects: page.folders.map(object))
    }

    private func get(_ arguments: Arguments) async throws -> ToolReply {
        let (characterOffset, maxCharacters) = try arguments.window()
        let identifier = try arguments.requiredString("id")
        try requireAvailable()
        let shortcut = try await store.shortcut(id: identifier, timeBudgetSeconds: budget)
        let record = format.detail(shortcut)
        let text = ToolStandard.fitting(maxCharacters) { size in
            let window = ToolStandard.window(
                of: record, characterOffset: characterOffset, maxCharacters: size)
            return ToolStandard.withNotices(
                arguments.notices + [window.notice].compactMap { $0 }, window.text)
        }
        return ToolReply(text, objects: [object(shortcut)])
    }

    private func runShortcut(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        let input = try arguments.verbatimString("input", limit: Configuration.inputLimit)
        try requireConfirmation(arguments, action: "Running a shortcut")
        try requireAvailable()
        let shortcut = try await named(identifier, expected: expected)
        let result = try await store.run(
            id: identifier, input: input, timeoutSeconds: Configuration.runTimeoutSeconds)
        return ToolReply(
            format.runResult(shortcut: shortcut, run: result, resultLimit: Configuration.resultLimit),
            objects: [object(shortcut)])
    }

    private func move(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        let folderIdentifier = try arguments.requiredString("folder")
        try requireAvailable()
        let before = try await named(identifier, expected: expected)
        let destination = try await store.folder(id: folderIdentifier, timeBudgetSeconds: budget)
        let moved = try await store.move(
            shortcut: identifier, toFolder: folderIdentifier, timeBudgetSeconds: budget)
        let from = before.folder.map { "the folder \(quoted($0.name))" } ?? "the top level"
        return ToolReply(
            format.receipt(
                "Moved the shortcut \(quoted(moved.name)) from \(from) to the folder \(quoted(destination.name)). This server cannot move it back to the top level.",
                shortcut: moved),
            objects: [object(moved), object(destination)])
    }

    private func boundedFolderName(_ arguments: Arguments) throws -> String {
        let name = try arguments.requiredString("name")
        guard name.unicodeScalars.count <= Configuration.folderNameLimit else {
            throw ToolError.badArgument(
                name: "name", reason: "at most \(Configuration.folderNameLimit) characters are accepted")
        }
        return name
    }

    private func createFolder(_ arguments: Arguments) async throws -> ToolReply {
        let name = try boundedFolderName(arguments)
        try requireAvailable()
        let folder = try await store.createFolder(named: name, timeBudgetSeconds: budget)
        return ToolReply(
            format.receipt("Created the folder \(quoted(folder.name)).", folder: folder),
            objects: [object(folder)])
    }

    private func renameFolder(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        let name = try boundedFolderName(arguments)
        try requireAvailable()
        let before = try await store.folder(id: identifier, timeBudgetSeconds: budget)
        concerning(object(before))
        try requireName(expected, is: before.name, kind: .folder)
        let folder = try await store.renameFolder(id: identifier, to: name, timeBudgetSeconds: budget)
        return ToolReply(
            format.receipt(
                "Renamed the folder \(quoted(before.name)) to \(quoted(folder.name)).", folder: folder),
            objects: [object(folder)])
    }

    private func exportIcon(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        try requireAvailable()
        let directory = try iconExport.destination()
        let record = try await store.shortcut(id: identifier, timeBudgetSeconds: budget)
        concerning(object(record))
        let data = try await store.icon(ofShortcut: identifier, timeBudgetSeconds: budget)
        let url = try iconExport.write(data, forShortcutNamed: record.name, in: directory)
        return ToolReply(
            format.exported(
                "Saved the icon of the shortcut \(quoted(record.name)).", path: url.path, bytes: data.count),
            objects: [object(record)])
    }

    private func delete(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        try requireConfirmation(arguments, action: "Deleting a shortcut")
        try requireAvailable()
        let record = try await named(identifier, expected: expected)
        try await store.deleteShortcut(id: identifier, timeBudgetSeconds: budget)
        return ToolReply(
            format.deleted(
                "Deleted the shortcut \(quoted(record.name)). This server cannot bring it back.",
                id: record.id, name: record.name),
            objects: [object(record)])
    }

    private func deleteFolder(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        try requireConfirmation(arguments, action: "Deleting a folder")
        try requireAvailable()
        let record = try await store.folder(id: identifier, timeBudgetSeconds: budget)
        concerning(object(record))
        try requireName(expected, is: record.name, kind: .folder)
        try await store.deleteFolder(id: identifier, timeBudgetSeconds: budget)
        return ToolReply(
            format.deleted(
                "Deleted the folder \(quoted(record.name)). This server cannot bring it back.",
                id: record.id, name: record.name),
            objects: [object(record)])
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}

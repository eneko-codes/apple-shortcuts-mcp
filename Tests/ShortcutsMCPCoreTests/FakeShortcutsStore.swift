import Foundation
import Synchronization

@testable import ShortcutsMCPCore

final class Gate: Sendable {
    private struct State {
        var isOpen = true
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func close() { state.withLock { $0.isOpen = false } }

    func release() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in waiting { continuation.resume() }
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let passes = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiting.append(continuation)
                return false
            }
            if passes { continuation.resume() }
        }
    }
}

final class FakeShortcutsStore: ShortcutsStore, @unchecked Sendable {
    var state: ShortcutsAvailability
    var library: [ShortcutRecord]
    var folderLibrary: [FolderRecord]
    var outcome: @Sendable (String) throws -> ShortcutRun
    var iconData = Data([0x4D, 0x4D, 0x00, 0x2A])
    var failure: ToolError?
    let readGate = Gate()
    let runGate = Gate()

    private(set) var runs: [(id: String, input: String?, timeoutSeconds: Int)] = []
    private(set) var budgets: [Int] = []
    private(set) var writes: [String] = []
    private(set) var queries: [(folder: String?, query: String?)] = []
    private var created = 0

    init(
        state: ShortcutsAvailability = .ready,
        library: [ShortcutRecord] = Fixtures.library,
        folders: [FolderRecord] = Fixtures.folders,
        outcome: @escaping @Sendable (String) throws -> ShortcutRun = { _ in
            .text("fixture output")
        }
    ) {
        self.state = state
        self.library = library
        self.folderLibrary = folders
        self.outcome = outcome
    }

    func availability() -> ShortcutsAvailability { state }

    private func read(_ budget: Int) async throws {
        budgets.append(budget)
        await readGate.pass()
        if let failure { throw failure }
    }

    private func page<Row>(_ rows: [Row], limit: Int, offset: Int) -> [Row] {
        Array(rows.dropFirst(offset).prefix(limit))
    }

    func shortcuts(
        inFolder folderID: String?, matching query: String?, limit: Int, offset: Int,
        timeBudgetSeconds: Int
    ) async throws -> ShortcutPage {
        try await read(timeBudgetSeconds)
        queries.append((folderID, query))
        if let folderID, !folderLibrary.contains(where: { $0.id == folderID }) {
            throw ToolError.notFound(kind: .folder, id: folderID)
        }
        let matches = library.filter {
            (folderID == nil || $0.folder?.id == folderID)
                && (query == nil || $0.name.localizedCaseInsensitiveContains(query!))
        }
        return ShortcutPage(total: matches.count, shortcuts: page(matches, limit: limit, offset: offset))
    }

    func shortcut(id: String, timeBudgetSeconds: Int) async throws -> ShortcutRecord {
        try await read(timeBudgetSeconds)
        guard let match = library.first(where: { $0.id == id })
        else { throw ToolError.notFound(kind: .shortcut, id: id) }
        return match
    }

    func icon(ofShortcut id: String, timeBudgetSeconds: Int) async throws -> Data {
        _ = try await shortcut(id: id, timeBudgetSeconds: timeBudgetSeconds)
        return iconData
    }

    func folders(
        matching query: String?, limit: Int, offset: Int, timeBudgetSeconds: Int
    ) async throws -> FolderPage {
        try await read(timeBudgetSeconds)
        let matches = folderLibrary.filter {
            query == nil || $0.name.localizedCaseInsensitiveContains(query!)
        }
        return FolderPage(total: matches.count, folders: page(matches, limit: limit, offset: offset))
    }

    func folder(id: String, timeBudgetSeconds: Int) async throws -> FolderRecord {
        try await read(timeBudgetSeconds)
        guard let match = folderLibrary.first(where: { $0.id == id })
        else { throw ToolError.notFound(kind: .folder, id: id) }
        return match
    }

    func run(id: String, input: String?, timeoutSeconds: Int) async throws -> ShortcutRun {
        runs.append((id, input, timeoutSeconds))
        await runGate.pass()
        return try outcome(id)
    }

    func move(shortcut id: String, toFolder folderID: String, timeBudgetSeconds: Int)
        async throws -> ShortcutRecord
    {
        writes.append("move \(id) \(folderID)")
        let destination = try await folder(id: folderID, timeBudgetSeconds: timeBudgetSeconds)
        let current = try await shortcut(id: id, timeBudgetSeconds: timeBudgetSeconds)
        let moved = ShortcutRecord(
            id: current.id, name: current.name, subtitle: current.subtitle, folder: destination,
            color: current.color, acceptsInput: current.acceptsInput,
            actionCount: current.actionCount)
        library = library.map { $0.id == id ? moved : $0 }
        return moved
    }

    func createFolder(named name: String, timeBudgetSeconds: Int) async throws -> FolderRecord {
        writes.append("createFolder \(name)")
        created += 1
        let folder = FolderRecord(id: "fo-new-\(created)", name: name)
        folderLibrary.append(folder)
        return folder
    }

    func renameFolder(id: String, to name: String, timeBudgetSeconds: Int) async throws
        -> FolderRecord
    {
        writes.append("renameFolder \(id) \(name)")
        _ = try await folder(id: id, timeBudgetSeconds: timeBudgetSeconds)
        let renamed = FolderRecord(id: id, name: name)
        folderLibrary = folderLibrary.map { $0.id == id ? renamed : $0 }
        return renamed
    }

    func deleteFolder(id: String, timeBudgetSeconds: Int) async throws {
        if let inside = library.filter({ $0.folder?.id == id }).count as Int?, inside > 0 {
            throw ToolError.folderNotEmpty(count: inside)
        }
        writes.append("deleteFolder \(id)")
        folderLibrary.removeAll { $0.id == id }
    }

    func deleteShortcut(id: String, timeBudgetSeconds: Int) async throws {
        writes.append("deleteShortcut \(id)")
        library.removeAll { $0.id == id }
    }
}

extension ShortcutRun {
    static let empty = ShortcutRun(output: .nothing)

    static func text(_ value: String) -> ShortcutRun {
        ShortcutRun(output: .text(value))
    }
}

enum Fixtures {
    static let automation = FolderRecord(id: "fo-automation", name: "Automation")
    static let personal = FolderRecord(id: "fo-personal", name: "Personal")
    static let work = FolderRecord(id: "fo-work", name: "Work")
    static let empty = FolderRecord(id: "fo-empty", name: "Empty")

    static let folders = [automation, personal, work, empty]

    static func shortcut(
        id: String,
        name: String,
        subtitle: String? = nil,
        folder: FolderRecord? = nil,
        color: ColorComponents? = nil,
        acceptsInput: Bool = false,
        actionCount: Int = 3
    ) -> ShortcutRecord {
        ShortcutRecord(
            id: id, name: name, subtitle: subtitle, folder: folder, color: color,
            acceptsInput: acceptsInput, actionCount: actionCount)
    }

    static let library: [ShortcutRecord] = [
        shortcut(
            id: "sc-lights", name: "MCP.Lights.On", subtitle: "Living room", folder: automation,
            color: ColorComponents(red: 1, green: 0.5, blue: 0), actionCount: 2),
        shortcut(
            id: "sc-weather", name: "MCP.Weather", subtitle: "Today's forecast as JSON",
            folder: automation, acceptsInput: true, actionCount: 7),
        shortcut(id: "sc-archive", name: "Archive Downloads", actionCount: 12),
        shortcut(id: "sc-notes", name: "Notes", folder: personal, actionCount: 4),
        shortcut(id: "sc-twin-a", name: "Daily Report", folder: work, actionCount: 9),
        shortcut(id: "sc-twin-b", name: "Daily Report", folder: personal, actionCount: 5),
    ]
}

import Foundation

public enum ShortcutsAvailability: Sendable, Equatable {
    case ready
    case notInstalled
    case automationDenied
    case consentNotGranted

    public var blocksCalls: Bool {
        switch self {
        case .ready, .consentNotGranted: return false
        case .notInstalled, .automationDenied: return true
        }
    }
}

public protocol ShortcutsStore: Sendable {
    func availability() -> ShortcutsAvailability

    func shortcuts(
        inFolder folderID: String?, matching query: String?, limit: Int, offset: Int,
        timeBudgetSeconds: Int
    ) async throws -> ShortcutPage

    func shortcut(id: String, timeBudgetSeconds: Int) async throws -> ShortcutRecord

    func icon(ofShortcut id: String, timeBudgetSeconds: Int) async throws -> Data

    func folders(
        matching query: String?, limit: Int, offset: Int, timeBudgetSeconds: Int
    ) async throws -> FolderPage

    func folder(id: String, timeBudgetSeconds: Int) async throws -> FolderRecord

    func run(id: String, input: String?, timeoutSeconds: Int) async throws -> ShortcutRun

    func move(shortcut id: String, toFolder folderID: String, timeBudgetSeconds: Int)
        async throws -> ShortcutRecord

    func createFolder(named name: String, timeBudgetSeconds: Int) async throws -> FolderRecord

    func renameFolder(id: String, to name: String, timeBudgetSeconds: Int) async throws
        -> FolderRecord

    func deleteFolder(id: String, timeBudgetSeconds: Int) async throws

    func deleteShortcut(id: String, timeBudgetSeconds: Int) async throws
}

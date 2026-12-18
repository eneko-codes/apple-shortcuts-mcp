import Foundation
import Testing

@testable import ShortcutsMCPCore

private func store(_ app: FakeShortcutsApp, settleLimit: Duration = .seconds(2)) -> EventShortcutsStore {
    EventShortcutsStore(connection: app, settleLimit: settleLimit, settlePoll: .milliseconds(2))
}

private func hasChainedProperty(_ specifier: Specifier) -> Bool {
    switch specifier {
    case .application: return false
    case .property(_, let container):
        if case .property = container { return true }
        return hasChainedProperty(container)
    case .element(_, _, let container): return hasChainedProperty(container)
    }
}

private func usesContains(_ specifier: Specifier) -> Bool {
    switch specifier {
    case .application: return false
    case .property(_, let container): return usesContains(container)
    case .element(_, let selector, let container):
        if case .test(.compare(_, .contains, .text("daily"))) = selector { return true }
        return usesContains(container)
    }
}

private func specifiers(_ event: ScriptEvent) -> [Specifier] {
    FakeShortcutsApp.values(of: event).compactMap { value in
        if case .specifier(let specifier) = value { return specifier }
        return nil
    }
}

private func thrown(_ body: () async throws -> some Any) async -> ToolError? {
    do { _ = try await body() } catch { return error as? ToolError }
    return nil
}

@Suite("The store that sends Apple events to Shortcuts Events")
struct EventShortcutsStoreTests {

    @Test("A page reads one event per property for all its rows, never one per cell, and never a range")
    func pagesAreBatched() async throws {
        let app = FakeShortcutsApp()
        let page = try await store(app).shortcuts(
            inFolder: nil, matching: nil, limit: 2, offset: 1, timeBudgetSeconds: 60)
        #expect(page.total == 4 && page.shortcuts.map(\.id) == ["sc-weather", "sc-archive"])
        let names = app.events.filter { specifiers($0).contains { if case .property(let code, .element(_, .test, _)) = $0 { return code == ShortcutsTerms.name.code } else { return false } } }
        #expect(names.count == 1)
        #expect(!app.events.flatMap(specifiers).contains(where: FakeShortcutsApp.containsRange))
        #expect(app.events.count < 14)
    }

    @Test("A value Shortcuts Events leaves out keeps its position among the rows that have one")
    func absentValuesStayAligned() async throws {
        let app = FakeShortcutsApp()
        let page = try await store(app).shortcuts(
            inFolder: nil, matching: nil, limit: 10, offset: 0, timeBudgetSeconds: 60)
        #expect(page.shortcuts.map(\.subtitle) == ["Living room", nil, nil, "Weekdays"])
        #expect(page.shortcuts.map { $0.color != nil } == [true, false, false, true])
        #expect(page.shortcuts.map { $0.folder?.name } == ["Home", "Home", nil, "Work"])
        #expect(page.shortcuts[0].color == ColorComponents(red: 1, green: 32768.0 / 65535, blue: 0))
    }

    @Test("The query is a whose clause that Shortcuts Events evaluates, with the contains comparison")
    func queryIsWhose() async throws {
        let app = FakeShortcutsApp()
        let page = try await store(app).shortcuts(
            inFolder: nil, matching: "daily", limit: 10, offset: 0, timeBudgetSeconds: 60)
        #expect(page.shortcuts.map(\.id) == ["sc-report"])
        let sent = app.events.flatMap(specifiers)
        #expect(sent.contains(where: usesContains))
    }

    @Test("A whose that matches nothing means none, whether Shortcuts Events answers an empty list, a missing value or -1728", arguments: [
        FakeShortcutsApp.EmptyAnswer.emptyList, .missingValue, .noSuchObject,
    ])
    func noMatch(_ answer: FakeShortcutsApp.EmptyAnswer) async throws {
        let app = FakeShortcutsApp()
        app.configure { $0.emptyAnswer = answer }
        let shortcuts = try await store(app).shortcuts(
            inFolder: nil, matching: "no such name", limit: 10, offset: 0, timeBudgetSeconds: 60)
        #expect(shortcuts.total == 0 && shortcuts.shortcuts.isEmpty)
        let folders = try await store(app).folders(matching: "no such name", limit: 10, offset: 0, timeBudgetSeconds: 60)
        #expect(folders.total == 0 && folders.folders.isEmpty)
    }

    @Test("A folder narrows the list to its shortcuts, and a folder that does not exist is named as missing")
    func folderScope() async throws {
        let app = FakeShortcutsApp()
        let page = try await store(app).shortcuts(
            inFolder: "fo-home", matching: nil, limit: 10, offset: 0, timeBudgetSeconds: 60)
        #expect(page.shortcuts.map(\.id) == ["sc-lights", "sc-weather"])
        let error = await thrown {
            try await store(app).shortcuts(inFolder: "fo-nope", matching: nil, limit: 10, offset: 0, timeBudgetSeconds: 60)
        }
        #expect(error == .notFound(kind: .folder, id: "fo-nope"))
    }

    @Test("A property of an object property is read from the resolved object, never chained")
    func noChainedReads() async throws {
        let app = FakeShortcutsApp()
        let record = try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60)
        #expect(record.folder == FolderRecord(id: "fo-home", name: "Home") && record.actionCount == 2 && record.acceptsInput == false)
        #expect(!app.events.flatMap(specifiers).contains(where: hasChainedProperty))
    }

    @Test("A shortcut that does not exist is not found, and a read that failed names the property and the number")
    func failedReads() async throws {
        let app = FakeShortcutsApp()
        #expect(await thrown { try await store(app).shortcut(id: "sc-nope", timeBudgetSeconds: 60) } == .notFound(kind: .shortcut, id: "sc-nope"))
        app.configure { $0.failures[ShortcutsTerms.actionCount.code] = EventFailure(number: -10004, message: "A privilege violation occurred.") }
        let error = await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60) }
        #expect(error == .readFailed(property: "action count", number: -10004, detail: "A privilege violation occurred.", sent: .nothing))
        #expect(error?.message.contains("-10004") == true && error?.message.contains("unknown rather than empty") == true)
    }

    @Test("A type that is not known is an error with its code and length, never a guess")
    func unknownType() async {
        let app = FakeShortcutsApp()
        app.configure { $0.overrides[ShortcutsTerms.color.code] = .data("zzzz", Data([1, 2, 3, 4, 5])) }
        let error = await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60) }
        guard case .storeFailure(let detail)? = error else { Issue.record("no store failure"); return }
        #expect(detail.contains("5 bytes of type 'zzzz'") && detail.contains("color"))
    }

    @Test("An icon is the bytes Shortcuts Events gave; a shortcut that is gone has none")
    func icons() async throws {
        let app = FakeShortcutsApp()
        #expect(try await store(app).icon(ofShortcut: "sc-lights", timeBudgetSeconds: 60) == Data([0x4D, 0x4D, 0x00, 0x2A]))
        #expect(await thrown { try await store(app).icon(ofShortcut: "sc-nope", timeBudgetSeconds: 60) } == .notFound(kind: .shortcut, id: "sc-nope"))
        app.configure { $0.overrides[ShortcutsTerms.icon.code] = .text("not an image") }
        #expect(await thrown { try await store(app).icon(ofShortcut: "sc-lights", timeBudgetSeconds: 60) } != nil)
    }

    @Test("Folders are listed with their ids and names in the order Shortcuts Events keeps them")
    func folders() async throws {
        let app = FakeShortcutsApp()
        let page = try await store(app).folders(matching: nil, limit: 2, offset: 1, timeBudgetSeconds: 60)
        #expect(page.total == 3 && page.folders == [FolderRecord(id: "fo-work", name: "Work"), FolderRecord(id: "fo-empty", name: "Empty")])
        #expect(try await store(app).folder(id: "fo-home", timeBudgetSeconds: 60) == FolderRecord(id: "fo-home", name: "Home"))
        #expect(await thrown { try await store(app).folder(id: "fo-nope", timeBudgetSeconds: 60) } == .notFound(kind: .folder, id: "fo-nope"))
    }

    @Test("A read with no time left sends nothing and says that nothing was changed")
    func budget() async {
        let app = FakeShortcutsApp()
        let error = await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 0) }
        #expect(error == .readNotFinished(seconds: 0) && app.events.isEmpty)
    }

    @Test("A run is one event, passes the input as text, and answers each kind of output apart", arguments: [
        (EventValue.missing, ShortcutOutput.nothing),
        (.text(""), .text("")),
        (.text("22 degrees"), .text("22 degrees")),
        (.list([]), .list([])),
        (.list([.text("a"), .integer(2), .boolean(true)]), .list([.text("a"), .integer(2), .boolean(true)])),
        (.integer(7), .integer(7)),
        (.record([RecordField("usrf", .list([.text("k"), .text("v")]))]), .record([ShortcutField(key: "usrf", value: .list([.text("k"), .text("v")]))])),
        (.data("TIFF", Data([1, 2, 3])), .unshowable("3 bytes of type 'TIFF'")),
    ])
    func runOutputs(_ reply: EventValue, _ expected: ShortcutOutput) async throws {
        let app = FakeShortcutsApp()
        app.configure { $0.runOutcome = .success(reply) }
        let run = try await store(app).run(id: "sc-weather", input: "  Example ", timeoutSeconds: 17)
        #expect(run.output == expected)
        #expect(app.runs.count == 1 && app.runs[0].id == "sc-weather" && app.runs[0].input == "  Example ")
        let timeout = try #require(app.timeouts.last)
        #expect(timeout <= .seconds(17) && timeout > .seconds(16))
    }

    @Test("A shortcut that is not there is not run")
    func runChecksFirst() async {
        let app = FakeShortcutsApp()
        let error = await thrown { try await store(app).run(id: "sc-nope", input: nil, timeoutSeconds: 17) }
        #expect(error == .notFound(kind: .shortcut, id: "sc-nope") && app.runs.isEmpty)
    }

    @Test("A time-out says the shortcut may still be running, and the run is sent once and never repeated")
    func runTimeout() async {
        let app = FakeShortcutsApp()
        app.configure { $0.runOutcome = .failure(EventFailure(number: EventFailure.timedOut, message: nil)) }
        let error = await thrown { try await store(app).run(id: "sc-weather", input: nil, timeoutSeconds: 17) }
        #expect(error == .timedOut(seconds: 17) && error?.message.contains("IT MAY STILL BE RUNNING") == true)
        #expect(app.events.filter { $0.eventClass == "srct" }.count == 1)
    }

    @Test("A shortcut that stops with an error keeps its own message, and is not sent again")
    func runFailure() async {
        let app = FakeShortcutsApp()
        app.configure { $0.runOutcome = .failure(EventFailure(number: EventFailure.scriptFailed, message: "The file is not a PDF.")) }
        let error = await thrown { try await store(app).run(id: "sc-weather", input: nil, timeoutSeconds: 17) }
        #expect(error == .shortcutFailed(detail: "The file is not a PDF.") && app.runs.count == 1)
    }

    @Test("A refused permission is reported as such, not as a failed read")
    func permission() async {
        let app = FakeShortcutsApp()
        app.configure { $0.failures[ShortcutsTerms.name.code] = EventFailure(number: EventFailure.permissionRefused, message: nil) }
        #expect(await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60) } == .notAvailable(.automationDenied))
        app.configure { $0.availability = .notInstalled }
        #expect(await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60) } == .notAvailable(.notInstalled))
    }

    @Test("A move sets the folder with the folder as the value and answers with what is read back")
    func move() async throws {
        let app = FakeShortcutsApp()
        let moved = try await store(app).move(shortcut: "sc-archive", toFolder: "fo-work", timeBudgetSeconds: 60)
        #expect(moved.folder == FolderRecord(id: "fo-work", name: "Work"))
        #expect(await thrown { try await store(app).move(shortcut: "sc-archive", toFolder: "fo-nope", timeBudgetSeconds: 60) } == .notFound(kind: .folder, id: "fo-nope"))
    }

    @Test("State read right after a command is the previous one: the store reads until it is the expected one")
    func staleState() async throws {
        let app = FakeShortcutsApp()
        app.configure { $0.staleAfterWrite = 6 }
        let moved = try await store(app).move(shortcut: "sc-archive", toFolder: "fo-work", timeBudgetSeconds: 60)
        #expect(moved.folder?.id == "fo-work")
        let renamed = try await store(app).renameFolder(id: "fo-empty", to: "Nothing", timeBudgetSeconds: 60)
        #expect(renamed.name == "Nothing")
    }

    @Test("A change that never shows is reported as not settled, claiming no state", arguments: ["move", "create", "rename", "deleteFolder", "deleteShortcut"])
    func neverSettles(_ operation: String) async {
        let app = FakeShortcutsApp()
        app.configure { $0.ignoreWrites = true }
        let subject = store(app, settleLimit: .milliseconds(30))
        let error: ToolError?
        switch operation {
        case "move": error = await thrown { try await subject.move(shortcut: "sc-archive", toFolder: "fo-work", timeBudgetSeconds: 60) }
        case "create": error = await thrown { try await subject.createFolder(named: "New", timeBudgetSeconds: 60) }
        case "rename": error = await thrown { try await subject.renameFolder(id: "fo-empty", to: "Other", timeBudgetSeconds: 60) }
        case "deleteFolder": error = await thrown { try await subject.deleteFolder(id: "fo-empty", timeBudgetSeconds: 60) }
        default: error = await thrown { try await subject.deleteShortcut(id: "sc-archive", timeBudgetSeconds: 60) }
        }
        guard case .writeNotSettled? = error else { Issue.record("\(operation): \(String(describing: error))"); return }
        #expect(error?.message.contains("not known") == true)
    }

    @Test("A folder is made with the application as the subject, found by its new id and read back")
    func createFolder() async throws {
        let app = FakeShortcutsApp()
        let made = try await store(app).createFolder(named: "Invented New", timeBudgetSeconds: 60)
        #expect(made.name == "Invented New" && app.library.folders.contains { $0.id == made.id })
        let make = try #require(app.events.first { $0.eventID == "crel" })
        #expect(make.subject == .application)
    }

    @Test("A folder that holds shortcuts is refused with their count and nothing is deleted; an empty one is deleted")
    func deleteFolder() async throws {
        let app = FakeShortcutsApp()
        #expect(await thrown { try await store(app).deleteFolder(id: "fo-home", timeBudgetSeconds: 60) } == .folderNotEmpty(count: 2))
        #expect(!app.events.contains { $0.eventID == "delo" })
        try await store(app).deleteFolder(id: "fo-empty", timeBudgetSeconds: 60)
        #expect(!app.library.folders.contains { $0.id == "fo-empty" })
    }

    @Test("A shortcut is deleted and seen gone")
    func deleteShortcut() async throws {
        let app = FakeShortcutsApp()
        try await store(app).deleteShortcut(id: "sc-archive", timeBudgetSeconds: 60)
        #expect(!app.library.shortcuts.contains { $0.id == "sc-archive" })
        #expect(await thrown { try await store(app).deleteShortcut(id: "sc-archive", timeBudgetSeconds: 60) } == .notFound(kind: .shortcut, id: "sc-archive"))
    }

    @Test("A write that runs out of time says the change may have been made")
    func writeTimeout() async {
        let app = FakeShortcutsApp()
        app.configure { $0.eventFailures["coresetd"] = EventFailure(number: EventFailure.timedOut, message: nil) }
        #expect(await thrown { try await store(app).renameFolder(id: "fo-empty", to: "X", timeBudgetSeconds: 9) } == .writeUnconfirmed(seconds: 9))
    }

    @Test("A read that fails after a change was sent says the change may have been made; before one, that nothing changed")
    func failureAfterAChange() async {
        let app = FakeShortcutsApp()
        app.configure { $0.failures[ShortcutsTerms.shortcutFolder.code] = EventFailure(number: -10004, message: nil) }
        let error = await thrown { try await store(app).move(shortcut: "sc-archive", toFolder: "fo-work", timeBudgetSeconds: 60) }
        guard case .readFailed(_, _, _, let sent)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(sent == .change && error?.message.contains("THE CHANGE MAY HAVE BEEN MADE") == true)
        let before = await thrown { try await store(app).shortcut(id: "sc-lights", timeBudgetSeconds: 60) }
        #expect(before?.message.contains("Nothing was changed") == true)
    }

    @Test("An event that fails while a shortcut runs says the shortcut may have run")
    func failureWhileRunning() async {
        let app = FakeShortcutsApp()
        app.configure { $0.runOutcome = .failure(EventFailure(number: -609, message: nil)) }
        let error = await thrown { try await store(app).run(id: "sc-weather", input: nil, timeoutSeconds: 17) }
        #expect(error?.message.contains("THE SHORTCUT MAY HAVE RUN") == true && app.runs.count == 1)
    }
}

import Foundation
import Testing

@testable import ShortcutsMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static func padded(_ index: Int) -> String { String(format: "%04d", index) }

    private static func identifier(_ index: Int) -> String {
        "00000000-0000-4000-8000-" + String(format: "%012d", index)
    }

    private static func widest(_ count: Int) -> [ShortcutRecord] {
        func fill(_ lead: String, _ width: Int) -> String {
            lead + String(repeating: "x", count: width - lead.count)
        }
        return (0..<count).map {
            ShortcutRecord(
                id: identifier($0), name: fill("name-\(padded($0))-", Configuration.nameWidth),
                subtitle: fill("sub-\(padded($0))-", Configuration.subtitleWidth),
                folder: FolderRecord(
                    id: identifier(900_000 + $0), name: fill("folder-", Configuration.folderWidth)),
                color: ColorComponents(
                    red: 0.9803921568627451, green: 0.1254901960784314, blue: 0.3333333333333333),
                acceptsInput: true, actionCount: 1_234)
        }
    }

    private static func store(_ count: Int) -> FakeShortcutsStore {
        FakeShortcutsStore(library: widest(count))
    }

    private func shown(_ text: String, of count: Int) -> [Int] {
        (0..<count).filter { text.contains("\"id\":\"\(Self.identifier($0))\"") }
    }

    private func call(
        _ name: String, _ arguments: [String: Value] = [:], store: FakeShortcutsStore,
        timeout: Duration = ShortcutsTools.defaultTimeout
    ) async -> (text: String, isError: Bool) {
        let tools = ShortcutsTools(store: store, timeout: timeout)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else { return ("(no text content)", true) }
        return (text, result.isError)
    }

    private func list(_ count: Int, _ arguments: [String: Value] = [:]) async -> (text: String, isError: Bool) {
        await call(ToolCatalog.listName, arguments, store: Self.store(count))
    }

    @Test("A call with no optional argument returns one default page, announced before the data")
    func defaultPage() async {
        let limit = Configuration.defaultListLimit
        let total = limit + 5
        let result = await list(total)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Showing 1–\(limit) of \(total) shortcuts. Pass offset=\(limit) for the next page.\n"))
        #expect(shown(result.text, of: total) == Array(0..<limit))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A page of ordinary rows is about one usual page")
    func ordinaryPageIsUsual() async {
        let library = (0..<Configuration.defaultListLimit + 5).map {
            Fixtures.shortcut(
                id: Self.identifier($0), name: "Invented shortcut \(Self.padded($0))",
                subtitle: "An invented subtitle of ordinary length", folder: Fixtures.work,
                color: ColorComponents(red: 0.25, green: 0.5, blue: 0.75), acceptsInput: true,
                actionCount: 12)
        }
        let result = await call(ToolCatalog.listName, store: FakeShortcutsStore(library: library))
        #expect(result.text.utf16.count <= ToolStandard.usualPage)
    }

    @Test("limit at its maximum is used as asked and a page of the widest rows fits a result")
    func limitAtItsMaximum() async {
        let maximum = Configuration.listLimitRange.upperBound
        let total = maximum + 10
        let result = await list(total, ["limit": .int(maximum)])
        #expect(!result.text.contains("is outside"))
        #expect(shown(result.text, of: total) == Array(0..<maximum))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        #expect(!result.text.contains("Cut at"))
    }

    @Test("limit one past either end is moved to the nearest value, and the result says which")
    func limitPastItsRange() async {
        let maximum = Configuration.listLimitRange.upperBound
        let total = maximum + 10
        let over = await list(total, ["limit": .int(maximum + 1)])
        #expect(over.text.hasPrefix("limit=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used.\nShowing 1–\(maximum) of \(total) shortcuts."))
        let under = await list(total, ["limit": .int(0)])
        #expect(under.text.hasPrefix("limit=0 is outside 1–\(maximum); 1 was used.\nShowing 1–1 of \(total) "))
        #expect(shown(under.text, of: total) == [0])
    }

    @Test("Each page starts where the last one ended, and the last says that is all")
    func pagesChain() async {
        let first = await list(7, ["limit": .int(3)])
        #expect(first.text.hasPrefix("Showing 1–3 of 7 shortcuts. Pass offset=3 for the next page.\n\n"))
        #expect(shown(first.text, of: 7) == [0, 1, 2])
        let second = await list(7, ["limit": .int(3), "offset": .int(3)])
        #expect(shown(second.text, of: 7) == [3, 4, 5])
        let last = await list(7, ["limit": .int(3), "offset": .int(6)])
        #expect(last.text.hasPrefix("Showing 7–7 of 7 shortcuts. That is all.\n\n"))
        #expect(shown(last.text, of: 7) == [6])
    }

    @Test("An offset past the end returns no row and says so; a negative one is moved to zero")
    func offsetEdges() async {
        let past = await list(7, ["offset": .int(7)])
        #expect(!past.isError)
        #expect(past.text.hasPrefix("Showing 0 of 7 shortcuts: offset=7 is past the end. That is all.\n\n"))
        #expect(!past.text.contains("Nothing matched"))
        let negative = await list(7, ["offset": .int(-1)])
        let range = Configuration.offsetRange
        #expect(negative.text.hasPrefix("offset=-1 is outside \(range.lowerBound)–\(range.upperBound); 0 was used.\n"))
        #expect(shown(negative.text, of: 7) == Array(0..<7))
    }

    @Test("An empty library and a search that matched nothing say different things")
    func emptyPages() async {
        let none = await list(0)
        #expect(!none.isError)
        #expect(none.text.hasSuffix("\n\n{\"shortcuts\":[]}"))
        #expect(none.text.hasPrefix("No shortcut matched: the whole library."))
        let unmatched = await call(
            ToolCatalog.listName, ["query": "no such shortcut"], store: Self.store(3))
        #expect(unmatched.text.hasPrefix("No shortcut matched: name contains 'no such shortcut'."))
        let inFolder = await call(
            ToolCatalog.listName, ["query": "zzz", "folder": "fo-work"], store: FakeShortcutsStore())
        #expect(inFolder.text.hasPrefix("No shortcut matched: name contains 'zzz' and folder id 'fo-work'."))
    }

    @Test("A folder search that matched nothing says so, and an empty library says the same without a query")
    func emptyFolderPages() async {
        let store = FakeShortcutsStore()
        let unmatched = await call(ToolCatalog.listFoldersName, ["query": "zzz"], store: store)
        #expect(unmatched.text.hasPrefix("No folder matched: name contains 'zzz'. Leave out query to see every folder."))
        #expect(unmatched.text.hasSuffix("{\"folders\":[]}"))
        let none = await call(
            ToolCatalog.listFoldersName, store: FakeShortcutsStore(folders: []))
        #expect(none.text.contains("No folder matched: the whole library."))
        let blank = await call(ToolCatalog.listFoldersName, ["query": " "], store: store)
        #expect(blank.text == ToolError.blankArgument("query").message)
    }

    @Test("A field exactly as wide as its width is not clipped; one more is, and the result says so")
    func clippingEdges() async {
        let exact = await list(3)
        #expect(!exact.text.contains("…") && !exact.text.contains("is clipped"))

        func wider(_ name: Int, _ folder: Int, _ subtitle: Int) -> FakeShortcutsStore {
            FakeShortcutsStore(library: [
                Fixtures.shortcut(
                    id: "sc-wide", name: String(repeating: "n", count: name),
                    subtitle: String(repeating: "s", count: subtitle),
                    folder: FolderRecord(id: "fo-wide", name: String(repeating: "f", count: folder)))
            ])
        }
        let atWidth = await call(
            ToolCatalog.listName,
            store: wider(Configuration.nameWidth, Configuration.folderWidth, Configuration.subtitleWidth))
        #expect(!atWidth.text.contains("is clipped"))

        let name = await call(
            ToolCatalog.listName,
            store: wider(Configuration.nameWidth + 1, Configuration.folderWidth, Configuration.subtitleWidth))
        #expect(name.text.hasPrefix("name is clipped to \(Configuration.nameWidth) characters in each row. Read one in full with shortcuts_get.\n\n"))
        #expect(name.text.contains(String(repeating: "n", count: Configuration.nameWidth - 1) + "…"))

        let all = await call(
            ToolCatalog.listName,
            store: wider(Configuration.nameWidth + 1, Configuration.folderWidth + 1, Configuration.subtitleWidth + 1))
        #expect(all.text.hasPrefix("""
            name is clipped to \(Configuration.nameWidth) characters in each row. Read one in full with shortcuts_get.
            folder.name is clipped to \(Configuration.folderWidth) characters in each row. Read one in full with shortcuts_get.
            subtitle is clipped to \(Configuration.subtitleWidth) characters in each row. Read one in full with shortcuts_get.


            """))
    }

    @Test("A clipped name is still read in full by shortcuts_get, by its id")
    func clippedNameIsReadable() async {
        let name = "long-" + String(repeating: "n", count: 200)
        let store = FakeShortcutsStore(library: [Fixtures.shortcut(id: "sc-wide", name: name)])
        let result = await call(ToolCatalog.getName, ["id": "sc-wide"], store: store)
        #expect(result.text.contains("\"name\":\"\(name)\""))
    }

    @Test("A page of rows too wide to fit holds fewer of them and says where to resume")
    func widePageShrinks() async throws {
        let wide = String(repeating: "w", count: 1000)
        let library = (0..<50).map {
            Fixtures.shortcut(id: "id-\(Self.padded($0))-\(wide)", name: "Shortcut \(Self.padded($0))")
        }
        var offset = 0
        var seen: [Int] = []
        while offset < library.count {
            let result = await call(
                ToolCatalog.listName, ["limit": .int(50), "offset": .int(offset)],
                store: FakeShortcutsStore(library: library))
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let rows = (0..<library.count).filter { result.text.contains("\"id\":\"id-\(Self.padded($0))-") }
            let last = try #require(rows.last)
            #expect(rows.first == offset)
            let next = last + 1 < library.count ? "Pass offset=\(last + 1) for the next page." : "That is all."
            #expect(result.text.hasPrefix("Showing \(offset + 1)–\(last + 1) of 50 shortcuts. \(next)\n"))
            seen += rows
            offset = last + 1
        }
        #expect(seen == Array(0..<library.count))
    }

    @Test("Folder pages chain and say where they stand")
    func folderPages() async {
        let folders = (0..<7).map { FolderRecord(id: "fo-\($0)", name: "Folder \($0)") }
        let store = FakeShortcutsStore(folders: folders)
        let first = await call(ToolCatalog.listFoldersName, ["limit": .int(3)], store: store)
        #expect(first.text.hasPrefix("Showing 1–3 of 7 folders. Pass offset=3 for the next page.\n\n"))
        let last = await call(
            ToolCatalog.listFoldersName, ["limit": .int(3), "offset": .int(6)], store: store)
        #expect(last.text.hasPrefix("Showing 7–7 of 7 folders. That is all.\n\n"))
        let over = await call(
            ToolCatalog.listFoldersName,
            ["limit": .int(Configuration.folderLimitRange.upperBound + 1)], store: store)
        #expect(over.text.hasPrefix("limit=\(Configuration.folderLimitRange.upperBound + 1) is outside"))
    }

    @Test("An argument the tool does not take is refused with the names it takes, before anything runs")
    func unknownArgumentsAreRefused() async {
        let store = Self.store(3)
        for (tool, stray, taken) in [
            (ToolCatalog.listName, "max_results", "folder, limit, offset, query"),
            (ToolCatalog.getName, "text", "character_offset, id, max_characters"),
            (ToolCatalog.runName, "timeout", "confirm, expected_name, id, input"),
            (ToolCatalog.deleteName, "force", "confirm, expected_name, id"),
            (ToolCatalog.moveName, "to", "expected_name, folder, id"),
            (ToolCatalog.createFolderName, "title", "name"),
            (ToolCatalog.updateFolderName, "title", "id, name"),
            (ToolCatalog.exportIconName, "format", "id"),
            (ToolCatalog.deleteFolderName, "force", "confirm, expected_name, id"),
            (ToolCatalog.listFoldersName, "folder", "limit, offset, query"),
            (ToolCatalog.statusName, "verbose", ""),
        ] {
            let result = await call(tool, [stray: .int(1)], store: store)
            #expect(result.isError, "\(tool)")
            #expect(result.text.hasPrefix("'\(stray)' is not an argument of \(tool)."), "\(tool): \(result.text)")
            if !taken.isEmpty { #expect(result.text.contains("It takes: \(taken)."), "\(tool): \(result.text)") }
        }
        #expect(store.runs.isEmpty && store.budgets.isEmpty && store.writes.isEmpty)
        let long = String(repeating: "q", count: 500)
        let echoed = await call(ToolCatalog.listName, [long: .int(1)], store: store)
        #expect(echoed.text.hasPrefix("'\(ToolStandard.echo(long))' is not an argument"))
    }

    @Test("An empty folder or query is refused, not read as absent, and a folder name is bounded")
    func blankAndOverlongArguments() async {
        let store = Self.store(3)
        for name in ["folder", "query"] {
            let result = await call(ToolCatalog.listName, [name: "  "], store: store)
            #expect(result.isError && result.text == ToolError.blankArgument(name).message)
        }
        #expect(store.budgets.isEmpty)
        let long = String(repeating: "n", count: Configuration.folderNameLimit + 1)
        for (tool, arguments) in [
            (ToolCatalog.createFolderName, ["name": Value.string(long)]),
            (ToolCatalog.updateFolderName, ["id": "fo-work", "name": .string(long)]),
        ] {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError && result.text.contains("at most \(Configuration.folderNameLimit) characters"))
        }
        #expect(store.writes.isEmpty)
    }

    @Test("A receipt clips a long name in its row and says so, and a delete receipt gives it whole")
    func receiptsAreBounded() async {
        let name = String(repeating: "n", count: Configuration.nameWidth + 40)
        let store = FakeShortcutsStore(library: [Fixtures.shortcut(id: "sc-long", name: name)])
        let moved = await call(
            ToolCatalog.moveName, ["id": "sc-long", "expected_name": .string(name), "folder": "fo-work"], store: store)
        #expect(moved.text.hasPrefix("name is clipped to \(Configuration.nameWidth) characters"))
        let gone = await call(
            ToolCatalog.deleteName, ["id": "sc-long", "expected_name": .string(name), "confirm": true], store: store)
        #expect(!gone.text.contains("Cut at"))
        #expect(gone.text.contains("\"name\":\"\(name)\""))
    }

    @Test("A folder that still holds shortcuts is not deleted")
    func nonEmptyFolderIsRefused() async {
        let store = FakeShortcutsStore()
        let result = await call(
            ToolCatalog.deleteFolderName, ["id": "fo-work", "expected_name": "Work", "confirm": true], store: store)
        #expect(result.isError && result.text.hasPrefix("The folder holds 1 shortcut, so it was not deleted."))
        #expect(store.writes.isEmpty)
    }

    @Test("A value of the wrong type is refused with the form expected")
    func wrongTypesAreRefused() async {
        let store = Self.store(3)
        for (tool, arguments, name, form) in [
            (ToolCatalog.listName, ["limit": Value.string("lots")], "limit", "a whole number was expected"),
            (ToolCatalog.listName, ["offset": .double(1.5)], "offset", "a whole number was expected"),
            (ToolCatalog.listName, ["query": .int(3)], "query", "text was expected"),
            (ToolCatalog.getName, ["id": .int(3)], "id", "text was expected"),
            (
                ToolCatalog.runName, ["id": .string("x"), "expected_name": "x", "input": .int(3)], "input",
                "text was expected"
            ),
            (
                ToolCatalog.deleteName, ["id": .string("x"), "expected_name": "x", "confirm": .string("yes")], "confirm",
                "true or false was expected"
            ),
        ] {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError, "\(tool)")
            #expect(result.text == "Argument '\(name)' is not valid: \(form)", "\(tool): \(result.text)")
        }
        #expect(store.runs.isEmpty && store.writes.isEmpty)
    }

    private static let longSubtitle = "start-" + String(repeating: "abcdefghij", count: 3_000) + "-end"

    private func record(_ extra: [String: Value] = [:]) async -> (text: String, isError: Bool) {
        let store = FakeShortcutsStore(library: [
            Fixtures.shortcut(id: "sc-long", name: "Invented", subtitle: Self.longSubtitle, folder: Fixtures.work)
        ])
        return await call(
            ToolCatalog.getName, ["id": "sc-long"].merging(extra) { _, new in new }, store: store)
    }

    private var whole: String {
        Format().detail(
            Fixtures.shortcut(id: "sc-long", name: "Invented", subtitle: Self.longSubtitle, folder: Fixtures.work))
    }

    @Test("A long record comes as one default window, announced before the data")
    func defaultWindow() async {
        let size = Configuration.defaultMaxCharacters
        #expect(whole.count > size)
        let result = await record()
        #expect(result.text == "Characters 1–\(size) of \(whole.count). Pass character_offset=\(size) for the rest.\n\n" + String(whole.prefix(size)))
    }

    @Test("Windows chain: each starts where the last ended, and together they are the whole record")
    func windowsChain() async {
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await record(["character_offset": .int(offset), "max_characters": .int(7_000)])
            let window = String(result.text[result.text.range(of: "\n\n")!.upperBound...])
            let last = offset + window.count
            let next = last < whole.count ? "Pass character_offset=\(last) for the rest." : "That is all."
            #expect(result.text.hasPrefix("Characters \(offset + 1)–\(last) of \(whole.count). \(next)\n\n"))
            joined += window
            offset = last
        }
        #expect(joined == whole)
    }

    @Test("max_characters and character_offset at their edges are used or moved, and the result says which")
    func windowEdges() async {
        let maximum = Configuration.maxCharactersRange.upperBound
        let atMaximum = await record(["max_characters": .int(maximum)])
        #expect(!atMaximum.text.contains("is outside"))
        #expect(atMaximum.text.utf16.count <= ToolStandard.longestResult)
        let over = await record(["max_characters": .int(maximum + 1)])
        #expect(over.text.hasPrefix("max_characters=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used.\n"))
        let past = await record(["character_offset": .int(whole.count + 50)])
        #expect(past.text.hasPrefix("Characters 0 of \(whole.count): character_offset=\(whole.count + 50) is past the end. That is all.\n\n"))
    }

    private static let weather: [String: Value] = [
        "id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true,
    ]

    private func run(_ output: String) async -> (text: String, isError: Bool) {
        await call(
            ToolCatalog.runName, Self.weather, store: FakeShortcutsStore(outcome: { _ in .text(output) }))
    }

    @Test("Output exactly at the limit is whole; one character more is cut, and the sentence says how much")
    func outputEdges() async {
        let limit = Configuration.resultLimit
        let whole = await run(String(repeating: "x", count: limit))
        #expect(!whole.text.contains("Cut at"))
        #expect(whole.text.hasSuffix("Output:\n" + String(repeating: "x", count: limit)))
        let cut = await run(String(repeating: "x", count: limit + 1))
        #expect(cut.text.hasPrefix("Cut at \(limit) of \(limit + 1) characters; the rest cannot be read again.\n\nRan the shortcut"))
        #expect(cut.text.hasSuffix("Output:\n" + String(repeating: "x", count: limit)))
        #expect(cut.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("The result limit leaves room under the longest result for the notice and the first line")
    func outputAtTheLongestLimit() {
        #expect(Configuration.resultLimit >= 39_000)
        #expect(Configuration.resultLimit + 1_000 <= ToolStandard.longestResult)
    }

    @Test("Output of characters that take several UTF-16 units each is cut shorter, and the sentence stays true")
    func wideOutputIsFitted() async throws {
        let output = String(repeating: "👩‍👩‍👧", count: 6_000)
        let result = await run(output)
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        let sentence = try #require(result.text.split(separator: "\n").first)
        let numbers = sentence.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        #expect(numbers.count == 2 && numbers[1] == 6_000 && numbers[0] < 6_000)
        let body = String(result.text[result.text.range(of: "Output:\n")!.upperBound...])
        #expect(body.count == numbers[0])
    }

    @Test("input at the limit runs; one character more is refused with its size, and nothing runs")
    func inputEdges() async {
        let limit = Configuration.inputLimit
        let store = FakeShortcutsStore()
        let atLimit = await call(
            ToolCatalog.runName,
            Self.weather.merging(["input": .string(String(repeating: "i", count: limit))]) { _, new in new },
            store: store)
        #expect(!atLimit.isError)
        #expect(store.runs.count == 1 && store.runs[0].input?.count == limit)
        let refused = await call(
            ToolCatalog.runName,
            Self.weather.merging(["input": .string(String(repeating: "i", count: limit + 1))]) { _, new in new },
            store: store)
        #expect(refused.isError)
        #expect(refused.text.contains("'input' is \(limit + 1) characters long; the most a run accepts is \(limit)."))
        #expect(store.runs.count == 1)
    }

    @Test("An error repeats a caller's text only to a bounded width")
    func errorsAreBounded() async {
        let long = String(repeating: "q", count: 500)
        let missing = await call(ToolCatalog.getName, ["id": .string(long)], store: FakeShortcutsStore())
        #expect(missing.isError)
        #expect(missing.text.hasPrefix("No shortcut has the id '\(ToolStandard.echo(long))'."))
        #expect(!missing.text.contains(String(repeating: "q", count: ToolStandard.echoWidth + 1)))
        let message = ToolError.shortcutFailed(detail: String(repeating: "d", count: 50_000)).message
        #expect(message.contains(String(repeating: "d", count: ToolError.detailWidth) + "…"))
        #expect(!message.contains(String(repeating: "d", count: ToolError.detailWidth + 1)))
        #expect(message.utf16.count <= ToolStandard.longestError)
    }

    @Test("A read that was not finished in time is an error and lists nothing")
    func readNotFinished() async {
        let store = FakeShortcutsStore()
        store.failure = .readNotFinished(seconds: Configuration.eventBudgetSeconds)
        for (tool, arguments) in [
            (ToolCatalog.listName, [String: Value]()), (ToolCatalog.getName, ["id": "sc-weather"]),
            (ToolCatalog.listFoldersName, [:]),
        ] {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError)
            #expect(result.text.hasPrefix("Shortcuts Events did not finish answering within \(Configuration.eventBudgetSeconds) seconds."), "\(tool)")
        }
        #expect(Set(store.budgets) == [Configuration.eventBudgetSeconds])
    }

    @Test("A read that outlasts the call's deadline is abandoned, and says nothing was changed")
    func readDeadline() async {
        let store = FakeShortcutsStore()
        store.readGate.close()
        defer { store.readGate.release() }
        let result = await call(ToolCatalog.listName, store: store, timeout: .milliseconds(100))
        #expect(result.isError)
        #expect(result.text.hasPrefix("The call did not finish within 0 seconds and was abandoned. This tool only reads, so nothing was changed."))
    }

    @Test("A write that ran out of time says the change may have been made, a read that nothing changed")
    func timeoutsAreToldByEffect() {
        let failure = EventFailure(number: EventFailure.timedOut, message: nil)
        let read = EventShortcutsStore.translated(failure, property: nil, .library, .nothing, 9)
        let write = EventShortcutsStore.translated(failure, property: nil, .library, .change, 9)
        #expect(read.message.contains("Nothing was changed"))
        #expect(write.message.contains("THE CHANGE MAY HAVE BEEN MADE") && !write.message.contains("Nothing was changed"))
    }

    @Test("A run or a write that outlasts the call's deadline says it may have happened")
    func writeDeadline() async {
        let store = FakeShortcutsStore()
        store.runGate.close()
        defer { store.runGate.release() }
        let run = await call(ToolCatalog.runName, Self.weather, store: store, timeout: .milliseconds(100))
        #expect(store.runs.map(\.id) == ["sc-weather"])
        #expect(run.isError && run.text.contains("MAY HAVE BEEN MADE, OR A SHORTCUT MAY STILL BE RUNNING"))
        #expect(!run.text.contains("nothing was changed"))
    }

    @Test("The call's deadline is inside the time limit and outlasts a run's own wait")
    func deadlineIsChosenWithinTheLimit() {
        #expect(ShortcutsTools.defaultTimeout < ToolStandard.timeLimit)
        #expect(ShortcutsTools.defaultTimeout > .seconds(Configuration.runTimeoutSeconds + 10))
        #expect(Duration.seconds(Configuration.eventBudgetSeconds) < ShortcutsTools.defaultTimeout)
    }



    @Test("The instructions and every description are within the limit, as sent")
    func textsAreWithinTheLimit() {
        #expect(ToolStandard.overlongTexts(instructions: ShortcutsMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("Descriptions and the schema state the bounds the code enforces")
    func boundsAreStated() throws {
        let list = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.listName })
        let description = try #require(list.description)
        #expect(description.contains("\(Configuration.defaultListLimit) to a page (at most \(Configuration.listLimitRange.upperBound))"))
        #expect(description.contains("up to \(Configuration.eventBudgetSeconds) seconds"))
        let limit = try #require(list.inputSchema.objectValue?["properties"]?.objectValue?["limit"]?.objectValue)
        #expect(limit["maximum"]?.intValue == Configuration.listLimitRange.upperBound)
        #expect(limit["default"]?.intValue == Configuration.defaultListLimit)

        let get = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.getName })
        #expect(get.description?.contains("window of \(Configuration.defaultMaxCharacters) characters") == true)

        let run = try #require(ToolCatalog.all().first { $0.name == ToolCatalog.runName })
        let input = try #require(run.inputSchema.objectValue?["properties"]?.objectValue?["input"]?.objectValue)
        #expect(input["maxLength"]?.intValue == Configuration.inputLimit)
        #expect(input["description"]?.stringValue?.contains("at most \(Configuration.inputLimit) characters") == true)

        let instructions = ShortcutsMCPServer.instructions
        #expect(instructions.contains("A call is bounded to \(Configuration.callDeadline.components.seconds) seconds"))
        #expect(ShortcutsTools.defaultTimeout == Configuration.callDeadline)
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func grouped(_ number: Int) -> String {
        number.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    @Test("The README states the figures the code enforces")
    func readmeStatesTheBounds() throws {
        let readme = try String(contentsOf: Self.root.appendingPathComponent("README.md"), encoding: .utf8)
        let sentences = [
            "Reading a page takes up to \(Configuration.eventBudgetSeconds) seconds.",
            "The call stops waiting after \(Configuration.runTimeoutSeconds) seconds",
            "result limit (\(Self.grouped(Configuration.resultLimit)) characters)",
            "\(Configuration.defaultListLimit) shortcuts to a page, at most \(Configuration.listLimitRange.upperBound)",
        ]
        let flowing = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for sentence in sentences {
            #expect(flowing.contains(sentence), "README does not state: \(sentence)")
        }
    }

    @Test("The manifest lists every tool of the catalogue, describes each whole, and states no figure")
    func manifestDescriptions() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("extension/manifest.json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let listed = try #require(manifest["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        let text = (listed.compactMap { $0["description"] as? String } + [manifest["long_description"] as? String ?? ""]).joined()
        #expect(!text.contains("…"))
        #expect(!text.contains { $0.isNumber }, "a figure in the manifest is not checked against a constant")
        let listing = listed.first { $0["name"] as? String == ToolCatalog.listName }?["description"] as? String
        #expect(listing?.contains("Searches the name") == true)
        for tool in listed { #expect((tool["description"] as? String)?.isEmpty == false) }
    }

    @Test("The entitlements name exactly the two access groups the tools use, and no folder but the log's")
    func entitlementsAreNarrow() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Resources/entitlements.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let targets = try #require(plist["com.apple.security.scripting-targets"] as? [String: [String]])
        #expect(targets == ["com.apple.shortcuts.events": ["com.apple.shortcuts.run", "com.apple.shortcuts.organize"]])
        let exceptions = plist.keys.filter { $0.contains("temporary-exception") }
        #expect(exceptions == ["com.apple.security.temporary-exception.files.home-relative-path.read-write"])
        #expect(plist[exceptions[0]] as? [String] == ["/Library/Logs/codes.eneko.mcp/"])
    }
}

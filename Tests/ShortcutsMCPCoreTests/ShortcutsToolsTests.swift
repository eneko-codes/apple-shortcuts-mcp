import Foundation
import Testing

@testable import ShortcutsMCPCore

@Suite("Tool dispatch")
struct ShortcutsToolsTests {

    static func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shortcuts-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeShortcutsStore = FakeShortcutsStore(),
        timeout: Duration = ShortcutsTools.defaultTimeout,
        iconExport: IconExport = IconExport(folders: ChosenFolders(paths: [], canWrite: true))
    ) async -> (text: String, isError: Bool) {
        let result = await Self.fullCall(name, arguments, store: store, timeout: timeout, iconExport: iconExport)
        return (result.text, result.isError)
    }

    static func fullCall(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeShortcutsStore = FakeShortcutsStore(),
        timeout: Duration = ShortcutsTools.defaultTimeout,
        iconExport: IconExport = IconExport(folders: ChosenFolders(paths: [], canWrite: true))
    ) async -> (text: String, isError: Bool, failure: String?, objects: [TouchedObject]) {
        let tools = ShortcutsTools(store: store, timeout: timeout, iconExport: iconExport)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true, result.failure, result.objects)
        }
        return (text, result.isError, result.failure, result.objects)
    }

    private static let lights: [String: Value] = [
        "id": "sc-lights", "expected_name": "MCP.Lights.On", "confirm": true,
    ]

    private func object(_ text: String) throws -> [String: Any] {
        let start = try #require(text.range(of: "{"))
        let json = Data(text[start.lowerBound...].utf8)
        return try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    @Test("Every tool has a unique name, title and description, and starts with the app")
    func catalogueIsWellFormed() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name)")
            #expect(tool.title?.isEmpty == false, "\(tool.name)")
            #expect(tool.name.hasPrefix("shortcuts_"), "\(tool.name)")
        }
    }

    @Test("Annotations match what each tool does: reads, writes, deletes and the run apart")
    func annotationsAreHonest() {
        let reads: Set = [
            ToolCatalog.statusName, ToolCatalog.listName, ToolCatalog.getName,
            ToolCatalog.listFoldersName,
        ]
        let deletes: Set = [ToolCatalog.deleteName, ToolCatalog.deleteFolderName]
        let catalog = ToolCatalog.all()
        #expect(catalog.count == 12, "a new tool needs its marking checked here")
        for tool in catalog {
            let isRun = tool.name == ToolCatalog.runName
            #expect(tool.annotations.readOnlyHint == reads.contains(tool.name), "\(tool.name)")
            #expect(
                tool.annotations.destructiveHint
                    == (isRun || deletes.contains(tool.name) || tool.name == ToolCatalog.moveName),
                "\(tool.name)")
            #expect(tool.annotations.openWorldHint == isRun, "\(tool.name)")
        }
    }

    @Test("Running and deleting require confirm=true and the name in the schema, moving only the name")
    func namesAndConfirmInTheSchema() throws {
        func required(_ name: String) throws -> Set<String> {
            let tool = try #require(ToolCatalog.all().first { $0.name == name })
            return Set(tool.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        }
        for name in [ToolCatalog.runName, ToolCatalog.deleteName, ToolCatalog.deleteFolderName] {
            #expect(try required(name).isSuperset(of: ["expected_name", "confirm"]), Comment(rawValue: name))
        }
        #expect(try required(ToolCatalog.moveName).contains("expected_name"))
        #expect(try !required(ToolCatalog.moveName).contains("confirm"))
        let reasons = ToolCatalog.all().filter { $0.unconfirmedBecause != nil }.map(\.name)
        #expect(reasons == [ToolCatalog.moveName])
        for tool in ToolCatalog.all() {
            #expect((tool.effect == .delete) == tool.name.contains("delete"), "\(tool.name)")
            #expect((tool.effect == .read) == (tool.annotations.readOnlyHint == true), "\(tool.name)")
        }
        #expect(ToolCatalog.run.effect == .run)
    }

    @Test("No property declares its type as a union")
    func schemasDeclareScalarTypes() {
        func walk(_ value: Value, path: String) {
            guard let node = value.objectValue else { return }
            if let declared = node["type"] {
                #expect(declared.stringValue != nil, "\(path): type must be a single string")
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] {
                walk(child, path: "\(path).\(key)")
            }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, path: tool.name) }
    }

    @Test("The run timeout is inside the call deadline")
    func runTimeoutIsInsideTheDeadline() {
        #expect(Configuration.runTimeoutSeconds < Int(Configuration.callDeadline.components.seconds))
    }

    @Test("Status reports each availability state and reads nothing")
    func statusReportsAvailability() async {
        let cases: [(ShortcutsAvailability, String)] = [
            (.ready, "Shortcuts automation: GRANTED."),
            (.automationDenied, "Shortcuts automation: DENIED."),
            (.notInstalled, "Shortcuts automation: UNAVAILABLE — no Shortcuts Events."),
            (.consentNotGranted, "Shortcuts automation: not settled yet."),
        ]
        for (state, headline) in cases {
            let store = FakeShortcutsStore(state: state)
            let (text, isError) = await call(ToolCatalog.statusName, store: store)
            #expect(!isError)
            #expect(text.hasPrefix(headline + "\n"), "\(state): \(text)")
            #expect(store.runs.isEmpty && store.budgets.isEmpty && store.writes.isEmpty)
        }
    }

    @Test("A blocking availability refuses every tool but status, and nothing is read or written")
    func blockedStatesRefuseWork() async {
        let arguments: [String: [String: Value]] = [
            ToolCatalog.listName: [:], ToolCatalog.getName: ["id": "sc-weather"],
            ToolCatalog.listFoldersName: [:],
            ToolCatalog.runName: ["id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true],
            ToolCatalog.moveName: ["id": "sc-weather", "expected_name": "MCP.Weather", "folder": "fo-work"],
            ToolCatalog.createFolderName: ["name": "New"],
            ToolCatalog.renameFolderName: ["id": "fo-work", "expected_name": "Work", "name": "New"],
            ToolCatalog.exportIconName: ["id": "sc-weather"],
            ToolCatalog.deleteName: ["id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true],
            ToolCatalog.deleteFolderName: ["id": "fo-work", "expected_name": "Work", "confirm": true],
        ]
        #expect(arguments.count == ToolCatalog.all().count - 2)
        for state in [ShortcutsAvailability.automationDenied, .notInstalled] {
            let store = FakeShortcutsStore(state: state)
            for (tool, values) in arguments {
                let (text, isError) = await call(tool, values, store: store)
                #expect(isError)
                #expect(text == ToolError.availabilityMessage(state), "\(tool): \(text)")
            }
            #expect(store.runs.isEmpty && store.budgets.isEmpty && store.writes.isEmpty)
        }
    }

    @Test("Consent not yet settled does not block a call")
    func pendingConsentDoesNotBlock() async {
        let (text, isError) = await call(
            ToolCatalog.listName, store: FakeShortcutsStore(state: .consentNotGranted))
        #expect(!isError, "\(text)")
    }

    @Test("The listing carries the dictionary's properties, null where there is none")
    func listShowsProperties() async throws {
        let (text, isError) = await call(ToolCatalog.listName)
        #expect(!isError, "\(text)")
        let rows = try #require(try object(text)["shortcuts"] as? [[String: Any]])
        #expect(rows.count == Fixtures.library.count)
        let lights = try #require(rows.first { $0["id"] as? String == "sc-lights" })
        #expect(lights["name"] as? String == "MCP.Lights.On")
        #expect((lights["folder"] as? [String: Any])?["id"] as? String == "fo-automation")
        #expect((lights["color"] as? [String: Any])?["green"] as? Double == 0.5)
        #expect(lights["actionCount"] as? Int == 2)
        let archive = try #require(rows.first { $0["id"] as? String == "sc-archive" })
        #expect(archive["folder"] is NSNull && archive["subtitle"] is NSNull && archive["color"] is NSNull)
        #expect(archive["acceptsInput"] as? Bool == false)
    }

    @Test("query and folder are handed to the store, not applied here")
    func filtersGoToTheStore() async throws {
        let store = FakeShortcutsStore()
        let (text, _) = await call(
            ToolCatalog.listName, ["query": "weather", "folder": "fo-automation"], store: store)
        #expect(store.queries.count == 1)
        #expect(store.queries[0].folder == "fo-automation" && store.queries[0].query == "weather")
        #expect(text.contains("sc-weather") && !text.contains("sc-lights"))
    }

    @Test("An unknown folder id is refused naming the listing that gives ids")
    func unknownFolderFilter() async {
        let (text, isError) = await call(ToolCatalog.listName, ["folder": "fo-nope"])
        #expect(isError)
        #expect(text == ToolError.notFound(kind: .folder, id: "fo-nope").message)
        #expect(text.contains("shortcuts_list_folders"))
    }

    @Test("Folders are listed with id and name and filtered by the store")
    func foldersAreListed() async throws {
        let (text, _) = await call(ToolCatalog.listFoldersName, ["query": "work"])
        let rows = try #require(try object(text)["folders"] as? [[String: Any]])
        #expect(rows.map { $0["id"] as? String } == ["fo-work"])
    }

    @Test("get reads one record by id; a name is not an argument")
    func getByID() async throws {
        let (text, isError) = await call(ToolCatalog.getName, ["id": "sc-weather"])
        #expect(!isError, "\(text)")
        let record = try object(text)
        #expect(record["name"] as? String == "MCP.Weather")
        #expect(record["acceptsInput"] as? Bool == true)

        let named = await call(ToolCatalog.getName, ["name": "MCP.Weather"])
        #expect(named.isError && named.text.hasPrefix("'name' is not an argument of shortcuts_get."))
    }

    @Test("An id is required, and an unknown one says to list again")
    func idRules() async {
        let missing = await call(ToolCatalog.getName)
        #expect(missing.isError && missing.text == ToolError.missingArgument("id").message)
        let blank = await call(
            ToolCatalog.runName, ["id": "   ", "expected_name": "x", "confirm": true], store: FakeShortcutsStore())
        #expect(blank.text == ToolError.missingArgument("id").message)
        let unknown = await call(ToolCatalog.getName, ["id": "sc-nope"])
        #expect(unknown.text == ToolError.notFound(kind: .shortcut, id: "sc-nope").message)
    }

    @Test("A run addresses the shortcut by id, passes input verbatim and the run timeout, and says which shortcut ran")
    func runPassesWhatItIsGiven() async {
        let store = FakeShortcutsStore(outcome: { _ in .text("22 °C, clear") })
        let result = await Self.fullCall(
            ToolCatalog.runName,
            ["id": "sc-weather", "expected_name": "mcp.weather ", "input": "  Example City ", "confirm": true],
            store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.hasPrefix("Ran the shortcut 'MCP.Weather' (id sc-weather)."))
        #expect(result.text.contains("22 °C, clear"))
        #expect(result.objects == [TouchedObject(name: "MCP.Weather", identifier: "sc-weather")])
        #expect(store.runs.map(\.id) == ["sc-weather"])
        #expect(store.runs.first?.input == "  Example City ")
        #expect(store.runs.first?.timeoutSeconds == Configuration.runTimeoutSeconds)

        let without = FakeShortcutsStore()
        _ = await call(
            ToolCatalog.runName, ["id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true], store: without)
        #expect(without.runs.first?.input == nil)
    }

    @Test("A shortcut that returns nothing reads differently from one that returns nothing usable")
    func runDistinguishesEmptyFromUnrenderable() async {
        let silent = FakeShortcutsStore(outcome: { _ in .empty })
        let (quiet, _) = await call(ToolCatalog.runName, Self.lights, store: silent)
        #expect(quiet.hasSuffix("It completed and returned no output."))
        #expect(quiet.hasPrefix("Ran the shortcut 'MCP.Lights.On' (id sc-lights)."))

        let opaque = FakeShortcutsStore(outcome: { _ in
            ShortcutRun(output: .unshowable("1000 bytes of type 'TIFF'"))
        })
        let (binary, _) = await call(ToolCatalog.runName, Self.lights, store: opaque)
        #expect(binary.contains("a value with no textual form (1000 bytes of type 'TIFF')"))
        #expect(!binary.contains("Output:"))
    }

    @Test("Nothing, empty text, a list and a record are four different answers")
    func runKeepsKindsApart() async {
        func answer(_ output: ShortcutOutput) async -> String {
            let store = FakeShortcutsStore(outcome: { _ in ShortcutRun(output: output) })
            return await call(ToolCatalog.runName, Self.lights, store: store).text
        }
        let nothing = await answer(.nothing)
        let empty = await answer(.text(""))
        let list = await answer(.list([.text("a"), .integer(2), .list([])]))
        let record = await answer(.record([ShortcutField(key: "usrf", value: .text("v"))]))
        #expect(nothing.hasSuffix("It completed and returned no output."))
        #expect(empty.hasSuffix("It completed and returned empty text."))
        #expect(list.hasSuffix("Output (a list of 3 items, as JSON):\n[\"a\",2,[]]"))
        #expect(record.hasSuffix("Output (a record of 1 field, as JSON):\n{\"usrf\":\"v\"}"))
        #expect(Set([nothing, empty, list, record]).count == 4)
    }

    @Test("A list or a record that is too long loses whole items, never half of one, and says how many")
    func structuredOutputIsNeverCutMidway() async throws {
        let items = (1...6_000).map { ShortcutOutput.text("item \($0)") }
        let fields = (1...6_000).map { ShortcutField(key: "k\($0)", value: .text("value \($0)")) }
        for (output, noun) in [(ShortcutOutput.list(items), "items"), (.record(fields), "fields")] {
            let store = FakeShortcutsStore(outcome: { _ in ShortcutRun(output: output) })
            let text = await call(ToolCatalog.runName, Self.lights, store: store).text
            #expect(text.contains("are not shown.") && text.contains("of 6000 \(noun)"))
            let body = try #require(text.components(separatedBy: "as JSON):\n").last)
            #expect((try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil)
            #expect(body.count <= Configuration.resultLimit)
        }
        let whole = FakeShortcutsStore(outcome: { _ in ShortcutRun(output: .list(Array(items.prefix(3)))) })
        let text = await call(ToolCatalog.runName, Self.lights, store: whole).text
        #expect(!text.contains("Cut at"))
    }

    @Test("A timeout and a failed run keep their own reports, and name the shortcut")
    func runFailures() async {
        let timeout = FakeShortcutsStore(outcome: { _ in throw ToolError.timedOut(seconds: 17) })
        let late = await Self.fullCall(
            ToolCatalog.runName, ["id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true], store: timeout)
        #expect(late.isError && late.text.contains("IT MAY STILL BE RUNNING."))
        #expect(late.failure == "ToolError.timedOut")
        #expect(late.objects == [TouchedObject(name: "MCP.Weather", identifier: "sc-weather")])

        struct Boom: Error, LocalizedError { var errorDescription: String? { "went away" } }
        let broken = FakeShortcutsStore(outcome: { _ in throw Boom() })
        let (text, isError) = await call(
            ToolCatalog.runName, ["id": "sc-weather", "expected_name": "MCP.Weather", "confirm": true], store: broken)
        #expect(isError && text == "Shortcuts returned an error: went away")
    }

    @Test("move checks the name and both ends, writes once and answers with the shortcut as it now is")
    func moveWorks() async throws {
        let store = FakeShortcutsStore()
        let result = await Self.fullCall(
            ToolCatalog.moveName, ["id": "sc-archive", "expected_name": "archive downloads", "folder": "fo-work"], store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(store.writes == ["move sc-archive fo-work"])
        #expect(result.text.contains("Moved the shortcut 'Archive Downloads' from the top level to the folder 'Work'."))
        let moved = try #require(try object(result.text)["result"] as? [String: Any])
        #expect((moved["folder"] as? [String: Any])?["id"] as? String == "fo-work")
        #expect(
            result.objects == [
                TouchedObject(name: "Archive Downloads", identifier: "sc-archive"),
                TouchedObject(name: "Work", identifier: "fo-work"),
            ])

        let noFolder = FakeShortcutsStore()
        let refused = await call(
            ToolCatalog.moveName, ["id": "sc-archive", "expected_name": "Archive Downloads", "folder": "fo-nope"],
            store: noFolder)
        #expect(refused.text == ToolError.notFound(kind: .folder, id: "fo-nope").message)
        let noShortcut = FakeShortcutsStore()
        let missing = await call(
            ToolCatalog.moveName, ["id": "sc-nope", "expected_name": "x", "folder": "fo-work"], store: noShortcut)
        #expect(missing.text == ToolError.notFound(kind: .shortcut, id: "sc-nope").message)
        #expect(noFolder.writes.isEmpty && noShortcut.writes.isEmpty)
    }

    @Test("move needs the id, the name and the folder, and reads nothing without them")
    func moveNeedsBothIDs() async {
        let store = FakeShortcutsStore()
        let noFolder = await call(ToolCatalog.moveName, ["id": "sc-notes", "expected_name": "Notes"], store: store)
        #expect(noFolder.text == ToolError.missingArgument("folder").message)
        let noShortcut = await call(
            ToolCatalog.moveName, ["folder": "fo-work", "expected_name": "Notes"], store: store)
        #expect(noShortcut.text == ToolError.missingArgument("id").message)
        let noName = await call(ToolCatalog.moveName, ["id": "sc-notes", "folder": "fo-work"], store: store)
        #expect(noName.text == ToolError.missingArgument("expected_name").message)
        #expect(store.writes.isEmpty && store.budgets.isEmpty)
    }

    @Test("Folders are created and renamed, and a blank name is refused before any write")
    func folderWrites() async throws {
        let store = FakeShortcutsStore()
        let (made, _) = await call(ToolCatalog.createFolderName, ["name": "Home"], store: store)
        #expect(made.contains("Created the folder 'Home'."))
        #expect(((try object(made)["result"]) as? [String: Any])?["name"] as? String == "Home")
        let (renamed, _) = await call(
            ToolCatalog.renameFolderName, ["id": "fo-work", "expected_name": "Work", "name": "Office"], store: store)
        #expect(renamed.contains("Renamed the folder 'Work' to 'Office'."))
        #expect(((try object(renamed)["result"]) as? [String: Any])?["name"] as? String == "Office")
        #expect(store.writes == ["createFolder Home", "renameFolder fo-work Office"])

        let blank = await call(ToolCatalog.createFolderName, ["name": "  "], store: store)
        #expect(blank.isError && store.writes.count == 2)
    }

    @Test("A rename whose expected_name differs from the folder's present name changes nothing")
    func renameNeedsTheNameOfTheFolder() async {
        let store = FakeShortcutsStore()
        let mismatch = await call(
            ToolCatalog.renameFolderName, ["id": "fo-work", "expected_name": "Home", "name": "Office"],
            store: store)
        #expect(mismatch.isError)
        #expect(mismatch.text == ToolError.nameMismatch(kind: .folder, expected: "Home", present: "Work").message)
        let missing = await call(
            ToolCatalog.renameFolderName, ["id": "fo-work", "name": "Office"], store: store)
        #expect(missing.isError && missing.text == ToolError.missingArgument("expected_name").message)
        #expect(store.writes.isEmpty)
    }

    @Test("Deleting without confirm=true is refused before anything is read or written")
    func deletesNeedConfirmation() async {
        let store = FakeShortcutsStore()
        for (tool, id, name) in [
            (ToolCatalog.deleteName, "sc-notes", "Notes"), (ToolCatalog.deleteFolderName, "fo-work", "Work"),
        ] {
            for extra in [[String: Value](), ["confirm": Value.bool(false)]] {
                let result = await Self.fullCall(
                    tool, ["id": .string(id), "expected_name": .string(name)].merging(extra) { _, new in new },
                    store: store)
                #expect(result.isError)
                #expect(result.text.contains("requires confirm=true."), "\(tool): \(result.text)")
                #expect(result.failure == "ToolError.confirmationRequired" && result.objects.isEmpty)
            }
        }
        let run = await call(
            ToolCatalog.runName, ["id": "sc-weather", "expected_name": "MCP.Weather"], store: store)
        #expect(run.isError && run.text.contains("Running a shortcut requires confirm=true."))
        #expect(store.writes.isEmpty && store.budgets.isEmpty && store.runs.isEmpty)
    }

    @Test("Confirmed deletes act once and answer with what was deleted")
    func confirmedDeletes() async throws {
        let store = FakeShortcutsStore()
        let shortcut = await Self.fullCall(
            ToolCatalog.deleteName, ["id": "sc-notes", "expected_name": "NOTES", "confirm": true], store: store)
        #expect(shortcut.text.contains("Deleted the shortcut 'Notes'."))
        #expect(((try object(shortcut.text)["result"]) as? [String: Any])?["name"] as? String == "Notes")
        #expect(shortcut.objects == [TouchedObject(name: "Notes", identifier: "sc-notes")])
        let folder = await call(
            ToolCatalog.deleteFolderName, ["id": "fo-empty", "expected_name": "Empty", "confirm": true], store: store)
        #expect(((try object(folder.text)["result"]) as? [String: Any])?["name"] as? String == "Empty")
        #expect(store.writes == ["deleteShortcut sc-notes", "deleteFolder fo-empty"])

        let gone = await call(
            ToolCatalog.deleteName, ["id": "sc-notes", "expected_name": "Notes", "confirm": true], store: store)
        #expect(gone.isError && store.writes.count == 2)
    }

    @Test("The icon is saved as TIFF in the folder chosen last, never over a file that exists")
    func iconExport() async throws {
        let directory = try Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let export = IconExport(folders: ChosenFolders(paths: [directory.path], canWrite: true))
        let store = FakeShortcutsStore()
        var paths: [String] = []
        for _ in 0..<3 {
            let (text, isError) = await call(
                ToolCatalog.exportIconName, ["id": "sc-weather"], store: store, iconExport: export)
            #expect(!isError, "\(text)")
            paths.append(try #require(((try object(text)["result"]) as? [String: Any])?["path"] as? String))
        }
        #expect(paths.map { URL(fileURLWithPath: $0).lastPathComponent } == [
            "MCP.Weather icon.tiff", "MCP.Weather icon 2.tiff", "MCP.Weather icon 3.tiff",
        ])
        for path in paths { #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == store.iconData) }
    }

    @Test("An icon that cannot be saved is reported, and an unknown shortcut writes nothing")
    func iconExportFailures() async throws {
        let directory = try Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FakeShortcutsStore()

        let missing = directory.appendingPathComponent("not-there", isDirectory: true)
        let unwritable = await call(
            ToolCatalog.exportIconName, ["id": "sc-weather"], store: store,
            iconExport: IconExport(folders: ChosenFolders(paths: [missing.path], canWrite: true)))
        #expect(unwritable.isError && unwritable.text.hasPrefix("The icon was read but not saved: "))

        let unknown = await call(
            ToolCatalog.exportIconName, ["id": "sc-nope"], store: store,
            iconExport: IconExport(folders: ChosenFolders(paths: [directory.path], canWrite: true)))
        #expect(unknown.text == ToolError.notFound(kind: .shortcut, id: "sc-nope").message)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test("With no folder chosen nothing is read or saved, and the error and the status name the tool that opens the panel")
    func iconExportWithoutAFolder() async {
        let store = FakeShortcutsStore()
        let refused = await call(ToolCatalog.exportIconName, ["id": "sc-weather"], store: store)
        #expect(refused.isError && refused.text == ChosenFolders.noneChosen(prefix: "shortcuts"))
        #expect(store.budgets.isEmpty)
        let status = await call(ToolCatalog.statusName, store: store)
        #expect(status.text.contains("No folder is chosen yet") && status.text.contains("shortcuts_choose_folder"))
        let chosen = await call(
            ToolCatalog.statusName, store: store,
            iconExport: IconExport(folders: ChosenFolders(paths: ["/Users/user/Work"], canWrite: true)))
        #expect(chosen.text.contains("can read and write the folders the person chose: /Users/user/Work."))
    }

    @Test("A chosen folder that macOS refuses to write in is reported as that, and not asked for again")
    func iconExportIntoALockedFolder() async throws {
        let directory = try Self.scratchDirectory()
        defer {
            chflags(directory.path, 0)
            try? FileManager.default.removeItem(at: directory)
        }
        #expect(chflags(directory.path, UInt32(UF_IMMUTABLE)) == 0)
        let (text, isError) = await call(
            ToolCatalog.exportIconName, ["id": "sc-weather"], store: FakeShortcutsStore(),
            iconExport: IconExport(folders: ChosenFolders(paths: [directory.path], canWrite: true)))
        #expect(isError && text.hasPrefix("The icon was read but not saved. macOS refused access to"), "\(text)")
        #expect(!text.contains("shortcuts_choose_folder"))
    }

    @Test("A shortcut name cannot steer the file out of its folder")
    func iconFileNamesAreSafe() {
        #expect(IconExport.stem(for: "../../etc/passwd") == "-..-etc-passwd")
        #expect(IconExport.stem(for: "  ") == "shortcut")
        #expect(IconExport.stem(for: ".hidden") == "hidden")
        #expect(IconExport.stem(for: String(repeating: "n", count: 500)).count == IconExport.widestFileName)
        let family = IconExport.stem(for: String(repeating: "👩‍👩‍👧", count: 90))
        #expect(family.utf8.count <= IconExport.widestFileBytes && !family.isEmpty)
    }

    @Test("An unknown tool is refused")
    func unknownToolIsRefused() async {
        let (text, isError) = await call("shortcuts_format_disk")
        #expect(isError)
        #expect(text == "'shortcuts_format_disk' is not a tool of this server.")
    }
}

import Foundation
import Testing

@testable import ShortcutsMCPCore

/// Drives the tool layer end to end against `FakeShortcutsStore`. No test in this file
/// sends an Apple event, so the suite runs with no permissions and runs nothing — which is
/// the point.
@Suite("Tool dispatch")
struct ShortcutsToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeShortcutsStore = FakeShortcutsStore(),
        configuration: Configuration = Configuration(),
        timeout: Duration = ShortcutsTools.defaultTimeout
    ) async -> (text: String, isError: Bool) {
        let tools = ShortcutsTools(store: store, configuration: configuration, timeout: timeout)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true)
        }
        return (text, result.isError)
    }

    // MARK: Catalogue

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    @Test("Annotations match what each tool actually does")
    func annotationsAreHonest() {
        let reads = [ToolCatalog.statusName, ToolCatalog.listName, ToolCatalog.getName]
        let catalog = ToolCatalog.all()
        #expect(catalog.count == reads.count + 1, "a new tool needs its marking checked here")
        for tool in catalog {
            let acts = tool.name == ToolCatalog.runName
            #expect(tool.annotations.readOnlyHint == !acts, "\(tool.name)")
            // shortcuts_run is marked destructive and open-world because this server cannot
            // tell a shortcut that turns on a lamp from one that empties a folder.
            #expect(tool.annotations.destructiveHint == acts, "\(tool.name)")
            #expect(tool.annotations.openWorldHint == acts, "\(tool.name)")
        }
    }

    /// The convention across this family of servers: the app first, then the verb, then the
    /// object when it is not the app's own thing. `shortcuts_run` is the one tool that acts;
    /// nothing in the library is written, so there is no create, update or delete.
    @Test("Every tool name starts with the app")
    func namingConventionHolds() {
        for tool in ToolCatalog.all() {
            #expect(tool.name.hasPrefix("shortcuts_"), "\(tool.name)")
        }
    }

    /// Regression guard for a defect first seen in the sibling contacts server, where it
    /// made every list field of update_contact unusable.
    ///
    /// Claude Desktop's schema sanitiser drops a property whose `type` is a union such as
    /// `["string", "null"]`, replacing the whole subtree with `{}`. The model then
    /// serialises the argument wrongly and it is rejected on arrival. Nothing downstream of
    /// the client can catch this, so it is caught here.
    @Test("No property declares its type as a union")
    func schemasDeclareScalarTypes() {
        func walk(_ value: Value, path: String) {
            guard let node = value.objectValue else { return }
            if let declared = node["type"] {
                #expect(
                    declared.stringValue != nil,
                    "\(path): type must be a single string, not a union")
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] {
                walk(child, path: "\(path).\(key)")
            }
            if let items = node["items"] { walk(items, path: "\(path)[]") }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, path: tool.name) }
    }

    /// The advertised limits are interpolated from the live configuration, so a description
    /// cannot state a bound the running server does not enforce.
    @Test("shortcuts_run advertises the configured timeout and result limit")
    func runDescriptionTracksConfiguration() {
        var configuration = Configuration()
        configuration.timeoutSeconds = 37
        configuration.resultLimit = 1_234
        let run = ToolCatalog.all(configuration).first { $0.name == ToolCatalog.runName }
        #expect(run?.description?.contains("stops waiting after 37 seconds") == true)
        #expect(run?.description?.contains("Returns the first 1234 characters") == true)
    }

    // MARK: Status

    @Test("Status reports each availability state and never runs anything")
    func statusReportsAvailability() async {
        let cases: [(ShortcutsAvailability, String)] = [
            (.ready, "Shortcuts automation: GRANTED."),
            (.automationDenied, "Shortcuts automation: DENIED."),
            (.notInstalled, "Shortcuts automation: UNAVAILABLE — no Shortcuts Events."),
            (.consentNotGranted, "Shortcuts automation: not settled yet."),
        ]
        for (state, headline) in cases {
            let store = FakeShortcutsStore(state: state)
            let (text, isError) = await call("shortcuts_status", store: store)
            #expect(!isError, "status must answer even when access is denied")
            #expect(text.hasPrefix(headline + "\n"), "\(state): \(text)")
            let remedy = ToolError.availabilityMessage(state)
            #expect(text.hasSuffix(remedy) == (state != .ready), "\(state): \(text)")
            #expect(store.runs.isEmpty)
            #expect(store.budgets.isEmpty, "status reads no shortcuts")
        }
    }

    // MARK: Availability gate

    @Test("A blocking availability refuses every tool but status")
    func blockedStatesRefuseWork() async {
        for state in [ShortcutsAvailability.automationDenied, .notInstalled] {
            let store = FakeShortcutsStore(state: state)
            for (tool, arguments) in [
                (ToolCatalog.listName, [String: Value]()),
                (ToolCatalog.getName, ["name": .string("MCP.Weather")]),
                (ToolCatalog.runName, ["name": .string("MCP.Weather")]),
            ] {
                let (text, isError) = await call(tool, arguments, store: store)
                #expect(isError, "\(tool) must refuse when \(state)")
                #expect(text == ToolError.availabilityMessage(state), "\(tool): \(text)")
            }
            #expect(store.runs.isEmpty, "nothing may run when \(state)")
            #expect(store.budgets.isEmpty, "nothing may be read when \(state)")
        }
    }

    /// Refusing here would mean the Automation dialog never appears, so the permission
    /// could never be granted at all.
    @Test("Consent not yet settled does not block a call")
    func pendingConsentDoesNotBlock() async {
        let store = FakeShortcutsStore(state: .consentNotGranted)
        let (text, isError) = await call("shortcuts_list", store: store)
        #expect(!isError, "\(text)")
        #expect(text.contains("id=sc-weather"), "the library was read: \(text)")
    }

    // MARK: Listing

    @Test("The listing shows the whole library, with its folder and action count")
    func listShowsLibrary() async throws {
        let (text, isError) = await call("shortcuts_list")
        #expect(!isError, "\(text)")
        let lines = text.components(separatedBy: "\n")
        #expect(lines.first == "7 shortcuts, ordered by name (ignoring case), then id.", "a result that holds everything carries no notice")
        #expect(lines.dropFirst().first == "Folders on this page: Automation, Personal, Work")
        for fixture in Fixtures.library {
            #expect(lines.filter { $0.hasSuffix("id=\(fixture.id)") }.count == 1, "\(fixture.id)")
        }
        let weather = try #require(lines.first { $0.hasSuffix("id=sc-weather") })
        #expect(weather.hasPrefix("MCP.Weather "))
        for field in ["Automation", "7 actions", "takes input", "Today's forecast as JSON"] {
            #expect(weather.contains(field), "\(field): \(weather)")
        }
        let archive = try #require(lines.first { $0.hasSuffix("id=sc-archive") })
        #expect(archive.contains("12 actions") && !archive.contains("takes input"), "\(archive)")
    }

    /// Shortcuts Events reports the action count as the subtitle of a shortcut that has
    /// none of its own; showing both would say the same thing twice on every line.
    private static let countAsSubtitle = FakeShortcutsStore(library: [
        Fixtures.shortcut(id: "sc-one", name: "One", subtitle: "1 action", actionCount: 1),
        Fixtures.shortcut(id: "sc-many", name: "Many", subtitle: "39 actions", actionCount: 39),
    ])

    @Test("One action is singular, and a subtitle that only repeats the count is not shown")
    func listStatesTheCountOnce() async {
        let (text, isError) = await call("shortcuts_list", store: Self.countAsSubtitle)
        #expect(!isError, "\(text)")
        #expect(!text.contains("1 actions"))
        #expect(text.components(separatedBy: "1 action").count == 2, "\(text)")
        #expect(text.components(separatedBy: "39 actions").count == 2, "\(text)")
    }

    @Test("A record does not repeat the count as its subtitle")
    func getStatesTheCountOnce() async {
        let (text, _) = await call(
            "shortcuts_get", ["id": .string("sc-many")], store: Self.countAsSubtitle)
        let lines = text.components(separatedBy: "\n")
        #expect(!lines.contains { $0.hasPrefix("  subtitle") }, "\(text)")
        #expect(lines.contains("  actions 39"), "\(text)")
    }

    @Test("query matches name and subtitle, ignoring case")
    func listFiltersByQuery() async {
        let (byName, _) = await call("shortcuts_list", ["query": .string("lights")])
        #expect(byName.hasPrefix("1 shortcut, ordered"), "\(byName)")
        #expect(byName.contains("id=sc-lights"))

        let (bySubtitle, _) = await call("shortcuts_list", ["query": .string("FORECAST")])
        #expect(bySubtitle.hasPrefix("1 shortcut, ordered"), "\(bySubtitle)")
        #expect(bySubtitle.contains("id=sc-weather"))
    }

    @Test("folder narrows to one folder and ignores case")
    func listFiltersByFolder() async {
        let (text, _) = await call("shortcuts_list", ["folder": .string("automation")])
        #expect(text.hasPrefix("2 shortcuts, ordered"), "\(text)")
        #expect(text.contains("id=sc-lights"))
        #expect(text.contains("id=sc-weather"))
    }

    // MARK: Resolution

    @Test("A shortcut resolves by name and by id")
    func getResolvesEitherWay() async {
        let (byName, nameFailed) = await call(
            "shortcuts_get", ["name": .string("MCP.Weather")])
        #expect(!nameFailed, "\(byName)")
        #expect(byName.hasPrefix("MCP.Weather\n"), "\(byName)")
        #expect(byName.contains("  id       sc-weather"), "\(byName)")
        #expect(byName.contains("  input    accepts input"), "\(byName)")

        let (byID, idFailed) = await call("shortcuts_get", ["id": .string("sc-archive")])
        #expect(!idFailed, "\(byID)")
        #expect(byID.hasPrefix("Archive Downloads\n"), "\(byID)")
        #expect(byID.contains("  folder  (top level)"), "\(byID)")
    }

    @Test("Every record says the actions cannot be read")
    func getStatesTheCeiling() async {
        let (text, _) = await call("shortcuts_get", ["id": .string("sc-weather")])
        #expect(text.contains("no API for the contents"))
    }

    @Test("Neither name nor id is an error that says what to pass")
    func referenceIsRequired() async {
        let (text, isError) = await call("shortcuts_get")
        #expect(isError)
        #expect(text.contains("pass 'name' or 'id'"))
    }

    @Test("Both name and id is refused rather than one silently winning")
    func nameAndIDAreExclusive() async {
        let store = FakeShortcutsStore()
        let (text, isError) = await call(
            "shortcuts_run", ["name": .string("MCP.Weather"), "id": .string("sc-lights")],
            store: store)
        #expect(isError)
        #expect(text.contains("not both"))
        #expect(store.runs.isEmpty, "an ambiguous reference must not run anything")
    }

    @Test("shortcuts_get refuses name and id together")
    func getRefusesNameAndID() async {
        let store = FakeShortcutsStore()
        let (text, isError) = await call(
            "shortcuts_get", ["name": .string("MCP.Weather"), "id": .string("sc-weather")], store: store)
        #expect(isError)
        #expect(text == ToolError.bothNameAndID.message)
        #expect(store.budgets.isEmpty, "refused before the library is read")
    }

    @Test("shortcuts_run with neither name nor id runs nothing")
    func runNeedsAReference() async {
        let store = FakeShortcutsStore()
        let (text, isError) = await call("shortcuts_run", ["input": .string("x")], store: store)
        #expect(isError)
        #expect(text == ToolError.referenceRequired.message)
        #expect(store.runs.isEmpty)
        #expect(store.budgets.isEmpty)
    }

    @Test("query does not match a subtitle the row hides because it only restates the count")
    func queryIgnoresHiddenSubtitle() async {
        let (text, _) = await call("shortcuts_list", ["query": .string("actions")], store: Self.countAsSubtitle)
        #expect(text.hasPrefix("0 shortcuts, ordered"), "\(text)")
    }

    @Test("An exact name wins over a case-insensitive match")
    func exactNameWinsOverCase() async {
        let (text, isError) = await call("shortcuts_get", ["name": .string("Notes")])
        #expect(!isError, "\(text)")
        #expect(text.contains("sc-notes-upper"))
        #expect(!text.contains("sc-notes-lower"))
    }

    @Test("A name matching two shortcuts is refused with both ids")
    func duplicateNamesAreAmbiguous() async {
        let store = FakeShortcutsStore()
        let (text, isError) = await call(
            "shortcuts_run", ["name": .string("Daily Report")], store: store)
        #expect(isError)
        #expect(text.contains("sc-twin-a"))
        #expect(text.contains("sc-twin-b"))
        #expect(store.runs.isEmpty, "an ambiguous name must not run either of them")
    }

    /// "NOTES" matches "Notes" and "notes" equally once case is ignored, and there is no
    /// exact match to prefer.
    @Test("A case-insensitive match that hits two names is ambiguous too")
    func caseInsensitiveDuplicatesAreAmbiguous() async {
        let (text, isError) = await call("shortcuts_get", ["name": .string("NOTES")])
        #expect(isError)
        #expect(text.hasPrefix("More than one shortcut is named 'NOTES'"), "\(text)")
        #expect(text.contains("2 match. Ids: sc-notes-lower, sc-notes-upper"), "\(text)")
    }

    @Test("An unknown name and an unknown id both say to look the shortcut up again")
    func unknownReferencesExplainThemselves() async {
        for argument in [["name": Value.string("Nope")], ["id": Value.string("sc-nope")]] {
            let (text, isError) = await call("shortcuts_get", argument)
            #expect(isError)
            #expect(text == ToolError.notFound(reference: argument.values.first!.stringValue!).message)
        }
    }

    @Test("An empty name is an argument error, not a failed lookup")
    func emptyNameIsRejected() async {
        let (text, isError) = await call("shortcuts_get", ["name": .string("   ")])
        #expect(isError)
        #expect(text.contains("pass 'name' or 'id'"))
    }

    // MARK: Running

    /// There is no allow-list and no name-prefix scope: `shortcuts_run`'s own permission
    /// switch in Claude Desktop is the only gate, so a shortcut with any name runs.
    @Test("There is no name scope: any shortcut in the library can be run")
    func anyShortcutCanBeRun() async {
        let store = FakeShortcutsStore()
        let (text, isError) = await call(
            "shortcuts_run", ["name": .string("Archive Downloads")], store: store)
        #expect(!isError, "\(text)")
        #expect(store.runs.map(\.id) == ["sc-archive"])
    }

    @Test("A run returns the shortcut's output and reports what it ran")
    func runReturnsOutput() async {
        let store = FakeShortcutsStore(outcome: { _ in .text("22 °C, clear") })
        let (text, isError) = await call(
            "shortcuts_run", ["id": .string("sc-weather")], store: store)
        #expect(!isError, "\(text)")
        #expect(text.contains("Ran 'MCP.Weather'"))
        #expect(text.contains("22 °C, clear"))
        #expect(store.runs.map(\.id) == ["sc-weather"])
    }

    @Test("A run always addresses the shortcut by id, even when asked for by name")
    func runResolvesNameToID() async {
        let store = FakeShortcutsStore()
        _ = await call("shortcuts_run", ["name": .string("MCP.Lights.On")], store: store)
        #expect(store.runs.map(\.id) == ["sc-lights"])
    }

    /// Input is the one string not trimmed: whitespace can matter to whatever the shortcut
    /// does with it.
    @Test("Input reaches the store exactly as it was given")
    func inputIsPassedVerbatim() async {
        let store = FakeShortcutsStore()
        _ = await call(
            "shortcuts_run", ["id": .string("sc-weather"), "input": .string("  Example City ")],
            store: store)
        #expect(store.runs.first?.input == "  Example City ")

        let without = FakeShortcutsStore()
        _ = await call("shortcuts_run", ["id": .string("sc-weather")], store: without)
        #expect(without.runs.first?.input == nil, "an absent key means no input at all")
    }

    @Test("The configured timeout is what the store is asked to wait")
    func runPassesTheConfiguredTimeout() async {
        var configuration = Configuration()
        configuration.timeoutSeconds = 17
        let store = FakeShortcutsStore()
        _ = await call(
            "shortcuts_run", ["id": .string("sc-lights")], store: store,
            configuration: configuration)
        #expect(store.runs.map(\.timeoutSeconds) == [17])
    }

    @Test("A shortcut that returns nothing reads differently from one that returns nothing usable")
    func runDistinguishesEmptyFromUnrenderable() async {
        let silent = FakeShortcutsStore(outcome: { _ in .empty })
        let (quiet, _) = await call("shortcuts_run", ["id": .string("sc-lights")], store: silent)
        #expect(quiet == "Ran 'MCP.Lights.On'.\n\nIt completed and returned no output.")

        let opaque = FakeShortcutsStore(outcome: { _ in
            ShortcutRun(hasResult: true, resultIsText: false, result: "")
        })
        let (binary, _) = await call("shortcuts_run", ["id": .string("sc-lights")], store: opaque)
        #expect(binary.hasPrefix("Ran 'MCP.Lights.On'.\n\nIt completed and returned a value with no textual form"))
        #expect(!binary.contains("Output:"))
    }

    @Test("A long result is cut at the configured limit and says how much was withheld")
    func runTruncatesLongOutput() async {
        var configuration = Configuration()
        configuration.resultLimit = 200
        let store = FakeShortcutsStore(outcome: { _ in .text(String(repeating: "x", count: 500)) })
        let (text, isError) = await call(
            "shortcuts_run", ["id": .string("sc-weather")], store: store,
            configuration: configuration)
        #expect(!isError, "\(text)")
        #expect(text.hasPrefix("Cut at 200 of 500 characters; the rest cannot be read again.\n\n"))
        #expect(!text.contains(String(repeating: "x", count: 201)))
    }

    /// A timeout is the one failure that must not read as "it did not work": the shortcut
    /// is probably still running.
    @Test("A timeout says the shortcut may still be running")
    func runReportsTimeout() async {
        let store = FakeShortcutsStore(outcome: { _ in throw ToolError.timedOut(seconds: 17) })
        let (text, isError) = await call(
            "shortcuts_run", ["id": .string("sc-weather")], store: store)
        #expect(isError)
        #expect(text.hasPrefix("The shortcut did not finish within 17 seconds"), "\(text)")
        #expect(text.contains("IT MAY STILL BE RUNNING."))
    }

    /// The extension declares no user_config, so there is no such setting to point at.
    @Test("No message points at an extension setting that does not exist")
    func noPhantomSetting() async {
        var configuration = Configuration()
        configuration.resultLimit = 200
        let store = FakeShortcutsStore(outcome: { _ in .text(String(repeating: "x", count: 500)) })
        let (truncated, _) = await call(
            "shortcuts_run", ["id": .string("sc-weather")], store: store,
            configuration: configuration)
        #expect(!truncated.contains("Settings → Extensions"), "\(truncated)")
        #expect(!ToolError.timedOut(seconds: 50).message.contains("Settings → Extensions"))
    }

    @Test("A store failure is reported rather than swallowed")
    func runReportsStoreFailure() async {
        struct Boom: Error, LocalizedError {
            var errorDescription: String? { "Shortcuts Events went away" }
        }
        let store = FakeShortcutsStore(outcome: { _ in throw Boom() })
        let (text, isError) = await call(
            "shortcuts_run", ["id": .string("sc-weather")], store: store)
        #expect(isError)
        #expect(text == "Shortcuts returned an error: Shortcuts Events went away")
    }

    @Test("An unknown tool name is refused")
    func unknownToolIsRefused() async {
        let (text, isError) = await call("shortcuts_delete_everything")
        #expect(isError)
        #expect(text == "'shortcuts_delete_everything' is not a tool of this server.")
    }
}

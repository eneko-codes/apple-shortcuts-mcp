import Foundation
import Synchronization
import Testing

@testable import ShortcutsMCPCore

@Suite("What every tool declares, names and refuses")
struct ToolContractTests {

    fileprivate struct Refusal: Sendable, CustomTestStringConvertible {
        var tool: String
        var arguments: [String: Value]
        var present: String
        var testDescription: String { tool }
    }

    private static let mismatches = [
        Refusal(
            tool: ToolCatalog.runName,
            arguments: ["id": "sc-weather", "expected_name": "Other", "confirm": true], present: "MCP.Weather"),
        Refusal(
            tool: ToolCatalog.moveName,
            arguments: ["id": "sc-archive", "expected_name": "Other", "folder": "fo-work"],
            present: "Archive Downloads"),
        Refusal(
            tool: ToolCatalog.deleteName,
            arguments: ["id": "sc-notes", "expected_name": "Other", "confirm": true], present: "Notes"),
        Refusal(
            tool: ToolCatalog.deleteFolderName,
            arguments: ["id": "fo-empty", "expected_name": "Other", "confirm": true], present: "Empty"),
    ]

    @Test("A name that is not the present one is refused with both names, and nothing runs or changes", arguments: mismatches)
    fileprivate func mismatch(_ refusal: Refusal) async {
        let store = FakeShortcutsStore()
        let result = await ShortcutsToolsTests.fullCall(refusal.tool, refusal.arguments, store: store)
        #expect(result.isError)
        #expect(result.failure == "ToolError.nameMismatch")
        #expect(result.text.contains("'Other'") && result.text.contains("'\(refusal.present)'"))
        #expect(store.runs.isEmpty && store.writes.isEmpty)
        #expect(result.objects.map(\.name) == [refusal.present])
    }

    @Test("Two shortcuts with one name are told apart by their id, and the name check follows the id")
    func twoShortcutsOneName() async {
        let store = FakeShortcutsStore()
        let first = await ShortcutsToolsTests.fullCall(
            ToolCatalog.runName,
            ["id": "sc-twin-a", "expected_name": "Daily Report", "confirm": true], store: store)
        let second = await ShortcutsToolsTests.fullCall(
            ToolCatalog.runName,
            ["id": "sc-twin-b", "expected_name": "daily report", "confirm": true], store: store)
        #expect(!first.isError && !second.isError)
        #expect(first.objects == [TouchedObject(name: "Daily Report", identifier: "sc-twin-a")])
        #expect(second.objects == [TouchedObject(name: "Daily Report", identifier: "sc-twin-b")])
        #expect(first.text.hasPrefix("Ran the shortcut 'Daily Report' (id sc-twin-a)."))
        #expect(second.text.hasPrefix("Ran the shortcut 'Daily Report' (id sc-twin-b)."))
        #expect(store.runs.map(\.id) == ["sc-twin-a", "sc-twin-b"])
    }

    @Test("An accent is not a letter case, and the full name is the one compared, not the cut one")
    func accentsAndLongNames() async {
        let long = String(repeating: "n", count: Configuration.nameWidth + 40)
        let store = FakeShortcutsStore(library: [
            Fixtures.shortcut(id: "sc-accent", name: "Café"), Fixtures.shortcut(id: "sc-long", name: long),
        ])
        let accent = await ShortcutsToolsTests.fullCall(
            ToolCatalog.deleteName, ["id": "sc-accent", "expected_name": "Cafe", "confirm": true], store: store)
        #expect(accent.failure == "ToolError.nameMismatch" && store.writes.isEmpty)
        let cut = await ShortcutsToolsTests.fullCall(
            ToolCatalog.deleteName,
            ["id": "sc-long", "expected_name": .string(String(long.prefix(Configuration.nameWidth - 1)) + "…"), "confirm": true],
            store: store)
        #expect(cut.failure == "ToolError.nameMismatch" && cut.text.contains("'\(long)'"))
        let whole = await ShortcutsToolsTests.fullCall(
            ToolCatalog.deleteName, ["id": "sc-long", "expected_name": .string(long), "confirm": true], store: store)
        #expect(!whole.isError && store.writes == ["deleteShortcut sc-long"])
    }

    @Test("Every write that reads before it changes names what it read, and a refusal before any read names nothing")
    func objectsOfRefusals() async {
        let store = FakeShortcutsStore()
        let early = await ShortcutsToolsTests.fullCall(
            ToolCatalog.runName, ["id": "sc-weather", "expected_name": "MCP.Weather"], store: store)
        #expect(early.failure == "ToolError.confirmationRequired" && early.objects.isEmpty)
        let missing = await ShortcutsToolsTests.fullCall(
            ToolCatalog.runName, ["id": "sc-weather", "confirm": true], store: store)
        #expect(missing.failure == "ToolError.missingArgument" && missing.objects.isEmpty)
        #expect(store.runs.isEmpty && store.budgets.isEmpty)
    }

    @Test("Moving names the folder it left, the one it entered and the shortcut")
    func movingNamesBothFolders() async {
        let store = FakeShortcutsStore()
        let result = await ShortcutsToolsTests.fullCall(
            ToolCatalog.moveName,
            ["id": "sc-notes", "expected_name": "Notes", "folder": "fo-work"], store: store)
        #expect(result.text.contains("Moved the shortcut 'Notes' from the folder 'Personal' to the folder 'Work'."))
        #expect(store.writes == ["move sc-notes fo-work"])
    }

    @Test("The log holds the shortcut's name and id and the expected name, and never the input, the output or the folder's text")
    func logHoldsNoInputOrOutput() async {
        let lines = Mutex<[String]>([])
        let store = FakeShortcutsStore(outcome: { _ in .text("SECRET-OUTPUT") })
        let tools = ShortcutsTools(store: store)
        let handler = ShortcutsMCPServer.handler(tools: tools) { line in lines.withLock { $0.append(line) } }
        let run = """
            {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"shortcuts_run","arguments":{"id":"sc-weather","expected_name":"MCP.Weather","input":"SECRET-INPUT","confirm":true}}}
            """
        let reply = await handler.respond(to: run) ?? ""
        #expect(reply.contains("SECRET-OUTPUT") && reply.contains("MCP.Weather"))
        let written = lines.withLock { $0 }.joined(separator: "\n")
        #expect(written.contains("\"tool\":\"shortcuts_run\"") && written.contains("\"effect\":\"run\""))
        #expect(written.contains("\"phase\":\"begin\"") && written.contains("\"phase\":\"end\""))
        #expect(written.contains("MCP.Weather") && written.contains("sc-weather") && written.contains("\"object\":\"shortcut\""))
        #expect(!written.contains("SECRET-INPUT") && !written.contains("SECRET-OUTPUT"))
    }

    @Test("A run that fails still names the shortcut in the log")
    func failedRunIsNamed() async {
        let lines = Mutex<[String]>([])
        let store = FakeShortcutsStore(outcome: { _ in throw ToolError.shortcutFailed(detail: "Invented stop") })
        let handler = ShortcutsMCPServer.handler(tools: ShortcutsTools(store: store)) { line in
            lines.withLock { $0.append(line) }
        }
        _ = await handler.respond(
            to: """
                {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"shortcuts_run","arguments":{"id":"sc-weather","expected_name":"MCP.Weather","confirm":true}}}
                """)
        let ending = lines.withLock { $0 }.last ?? ""
        #expect(ending.contains("\"outcome\":\"failed\"") && ending.contains("ToolError.shortcutFailed"))
        #expect(ending.contains("MCP.Weather") && !ending.contains("Invented stop"))
    }
}

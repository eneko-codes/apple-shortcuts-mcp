import Foundation

public enum ShortcutsMCPServer {

    public static let name = "apple-shortcuts-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Lists, runs and organizes the person's own shortcuts through Shortcuts Events, the faceless helper that runs a shortcut without opening the Shortcuts app. Every tool takes an id from shortcuts_list or shortcuts_list_folders; the library changes whenever the person edits it, so list again rather than reusing an old id.

        Running, moving and deleting a shortcut, and deleting a folder, take expected_name, the name the caller believes the object has, and are refused with both names when it differs. Running and deleting also need confirm=true. The result of a run names the shortcut that ran. The actions inside a shortcut cannot be read: only their count.

        Lists come in pages (limit, offset) and a record in windows (character_offset, max_characters); the first lines of a result say what it left out. A call is bounded to \(Configuration.callDeadline.components.seconds) seconds; for a tool that changes something or runs a shortcut, the error says it may still have happened.
        """

    public static func run(store: any ShortcutsStore = EventShortcutsStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(handler: handler(tools: ShortcutsTools(store: store)))
    }

    public static func handler(
        tools: ShortcutsTools, log: @escaping @Sendable (String) -> Void = CallLog(server: name).append
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}

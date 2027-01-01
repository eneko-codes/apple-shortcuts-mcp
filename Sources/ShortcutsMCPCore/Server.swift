import Foundation

public enum ShortcutsMCPServer {

    public static let name = "apple-shortcuts-mcp"
    public static let version = "3.0.0"

    public static func run(store: any ShortcutsStore = EventShortcutsStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(handler: handler(tools: ShortcutsTools(store: store)))
    }

    public static func handler(
        tools: ShortcutsTools, log: @escaping @Sendable (String) -> Void = CallLog(server: name).append
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: FolderChoosing(tools, server: name), log: log)
    }
}

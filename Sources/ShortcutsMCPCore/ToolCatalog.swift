import Foundation

public enum ToolCatalog {

    static let prefix = "shortcuts"

    public static let statusName = "shortcuts_status"
    public static let listName = "shortcuts_list"
    public static let getName = "shortcuts_get"
    public static let listFoldersName = "shortcuts_list_folders"
    public static let runName = "shortcuts_run"
    public static let moveName = "shortcuts_move"
    public static let createFolderName = "shortcuts_create_folder"
    public static let renameFolderName = "shortcuts_rename_folder"
    public static let exportIconName = "shortcuts_export_icon"
    public static let deleteName = "shortcuts_delete"
    public static let deleteFolderName = "shortcuts_delete_folder"

    public static func all() -> [Tool] {
        [
            ChosenFolders.tool(prefix: prefix),
            status, list, get, listFolders, run, move, createFolder, renameFolder,
            exportIcon, delete, deleteFolder,
        ]
    }

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String, maxLength: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("string"), "description": .string(description),
        ]
        if let maxLength { schema["maxLength"] = .int(maxLength) }
        return .object(schema)
    }

    private static func integer(_ description: String, minimum: Int, maximum: Int, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(minimum), "maximum": .int(maximum), "default": .int(def),
        ])
    }

    private static func confirm(_ what: String) -> Value {
        [
            "type": "boolean", "default": false,
            "description": .string("True when the person agreed to \(what)."),
        ]
    }

    private static let expectedShortcutName = string("The shortcut's present name.")

    private static let expectedFolderName = string("The folder's present name.")

    private static let shortcutID = string("The id of the shortcut.")

    private static let folderID = string("The id of the folder.")

    private static func pageArguments(
        things: String, range: ClosedRange<Int>, default def: Int
    ) -> [String: Value] {
        [
            "limit": integer(
                "\(things) to return.",
                minimum: range.lowerBound, maximum: range.upperBound, default: def),
            "offset": integer(
                "\(things) to skip.",
                minimum: Configuration.offsetRange.lowerBound,
                maximum: Configuration.offsetRange.upperBound, default: 0),
        ]
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Shortcuts permission status",
        description: "Reports whether this server may control the Shortcuts app, and the folders the person chose.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let list = Tool(
        name: listName,
        title: "List shortcuts",
        description: "Lists shortcuts of the Shortcuts library, optionally by name or folder.",
        inputSchema: object(
            properties: [
                "query": string("Text that the name contains."),
                "folder": string("The id of a folder to list the shortcuts of."),
            ].merging(
                pageArguments(
                    things: "Shortcuts", range: Configuration.listLimitRange,
                    default: Configuration.defaultListLimit)
            ) { first, _ in first }),
        annotations: readOnly, effect: .read, on: "shortcut")

    static let get = Tool(
        name: getName,
        title: "Full shortcut record",
        description: "Reads one shortcut of the Shortcuts library.",
        inputSchema: object(
            properties: [
                "id": shortcutID,
                "character_offset": integer(
                    "Characters of the record to skip.",
                    minimum: Configuration.characterOffsetRange.lowerBound,
                    maximum: Configuration.characterOffsetRange.upperBound, default: 0),
                "max_characters": integer(
                    "Characters of the record to return.",
                    minimum: Configuration.maxCharactersRange.lowerBound,
                    maximum: Configuration.maxCharactersRange.upperBound,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "shortcut")

    static let listFolders = Tool(
        name: listFoldersName,
        title: "List folders",
        description: "Lists the folders of the Shortcuts library, optionally by name.",
        inputSchema: object(
            properties: [
                "query": string("Text that the folder's name contains.")
            ].merging(
                pageArguments(
                    things: "Folders", range: Configuration.folderLimitRange,
                    default: Configuration.defaultFolderLimit)
            ) { first, _ in first }),
        annotations: readOnly, effect: .read, on: "folder")

    static let run = Tool(
        name: runName,
        title: "Run a shortcut",
        description: "Runs one shortcut of the Shortcuts library, optionally with text as its input.",
        inputSchema: object(
            properties: [
                "id": shortcutID,
                "expected_name": expectedShortcutName,
                "input": string(
                    "Text passed to the shortcut as its input.",
                    maxLength: Configuration.inputLimit),
                "confirm": confirm("run this shortcut"),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .run, on: "shortcut")

    static let move = Tool(
        name: moveName,
        title: "Move a shortcut to a folder",
        description: "Moves one shortcut of the Shortcuts library into a folder.",
        inputSchema: object(
            properties: [
                "id": shortcutID, "expected_name": expectedShortcutName,
                "folder": string("The id of the destination folder."),
            ], required: ["id", "expected_name", "folder"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "shortcut",
        unconfirmedBecause:
            "Moving a shortcut into a folder is an ordinary edit of the library that can be undone by moving it again, except back to the top level; expected_name names the shortcut and the receipt names the folder it left and the one it entered.")

    static let createFolder = Tool(
        name: createFolderName,
        title: "Create a folder",
        description: "Creates an empty folder in the Shortcuts library.",
        inputSchema: object(
            properties: ["name": string("The new folder's name.", maxLength: Configuration.folderNameLimit)],
            required: ["name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create, on: "folder")

    static let renameFolder = Tool(
        name: renameFolderName,
        title: "Rename a folder",
        description: "Renames one folder of the Shortcuts library.",
        inputSchema: object(
            properties: [
                "id": folderID, "expected_name": expectedFolderName,
                "name": string("The folder's new name.", maxLength: Configuration.folderNameLimit),
            ],
            required: ["id", "expected_name", "name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "folder")

    static let exportIcon = Tool(
        name: exportIconName,
        title: "Save a shortcut's icon",
        description: "Saves the icon of one shortcut as a TIFF file in the chosen folder.",
        inputSchema: object(properties: ["id": shortcutID], required: ["id"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create, on: "icon file")

    static let delete = Tool(
        name: deleteName,
        title: "Delete a shortcut",
        description: "Deletes one shortcut from the Shortcuts library.",
        inputSchema: object(
            properties: [
                "id": shortcutID, "expected_name": expectedShortcutName,
                "confirm": confirm("delete this shortcut"),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .delete, on: "shortcut")

    static let deleteFolder = Tool(
        name: deleteFolderName,
        title: "Delete a folder",
        description: "Deletes one empty folder from the Shortcuts library.",
        inputSchema: object(
            properties: [
                "id": folderID, "expected_name": expectedFolderName,
                "confirm": confirm("delete this folder"),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .delete, on: "folder")
}

import Foundation

public enum ToolCatalog {

    public static let statusName = "shortcuts_status"
    public static let listName = "shortcuts_list"
    public static let getName = "shortcuts_get"
    public static let listFoldersName = "shortcuts_list_folders"
    public static let runName = "shortcuts_run"
    public static let moveName = "shortcuts_move"
    public static let createFolderName = "shortcuts_create_folder"
    public static let updateFolderName = "shortcuts_update_folder"
    public static let exportIconName = "shortcuts_export_icon"
    public static let deleteName = "shortcuts_delete"
    public static let deleteFolderName = "shortcuts_delete_folder"

    public static func all() -> [Tool] {
        [
            status, list, get, listFolders, run, move, createFolder, updateFolder,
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
            "description": .string("Must be true: it states that the person agreed to \(what). The call is refused without it and nothing is changed."),
        ]
    }

    private static let expectedShortcutName = string(
        "The shortcut's present name, as shortcuts_list or shortcuts_get gives it in the field name (a listing cuts a name to \(Configuration.nameWidth) characters; shortcuts_get does not). The call is refused and nothing is changed when the present name differs, and the refusal gives the present name; letter case and surrounding spaces are ignored.")

    private static let expectedFolderName = string(
        "The folder's present name, as shortcuts_list_folders gives it in the field name. The call is refused and nothing is changed when the present name differs, and the refusal gives the present name; letter case and surrounding spaces are ignored.")

    private static let shortcutID = string(
        "The id of the shortcut, as shortcuts_list returns it. It survives a rename. Two shortcuts can have the same name: the id says which one is meant.")

    private static let folderID = string(
        "The id of the folder, as shortcuts_list_folders returns it.")

    private static func pageArguments(
        things: String, range: ClosedRange<Int>, default def: Int
    ) -> [String: Value] {
        [
            "limit": integer(
                "Most \(things) to return. A value outside the range is moved to the nearest and the result says so.",
                minimum: range.lowerBound, maximum: range.upperBound, default: def),
            "offset": integer(
                "Number of matching \(things) to skip; the result names the offset of the next page.",
                minimum: Configuration.offsetRange.lowerBound,
                maximum: Configuration.offsetRange.upperBound, default: 0),
        ]
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Shortcuts permission status",
        description: """
            Checks whether this server may control Shortcuts, by asking macOS without sending an Apple event and without raising a permission dialog, so it answers even when access is denied. It reads no shortcuts and runs nothing.

            Returns a headline (GRANTED, DENIED, UNAVAILABLE or not settled yet), then binary (this server's path), target (Shortcuts Events and its bundle identifier), process, access, run timeout in seconds and result limit in characters, and, when access is missing, what to enable and where.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let list = Tool(
        name: listName,
        title: "List shortcuts",
        description: """
            Lists shortcuts with the dictionary's own properties. The search is done by Shortcuts Events, not here, and covers the name only.

            Returns shortcuts, \(Configuration.defaultListLimit) to a page (at most \(Configuration.listLimitRange.upperBound)), in the order Shortcuts Events keeps them, each with id, name (cut to \(Configuration.nameWidth) characters), subtitle (cut to \(Configuration.subtitleWidth), or null), folder (id and name cut to \(Configuration.folderWidth), or null at the top level), color (red, green and blue from 0 to 1, alpha always 1, or null), acceptsInput and actionCount (the number of actions; what they do cannot be read). Reading a page takes up to \(Configuration.eventBudgetSeconds) seconds and fails rather than listing part of it. An empty list does not prove that no such shortcut exists: it only says none matched the name.
            """,
        inputSchema: object(
            properties: [
                "query": string("Optional text that the name contains."),
                "folder": string(
                    "Optional id of a folder, as shortcuts_list_folders gives it in the field id. Only shortcuts in it are listed."),
            ].merging(
                pageArguments(
                    things: "shortcuts", range: Configuration.listLimitRange,
                    default: Configuration.defaultListLimit)
            ) { first, _ in first }),
        annotations: readOnly, effect: .read, on: "shortcut")

    static let get = Tool(
        name: getName,
        title: "Full shortcut record",
        description: """
            Reads one shortcut by id. macOS exposes no way to read the actions inside a shortcut.

            Returns the record as JSON, in a window of \(Configuration.defaultMaxCharacters) characters: id, name and subtitle (whole), folder (id and name, or null), color, acceptsInput and actionCount.
            """,
        inputSchema: object(
            properties: [
                "id": shortcutID,
                "character_offset": integer(
                    "Number of characters of the record to skip; the result names the offset of the rest.",
                    minimum: Configuration.characterOffsetRange.lowerBound,
                    maximum: Configuration.characterOffsetRange.upperBound, default: 0),
                "max_characters": integer(
                    "Most characters of the record to return. A value outside the range is moved to the nearest and the result says so.",
                    minimum: Configuration.maxCharactersRange.lowerBound,
                    maximum: Configuration.maxCharactersRange.upperBound,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "shortcut")

    static let listFolders = Tool(
        name: listFoldersName,
        title: "List folders",
        description: """
            Lists the folders of the Shortcuts library. The search is done by Shortcuts Events.

            Returns folders, \(Configuration.defaultFolderLimit) to a page (at most \(Configuration.folderLimitRange.upperBound)), in the order Shortcuts Events keeps them, each with id and name.
            """,
        inputSchema: object(
            properties: [
                "query": string("Optional text that the folder's name contains.")
            ].merging(
                pageArguments(
                    things: "folders", range: Configuration.folderLimitRange,
                    default: Configuration.defaultFolderLimit)
            ) { first, _ in first }),
        annotations: readOnly, effect: .read, on: "folder")

    static let run = Tool(
        name: runName,
        title: "Run a shortcut",
        description: """
            Runs one shortcut through Shortcuts Events, in the background and without opening the Shortcuts app. This server cannot know what a shortcut does and cannot undo it: a shortcut is a program the owner wrote, which may send messages, change files or control devices. The call stops waiting after \(Configuration.runTimeoutSeconds) seconds, which does not stop the shortcut, and what happens to a shortcut that waits for someone to tap something was not observed: it runs with no interface. The input and the output are not logged.

            Returns a first line that names the shortcut that ran (its name and id), then what the shortcut output: text as it is, a number, a boolean, a date, a file path, a list or a record as JSON, up to \(Configuration.resultLimit) characters, and the rest cannot be read again because asking again runs the shortcut again.

            Refuses a call without confirm=true, a call whose expected_name differs from the shortcut's present name, and an input longer than \(Configuration.inputLimit) characters, which is never cut.
            """,
        inputSchema: object(
            properties: [
                "id": shortcutID,
                "expected_name": expectedShortcutName,
                "input": string(
                    "Optional text passed to the shortcut as its input, at most \(Configuration.inputLimit) characters. Only text: a file or an image cannot be sent from here. A shortcut that takes no input ignores it.",
                    maxLength: Configuration.inputLimit),
                "confirm": confirm("run this shortcut"),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .run, on: "shortcut")

    static let move = Tool(
        name: moveName,
        title: "Move a shortcut to a folder",
        description: """
            Sets the folder of one shortcut, then reads it back and fails if it is not there. There is no argument for the top level: a shortcut that is at the top level cannot be returned there from here once it is moved, though it can be moved to another folder.

            Returns done (a sentence naming the shortcut, the folder it left, or the top level, and the folder it entered) and result: the shortcut as it is after the move, with id, name, subtitle, folder (id and name), color, acceptsInput and actionCount.

            Refuses a call whose expected_name differs from the shortcut's present name, and a shortcut or a folder that does not exist.
            """,
        inputSchema: object(
            properties: [
                "id": shortcutID, "expected_name": expectedShortcutName,
                "folder": string("The id of the destination folder, as shortcuts_list_folders gives it in the field id."),
            ], required: ["id", "expected_name", "folder"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "shortcut",
        unconfirmedBecause:
            "Moving a shortcut into a folder is an ordinary edit of the library that can be undone by moving it again, except back to the top level, which the description says; expected_name names the shortcut and the receipt names the folder it left and the one it entered.")

    static let createFolder = Tool(
        name: createFolderName,
        title: "Create a folder",
        description: """
            Makes a new, empty folder through Shortcuts Events and reads it back.

            Returns done (a sentence naming the folder made) and result: the folder's id and name.
            """,
        inputSchema: object(
            properties: ["name": string("The new folder's name.", maxLength: Configuration.folderNameLimit)],
            required: ["name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create, on: "folder")

    static let updateFolder = Tool(
        name: updateFolderName,
        title: "Rename a folder",
        description: """
            Sets the name of one folder, then reads it back and fails if it differs. A shortcut's own name cannot be changed: the dictionary marks it read-only.

            Returns done (a sentence naming the old and the new name) and result: the folder's id and new name.
            """,
        inputSchema: object(
            properties: [
                "id": folderID,
                "name": string("The folder's new name.", maxLength: Configuration.folderNameLimit),
            ],
            required: ["id", "name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "folder")

    static let exportIcon = Tool(
        name: exportIconName,
        title: "Save a shortcut's icon",
        description: """
            Saves the icon of one shortcut as a TIFF file directly in the Downloads folder, named '<shortcut name> icon.tiff'. In the name, / : \\ and control characters become -, leading dots and surrounding white space are dropped, and it is cut to \(IconExport.widestFileName) characters and \(IconExport.widestFileBytes) bytes; a name left empty becomes 'shortcut'. A file that exists is never overwritten: a number is added ('<name> icon 2.tiff'), up to \(IconExport.attempts) tries.

            Returns done (a sentence naming the shortcut) and result: path (the file written), bytes (its size) and format (TIFF).
            """,
        inputSchema: object(properties: ["id": shortcutID], required: ["id"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create, on: "icon file")

    static let delete = Tool(
        name: deleteName,
        title: "Delete a shortcut",
        description: """
            Deletes one shortcut through Shortcuts Events and checks that it is gone. Nothing here can bring it back, and its actions cannot be read first.

            Returns done (a sentence naming the shortcut deleted) and result: the id and name of the shortcut as it was.

            Refuses a call without confirm=true and a call whose expected_name differs from the shortcut's present name.
            """,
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
        description: """
            Deletes one empty folder through Shortcuts Events and checks that it is gone. A folder that still holds shortcuts is refused, with their count. Nothing here can undo it.

            Returns done (a sentence naming the folder deleted) and result: the id and name of the folder as it was.

            Refuses a call without confirm=true, a call whose expected_name differs from the folder's present name and a folder that holds shortcuts.
            """,
        inputSchema: object(
            properties: [
                "id": folderID, "expected_name": expectedFolderName,
                "confirm": confirm("delete this folder"),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .delete, on: "folder")
}

import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot be
/// called, and the name it is listed under is the label on the permission switch in Claude
/// Desktop. Names follow one rule across the owner's servers: the app, then the verb, then
/// the object when it is not the app's own thing, so a write is never spelled like a read.
public enum ToolCatalog {

    /// Names are constants rather than being read back off a `Tool`, because a tool whose
    /// schema depends on the configuration has to be built as a function and its name
    /// would then have nowhere stable to live.
    public static let statusName = "shortcuts_status"
    public static let listName = "shortcuts_list"
    public static let getName = "shortcuts_get"
    public static let runName = "shortcuts_run"

    /// Built from the live configuration so a description never states a limit the running
    /// server does not actually enforce.
    public static func all(_ configuration: Configuration = Configuration()) -> [Tool] {
        [status, list, get, run(configuration)]
    }

    // MARK: Schema helpers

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

    /// `type` is always the single string `"string"`, never `["string", "null"]`. Claude
    /// Desktop's schema sanitiser drops a property outright when its `type` is a union and
    /// hands the model a bare `{}` in its place, which makes the argument unusable. An
    /// optional field is expressed by leaving it out of `required` and nothing else.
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

    private static let referenceHelp = """
        Give either 'name' or 'id', not both. Both come from shortcuts_list; 'id' is the \
        safer one, because a shortcut keeps it when it is renamed.
        """

    private static let nameProperty = string(
        "Exact name of the shortcut, as shortcuts_list shows it. Matched exactly first, "
            + "then ignoring case.")

    private static let idProperty = string(
        "Identifier returned by shortcuts_list. Survives a rename; a name does not.")

    // MARK: Reads

    static let status = Tool(
        name: statusName,
        title: "Shortcuts permission status",
        description: """
            Checks whether this server may control Shortcuts, by asking macOS without \
            sending an Apple event, so it answers even when access is denied. It reads no \
            shortcuts and runs nothing.

            Returns the permission state, and exactly what to enable and where when it is \
            missing.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let list = Tool(
        name: listName,
        title: "List shortcuts",
        description: """
            Lists the whole Shortcuts library: nothing is filtered or withheld. It is the \
            only source of names and ids, and the library changes whenever the owner edits \
            it. Reading it takes up to \(Configuration.scanBudgetSeconds) seconds.

            Returns \(Configuration.defaultListLimit) shortcuts to a page, ordered by name \
            (ignoring case) and then id, each with its folder, whether it takes input, how \
            many actions it has, its subtitle and its id, with the name cut to \
            \(Configuration.nameWidth) characters, the folder to \(Configuration.folderWidth) \
            and the subtitle to \(Configuration.subtitleWidth). The folders on the page are \
            named in the header.

            Refuses with an error, not with a shorter list, when the library was not read in \
            that time.
            """,
        inputSchema: object(properties: [
            "query": string(
                "Optional text to match against the name and subtitle, ignoring case."),
            "folder": string(
                "Optional folder name. Only shortcuts in that folder are returned."),
            "limit": integer(
                "Maximum number of shortcuts to return. A value outside the range is moved to the nearest and the result says so.",
                minimum: Configuration.listLimitRange.lowerBound,
                maximum: Configuration.listLimitRange.upperBound,
                default: Configuration.defaultListLimit),
            "offset": integer(
                "Number of matching shortcuts to skip; the result names the offset of the next page.",
                minimum: Configuration.offsetRange.lowerBound,
                maximum: Configuration.offsetRange.upperBound, default: 0),
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let get = Tool(
        name: getName,
        title: "Full shortcut record",
        description: """
            Reads what is stored about one shortcut. macOS exposes no way to read the \
            actions inside a shortcut, so what the shortcut does cannot be shown.

            \(referenceHelp)

            Returns its name, id, subtitle, folder, whether it accepts input and how many \
            actions it has, in a window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(properties: [
            "name": nameProperty,
            "id": idProperty,
            "character_offset": integer(
                "Number of characters of the record to skip; the result names the offset of the rest.",
                minimum: Configuration.characterOffsetRange.lowerBound,
                maximum: Configuration.characterOffsetRange.upperBound, default: 0),
            "max_characters": integer(
                "Most characters of the record to return. A value outside the range is moved to the nearest and the result says so.",
                minimum: Configuration.maxCharactersRange.lowerBound,
                maximum: Configuration.maxCharactersRange.upperBound,
                default: Configuration.defaultMaxCharacters),
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    // MARK: The one tool that acts

    static func run(_ configuration: Configuration) -> Tool {
        Tool(
            name: runName,
            title: "Run a shortcut",
            description: """
                Runs one shortcut through Shortcuts Events, in the background and without \
                opening the Shortcuts app. This server cannot know what a shortcut does and \
                cannot undo it: a shortcut is a program the owner wrote, which may send \
                messages, change files or control devices. Any shortcut of the library can \
                be run; this tool's own permission switch in Claude Desktop is the only \
                boundary. The call stops waiting after \(configuration.timeoutSeconds) \
                seconds, which does not stop the shortcut, and a shortcut that waits for \
                someone to tap something never finishes, because it runs with no interface.

                \(referenceHelp)

                Returns the first \(configuration.resultLimit) characters of what the \
                shortcut output; the rest cannot be read again, because a second call would \
                run the shortcut a second time. An image or a file is reported as produced, \
                without its contents.
                """,
            inputSchema: object(properties: [
                "name": nameProperty,
                "id": idProperty,
                "input": string(
                    """
                    Optional text passed to the shortcut as its input, at most \
                    \(Configuration.inputLimit) characters; longer input is refused and \
                    nothing is run, never cut. Only text: a file or an image cannot be \
                    sent from here. A shortcut that takes no input ignores it.
                    """, maxLength: Configuration.inputLimit),
            ]),
            annotations: .init(
                readOnlyHint: false,
                // Honest rather than reassuring. The server has no way to tell a shortcut
                // that turns on a lamp from one that empties a folder.
                destructiveHint: true,
                idempotentHint: false,
                // A shortcut can reach anything on the machine and anything off it.
                openWorldHint: true)
        )
    }
}

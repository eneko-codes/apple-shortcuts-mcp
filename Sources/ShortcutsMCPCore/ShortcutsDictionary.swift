import Foundation

public struct PropertyTerm: Sendable {
    public let name: String
    public let code: Code
    public let sdefType: String
    public let writable: Bool

    init(_ name: String, _ code: Code, _ sdefType: String, writable: Bool = false) {
        self.name = name
        self.code = code
        self.sdefType = sdefType
        self.writable = writable
    }
}

public struct CommandTerm: Sendable {
    public let name: String
    public let eventClass: Code
    public let eventID: Code
    public let parameters: [String: Code]

    init(_ name: String, _ eventClass: Code, _ eventID: Code, parameters: [String: Code] = [:]) {
        self.name = name
        self.eventClass = eventClass
        self.eventID = eventID
        self.parameters = parameters
    }

    public func parameter(_ parameterName: String) -> Code {
        guard let code = parameters[parameterName] else {
            preconditionFailure("the command '\(name)' has no parameter '\(parameterName)'")
        }
        return code
    }

    public func event(
        direct: EventValue? = nil, _ fields: [(String, EventValue)] = [], subject: Specifier? = nil
    ) -> ScriptEvent {
        ScriptEvent(
            eventClass, eventID, direct: direct, fields.map { RecordField(parameter($0.0), $0.1) }, subject: subject)
    }
}

public enum ShortcutsTerms {

    static let application = Code("capp")
    static let shortcut = Code("srct")
    static let folder = Code("fldr")

    static let classes: [(name: String, code: Code)] = [("shortcut", shortcut), ("folder", folder)]

    static let name = PropertyTerm("name", "pnam", "text")
    static let subtitle = PropertyTerm("subtitle", "subt", "text")
    static let identifier = PropertyTerm("id", "ID  ", "text")
    static let color = PropertyTerm("color", "colr", "RGB color")
    static let icon = PropertyTerm("icon", "sico", "TIFF image")
    static let acceptsInput = PropertyTerm("accepts input", "anpt", "boolean")
    static let actionCount = PropertyTerm("action count", "acnt", "integer")
    static let shortcutFolder = PropertyTerm("folder", "fldr", "folder", writable: true)
    static let folderName = PropertyTerm("name", "pnam", "text", writable: true)
    static let folderIdentifier = PropertyTerm("id", "ID  ", "text")

    static let shortcutProperties = [name, subtitle, identifier, shortcutFolder, color, icon, acceptsInput, actionCount]
    static let folderProperties = [folderName, folderIdentifier]

    static let propertyTerms: [(owner: String, terms: [PropertyTerm])] = [
        ("shortcut", shortcutProperties), ("folder", folderProperties),
    ]

    static let elementTerms: [(owner: String, element: String)] = [
        ("application", "shortcut"), ("application", "folder"), ("folder", "shortcut"),
    ]

    enum Commands {
        static let get = CommandTerm("get", "core", "getd")
        static let set = CommandTerm("set", "core", "setd", parameters: ["to": "data"])
        static let exists = CommandTerm("exists", "core", "doex")
        static let delete = CommandTerm("delete", "core", "delo")
        static let make = CommandTerm(
            "make", "core", "crel", parameters: ["new": "kocl", "with properties": "prdt"])
        static let run = CommandTerm("run", "srct", "run ", parameters: ["with input": "inpt"])

        static let all = [get, set, exists, delete, make, run]
        static let declared = [exists, delete, make, run]
    }

    static let readGroup = "com.apple.shortcuts.run"
    static let organizeGroup = "com.apple.shortcuts.organize"
}

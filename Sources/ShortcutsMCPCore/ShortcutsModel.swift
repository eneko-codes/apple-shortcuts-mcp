import Foundation

public struct ColorComponents: Sendable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct FolderRecord: Sendable, Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct ShortcutRecord: Sendable, Equatable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let folder: FolderRecord?
    public let color: ColorComponents?
    public let acceptsInput: Bool
    public let actionCount: Int

    public init(
        id: String, name: String, subtitle: String? = nil, folder: FolderRecord? = nil,
        color: ColorComponents? = nil, acceptsInput: Bool = false, actionCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.folder = folder
        self.color = color
        self.acceptsInput = acceptsInput
        self.actionCount = actionCount
    }
}

public struct ShortcutPage: Sendable, Equatable {
    public let total: Int
    public let shortcuts: [ShortcutRecord]

    public init(total: Int, shortcuts: [ShortcutRecord]) {
        self.total = total
        self.shortcuts = shortcuts
    }
}

public struct FolderPage: Sendable, Equatable {
    public let total: Int
    public let folders: [FolderRecord]

    public init(total: Int, folders: [FolderRecord]) {
        self.total = total
        self.folders = folders
    }
}

public struct ShortcutField: Sendable, Equatable {
    public let key: String
    public let value: ShortcutOutput

    public init(key: String, value: ShortcutOutput) {
        self.key = key
        self.value = value
    }
}

public indirect enum ShortcutOutput: Sendable, Equatable {
    case nothing
    case text(String)
    case integer(Int)
    case real(Double)
    case boolean(Bool)
    case date(Date)
    case file(String)
    case list([ShortcutOutput])
    case record([ShortcutField])
    case unshowable(String)
}

public struct ShortcutRun: Sendable, Equatable {
    public let output: ShortcutOutput

    public init(output: ShortcutOutput) {
        self.output = output
    }
}

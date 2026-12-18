import Foundation

public enum Configuration {
    public static let resultLimit = ToolStandard.longestResult - 1_000
    public static let runTimeoutSeconds = 150

    public static let listLimitRange = 1...50
    public static let defaultListLimit = 25
    public static let folderLimitRange = 1...100
    public static let defaultFolderLimit = 50
    public static let offsetRange = 0...10_000

    public static let folderNameLimit = 200
    public static let nameWidth = 80
    public static let folderWidth = 40
    public static let subtitleWidth = 120

    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage
    public static let characterOffsetRange = 0...10_000_000

    public static let inputLimit = ToolStandard.longestResult

    public static let eventBudgetSeconds = 60
    public static let callDeadline = Duration.seconds(195)
}

import Foundation

public struct IconExport: Sendable {
    public static let widestFileName = 100
    public static let widestFileBytes = 200
    static let attempts = 1_000

    public let folders: ChosenFolders

    public init(folders: ChosenFolders = .shared) {
        self.folders = folders
    }

    func destination() throws -> URL {
        guard let directory = folders.destination else { throw ToolError.noFolderChosen }
        return directory
    }

    static func stem(for shortcutName: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let cleaned = shortcutName.unicodeScalars
            .map { forbidden.contains($0) ? "-" : String($0) }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutLeadingDots = String(cleaned.drop { $0 == "." })
        var bounded = String(withoutLeadingDots.prefix(widestFileName))
        while bounded.utf8.count > widestFileBytes { bounded.removeLast() }
        return bounded.isEmpty ? "shortcut" : bounded
    }

    func write(_ data: Data, forShortcutNamed name: String, in directory: URL) throws -> URL {
        let stem = Self.stem(for: name)
        for attempt in 1...Self.attempts {
            let suffix = attempt == 1 ? "" : " \(attempt)"
            let url = directory.appendingPathComponent("\(stem) icon\(suffix).tiff")
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 {
                let code = errno
                if code == EEXIST { continue }
                if code == EPERM {
                    throw ToolError.folderRefused(folders.refusal(path: url.path, prefix: ToolCatalog.prefix))
                }
                throw ToolError.iconNotExported(reason: String(cString: strerror(code)))
            }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: data)
                try handle.close()
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw ToolError.iconNotExported(reason: error.localizedDescription)
            }
            return url
        }
        throw ToolError.iconNotExported(reason: "no free file name was found")
    }
}

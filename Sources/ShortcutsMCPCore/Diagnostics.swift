import Foundation

public enum Diagnostics {

    static func started(version: String) {
        emit("info", "started version=\(version)")
    }

    static func toolSucceeded(_ name: String, since start: ContinuousClock.Instant) {
        emit("info", toolEvent(name, error: nil, milliseconds: milliseconds(since: start)))
    }

    static func toolFailed(_ name: String, error: Error, since start: ContinuousClock.Instant) {
        emit("error", toolEvent(name, error: error, milliseconds: milliseconds(since: start)))
    }

    static func toolEvent(_ name: String, error: Error?, milliseconds: Int) -> String {
        let outcome = error.map { "failed error=\(kind(of: $0))" } ?? "ok"
        return "tool=\(toolName(name)) \(outcome) ms=\(milliseconds)"
    }

    static func toolName(_ raw: String) -> String {
        let isIdentifier =
            !raw.isEmpty && raw.utf8.count <= 64
            && raw.unicodeScalars.allSatisfy {
                ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57)
                    || $0 == "_"
            }
        return isIdentifier ? raw : "invalid"
    }

    static func kind(of error: Error) -> String {
        if Mirror(reflecting: error).displayStyle == .enum {
            return "\(type(of: error)).\(String(describing: error).prefix { $0 != "(" })"
        }
        let bridged = error as NSError
        return "\(bridged.domain)#\(bridged.code)"
    }

    static func line(
        _ level: String, _ event: String, at date: Date = Date(),
        processID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> String {
        "\(date.formatted(.iso8601)) \(level) \(ProcessInfo.processInfo.processName)[\(processID)] \(event)\n"
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = (ContinuousClock.now - start).components
        return Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
    }

    private static func emit(_ level: String, _ event: String) {
        try? FileHandle.standardError.write(contentsOf: Data(line(level, event).utf8))
    }
}

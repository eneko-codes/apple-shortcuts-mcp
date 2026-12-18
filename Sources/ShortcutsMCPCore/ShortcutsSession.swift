import Foundation
import Synchronization

struct PropertyReadFailure: Error, Equatable {
    let property: String
    let failure: EventFailure
}

final class ShortcutsSession: Sendable {
    let connection: any ShortcutsConnection
    let deadline: ContinuousClock.Instant
    private let sentMost = Mutex<ToolError.Sent>(.nothing)

    var sent: ToolError.Sent { sentMost.withLock { $0 } }

    init(connection: any ShortcutsConnection, budget: Duration) {
        self.connection = connection
        self.deadline = ContinuousClock.now + budget
    }

    @discardableResult
    func send(_ event: ScriptEvent) async throws -> EventValue {
        let remaining = deadline - ContinuousClock.now
        guard remaining > .zero else { throw EventFailure(number: EventFailure.timedOut, message: nil) }
        let kind = Self.sent(by: event)
        sentMost.withLock { if kind != .nothing { $0 = kind == .run || $0 == .run ? .run : .change } }
        return try await connection.send(event, timeout: remaining)
    }

    static func sent(by event: ScriptEvent) -> ToolError.Sent {
        let code = event.eventClass.description + event.eventID.description
        if code == "coregetd" || code == "coredoex" { return .nothing }
        return event.eventClass == ShortcutsTerms.Commands.run.eventClass ? .run : .change
    }

    func get(_ target: Specifier) async throws -> EventValue {
        try await send(ShortcutsTerms.Commands.get.event(direct: .specifier(target)))
    }

    func read(_ term: PropertyTerm, of target: Specifier) async throws -> EventValue {
        do {
            return try await get(target.property(term.code))
        } catch let failure as EventFailure {
            throw PropertyReadFailure(property: term.name, failure: failure)
        }
    }

    func set(_ term: PropertyTerm, of target: Specifier, to value: EventValue) async throws {
        try await send(
            ShortcutsTerms.Commands.set.event(direct: .specifier(target.property(term.code)), [("to", value)]))
    }

    func exists(_ target: Specifier) async throws -> Bool {
        do {
            let reply = try await send(ShortcutsTerms.Commands.exists.event(direct: .specifier(target)))
            return reply.booleanValue ?? false
        } catch let failure as EventFailure where failure.number == EventFailure.noSuchObject {
            return false
        }
    }

    func delete(_ target: Specifier) async throws {
        try await send(ShortcutsTerms.Commands.delete.event(direct: .specifier(target)))
    }

    func identifiers(of elements: Specifier, term: PropertyTerm) async throws -> [String] {
        let reply: EventValue
        do {
            reply = try await read(term, of: elements)
        } catch let failed as PropertyReadFailure where failed.failure.number == EventFailure.noSuchObject {
            return []
        }
        let items: [EventValue]
        switch reply {
        case .missing: items = []
        case .list(let list): items = list
        default: items = [reply]
        }
        return try items.map { try Self.text($0, term: term) }
    }

    func column(_ term: PropertyTerm, of elements: Specifier, count: Int) async throws -> [EventValue] {
        let reply = try await read(term, of: elements)
        let items: [EventValue]
        switch reply {
        case .list(let list) where count != 1 || list.count == 1: items = list
        default: items = [reply]
        }
        return try Self.checked(items, term, count)
    }

    private static func checked(_ items: [EventValue], _ term: PropertyTerm, _ count: Int) throws -> [EventValue] {
        guard items.count == count else {
            throw ToolError.storeFailure(
                "Shortcuts Events answered '\(term.name)' for \(items.count) objects where \(count) were asked.")
        }
        return items
    }

    static func unexpected(_ term: PropertyTerm, _ value: EventValue) -> ToolError {
        .storeFailure(
            "Shortcuts Events answered '\(term.name)' with \(value.typeName) where \(term.sdefType) was expected.")
    }

    static func text(_ value: EventValue, term: PropertyTerm) throws -> String {
        switch value {
        case .text(let text): return text
        case .missing: return ""
        default: throw unexpected(term, value)
        }
    }

    static func boolean(_ value: EventValue, term: PropertyTerm) throws -> Bool {
        switch value {
        case .boolean(let flag): return flag
        case .missing: return false
        default: throw unexpected(term, value)
        }
    }

    static func integer(_ value: EventValue, term: PropertyTerm) throws -> Int {
        switch value {
        case .missing: return 0
        default:
            guard let number = value.integerValue else { throw unexpected(term, value) }
            return number
        }
    }
}

extension EventValue {
    var typeName: String {
        switch self {
        case .missing: return "a missing value"
        case .boolean: return "a boolean"
        case .integer: return "an integer"
        case .real: return "a real number"
        case .text: return "text"
        case .date: return "a date"
        case .file: return "a file"
        case .type: return "a type"
        case .enumerated: return "an enumerator"
        case .list: return "a list"
        case .record: return "a record"
        case .specifier: return "an object"
        case .insertion: return "a location"
        case .data(let code, let bytes): return "\(bytes.count) bytes of type '\(code)'"
        }
    }
}

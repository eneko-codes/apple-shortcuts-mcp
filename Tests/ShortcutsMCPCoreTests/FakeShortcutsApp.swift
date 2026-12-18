import Foundation
import Synchronization

@testable import ShortcutsMCPCore

final class FakeShortcutsApp: ShortcutsConnection, @unchecked Sendable {

    struct Shortcut: Equatable {
        var id: String
        var name: String
        var subtitle: String?
        var folder: String?
        var color: [Int]?
        var acceptsInput = false
        var actionCount = 3
        var icon = Data([0x4D, 0x4D, 0x00, 0x2A])
    }

    struct Folder: Equatable {
        var id: String
        var name: String
    }

    struct Library: Equatable {
        var shortcuts: [Shortcut]
        var folders: [Folder]
    }

    enum EmptyAnswer {
        case emptyList
        case missingValue
        case noSuchObject
    }

    enum Object: Equatable {
        case shortcut(String)
        case folder(String)
    }

    struct Selection {
        var objects: [Object]
        var plural: Bool
    }

    struct State {
        var actual: Library
        var visible: Library
        var staleEvents = 0
        var staleAfterWrite = 0
        var events: [ScriptEvent] = []
        var timeouts: [Duration] = []
        var runs: [(id: String, input: String?)] = []
        var failures: [Code: EventFailure] = [:]
        var eventFailures: [String: EventFailure] = [:]
        var overrides: [Code: EventValue] = [:]
        var emptyAnswer = EmptyAnswer.emptyList
        var runOutcome: Result<EventValue, EventFailure> = .success(.text("fixture output"))
        var ignoreWrites = false
        var created = 0
        var availability = ShortcutsAvailability.ready
    }

    private let state: Mutex<State>

    init(library: Library = FakeShortcutsApp.invented) {
        state = Mutex(State(actual: library, visible: library))
    }

    static let invented = Library(
        shortcuts: [
            Shortcut(id: "sc-lights", name: "Invented Lights", subtitle: "Living room", folder: "fo-home", color: [65535, 32768, 0], actionCount: 2),
            Shortcut(id: "sc-weather", name: "Invented Weather", subtitle: nil, folder: "fo-home", acceptsInput: true, actionCount: 7),
            Shortcut(id: "sc-archive", name: "Archive Invented", subtitle: nil, folder: nil, actionCount: 12),
            Shortcut(id: "sc-report", name: "Daily Invented Report", subtitle: "Weekdays", folder: "fo-work", color: [0, 0, 65535], actionCount: 9),
        ],
        folders: [Folder(id: "fo-home", name: "Home"), Folder(id: "fo-work", name: "Work"), Folder(id: "fo-empty", name: "Empty")])

    var events: [ScriptEvent] { state.withLock { $0.events } }
    var timeouts: [Duration] { state.withLock { $0.timeouts } }
    var runs: [(id: String, input: String?)] { state.withLock { $0.runs } }
    var library: Library { state.withLock { $0.actual } }

    func configure(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    func availability() -> ShortcutsAvailability { state.withLock { $0.availability } }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        try state.withLock { state in
            state.events.append(event)
            state.timeouts.append(timeout)
            let reading = state.staleEvents > 0
            if reading {
                state.staleEvents -= 1
                if state.staleEvents == 0 { state.visible = state.actual }
            }
            return try Self.handle(event, &state)
        }
    }

    static func containsRange(_ specifier: Specifier) -> Bool {
        switch specifier {
        case .application: return false
        case .property(_, let container): return containsRange(container)
        case .element(_, let selector, let container):
            if case .range = selector { return true }
            return containsRange(container)
        }
    }

    static func values(of event: ScriptEvent) -> [EventValue] {
        (event.directObject.map { [$0] } ?? []) + event.parameters.map(\.value)
    }

    static func handle(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        for value in values(of: event) {
            if case .specifier(let specifier) = value, containsRange(specifier) {
                throw EventFailure(number: -1708, message: nil)
            }
        }
        if let failure = state.eventFailures[event.eventClass.description + event.eventID.description] { throw failure }
        let reading = state.visible
        switch (event.eventClass.description, event.eventID.description) {
        case ("core", "getd"):
            guard case .specifier(let specifier)? = event.directObject else { throw EventFailure(number: -1708, message: nil) }
            return try read(specifier, in: reading, state)
        case ("core", "doex"):
            guard case .specifier(let specifier)? = event.directObject else { throw EventFailure(number: -1708, message: nil) }
            do {
                return .boolean(!(try select(specifier, in: reading, state)).objects.isEmpty)
            } catch let failure as EventFailure where failure.number == -1728 {
                return .boolean(false)
            }
        case ("core", "setd"):
            guard case .specifier(.property(let code, let container))? = event.directObject,
                let value = event.parameters.first?.value
            else { throw EventFailure(number: -1708, message: nil) }
            let target = try select(container, in: state.actual, state)
            let apply = !state.ignoreWrites
            for object in target.objects where apply {
                switch (object, code.description) {
                case (.shortcut(let id), "fldr"):
                    guard case .specifier(let folder) = value, let folderID = identifier(of: folder) else {
                        throw EventFailure(number: -1708, message: nil)
                    }
                    guard state.actual.folders.contains(where: { $0.id == folderID }) else {
                        throw EventFailure(number: -1728, message: nil)
                    }
                    state.actual.shortcuts = state.actual.shortcuts.map { var copy = $0; if copy.id == id { copy.folder = folderID }; return copy }
                case (.folder(let id), "pnam"):
                    state.actual.folders = state.actual.folders.map { var copy = $0; if copy.id == id { copy.name = value.textValue ?? "" }; return copy }
                default:
                    throw EventFailure(number: -10003, message: "Access not allowed")
                }
            }
            afterWrite(&state)
            return .missing
        case ("core", "delo"):
            guard case .specifier(let specifier)? = event.directObject else { throw EventFailure(number: -1708, message: nil) }
            let target = try select(specifier, in: state.actual, state)
            guard !state.ignoreWrites else { return .missing }
            for object in target.objects {
                switch object {
                case .shortcut(let id): state.actual.shortcuts.removeAll { $0.id == id }
                case .folder(let id):
                    state.actual.folders.removeAll { $0.id == id }
                    state.actual.shortcuts = state.actual.shortcuts.map { var copy = $0; if copy.folder == id { copy.folder = nil }; return copy }
                }
            }
            afterWrite(&state)
            return .missing
        case ("core", "crel"):
            guard event.parameter("kocl") == .type(ShortcutsTerms.folder), event.subject == .application,
                case .record(let fields)? = event.parameter("prdt"), let name = fields.first?.value.textValue
            else { throw EventFailure(number: -10000, message: "Apple event handler failed") }
            guard !state.ignoreWrites else { return .missing }
            state.created += 1
            let folder = Folder(id: "fo-new-\(state.created)", name: name)
            state.actual.folders.append(folder)
            afterWrite(&state)
            return .specifier(.application.identified(ShortcutsTerms.folder, .text(folder.id)))
        case ("srct", "run "):
            guard case .specifier(let specifier)? = event.directObject,
                case .shortcut(let id)? = try select(specifier, in: state.actual, state).objects.first
            else { throw EventFailure(number: -1728, message: nil) }
            state.runs.append((id, event.parameter("inpt")?.textValue))
            return try state.runOutcome.get()
        default:
            throw EventFailure(number: -1708, message: nil)
        }
    }

    static func identifier(of specifier: Specifier) -> String? {
        if case .element(_, .identifier(.text(let id)), _) = specifier { return id }
        return nil
    }

    static func select(_ specifier: Specifier, in library: Library, _ state: State) throws -> Selection {
        guard case .element(let kind, let selector, let container) = specifier else {
            throw EventFailure(number: -1708, message: nil)
        }
        var candidates: [Object]
        if container == .application {
            candidates = kind == ShortcutsTerms.shortcut
                ? library.shortcuts.map { .shortcut($0.id) } : library.folders.map { .folder($0.id) }
        } else {
            let owner = try select(container, in: library, state)
            guard case .folder(let folderID)? = owner.objects.first, kind == ShortcutsTerms.shortcut else {
                throw EventFailure(number: -1708, message: nil)
            }
            candidates = library.shortcuts.filter { $0.folder == folderID }.map { .shortcut($0.id) }
        }
        switch selector {
        case .all:
            return Selection(objects: candidates, plural: true)
        case .identifier(.text(let id)):
            let found = candidates.filter { $0 == .shortcut(id) || $0 == .folder(id) }
            guard !found.isEmpty else { throw EventFailure(number: -1728, message: nil) }
            return Selection(objects: found, plural: false)
        case .test(let test):
            return Selection(objects: try candidates.filter { try matches($0, test, library) }, plural: true)
        case .index(let position):
            guard candidates.indices.contains(position - 1) else { throw EventFailure(number: -1728, message: nil) }
            return Selection(objects: [candidates[position - 1]], plural: false)
        default:
            throw EventFailure(number: -1708, message: nil)
        }
    }

    static func matches(_ object: Object, _ test: Test, _ library: Library) throws -> Bool {
        switch test {
        case .allOf(let terms): return try terms.allSatisfy { try matches(object, $0, library) }
        case .anyOf(let terms): return try terms.contains { try matches(object, $0, library) }
        case .compare(let compared, let comparison, let value):
            guard case .text(let wanted) = value, case .text(let actual) = try property(compared, of: object, library) else {
                throw EventFailure(number: -1708, message: nil)
            }
            switch comparison {
            case .equals: return actual == wanted
            case .contains: return actual.localizedCaseInsensitiveContains(wanted)
            default: throw EventFailure(number: -1708, message: nil)
            }
        }
    }

    static func property(_ code: Code, of object: Object, _ library: Library) throws -> EventValue {
        switch object {
        case .folder(let id):
            guard let folder = library.folders.first(where: { $0.id == id }) else { throw EventFailure(number: -1728, message: nil) }
            switch code.description {
            case "pnam": return .text(folder.name)
            case "ID  ": return .text(folder.id)
            default: throw EventFailure(number: -1708, message: nil)
            }
        case .shortcut(let id):
            guard let shortcut = library.shortcuts.first(where: { $0.id == id }) else { throw EventFailure(number: -1728, message: nil) }
            switch code.description {
            case "pnam": return .text(shortcut.name)
            case "ID  ": return .text(shortcut.id)
            case "subt": return shortcut.subtitle.map(EventValue.text) ?? .missing
            case "fldr": return shortcut.folder.map { .specifier(.application.identified(ShortcutsTerms.folder, .text($0))) } ?? .missing
            case "colr": return shortcut.color.map { .list($0.map(EventValue.integer)) } ?? .missing
            case "sico": return .data("TIFF", shortcut.icon)
            case "anpt": return .boolean(shortcut.acceptsInput)
            case "acnt": return .integer(shortcut.actionCount)
            default: throw EventFailure(number: -1708, message: nil)
            }
        }
    }

    static func read(_ specifier: Specifier, in library: Library, _ state: State) throws -> EventValue {
        guard case .property(let code, let container) = specifier else { throw EventFailure(number: -1708, message: nil) }
        if let failure = state.failures[code] { throw failure }
        let selection = try select(container, in: library, state)
        if selection.plural && selection.objects.isEmpty {
            switch state.emptyAnswer {
            case .emptyList: return .list([])
            case .missingValue: return .missing
            case .noSuchObject: throw EventFailure(number: -1728, message: nil)
            }
        }
        let values = try selection.objects.map { object -> EventValue in
            if let forced = state.overrides[code] { return forced }
            return try property(code, of: object, library)
        }
        return selection.plural ? .list(values) : values[0]
    }
}

extension FakeShortcutsApp {
    static func afterWrite(_ state: inout State) {
        if state.staleAfterWrite == 0 {
            state.visible = state.actual
        } else {
            state.staleEvents = state.staleAfterWrite
        }
    }
}

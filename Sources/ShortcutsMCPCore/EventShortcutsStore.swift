import Foundation

public struct EventShortcutsStore: ShortcutsStore {
    let connection: any ShortcutsConnection
    let settleLimit: Duration
    let settlePoll: Duration

    public static let defaultSettleLimit = Duration.seconds(ToolError.settleSeconds)
    public static let defaultSettlePoll = Duration.milliseconds(100)

    public init(
        connection: any ShortcutsConnection = SystemShortcutsConnection(),
        settleLimit: Duration = EventShortcutsStore.defaultSettleLimit,
        settlePoll: Duration = EventShortcutsStore.defaultSettlePoll
    ) {
        self.connection = connection
        self.settleLimit = settleLimit
        self.settlePoll = settlePoll
    }

    public func availability() -> ShortcutsAvailability {
        connection.availability()
    }

    enum Subject: Equatable {
        case shortcut(String)
        case folder(String)
        case library
    }

    static func shortcutSpecifier(_ id: String) -> Specifier {
        .application.identified(ShortcutsTerms.shortcut, .text(id))
    }

    static func folderSpecifier(_ id: String) -> Specifier {
        .application.identified(ShortcutsTerms.folder, .text(id))
    }

    func perform<Result>(
        _ subject: Subject, seconds: Int,
        _ body: (ShortcutsSession) async throws -> Result
    ) async throws -> Result {
        let state = availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
        let session = ShortcutsSession(connection: connection, budget: .seconds(seconds))
        do {
            return try await body(session)
        } catch let failed as PropertyReadFailure {
            throw Self.translated(failed.failure, property: failed.property, subject, session.sent, seconds)
        } catch let failure as EventFailure {
            throw Self.translated(failure, property: nil, subject, session.sent, seconds)
        }
    }

    static func translated(
        _ failure: EventFailure, property: String?, _ subject: Subject, _ sent: ToolError.Sent, _ seconds: Int
    ) -> ToolError {
        switch failure.number {
        case EventFailure.timedOut:
            switch sent {
            case .nothing: return .readNotFinished(seconds: seconds)
            case .change: return .writeUnconfirmed(seconds: seconds)
            case .run: return .timedOut(seconds: seconds)
            }
        case EventFailure.permissionRefused:
            return .notAvailable(.automationDenied)
        case EventFailure.consentRequired:
            return .notAvailable(.consentNotGranted)
        case EventFailure.noSuchObject:
            switch subject {
            case .shortcut(let identifier): return .notFound(kind: .shortcut, id: identifier)
            case .folder(let identifier): return .notFound(kind: .folder, id: identifier)
            case .library: break
            }
        case EventFailure.scriptFailed where sent == .run:
            let detail = failure.message.flatMap { $0.isEmpty ? nil : $0 } ?? "The shortcut stopped with an error."
            return .shortcutFailed(detail: detail)
        default: break
        }
        if let property {
            return .readFailed(property: property, number: failure.number, detail: failure.message, sent: sent)
        }
        return .eventFailed(number: failure.number, detail: failure.message, sent: sent)
    }

    func settled(_ condition: () async throws -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + settleLimit
        while true {
            if try await condition() { return true }
            if clock.now >= deadline { return false }
            try await Task.sleep(for: settlePoll)
        }
    }

    static func anyIdentifier(_ identifiers: [String]) -> Test {
        let terms = identifiers.map { Test.equals(property: ShortcutsTerms.identifier.code, value: .text($0)) }
        return terms.count == 1 ? terms[0] : .anyOf(terms)
    }

    static func nameContains(_ query: String) -> Test {
        .compare(property: ShortcutsTerms.name.code, comparison: .contains, value: .text(query))
    }

    func folderRecord(of value: EventValue, in session: ShortcutsSession) async throws -> FolderRecord? {
        switch value {
        case .missing: return nil
        case .specifier(let folder):
            let name = try await session.read(ShortcutsTerms.folderName, of: folder)
            let identifier = try await session.read(ShortcutsTerms.folderIdentifier, of: folder)
            return FolderRecord(
                id: try ShortcutsSession.text(identifier, term: ShortcutsTerms.folderIdentifier),
                name: try ShortcutsSession.text(name, term: ShortcutsTerms.folderName))
        default:
            throw ShortcutsSession.unexpected(ShortcutsTerms.shortcutFolder, value)
        }
    }

    static func color(of value: EventValue) throws -> ColorComponents? {
        switch value {
        case .missing: return nil
        case .list(let channels):
            let numbers = channels.compactMap(\.integerValue)
            guard numbers.count == 3, channels.count == 3 else { break }
            let scale = Double(UInt16.max)
            return ColorComponents(
                red: Double(numbers[0]) / scale, green: Double(numbers[1]) / scale, blue: Double(numbers[2]) / scale)
        default: break
        }
        throw ShortcutsSession.unexpected(ShortcutsTerms.color, value)
    }

    func shortcutRecords(
        of elements: Specifier, count: Int, in session: ShortcutsSession
    ) async throws -> [ShortcutRecord] {
        let terms = ShortcutsTerms.self
        let names = try await session.column(terms.name, of: elements, count: count)
        if names.contains(where: \.isMissing) {
            throw PropertyReadFailure(
                property: terms.name.name, failure: EventFailure(number: EventFailure.noSuchObject, message: nil))
        }
        let identifiers = try await session.column(terms.identifier, of: elements, count: count)
        let subtitles = try await session.column(terms.subtitle, of: elements, count: count)
        let acceptsInput = try await session.column(terms.acceptsInput, of: elements, count: count)
        let actionCounts = try await session.column(terms.actionCount, of: elements, count: count)
        let colors = try await session.column(terms.color, of: elements, count: count)
        var folders = [EventValue](repeating: .missing, count: count)
        do {
            folders = try await session.column(terms.shortcutFolder, of: elements, count: count)
        } catch let failed as PropertyReadFailure where failed.failure.number == EventFailure.noSuchObject {
            folders = [EventValue](repeating: .missing, count: count)
        }
        var known: [(specifier: Specifier, folder: FolderRecord?)] = []
        var records: [ShortcutRecord] = []
        for position in 0..<count {
            var folder: FolderRecord?
            if case .specifier(let specifier) = folders[position] {
                if let cached = known.first(where: { $0.specifier == specifier }) {
                    folder = cached.folder
                } else {
                    folder = try await folderRecord(of: folders[position], in: session)
                    known.append((specifier, folder))
                }
            } else {
                folder = try await folderRecord(of: folders[position], in: session)
            }
            let subtitle = try ShortcutsSession.text(subtitles[position], term: terms.subtitle)
            records.append(
                ShortcutRecord(
                    id: try ShortcutsSession.text(identifiers[position], term: terms.identifier),
                    name: try ShortcutsSession.text(names[position], term: terms.name),
                    subtitle: subtitle.isEmpty ? nil : subtitle, folder: folder,
                    color: try Self.color(of: colors[position]),
                    acceptsInput: try ShortcutsSession.boolean(acceptsInput[position], term: terms.acceptsInput),
                    actionCount: try ShortcutsSession.integer(actionCounts[position], term: terms.actionCount)))
        }
        return records
    }

    func requireShortcut(_ target: Specifier, in session: ShortcutsSession) async throws {
        let name = try await session.read(ShortcutsTerms.name, of: target)
        if name.isMissing {
            throw PropertyReadFailure(
                property: ShortcutsTerms.name.name,
                failure: EventFailure(number: EventFailure.noSuchObject, message: nil))
        }
    }

    func requireFolder(_ identifier: String, in session: ShortcutsSession) async throws {
        _ = try await session.read(ShortcutsTerms.folderName, of: Self.folderSpecifier(identifier))
    }

    func shortcutIdentifiers(in session: ShortcutsSession) async throws -> [String] {
        try await session.identifiers(
            of: .application.every(ShortcutsTerms.shortcut), term: ShortcutsTerms.identifier)
    }

    func folderIdentifiers(in session: ShortcutsSession) async throws -> [String] {
        try await session.identifiers(
            of: .application.every(ShortcutsTerms.folder), term: ShortcutsTerms.folderIdentifier)
    }

    public func shortcuts(
        inFolder folderID: String?, matching query: String?, limit: Int, offset: Int,
        timeBudgetSeconds: Int
    ) async throws -> ShortcutPage {
        let subject = folderID.map(Subject.folder) ?? .library
        return try await perform(subject, seconds: timeBudgetSeconds) { session in
            var container = Specifier.application
            if let folderID {
                try await requireFolder(folderID, in: session)
                container = Self.folderSpecifier(folderID)
            }
            let matching =
                query.map { container.whose(ShortcutsTerms.shortcut, Self.nameContains($0)) }
                ?? container.every(ShortcutsTerms.shortcut)
            let identifiers = try await session.identifiers(of: matching, term: ShortcutsTerms.identifier)
            let first = min(max(offset, 0), identifiers.count)
            let last = min(first + max(limit, 0), identifiers.count)
            let page = Array(identifiers[first..<last])
            guard !page.isEmpty else { return ShortcutPage(total: identifiers.count, shortcuts: []) }
            let chosen = Specifier.application.whose(ShortcutsTerms.shortcut, Self.anyIdentifier(page))
            let found = try await shortcutRecords(of: chosen, count: page.count, in: session)
            let byIdentifier = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ordered = page.compactMap { byIdentifier[$0] }
            guard ordered.count == page.count else {
                throw ToolError.storeFailure("The library changed while the page was being read. Read it again.")
            }
            return ShortcutPage(total: identifiers.count, shortcuts: ordered)
        }
    }

    public func shortcut(id: String, timeBudgetSeconds: Int) async throws -> ShortcutRecord {
        try await perform(.shortcut(id), seconds: timeBudgetSeconds) { session in
            try await shortcutRecords(of: Self.shortcutSpecifier(id), count: 1, in: session)[0]
        }
    }

    public func icon(ofShortcut id: String, timeBudgetSeconds: Int) async throws -> Data {
        try await perform(.shortcut(id), seconds: timeBudgetSeconds) { session in
            let target = Self.shortcutSpecifier(id)
            try await requireShortcut(target, in: session)
            let icon = try await session.read(ShortcutsTerms.icon, of: target)
            guard case .data(_, let bytes) = icon, !bytes.isEmpty else {
                if icon.isMissing { throw ToolError.storeFailure("Shortcuts Events returned no icon for that shortcut.") }
                throw ShortcutsSession.unexpected(ShortcutsTerms.icon, icon)
            }
            return bytes
        }
    }

    public func folders(
        matching query: String?, limit: Int, offset: Int, timeBudgetSeconds: Int
    ) async throws -> FolderPage {
        try await perform(.library, seconds: timeBudgetSeconds) { session in
            let matching =
                query.map { Specifier.application.whose(ShortcutsTerms.folder, Self.nameContains($0)) }
                ?? Specifier.application.every(ShortcutsTerms.folder)
            let identifiers = try await session.identifiers(of: matching, term: ShortcutsTerms.folderIdentifier)
            let names = try await session.identifiers(of: matching, term: ShortcutsTerms.folderName)
            guard names.count == identifiers.count else {
                throw ToolError.storeFailure(
                    "Shortcuts Events answered 'name' for \(names.count) folders where \(identifiers.count) were asked.")
            }
            let first = min(max(offset, 0), identifiers.count)
            let last = min(first + max(limit, 0), identifiers.count)
            let rows = (first..<last).map { FolderRecord(id: identifiers[$0], name: names[$0]) }
            return FolderPage(total: identifiers.count, folders: rows)
        }
    }

    public func folder(id: String, timeBudgetSeconds: Int) async throws -> FolderRecord {
        try await perform(.folder(id), seconds: timeBudgetSeconds) { session in
            let found = try await folderRecord(of: .specifier(Self.folderSpecifier(id)), in: session)
            guard let found else { throw ToolError.notFound(kind: .folder, id: id) }
            return found
        }
    }

    public func run(id: String, input: String?, timeoutSeconds: Int) async throws -> ShortcutRun {
        let target = Self.shortcutSpecifier(id)
        try await perform(.shortcut(id), seconds: Configuration.eventBudgetSeconds) { session in
            try await requireShortcut(target, in: session)
        }
        return try await perform(.shortcut(id), seconds: timeoutSeconds) { session in
            let fields = input.map { [("with input", EventValue.text($0))] } ?? []
            let reply = try await session.send(
                ShortcutsTerms.Commands.run.event(direct: .specifier(target), fields))
            return ShortcutRun(output: Self.output(of: reply))
        }
    }

    static func output(of value: EventValue) -> ShortcutOutput {
        switch value {
        case .missing: return .nothing
        case .text(let text): return .text(text)
        case .integer(let number): return .integer(number)
        case .real(let number): return .real(number)
        case .boolean(let flag): return .boolean(flag)
        case .date(let moment): return .date(moment)
        case .file(let path): return .file(path)
        case .list(let items): return .list(items.map(output(of:)))
        case .record(let fields):
            return .record(fields.map { ShortcutField(key: $0.key.description, value: output(of: $0.value)) })
        case .type, .enumerated, .specifier, .insertion, .data: return .unshowable(value.typeName)
        }
    }

    public func move(shortcut id: String, toFolder folderID: String, timeBudgetSeconds: Int)
        async throws -> ShortcutRecord
    {
        try await perform(.folder(folderID), seconds: timeBudgetSeconds) { session in
            try await requireFolder(folderID, in: session)
        }
        return try await perform(.shortcut(id), seconds: timeBudgetSeconds) { session in
            let target = Self.shortcutSpecifier(id)
            try await requireShortcut(target, in: session)
            try await session.set(
                ShortcutsTerms.shortcutFolder, of: target, to: .specifier(Self.folderSpecifier(folderID)))
            let reached = try await settled {
                let current = try await folderOf(target, in: session)
                return current?.id == folderID
            }
            guard reached else {
                throw ToolError.writeNotSettled(detail: "The shortcut was not seen in the folder after the move.")
            }
            return try await shortcutRecords(of: target, count: 1, in: session)[0]
        }
    }

    func folderOf(_ shortcut: Specifier, in session: ShortcutsSession) async throws -> FolderRecord? {
        let value: EventValue
        do {
            value = try await session.read(ShortcutsTerms.shortcutFolder, of: shortcut)
        } catch let failed as PropertyReadFailure where failed.failure.number == EventFailure.noSuchObject {
            return nil
        }
        return try await folderRecord(of: value, in: session)
    }

    public func createFolder(named name: String, timeBudgetSeconds: Int) async throws -> FolderRecord {
        try await perform(.library, seconds: timeBudgetSeconds) { session in
            let before = Set(try await folderIdentifiers(in: session))
            try await session.send(
                ShortcutsTerms.Commands.make.event(
                    [
                        ("new", .type(ShortcutsTerms.folder)),
                        ("with properties", .record([RecordField(ShortcutsTerms.folderName.code, .text(name))])),
                    ], subject: .application))
            var created: FolderRecord?
            let reached = try await settled {
                let added = try await folderIdentifiers(in: session).filter { !before.contains($0) }
                guard added.count == 1 else { return false }
                let found = try await folderRecord(of: .specifier(Self.folderSpecifier(added[0])), in: session)
                created = found
                return found?.name == name
            }
            guard reached, let created else {
                throw ToolError.writeNotSettled(detail: "No single new folder with that name was seen after it was made.")
            }
            return created
        }
    }

    public func renameFolder(id: String, to name: String, timeBudgetSeconds: Int) async throws
        -> FolderRecord
    {
        try await perform(.folder(id), seconds: timeBudgetSeconds) { session in
            let target = Self.folderSpecifier(id)
            try await requireFolder(id, in: session)
            try await session.set(ShortcutsTerms.folderName, of: target, to: .text(name))
            var renamed: FolderRecord?
            let reached = try await settled {
                renamed = try await folderRecord(of: .specifier(target), in: session)
                return renamed?.name == name
            }
            guard reached, let renamed else {
                throw ToolError.writeNotSettled(detail: "The folder was not seen under the new name after the change.")
            }
            return renamed
        }
    }

    public func deleteFolder(id: String, timeBudgetSeconds: Int) async throws {
        try await perform(.folder(id), seconds: timeBudgetSeconds) { session in
            let target = Self.folderSpecifier(id)
            try await requireFolder(id, in: session)
            let inside = try await session.identifiers(
                of: target.every(ShortcutsTerms.shortcut), term: ShortcutsTerms.identifier)
            guard inside.isEmpty else { throw ToolError.folderNotEmpty(count: inside.count) }
            try await session.delete(target)
            let gone = try await settled { try await !session.exists(target) }
            guard gone else {
                throw ToolError.writeNotSettled(detail: "The folder was still seen after it was deleted.")
            }
        }
    }

    public func deleteShortcut(id: String, timeBudgetSeconds: Int) async throws {
        try await perform(.shortcut(id), seconds: timeBudgetSeconds) { session in
            let target = Self.shortcutSpecifier(id)
            try await requireShortcut(target, in: session)
            try await session.delete(target)
            let gone = try await settled { try await !session.exists(target) }
            guard gone else {
                throw ToolError.writeNotSettled(detail: "The shortcut was still seen after it was deleted.")
            }
        }
    }
}

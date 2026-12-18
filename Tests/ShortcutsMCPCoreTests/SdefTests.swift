import Foundation
import Testing

@testable import ShortcutsMCPCore

@Suite(
    "The dictionary of the installed Shortcuts Events",
    .enabled(if: SdefModel.locate() != nil, "Shortcuts Events is not installed here"))
struct SdefTests {

    private static let model: SdefModel? = {
        guard let url = SdefModel.locate() else { return nil }
        return try? SdefModel.load([SdefModel.standard, url])
    }()

    private func dictionary() throws -> SdefModel {
        try #require(Self.model, "the scripting dictionary of Shortcuts Events could not be read")
    }

    private static let entitlementGroups: Set<String> = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard
            let data = try? Data(contentsOf: root.appendingPathComponent("Resources/entitlements.plist")),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let targets = plist["com.apple.security.scripting-targets"] as? [String: [String]]
        else { return [] }
        return Set(targets["com.apple.shortcuts.events"] ?? [])
    }()

    @Test("Shortcuts Events and the Shortcuts app have the same dictionary")
    func sameAsTheApp() throws {
        let events = try #require(SdefModel.locate())
        let app = try #require(SdefModel.locate(bundleIdentifier: "com.apple.shortcuts", fallback: "/System/Applications/Shortcuts.app"))
        #expect(try Data(contentsOf: events) == Data(contentsOf: app))
    }

    @Test("Every class has the four-character code the dictionary gives it")
    func classCodes() throws {
        let sdef = try dictionary()
        for (name, code) in ShortcutsTerms.classes {
            #expect(sdef.classes[name]?.code == code.description, "class \(name)")
        }
    }

    @Test("Every property is on its class with its code, its type and its access exactly as the dictionary has them")
    func properties() throws {
        let sdef = try dictionary()
        var checked = 0
        for (owner, terms) in ShortcutsTerms.propertyTerms {
            for term in terms {
                guard let found = sdef.classes[owner]?.properties.first(where: { $0.name == term.name }) else {
                    Issue.record("\(owner) has no property \(term.name) in the dictionary")
                    continue
                }
                checked += 1
                #expect(found.code == term.code.description, "\(owner).\(term.name): code")
                #expect(found.type == term.sdefType, "\(owner).\(term.name): type")
                #expect(!found.readOnly == term.writable, "\(owner).\(term.name): writable")
            }
        }
        #expect(checked == 10)
    }

    @Test("The value types that arrive as a colour and an image have the codes the decoder expects")
    func valueTypes() throws {
        let sdef = try dictionary()
        #expect(sdef.valueTypes["RGB color"] == "cRGB")
        #expect(sdef.valueTypes["TIFF image"] == "TIFF")
    }

    @Test("Every element this server reaches through a container is an element of that container")
    func elements() throws {
        let sdef = try dictionary()
        for (owner, element) in ShortcutsTerms.elementTerms {
            let held = (sdef.classes[owner]?.elements ?? []) + (sdef.extensions[owner] ?? [])
            #expect(held.contains { $0.type == element }, "\(owner) has no element \(element)")
        }
    }

    @Test("Every command is in the dictionary with its event class, event id and each parameter's code")
    func commands() throws {
        let sdef = try dictionary()
        for command in ShortcutsTerms.Commands.declared {
            let found = try #require(sdef.commands[command.name], "no command \(command.name)")
            #expect(found.code == command.eventClass.description + command.eventID.description, "command \(command.name)")
            for (name, code) in command.parameters {
                #expect(found.parameters[name] == code.description, "command \(command.name) parameter \(name)")
            }
        }
        for command in [ShortcutsTerms.Commands.get, ShortcutsTerms.Commands.set] {
            #expect(sdef.commands[command.name] == nil)
            #expect(command.eventClass == "core")
        }
    }

    @Test("Every class, element, command and write this server uses belongs to an access group the entitlement grants")
    func accessGroups() throws {
        let sdef = try dictionary()
        let granted = Self.entitlementGroups
        #expect(granted == [ShortcutsTerms.readGroup, ShortcutsTerms.organizeGroup])
        for (name, _) in ShortcutsTerms.classes {
            let groups = try #require(sdef.classes[name]).groups
            #expect(groups[ShortcutsTerms.readGroup] == "r", "class \(name): read")
            #expect(groups[ShortcutsTerms.organizeGroup] == "rw", "class \(name): organize")
            #expect(Set(groups.keys).isSubset(of: granted), "class \(name)")
        }
        for (owner, element) in ShortcutsTerms.elementTerms where owner == "application" {
            let found = try #require(sdef.extensions[owner]?.first { $0.type == element })
            #expect(found.groups[ShortcutsTerms.readGroup] == "r" && found.groups[ShortcutsTerms.organizeGroup] == "rw", "element \(element)")
        }
        for command in ShortcutsTerms.Commands.declared {
            let groups = try #require(sdef.commands[command.name]).groups
            #expect(groups.allSatisfy { granted.contains($0) || $0 == "*" } && !groups.isEmpty, "command \(command.name)")
        }
        #expect(try #require(sdef.commands["run"]).groups == [ShortcutsTerms.readGroup])
        for (owner, terms) in ShortcutsTerms.propertyTerms {
            for term in terms where term.writable {
                #expect(try #require(sdef.classes[owner]).groups[ShortcutsTerms.organizeGroup] == "rw", "\(owner).\(term.name)")
            }
        }
    }
}

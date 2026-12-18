import CoreServices
import Foundation
import Testing

@testable import ShortcutsMCPCore

@Suite("Apple events")
struct AppleEventTests {

    @Test("A four-character code reads back as the text it was made from")
    func codes() {
        #expect(Code("cTrk").description == "cTrk")
        #expect(Code("cha ").raw == 0x6368_6120)
    }

    @Test("A specifier is encoded as an object specifier and decoded to the same specifier")
    func specifierRoundTrip() {
        let track = Specifier.application
            .identified(ShortcutsTerms.folder, .text("F1")).identified(ShortcutsTerms.shortcut, .text("S1"))
            .element(ShortcutsTerms.shortcut, 3).property(ShortcutsTerms.name.code)
        let descriptor = Descriptors.descriptor(for: track)
        #expect(descriptor.descriptorType == DescType(typeObjectSpecifier))
        #expect(Descriptors.value(of: descriptor) == .specifier(track))
    }

    @Test("A range of elements carries the examined-object container on both boundaries and survives the round trip")
    func range() throws {
        let tracks = Specifier.application.identified(ShortcutsTerms.folder, .text("F1")).range(
            ShortcutsTerms.shortcut, from: 5, through: 9)
        let descriptor = Descriptors.descriptor(for: tracks)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("rang").raw)
        let bounds = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(bounds.descriptorType == DescType(typeRangeDescriptor))
        for keyword in [AEKeyword(keyAERangeStart), AEKeyword(keyAERangeStop)] {
            let boundary = try #require(bounds.forKeyword(keyword))
            #expect(boundary.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeObjectBeingExamined))
            #expect(boundary.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == ShortcutsTerms.shortcut.raw)
        }
        #expect(Descriptors.value(of: descriptor) == .specifier(tracks))
    }

    @Test("A whose clause is a test specifier whose comparison reads the property of the examined object")
    func whose() throws {
        let test = Test.allOf([
            .equals(property: ShortcutsTerms.identifier.code, value: .text("ABC")),
            .anyOf([
                .compare(property: ShortcutsTerms.actionCount.code, comparison: .atLeast, value: .integer(2)),
                .compare(property: ShortcutsTerms.name.code, comparison: .contains, value: .text("Daily")),
            ]),
        ])
        let playlists = Specifier.application.whose(ShortcutsTerms.shortcut, test)
        let descriptor = Descriptors.descriptor(for: playlists)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("test").raw)
        let logical = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(logical.descriptorType == DescType(typeLogicalDescriptor))
        let terms = try #require(logical.forKeyword(AEKeyword(keyAELogicalTerms)))
        let comparison = try #require(terms.atIndex(1))
        #expect(comparison.descriptorType == DescType(typeCompDescriptor))
        #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEEquals))
        let examined = try #require(comparison.forKeyword(AEKeyword(keyAEObject1)))
        #expect(examined.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeObjectBeingExamined))
        #expect(examined.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == ShortcutsTerms.identifier.code.raw)
        #expect(comparison.forKeyword(AEKeyword(keyAEObject2))?.stringValue == "ABC")
        #expect(Descriptors.value(of: descriptor) == .specifier(playlists))
    }

    @Test("Every element of a class and a property of all of them survive the round trip")
    func otherSelectors() {
        let all = Specifier.application.every(ShortcutsTerms.shortcut).property(ShortcutsTerms.identifier.code)
        let named = Specifier.application.named(ShortcutsTerms.folder, "Kitchen")
        for specifier in [all, named] {
            #expect(Descriptors.value(of: Descriptors.descriptor(for: specifier)) == .specifier(specifier))
        }
    }

    @Test("The subject travels as the event's subject attribute, the application included")
    func subject() {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.example.absent")
        let event = Descriptors.event(for: ScriptEvent("core", "crel", subject: .application), target: target)
        #expect(event.attributeDescriptor(forKeyword: Code("subj").raw)?.descriptorType == DescType(typeNull))
        let plain = Descriptors.event(for: ScriptEvent("core", "getd"), target: target)
        #expect(plain.attributeDescriptor(forKeyword: Code("subj").raw) == nil)
    }

    @Test("Values round-trip through descriptors, a boolean stays a boolean and an enumeration stays an enumeration", arguments: [
        EventValue.boolean(true), .boolean(false), .integer(42), .integer(-7), .integer(5_000_000_000), .real(1.5),
        .text("Äh ü «ñ»"), .type("pTxt"), .enumerated("kRp1"), .list([.integer(1), .text("x")]),
        .record([RecordField("pnam", .text("n"))]), .file("/Users/user/a.txt"),
        .data("TIFF", Data([0x49, 0x49, 0x2A, 0x00])),
    ])
    func values(_ value: EventValue) {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: value)) == value)
    }

    @Test("A 64-bit integer keeps all its bits, as the size of a source needs")
    func wideIntegers() {
        var signed: Int64 = 480_000_000_000
        let descriptor = NSAppleEventDescriptor(descriptorType: DescType(typeSInt64), bytes: &signed, length: 8)
        #expect(descriptor.map(Descriptors.value(of:)) == .integer(480_000_000_000))
        var unsigned: UInt64 = 7
        let small = NSAppleEventDescriptor(descriptorType: DescType(typeUInt64), bytes: &unsigned, length: 8)
        #expect(small.map(Descriptors.value(of:)) == .integer(7))
    }

    @Test("A boolean is a boolean descriptor, and the true and false types read as booleans")
    func booleanDescriptor() {
        #expect(Descriptors.descriptor(for: .boolean(true)).descriptorType == DescType(typeBoolean))
        for (type, expected) in [(typeTrue, true), (typeFalse, false)] {
            let descriptor = NSAppleEventDescriptor(descriptorType: DescType(type), data: nil)
            #expect(descriptor.map(Descriptors.value(of:)) == .boolean(expected))
        }
    }

    @Test("An enumeration is an enumerated descriptor with the code of the case")
    func enumerationDescriptor() {
        let descriptor = Descriptors.descriptor(for: .enumerated("kRp1"))
        #expect(descriptor.descriptorType == DescType(typeEnumerated))
        #expect(descriptor.enumCodeValue == Code("kRp1").raw)
    }

    @Test("A missing value is encoded as the missing-value type and decoded back")
    func missing() {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: .missing)) == .missing)
    }

    @Test("A list that holds missing values keeps them in place")
    func missingInsideList() {
        let list = EventValue.list([.integer(1), .missing, .text("a"), .missing, .real(4.5)])
        #expect(Descriptors.value(of: Descriptors.descriptor(for: list)) == list)
    }

    @Test("A date carries the moment it was made from")
    func dateDescriptor() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let descriptor = Descriptors.descriptor(for: .date(moment))
        #expect(descriptor.descriptorType == DescType(typeLongDateTime))
        #expect(Descriptors.value(of: descriptor) == .date(moment))
    }

    @Test("A complete event holds its class, id, target, direct object and parameters")
    func event() {
        let target = ShortcutsTerms.shortcut
        let event = ShortcutsTerms.Commands.run.event(
            direct: .specifier(.application.identified(target, .text("S1"))), [("with input", .text("x"))])
        let descriptor = Descriptors.event(for: event, target: NSAppleEventDescriptor(bundleIdentifier: "com.apple.shortcuts.events"))
        #expect(descriptor.eventClass == Code("srct").raw)
        #expect(descriptor.eventID == Code("run ").raw)
        #expect(descriptor.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.descriptorType == DescType(typeObjectSpecifier))
        #expect(descriptor.paramDescriptor(forKeyword: Code("inpt").raw)?.stringValue == "x")
    }

    @Test("A contains comparison carries the contains operator and survives the round trip")
    func contains() throws {
        let test = Test.compare(property: ShortcutsTerms.name.code, comparison: .contains, value: .text("Daily"))
        let shortcuts = Specifier.application.whose(ShortcutsTerms.shortcut, test)
        let comparison = try #require(Descriptors.descriptor(for: shortcuts).forKeyword(AEKeyword(keyAEKeyData)))
        #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEContains))
        #expect(Descriptors.value(of: Descriptors.descriptor(for: shortcuts)) == .specifier(shortcuts))
    }

    @Test("A version resource, UTF-16 text and a colour read as what Shortcuts Events means")
    func textAndColourTypes() throws {
        let version = Data([0x00, 0x80, 0x73, 0x01, 0x00, 0x00, 0x05] + Array("1.7.3".utf8) + [UInt8](repeating: 0, count: 20))
        let resource = try #require(NSAppleEventDescriptor(descriptorType: Code("vers").raw, data: version))
        #expect(Descriptors.value(of: resource) == .text("1.7.3"))
        let exported = Data([0xFF, 0xFE]) + "Name\tArtíst".data(using: .utf16LittleEndian)!
        let text = try #require(NSAppleEventDescriptor(descriptorType: Code("ut16").raw, data: exported))
        #expect(Descriptors.value(of: text) == .text("Name\tArtíst"))
        let words: [UInt16] = [65535, 0, 32768]
        let colour = try #require(NSAppleEventDescriptor(descriptorType: Code("cRGB").raw, data: Data(words.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })))
        #expect(Descriptors.value(of: colour) == .list([.integer(65535), .integer(0), .integer(32768)]))
        let broken = try #require(NSAppleEventDescriptor(descriptorType: Code("vers").raw, data: Data([0, 0, 0, 0, 0, 0, 9, 1])))
        #expect(Descriptors.value(of: broken).typeName == "8 bytes of type 'vers'")
        let unknown = try #require(NSAppleEventDescriptor(descriptorType: Code("zzzz").raw, data: Data([1, 2, 3])))
        #expect(Descriptors.value(of: unknown) == .data("zzzz", Data([1, 2, 3])))
    }
}

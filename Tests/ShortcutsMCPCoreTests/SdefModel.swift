import AppKit
import Foundation

struct SdefProperty {
    let name: String
    let code: String
    let type: String
    let readOnly: Bool
}

struct SdefElement {
    let type: String
    let groups: [String: String]
}

struct SdefClass {
    let name: String
    let code: String
    var groups: [String: String] = [:]
    var properties: [SdefProperty] = []
    var elements: [SdefElement] = []
}

struct SdefCommand {
    let name: String
    let code: String
    var groups: [String] = []
    var parameters: [String: String] = [:]
}

struct SdefModel {
    var classes: [String: SdefClass] = [:]
    var extensions: [String: [SdefElement]] = [:]
    var commands: [String: SdefCommand] = [:]
    var valueTypes: [String: String] = [:]

    static let bundleIdentifier = "com.apple.shortcuts.events"
    static let standard = URL(fileURLWithPath: "/System/Library/ScriptingDefinitions/CocoaStandard.sdef")

    static func locate(bundleIdentifier: String = bundleIdentifier, fallback: String = "/System/Library/CoreServices/Shortcuts Events.app") -> URL? {
        let application =
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            ?? URL(fileURLWithPath: fallback)
        let url = application.appendingPathComponent("Contents/Resources/Shortcuts.sdef")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func load(_ urls: [URL]) throws -> SdefModel {
        var model = SdefModel()
        for url in urls {
            let document = try XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever])
            guard let root = document.rootElement() else { throw CocoaError(.fileReadCorruptFile) }
            for suite in root.elements(forName: "suite") {
                for element in suite.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                    switch element.name {
                    case "class": model.add(classElement: element)
                    case "class-extension": model.add(extensionElement: element)
                    case "command": model.add(commandElement: element)
                    case "value-type": model.valueTypes[element.attribute(forName: "name")?.stringValue ?? ""] = element.attribute(forName: "code")?.stringValue ?? ""
                    default: break
                    }
                }
            }
        }
        return model
    }

    private static func groups(of element: XMLElement) -> [String: String] {
        var groups: [String: String] = [:]
        for group in element.elements(forName: "access-group") {
            groups[group.attribute(forName: "identifier")?.stringValue ?? ""] = group.attribute(forName: "access")?.stringValue ?? "rw"
        }
        return groups
    }

    private static func elements(of element: XMLElement) -> [SdefElement] {
        element.elements(forName: "element").compactMap { child in
            child.attribute(forName: "type")?.stringValue.map { SdefElement(type: $0, groups: groups(of: child)) }
        }
    }

    private mutating func add(classElement element: XMLElement) {
        guard let name = element.attribute(forName: "name")?.stringValue else { return }
        var found = SdefClass(name: name, code: element.attribute(forName: "code")?.stringValue ?? "")
        found.groups = Self.groups(of: element)
        found.elements = Self.elements(of: element)
        for property in element.elements(forName: "property") {
            found.properties.append(
                SdefProperty(
                    name: property.attribute(forName: "name")?.stringValue ?? "",
                    code: property.attribute(forName: "code")?.stringValue ?? "",
                    type: property.attribute(forName: "type")?.stringValue ?? "",
                    readOnly: property.attribute(forName: "access")?.stringValue == "r"))
        }
        classes[name] = found
    }

    private mutating func add(extensionElement element: XMLElement) {
        guard let extended = element.attribute(forName: "extends")?.stringValue else { return }
        extensions[extended, default: []] += Self.elements(of: element)
    }

    private mutating func add(commandElement element: XMLElement) {
        guard let name = element.attribute(forName: "name")?.stringValue else { return }
        var found = SdefCommand(name: name, code: element.attribute(forName: "code")?.stringValue ?? "")
        found.groups = element.elements(forName: "access-group").compactMap { $0.attribute(forName: "identifier")?.stringValue }
        for parameter in element.elements(forName: "parameter") {
            guard let parameterName = parameter.attribute(forName: "name")?.stringValue else { continue }
            found.parameters[parameterName] = parameter.attribute(forName: "code")?.stringValue ?? ""
        }
        commands[name] = found
    }
}

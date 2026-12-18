import AppKit
import CoreServices
import Foundation

public struct SystemShortcutsConnection: ShortcutsConnection {
    public static let bundleIdentifier = "com.apple.shortcuts.events"

    public init() {}

    public func availability() -> ShortcutsAvailability {
        guard
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil
        else { return .notInstalled }
        switch Self.automationPermission() {
        case OSStatus(errAEEventNotPermitted): return .automationDenied
        case OSStatus(errAEEventWouldRequireUserConsent): return .consentNotGranted
        case OSStatus(procNotFound): return .consentNotGranted
        default: return .ready
        }
    }

    static func automationPermission() -> OSStatus {
        var target = AEAddressDesc()
        let identifier = Data(bundleIdentifier.utf8)
        let created = identifier.withUnsafeBytes { bytes in
            AECreateDesc(DescType(typeApplicationBundleID), bytes.baseAddress, bytes.count, &target)
        }
        guard created == noErr else { return OSStatus(created) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false)
    }

    public func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        try await Self.launchHelperIfNeeded()
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try Self.deliver(event, timeoutSeconds: seconds) })
            }
        }
    }

    static func launchHelperIfNeeded() async throws {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw EventFailure(number: EventFailure.notRunning, message: "Shortcuts Events is not installed")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            throw EventFailure(number: EventFailure.notRunning, message: "Shortcuts Events could not be started: \(error.localizedDescription)")
        }
    }

    static func deliver(_ event: ScriptEvent, timeoutSeconds: Double) throws -> EventValue {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleIdentifier)
        let message = Descriptors.event(for: event, target: target)
        let reply: NSAppleEventDescriptor
        do {
            reply = try message.sendEvent(options: .defaultOptions, timeout: timeoutSeconds)
        } catch {
            throw EventFailure(number: (error as NSError).code, message: nil)
        }
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            let text = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue
            throw EventFailure(number: Int(number), message: text)
        }
        guard let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return .missing }
        return Descriptors.value(of: result)
    }
}

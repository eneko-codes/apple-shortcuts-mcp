import Foundation

public enum ToolError: Error, Equatable {
    public enum Sent: Equatable, Sendable {
        case nothing
        case change
        case run
    }

    public enum Kind: String, Equatable, Sendable {
        case shortcut
        case folder
    }

    case notAvailable(ShortcutsAvailability)
    case badArgument(name: String, reason: String)
    case missingArgument(String)
    case unknownTool(String)
    case unknownArgument(name: String, tool: String, taken: [String])
    case inputTooLong(characters: Int, limit: Int)
    case confirmationRequired(action: String)
    case nameMismatch(kind: Kind, expected: String, present: String)
    case notFound(kind: Kind, id: String)
    case timedOut(seconds: Int)
    case readNotFinished(seconds: Int)
    case callTimedOut(seconds: Int, readOnly: Bool)
    case shortcutFailed(detail: String)
    case writeNotSettled(detail: String)
    case readFailed(property: String, number: Int, detail: String?, sent: Sent)
    case eventFailed(number: Int, detail: String?, sent: Sent)
    case writeUnconfirmed(seconds: Int)
    case folderNotEmpty(count: Int)
    case blankArgument(String)
    case iconNotExported(reason: String)
    case noFolderChosen
    case folderRefused(String)
    case storeFailure(String)

    static let detailWidth = 500
    static let settleSeconds = 3

    static func clipped(_ detail: String) -> String {
        detail.count > detailWidth ? String(detail.prefix(detailWidth)) + "…" : detail
    }

    public var message: String {
        switch self {
        case .notAvailable(let state):
            return Self.availabilityMessage(state)

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .blankArgument(let name):
            return "Argument '\(name)' is empty. Leave it out to not use it, or pass a value."

        case .writeUnconfirmed(let seconds):
            return """
                Shortcuts Events did not finish answering within \(seconds) seconds.

                THE CHANGE MAY HAVE BEEN MADE. Only the wait was given up. Look at the library \
                with shortcuts_list or shortcuts_list_folders before repeating the call.
                """

        case .folderNotEmpty(let count):
            return """
                The folder holds \(count) shortcut\(count == 1 ? "" : "s"), so it was not deleted.

                What becomes of the shortcuts inside a deleted folder is not known, and they cannot \
                be brought back from here. Move them to another folder with shortcuts_move first: a \
                shortcut cannot be moved to the top level from here.
                """

        case .missingArgument(let name):
            return "Argument '\(name)' is required."

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArgument(let name, let tool, let taken):
            let list = taken.isEmpty ? "It takes no arguments." : "It takes: \(taken.joined(separator: ", "))."
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(list)"

        case .inputTooLong(let characters, let limit):
            return """
                Argument 'input' is \(characters) characters long; the most a run accepts is \
                \(limit).

                The shortcut was not run. Input is never cut, because a shortcut run on part of \
                what was meant would do the wrong thing without anyone knowing. Pass less of it, \
                or have the shortcut read the rest itself.
                """

        case .confirmationRequired(let action):
            return """
                \(action) requires confirm=true.

                It cannot be undone from here. Call again with confirm=true only if that is meant.
                """

        case .nameMismatch(let kind, let expected, let present):
            let listing = kind == .shortcut ? "shortcuts_list" : "shortcuts_list_folders"
            return """
                The \(kind.rawValue) is named '\(Self.clipped(present))', not '\(ToolStandard.echo(expected))'. Nothing was changed.

                expected_name is compared ignoring letter case and surrounding spaces, and is the full name, which a listing may cut. If the id is the one meant, pass the name shown here; if not, look for the right one again with \(listing).
                """

        case .notFound(let kind, let identifier):
            let listing = kind == .shortcut ? "shortcuts_list" : "shortcuts_list_folders"
            return """
                No \(kind.rawValue) has the id '\(ToolStandard.echo(identifier))'.

                The library changes whenever the owner edits it, so call \(listing) again rather \
                than reusing an id from earlier in the conversation.
                """

        case .timedOut(let seconds):
            return """
                The shortcut did not finish within \(seconds) seconds, so the wait was abandoned.

                IT MAY STILL BE RUNNING. Only the wait was given up, not the shortcut: nothing \
                here can stop one once Shortcuts has started it. Check the Shortcuts app before \
                running it again, and do not assume it failed. What Shortcuts Events does with one \
                that waits for a person to tap something was not observed: it runs it with no \
                interface.
                """

        case .readNotFinished(let seconds):
            return """
                Shortcuts Events did not finish answering within \(seconds) seconds.

                Nothing was changed. It may be busy or waiting on a dialog. Ask for less: pass \
                a smaller limit, or narrow by query or folder. Open the Shortcuts app if it \
                keeps failing.
                """

        case .callTimedOut(let seconds, let readOnly):
            guard !readOnly else {
                return """
                    The call did not finish within \(seconds) seconds and was abandoned. This \
                    tool only reads, so nothing was changed.

                    Shortcuts Events may be busy or not answering. Try again; shortcuts_status \
                    says whether this server may still reach it.
                    """
            }
            return """
                The call did not finish within \(seconds) seconds and was abandoned.

                THE CHANGE MAY HAVE BEEN MADE, OR A SHORTCUT MAY STILL BE RUNNING. Only the wait \
                was given up, and nothing here can tell how far Shortcuts Events got. Look at the \
                library with shortcuts_list or shortcuts_list_folders, or open the Shortcuts app, \
                before repeating the call.
                """

        case .shortcutFailed(let detail):
            return """
                The shortcut started and then stopped with an error: \(Self.clipped(detail))

                IT MAY HAVE DONE PART OF ITS WORK. Its actions run in order and nothing is \
                undone when one fails, so whatever came before the failing action has already \
                happened. Check the Shortcuts app before running it again.

                A shortcut that expects a file, an image or a choice made on screen can fail \
                this way when it is given text or run with no interface.
                """

        case .writeNotSettled(let detail):
            return """
                \(Self.clipped(detail))

                Shortcuts Events accepted the change without an error, but the library had not \
                settled after \(Self.settleSeconds) seconds, so whether the change was made is not \
                known. Look at it with shortcuts_list or shortcuts_list_folders before repeating \
                the call.
                """

        case .readFailed(let property, let number, let detail, let sent):
            return """
                Shortcuts Events did not give '\(property)' (error \(number))\
                \(detail.map { ": " + Self.clipped($0) } ?? "").

                \(Self.consequence(of: sent, unknown: "The value is unknown rather than empty."))
                """

        case .eventFailed(let number, let detail, let sent):
            return """
                Shortcuts Events did not carry out an Apple event (error \(number))\
                \(detail.map { ": " + Self.clipped($0) } ?? "").

                \(Self.consequence(of: sent, unknown: nil))
                """

        case .iconNotExported(let reason):
            return "The icon was read but not saved: \(Self.clipped(reason))"

        case .noFolderChosen:
            return ChosenFolders.noneChosen(prefix: ToolCatalog.prefix)

        case .folderRefused(let refusal):
            return "The icon was read but not saved. \(refusal)"

        case .storeFailure(let detail):
            return "Shortcuts returned an error: \(Self.clipped(detail))"
        }
    }

    static func consequence(of sent: Sent, unknown: String?) -> String {
        switch sent {
        case .nothing:
            return "Nothing was changed." + (unknown.map { " " + $0 } ?? "")
        case .change:
            return """
                THE CHANGE MAY HAVE BEEN MADE. An event that changes the library was already sent. \
                Look at the library with shortcuts_list or shortcuts_list_folders before repeating \
                the call.
                """
        case .run:
            return """
                THE SHORTCUT MAY HAVE RUN. The event that runs it was already sent and nothing here \
                can tell how far it got. Check the Shortcuts app before running it again.
                """
        }
    }

    static func availabilityMessage(_ state: ShortcutsAvailability) -> String {
        switch state {
        case .ready:
            return "Shortcuts is reachable."

        case .notInstalled:
            return """
                Shortcuts Events is not installed on this Mac.

                It ships with macOS at /System/Library/CoreServices/Shortcuts Events.app, so \
                this is unusual and there is nothing to enable: the automation route this \
                server needs does not exist on this machine.
                """

        case .automationDenied:
            return """
                No permission to control Shortcuts: it is denied.

                Turn on "Shortcuts Events" under "apple-shortcuts-mcp" in System Settings → Privacy & Security → Automation, then repeat the call.
                """

        case .consentNotGranted:
            return """
                Permission to control Shortcuts is not settled yet.

                Two things look identical from here: macOS has never asked, or Shortcuts Events \
                is simply not running and so cannot be asked about. Either way the first real \
                Apple event settles it: call shortcuts_list and answer the dialog if one \
                appears. Nothing is run by that call; it reads the library and nothing else.
                """
        }
    }
}

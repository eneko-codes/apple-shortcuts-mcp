import Foundation
import ShortcutsMCPCore

// Launcher only. Everything testable lives in ShortcutsMCPCore, which the test target
// imports; an executable target cannot be imported.
//
// The extension's manifest passes no arguments, so the packaged server runs on the
// defaults; the flags `Configuration.parse` reads apply only to a binary started by hand.
await ShortcutsMCPServer.run(
    configuration: Configuration.parse(Array(CommandLine.arguments.dropFirst())))

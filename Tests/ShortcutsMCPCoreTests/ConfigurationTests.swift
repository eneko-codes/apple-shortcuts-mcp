import Foundation
import Testing

@testable import ShortcutsMCPCore

/// `Configuration` holds two numeric settings, read from command-line flags. These tests
/// pin the parsing rules: clamping, defaults, and ignoring what is not a whole number.
@Suite("Configuration")
struct ConfigurationTests {

    @Test("Flags parse to the values given")
    func flagsParse() {
        let parsed = Configuration.parse(["--result-limit", "500", "--timeout-seconds", "17"])
        #expect(parsed.resultLimit == 500)
        #expect(parsed.timeoutSeconds == 17)
        #expect(parsed.adjustments.isEmpty)
    }

    @Test("No arguments gives the documented defaults")
    func defaultsHold() {
        let parsed = Configuration.parse([])
        #expect(parsed.resultLimit == Configuration.defaultResultLimit)
        #expect(parsed.timeoutSeconds == Configuration.defaultTimeoutSeconds)
        #expect(parsed.adjustments.isEmpty)
    }

    @Test("Out-of-range numbers are clamped, not refused")
    func numbersAreClamped() {
        let low = Configuration.parse(["--result-limit", "1", "--timeout-seconds", "0"])
        #expect(low.resultLimit == Configuration.resultLimitRange.lowerBound)
        #expect(low.timeoutSeconds == Configuration.timeoutRange.lowerBound)

        let high = Configuration.parse([
            "--result-limit", "9999999", "--timeout-seconds", "99999",
        ])
        #expect(high.resultLimit == Configuration.resultLimitRange.upperBound)
        #expect(high.timeoutSeconds == Configuration.timeoutRange.upperBound)
        #expect(low.adjustments.count == 2 && high.adjustments.count == 2)
    }

    /// MCP clients abandon a request after 60 seconds by default. A wait longer than that
    /// is never reported: the client answers "Request timed out" first, and the warning that
    /// the shortcut may still be running never arrives.
    @Test("The run timeout stays under the client's 60-second request limit")
    func timeoutFitsTheClient() {
        #expect(Configuration.timeoutRange.upperBound < 60)
        #expect(Configuration.timeoutRange.contains(Configuration().timeoutSeconds))
    }

    /// A server that refuses to start over a malformed argument is far harder to diagnose
    /// than one running on a default.
    @Test("Unknown flags are ignored, and a value that is not a whole number is ignored and reported")
    func unknownFlagsAreIgnored() {
        let parsed = Configuration.parse([
            "--not-a-flag", "--result-limit", "${user_config.result_limit}", "--timeout-seconds", "soon",
        ])
        #expect(parsed.resultLimit == Configuration.defaultResultLimit)
        #expect(parsed.timeoutSeconds == Configuration.defaultTimeoutSeconds)
        #expect(parsed.adjustments == [
            "--result-limit needs a whole number; \(Configuration.defaultResultLimit) was used.",
            "--timeout-seconds needs a whole number; \(Configuration.defaultTimeoutSeconds) was used.",
        ])
    }
}

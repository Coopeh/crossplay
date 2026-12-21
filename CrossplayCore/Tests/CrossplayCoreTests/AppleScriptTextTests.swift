import Testing
@testable import CrossplayCore

@Suite("AppleScriptText.literal")
struct AppleScriptTextTests {
    @Test("wraps plain text in quotes")
    func plain() {
        #expect(AppleScriptText.literal("Weird Fishes") == "\"Weird Fishes\"")
    }

    @Test("escapes double quotes")
    func quotes() {
        #expect(AppleScriptText.literal("say \"hi\"") == "\"say \\\"hi\\\"\"")
    }

    @Test("escapes backslashes before quotes")
    func backslashes() {
        #expect(AppleScriptText.literal("a\\b") == "\"a\\\\b\"")
        #expect(AppleScriptText.literal("\\\"") == "\"\\\\\\\"\"")
    }

    @Test("keeps unicode unchanged")
    func unicode() {
        #expect(AppleScriptText.literal("Sigur Rós – 日本語 🎵") == "\"Sigur Rós – 日本語 🎵\"")
    }

    @Test("empty string gives an empty literal")
    func empty() {
        #expect(AppleScriptText.literal("") == "\"\"")
    }
}

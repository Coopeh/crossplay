import Foundation
import Testing
@testable import CrossplayCore

@Suite("PlayParameters")
struct PlayParametersTests {
    private func parse(_ json: String) -> PlayParameters? {
        PlayParameters(json: Data(json.utf8))
    }

    @Test("reads a decimal string persistent ID as uppercase hex")
    func decimalString() {
        let parsed = parse(#"{"catalogId":"1440935467","musicKit_persistentID":"4214377279478071765","kind":"song"}"#)
        #expect(parsed?.catalogID == "1440935467")
        #expect(parsed?.persistentIDHex == "3A7C79CE94C481D5")
    }

    @Test("reads a numeric persistent ID")
    func number() {
        let parsed = parse(#"{"musicKit_persistentID":4214377279478071765}"#)
        #expect(parsed?.persistentIDHex == "3A7C79CE94C481D5")
        #expect(parsed?.catalogID == nil)
    }

    @Test("reads a persistent ID above Int64.max")
    func aboveSignedRange() {
        let parsed = parse(#"{"musicKit_persistentID":"18446744073709551615"}"#)
        #expect(parsed?.persistentIDHex == "FFFFFFFFFFFFFFFF")
    }

    @Test("reads a negative signed ID as its bit pattern")
    func negativeString() {
        #expect(parse(#"{"musicKit_persistentID":"-1"}"#)?.persistentIDHex == "FFFFFFFFFFFFFFFF")
        #expect(parse(#"{"musicKit_persistentID":-2}"#)?.persistentIDHex == "FFFFFFFFFFFFFFFE")
    }

    @Test("missing keys give nil fields")
    func missing() {
        let parsed = parse("{}")
        #expect(parsed?.catalogID == nil)
        #expect(parsed?.persistentIDHex == nil)
    }

    @Test("an unparseable ID gives no hex and invalid JSON gives nil")
    func invalid() {
        #expect(parse(#"{"musicKit_persistentID":"abc"}"#)?.persistentIDHex == nil)
        #expect(parse("not json") == nil)
    }

    @Test("converts signed playerInfo IDs and pads to 16 digits")
    func signedAndUnsigned() {
        #expect(PlayParameters.persistentIDHex(fromSigned: -4_232_366_794_231_479_467) == "C5439CD31EAC8355")
        #expect(PlayParameters.persistentIDHex(fromSigned: 4_214_377_279_478_071_765) == "3A7C79CE94C481D5")
        #expect(PlayParameters.persistentIDHex(fromUnsigned: 255) == "00000000000000FF")
    }
}

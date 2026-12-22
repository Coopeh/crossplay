import Foundation
import Testing
@testable import CrossplayCore

@Suite("MatchTable: remembered matches")
struct MatchTableTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func ref(_ hex: String = "AAAA", duration: Double = 200) -> MusicTrackRef {
        MusicTrackRef(persistentIDHex: hex, durationSeconds: duration)
    }

    @Test("a recorded match comes back as a reference")
    func recordAndRead() {
        var table = MatchTable()
        table.record(spotifyID: "s1", ref: ref("BBBB", duration: 187.5), catalogID: "c1", at: t0)
        #expect(table.ref(for: "s1") == ref("BBBB", duration: 187.5))
        #expect(table.entries["s1"]?.catalogID == "c1")
        #expect(table.ref(for: "s2") == nil)
    }

    @Test("a table survives encoding and decoding, with version 1 in the file")
    func roundTrip() throws {
        var table = MatchTable()
        table.record(spotifyID: "s1", ref: ref(), catalogID: nil, at: t0)
        table.record(spotifyID: "s2", ref: ref("BBBB"), catalogID: "c2", at: t0.addingTimeInterval(5))
        let data = try table.encoded()
        #expect(try MatchTable.decode(data) == table)
        #expect(String(decoding: data, as: UTF8.self).contains("\"version\":1"))
    }

    @Test("data that is not a match file fails to decode", arguments: [
        "", "not json", "[]", "{\"version\":1}", "{\"version\":1,\"matches\":{\"s\":{\"persistentIDHex\":1}}}",
    ])
    func badData(text: String) {
        #expect(throws: (any Error).self) { try MatchTable.decode(Data(text.utf8)) }
    }

    @Test("a file of another version fails to decode")
    func otherVersion() {
        let data = Data("{\"version\":2,\"matches\":{}}".utf8)
        #expect(throws: MatchTable.FileError.unsupportedVersion(2)) { try MatchTable.decode(data) }
    }

    @Test("past 5,000 entries the ones used longest ago are dropped")
    func pruning() {
        var table = MatchTable()
        for index in 0..<MatchTable.maxEntries {
            table.record(spotifyID: "s\(index)", ref: ref(), catalogID: nil, at: t0.addingTimeInterval(Double(index)))
        }
        #expect(table.count == MatchTable.maxEntries)
        // Using the oldest entry again keeps it; the next oldest goes instead.
        table.touch(spotifyID: "s0", at: t0.addingTimeInterval(10_000))
        table.record(spotifyID: "new", ref: ref(), catalogID: nil, at: t0.addingTimeInterval(10_001))
        #expect(table.count == MatchTable.maxEntries)
        #expect(table.ref(for: "s0") != nil)
        #expect(table.ref(for: "s1") == nil)
        #expect(table.ref(for: "new") != nil)
    }

    @Test("touching or removing a missing entry changes nothing")
    func missingEntry() {
        var table = MatchTable()
        let touched = table.touch(spotifyID: "none", at: t0)
        #expect(!touched)
        table.remove(spotifyID: "none")
        #expect(table.count == 0)
    }

    @Test("removing drops the entry")
    func remove() {
        var table = MatchTable()
        table.record(spotifyID: "s1", ref: ref(), catalogID: nil, at: t0)
        table.remove(spotifyID: "s1")
        #expect(table.ref(for: "s1") == nil)
    }
}

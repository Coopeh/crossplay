import Testing
@testable import CrossplayCore

struct SpotifyVolumeTests {
    @Test func savedZeroRestoresFullVolume() {
        #expect(SpotifyVolume.restoreTarget(saved: 0) == 100)
    }

    @Test func savedVolumeIsRestored() {
        #expect(SpotifyVolume.restoreTarget(saved: 1) == 1)
        #expect(SpotifyVolume.restoreTarget(saved: 64) == 64)
        #expect(SpotifyVolume.restoreTarget(saved: 100) == 100)
    }

    @Test func outOfRangeValuesAreClamped() {
        #expect(SpotifyVolume.restoreTarget(saved: -5) == 100)
        #expect(SpotifyVolume.restoreTarget(saved: 250) == 100)
    }
}

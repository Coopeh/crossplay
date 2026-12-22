import Testing

@testable import CrossplayCore

struct PreloadStateTests {
    private let start = ContinuousClock.now
    private let delay = Duration.seconds(10)

    private func makeState(current: String? = "cur", enabled: Bool = true) -> PreloadState {
        var state = PreloadState()
        state.setEnabled(enabled)
        state.setPlaying(true, at: start)
        state.trackChanged(currentID: current, at: start)
        return state
    }

    private func queued(_ ids: [String]) -> [QueuedTrack] {
        ids.map {
            QueuedTrack(
                spotifyID: $0, isrc: nil,
                track: SpotifyTrack(id: $0, title: $0, artist: "A", album: "B", durationSeconds: 200))
        }
    }

    // MARK: Window and cancel set

    @Test func aQueueReadCancelsOnlyPreloadsOutsideTheWindow() {
        let cancelled = PreloadPlan.cancelled(
            inFlight: ["a", "d", "cur", "gone"], upcoming: queued(["a", "b", "c", "d"]), currentID: "cur")
        #expect(cancelled == ["d", "gone"])
    }

    @Test func aKeptPreloadIsNotCancelledEvenWhenKnown() {
        let cancelled = PreloadPlan.cancelled(inFlight: ["b"], upcoming: queued(["a", "b", "c"]), currentID: nil)
        #expect(cancelled.isEmpty)
    }

    // MARK: Promotion

    @Test func onlyTheCurrentSongCanBePromoted() {
        var state = makeState()
        let other = state.promote("next")
        let current = state.promote("cur")
        #expect(other == false)
        #expect(current)
        #expect(state.isPromoted("cur"))
    }

    @Test func aPromotedPreloadBypassesTheGateWhileItsSongIsCurrent() {
        var state = makeState()
        state.setForegroundBusy(true)
        #expect(state.gateOpen(for: "cur", foregroundTokensHeld: false) == false)
        state.promote("cur")
        #expect(state.gateOpen(for: "cur", foregroundTokensHeld: true))
        #expect(state.gateOpen(for: "other", foregroundTokensHeld: true) == false)
    }

    @Test func aPromotionEndsWhenTheCurrentSongMovesOn() {
        var state = makeState()
        state.setForegroundBusy(true)
        state.promote("cur")
        state.trackChanged(currentID: "next", at: start)
        #expect(state.isPromoted("cur") == false)
        #expect(state.promoted.isEmpty)
        #expect(state.gateOpen(for: "cur", foregroundTokensHeld: false) == false)
    }

    @Test func anIdleForegroundOpensTheGate() {
        let state = makeState()
        #expect(state.gateOpen(for: "x", foregroundTokensHeld: false))
        #expect(state.gateOpen(for: "x", foregroundTokensHeld: true) == false)
    }

    // MARK: May add

    @Test func theCurrentSongMayBeAddedAtOnce() {
        #expect(makeState().addDecision(for: "cur", now: start, heardDelay: delay) == .add)
    }

    @Test func anUpcomingSongWaitsForTheCurrentSongsHeardDelay() {
        let decision = makeState().addDecision(for: "next", now: start + .seconds(4), heardDelay: delay)
        #expect(decision == .wait(.seconds(6)))
        #expect(makeState().addDecision(for: "next", now: start + .seconds(10), heardDelay: delay) == .add)
    }

    @Test func theDelayFollowsTheLatestCurrentSong() {
        var state = makeState()
        state.trackChanged(currentID: "second", at: start + .seconds(9))
        let decision = state.addDecision(for: "next", now: start + .seconds(12), heardDelay: delay)
        #expect(decision == .wait(.seconds(7)))
    }

    @Test func nothingIsAddedWhileNothingPlaysOrTheMirrorIsOff() {
        #expect(makeState(current: nil).addDecision(for: "next", now: start + .seconds(60), heardDelay: delay) == .refuse)
        #expect(makeState(enabled: false).addDecision(for: "cur", now: start, heardDelay: delay) == .refuse)
    }

    @Test func stoppingWithinTheHeardDelayStopsAnyAdd() {
        var state = makeState()
        state.trackChanged(currentID: nil, at: start + .seconds(3))
        #expect(state.addDecision(for: "next", now: start + .seconds(60), heardDelay: delay) == .refuse)
    }

    @Test func pausedTimeDoesNotCountTowardTheHeardDelay() {
        var state = makeState()
        state.setPlaying(false, at: start + .seconds(1))
        #expect(state.addDecision(for: "next", now: start + .seconds(30), heardDelay: delay) == .suspended)
    }

    @Test func playingResumesTheCountWhereItStopped() {
        var state = makeState()
        state.setPlaying(false, at: start + .seconds(4))
        state.setPlaying(true, at: start + .seconds(20))
        let decision = state.addDecision(for: "next", now: start + .seconds(23), heardDelay: delay)
        #expect(decision == .wait(.seconds(3)))
        #expect(state.addDecision(for: "next", now: start + .seconds(26), heardDelay: delay) == .add)
    }

    @Test func aSongStartedWhilePausedCountsNothingUntilItPlays() {
        var state = makeState()
        state.setPlaying(false, at: start)
        state.trackChanged(currentID: "second", at: start + .seconds(5))
        #expect(state.addDecision(for: "next", now: start + .seconds(60), heardDelay: delay) == .suspended)
        state.setPlaying(true, at: start + .seconds(60))
        #expect(state.addDecision(for: "next", now: start + .seconds(70), heardDelay: delay) == .add)
    }

    // MARK: Backoff

    @Test func aFailedSongStaysBackedOffUntilTheDelayPasses() {
        var backoff = PreloadBackoff()
        backoff.record("a", at: start)
        #expect(backoff.blocked(now: start + .seconds(60), window: ["a"]) == ["a"])
        #expect(backoff.blocked(now: start + .seconds(121), window: ["a"]).isEmpty)
    }

    @Test func aSongThatLeavesTheWindowIsForgotten() {
        var backoff = PreloadBackoff()
        backoff.record("a", at: start)
        #expect(backoff.blocked(now: start, window: ["b"]).isEmpty)
        #expect(backoff.blocked(now: start, window: ["a"]).isEmpty)
    }

    // MARK: Match, then stage

    @Test func stagingWaitsUntilEverySongIsMatched() {
        var schedule = PreloadSchedule()
        for id in ["a", "b", "c"] { schedule.add(id) }
        schedule.matched("a")
        #expect(schedule.mayStage("a") == false)
        schedule.matched("c")
        #expect(schedule.mayStage("a") == false)
        schedule.matched("b")
        #expect(schedule.mayStage("a"))
        #expect(schedule.mayStage("b") == false)
    }

    @Test func aSongReadyInTheLibraryDoesNotHoldUpStaging() {
        var schedule = PreloadSchedule()
        for id in ["a", "b"] { schedule.add(id) }
        schedule.finish("a")
        schedule.matched("b")
        #expect(schedule.mayStage("b"))
    }

    @Test func songsStageOneAtATimeInQueueOrder() {
        var schedule = PreloadSchedule()
        for id in ["a", "b"] { schedule.add(id) }
        schedule.matched("a")
        schedule.matched("b")
        schedule.beginStaging("a")
        #expect(schedule.mayStage("b") == false)
        schedule.finish("a")
        #expect(schedule.mayStage("b"))
    }

    @Test func anUnmatchedSongStopsHoldingUpTheOthers() {
        var schedule = PreloadSchedule()
        for id in ["a", "b"] { schedule.add(id) }
        schedule.matched("b")
        #expect(schedule.mayStage("b") == false)
        schedule.finish("a")
        #expect(schedule.mayStage("b"))
    }
}

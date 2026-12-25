import XCTest
@testable import Fantex

final class JamSyncEngineTests: XCTestCase {
    private let track = Track(
        trackId: "t1",
        title: "Midnight City",
        artist: "M83",
        artworkUrl: nil,
        durationMs: 243_000,
        sourceType: .appleMusic
    )
    private let roomId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let hostId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeState(
        positionMs: Int = 0,
        startedAtMs: Int64 = 1_000_000,
        isPlaying: Bool = true,
        mode: JamControlMode = .hostOnly,
        closedAt: Date? = nil,
        serverTimestampMs: Int64 = 1_000_500
    ) -> JamState {
        JamState(
            roomId: roomId,
            code: "ABC234",
            hostId: hostId,
            controlMode: mode,
            currentTrack: track,
            positionMs: positionMs,
            startedAtMs: startedAtMs,
            isPlaying: isPlaying,
            participants: [],
            queue: [],
            closedAt: closedAt,
            createdAt: Date(timeIntervalSince1970: 0),
            serverTimestampMs: serverTimestampMs
        )
    }

    // MARK: - Anchor math (mirrors backend/src/domain/jam-clock.ts)

    func testPlaybackClockMatchesServerContract() {
        let clock = JamPlaybackClock.self
        XCTAssertEqual(
            clock.positionMs(atServerMs: 1_000_000, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: true, durationMs: 243_000),
            42_000
        )
        XCTAssertEqual(
            clock.positionMs(atServerMs: 1_012_500.4, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: true, durationMs: 243_000),
            54_500
        )
        XCTAssertEqual(
            clock.positionMs(atServerMs: 9_000_000, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: true, durationMs: 243_000),
            243_000
        )
        XCTAssertEqual(
            clock.positionMs(atServerMs: 9_000_000, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: false, durationMs: 243_000),
            42_000
        )
        XCTAssertEqual(
            clock.positionMs(atServerMs: 900_000, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: true, durationMs: 243_000),
            42_000
        )
        XCTAssertEqual(
            clock.positionMs(atServerMs: 1_500_000, anchorMs: 42_000, startedAtMs: 1_000_000, isPlaying: true, durationMs: nil),
            542_000
        )
    }

    // MARK: - Server clock estimate

    func testServerClockModelSmoothsSamplesAndConvertsBothWays() {
        var model = ServerClockModel()
        XCTAssertNil(model.offsetMs)

        model.observe(serverTimestampMs: 1_000_250, localTimestampMs: 1_000_000)
        XCTAssertEqual(model.offsetMs ?? 0, 250, accuracy: 0.0001)
        XCTAssertEqual(model.sampleCount, 1)

        model.observe(serverTimestampMs: 1_100_450, localTimestampMs: 1_100_000) // sample = 450
        XCTAssertEqual(model.offsetMs ?? 0, 300, accuracy: 0.0001) // 250 + (450 - 250) * 0.25
        XCTAssertEqual(model.sampleCount, 2)

        XCTAssertEqual(model.serverNowMs(localNowMs: 2_000_000), 2_000_300, accuracy: 0.0001)
        XCTAssertEqual(model.localMs(forServerMs: 2_000_300), 2_000_000)
    }

    // MARK: - Convergence plans

    func testPlanLoadsTrackWhenRoomHasNoLocalTrack() {
        let engine = JamSyncEngine()
        let clock = ServerClockModel(offsetMs: 0)
        let state = makeState(positionMs: 60_000, startedAtMs: 1_000_000, isPlaying: true, serverTimestampMs: 1_005_000)

        let plan = engine.plan(
            state: state,
            clock: clock,
            localNowMs: 1_005_000,
            currentTrack: nil,
            localIsPlaying: false,
            localPositionMs: 0
        )

        XCTAssertEqual(plan?.needsTrackLoad, true)
        XCTAssertEqual(plan?.needsSeek, true)
        XCTAssertEqual(plan?.targetPositionMs, 65_000)
        XCTAssertEqual(plan?.shouldPlay, true)
        XCTAssertEqual(plan?.driftMs, 0)
        XCTAssertEqual(plan?.track, track)
    }

    func testPlanToleratesSmallDriftAndSeeksBeyondThreshold() {
        let engine = JamSyncEngine()
        let clock = ServerClockModel(offsetMs: 0)
        // target at localNow 1_002_000 = 10_000 + (1_002_000 - 1_000_000) = 12_000
        let state = makeState(positionMs: 10_000, startedAtMs: 1_000_000, isPlaying: true, serverTimestampMs: 1_002_000)

        let inSync = engine.plan(
            state: state,
            clock: clock,
            localNowMs: 1_002_000,
            currentTrack: track,
            localIsPlaying: true,
            localPositionMs: 12_250
        )
        XCTAssertEqual(inSync?.needsTrackLoad, false)
        XCTAssertEqual(inSync?.needsSeek, false)
        XCTAssertEqual(inSync?.driftMs, 250)
        XCTAssertEqual(inSync?.targetPositionMs, 12_000)

        let drifted = engine.plan(
            state: state,
            clock: clock,
            localNowMs: 1_002_000,
            currentTrack: track,
            localIsPlaying: true,
            localPositionMs: 13_000
        )
        XCTAssertEqual(drifted?.needsSeek, true)
        XCTAssertEqual(drifted?.driftMs, 1_000)
    }

    func testPlanUsesDeviceToServerClockOffset() {
        let engine = JamSyncEngine()
        let clock = ServerClockModel(offsetMs: 5_000) // server clock is 5 s ahead of the device
        let state = makeState(positionMs: 0, startedAtMs: 1_000_000, isPlaying: true, serverTimestampMs: 1_003_000)

        // device 998_000 -> server now 1_003_000 -> target 3_000 ms
        let plan = engine.plan(
            state: state,
            clock: clock,
            localNowMs: 998_000,
            currentTrack: track,
            localIsPlaying: true,
            localPositionMs: 3_100
        )
        XCTAssertEqual(plan?.targetPositionMs, 3_000)
        XCTAssertEqual(plan?.needsSeek, false)
    }

    func testPlanReflectsPausedRoom() {
        let engine = JamSyncEngine()
        let clock = ServerClockModel(offsetMs: 0)
        let state = makeState(positionMs: 90_000, startedAtMs: 1_500_000, isPlaying: false, serverTimestampMs: 2_000_000)

        let plan = engine.plan(
            state: state,
            clock: clock,
            localNowMs: 2_000_000,
            currentTrack: track,
            localIsPlaying: true,
            localPositionMs: 90_100
        )
        XCTAssertEqual(plan?.shouldPlay, false)
        XCTAssertEqual(plan?.targetPositionMs, 90_000)
        XCTAssertEqual(plan?.needsSeek, false)
    }

    func testPlanIsNilForClosedOrEmptyRooms() {
        let engine = JamSyncEngine()
        let clock = ServerClockModel(offsetMs: 0)

        let closed = makeState(closedAt: Date(timeIntervalSince1970: 10))
        XCTAssertNil(engine.plan(state: closed, clock: clock, localNowMs: 0, currentTrack: track, localIsPlaying: true, localPositionMs: 0))

        let empty = JamState(
            roomId: roomId,
            code: "ABC234",
            hostId: hostId,
            controlMode: .hostOnly,
            currentTrack: nil,
            positionMs: 0,
            startedAtMs: 1,
            isPlaying: false,
            participants: [],
            queue: [],
            closedAt: nil,
            createdAt: Date(timeIntervalSince1970: 0),
            serverTimestampMs: 1
        )
        XCTAssertNil(engine.plan(state: empty, clock: clock, localNowMs: 0, currentTrack: nil, localIsPlaying: false, localPositionMs: 0))
    }

    // MARK: - Permissions

    func testRoomPermissions() {
        let outsider = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

        let hostOnly = makeState(mode: .hostOnly)
        XCTAssertTrue(hostOnly.canControlPlayback(userId: hostId))
        XCTAssertFalse(hostOnly.canControlPlayback(userId: outsider))

        let collaborative = makeState(mode: .collaborative)
        XCTAssertTrue(collaborative.canControlPlayback(userId: hostId))
        XCTAssertTrue(collaborative.canControlPlayback(userId: outsider))

        let closed = makeState(mode: .collaborative, closedAt: Date(timeIntervalSince1970: 5))
        XCTAssertFalse(closed.canControlPlayback(userId: hostId))
    }
}

import XCTest
@testable import Fantex

/// Decodes payloads shaped exactly like live responses from the Fantex backend
/// (camelCase keys, ISO-8601 timestamps with fractional seconds, nullable fields).
final class ModelDecodingTests: XCTestCase {
    private let decoder = JSONDecoder.fantex()

    func testDecodesFriendWithNowPlaying() throws {
        let json = """
        {"friends":[{"user":{"id":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b111","username":"alice","avatarUrl":null,"createdAt":"2026-12-25T05:13:05.007Z"},"since":"2026-12-25T05:13:06.120Z","nowPlaying":{"trackId":"t1","title":"Midnight City","artist":"M83","artworkUrl":"https://art.example.com/t1.jpg","durationMs":243000,"sourceType":"apple_music","progressMs":42000,"isPlaying":true,"updatedAt":"2026-12-25T05:13:07.000Z"}}]}
        """
        let envelope = try decoder.decode(FriendsEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(envelope.friends.count, 1)

        let friend = try XCTUnwrap(envelope.friends.first)
        XCTAssertEqual(friend.user.username, "alice")
        XCTAssertNil(friend.user.avatarUrl)
        XCTAssertEqual(friend.user.monogram, "AL")
        XCTAssertEqual(friend.nowPlaying?.trackId, "t1")
        XCTAssertEqual(friend.nowPlaying?.sourceType, .appleMusic)
        XCTAssertEqual(friend.nowPlaying?.progressMs, 42_000)
        XCTAssertEqual(friend.nowPlaying?.durationSeconds ?? 0, 243, accuracy: 0.0001)
    }

    func testDecodesAuthSessionWithPlainAndFractionalTimestamps() throws {
        let json = """
        {"user":{"id":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b111","username":"alice","avatarUrl":null,"createdAt":"2026-12-25T05:13:05Z"},"tokens":{"tokenType":"Bearer","accessToken":"a.b.c","accessTokenExpiresAt":"2026-12-25T05:28:05.123Z","refreshToken":"r","refreshTokenExpiresAt":"2027-01-24T05:13:05.000Z"}}
        """
        let session = try decoder.decode(AuthSession.self, from: Data(json.utf8))
        XCTAssertEqual(session.tokens.tokenType, "Bearer")
        XCTAssertEqual(session.user.username, "alice")
        XCTAssertNotNil(FantexDateCoding.date(from: "2026-12-25T05:13:05Z"))
        XCTAssertNotNil(FantexDateCoding.date(from: "2026-12-25T05:13:05.007Z"))
    }

    func testDecodesJamStateAndExtrapolatesPosition() throws {
        let json = """
        {"roomId":"e75edd69-5a9a-432f-ba63-4a9053ac7ce6","code":"DKCZYQ","hostId":"719bc1b4-8300-4278-80c1-fe978387d5d5","controlMode":"host_only","currentTrack":{"trackId":"t1","title":"Midnight City","artist":"M83","artworkUrl":null,"durationMs":243000,"sourceType":"apple_music"},"positionMs":42000,"startedAtMs":1798175387333,"isPlaying":true,"participants":[{"userId":"719bc1b4-8300-4278-80c1-fe978387d5d5","username":"dbg","avatarUrl":null,"joinedAt":"2026-12-25T05:09:47.324Z"}],"queue":[{"id":"5a9a432f-ba63-4a90-8c6b-2f7a51c0b222","position":0,"track":{"trackId":"t9","title":"Xtal","artist":"Aphex Twin","artworkUrl":null,"durationMs":300000,"sourceType":"local"},"addedBy":null,"createdAt":"2026-12-25T05:09:48.000Z"}],"closedAt":null,"createdAt":"2026-12-25T05:09:47.324Z","serverTimestampMs":1798175388333}
        """
        let state = try decoder.decode(JamState.self, from: Data(json.utf8))

        XCTAssertEqual(state.code, "DKCZYQ")
        XCTAssertEqual(state.controlMode, .hostOnly)
        XCTAssertEqual(state.participants.count, 1)
        XCTAssertEqual(state.queue.count, 1)
        XCTAssertEqual(state.queue.first?.track.sourceType, .local)
        XCTAssertEqual(state.queue.first?.addedBy, nil)
        XCTAssertFalse(state.isClosed)

        // Anchor contract: startedAtMs + elapsed, clamped to the track duration.
        XCTAssertEqual(state.positionMs(atServerMs: Double(state.startedAtMs)), 42_000)
        XCTAssertEqual(state.positionMs(atServerMs: Double(state.serverTimestampMs)), 43_000)
        XCTAssertEqual(state.positionMs(atServerMs: 1_800_000_000_000), 243_000)
    }

    func testNowPlayingProgressExtrapolatesPausedAndClamps() throws {
        let updatedAt = FantexDateCoding.date(from: "2026-12-25T05:13:07.000Z")!
        let updatedMs = Int64((updatedAt.timeIntervalSince1970 * 1000).rounded())

        let playing = NowPlaying(
            trackId: "t1",
            title: "Midnight City",
            artist: "M83",
            artworkUrl: nil,
            durationMs: 243_000,
            sourceType: .appleMusic,
            progressMs: 42_000,
            isPlaying: true,
            updatedAt: updatedAt
        )
        XCTAssertEqual(playing.progressMs(atServerMs: updatedMs), 42_000)
        XCTAssertEqual(playing.progressMs(atServerMs: updatedMs + 5_000), 47_000)
        XCTAssertEqual(playing.progressMs(atServerMs: updatedMs + 10_000_000), 243_000)
        XCTAssertEqual(playing.progressMs(atServerMs: updatedMs - 5_000), 42_000)
        XCTAssertEqual(playing.progressFraction(atServerMs: updatedMs + 5_000) ?? 0, 47_000.0 / 243_000.0, accuracy: 0.0001)

        let paused = NowPlaying(
            trackId: "t1",
            title: "Midnight City",
            artist: "M83",
            artworkUrl: nil,
            durationMs: nil,
            sourceType: .appleMusic,
            progressMs: 42_000,
            isPlaying: false,
            updatedAt: updatedAt
        )
        XCTAssertEqual(paused.progressMs(atServerMs: updatedMs + 999_999), 42_000)
        XCTAssertNil(paused.progressFraction(atServerMs: updatedMs + 999_999))
    }

    func testDecodesCommunityListAndFeed() throws {
        let listJSON = """
        {"communities":[{"id":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b111","name":"Fantex Listening Club","description":"Share what is on repeat.","avatarUrl":null,"role":"owner","unreadCount":2,"lastReadAt":null,"joinedAt":"2026-12-25T05:13:05.007Z"}],"totalUnread":2}
        """
        let list = try decoder.decode(CommunityList.self, from: Data(listJSON.utf8))
        XCTAssertEqual(list.totalUnread, 2)
        XCTAssertEqual(list.communities.first?.role, .owner)
        XCTAssertTrue(list.communities.first?.isOwner ?? false)

        let feedJSON = """
        {"messages":[{"id":"42","communityId":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b111","author":{"id":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b222","username":"bob","avatarUrl":null,"createdAt":"2026-12-25T05:13:05.007Z"},"body":"hello from bob","createdAt":"2026-12-25T05:20:00.000Z"}],"nextBeforeId":"41"}
        """
        let page = try decoder.decode(CommunityMessagesPage.self, from: Data(feedJSON.utf8))
        XCTAssertEqual(page.messages.first?.id, "42")
        XCTAssertEqual(page.messages.first?.author.username, "bob")
        XCTAssertEqual(page.nextBeforeId, "41")
    }

    func testDecodesFriendRequestOutcomes() throws {
        let pendingJSON = """
        {"friendship":{"requesterId":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b111","addresseeId":"9c1f1d0e-3c1e-4a55-9d6b-2f7a51c0b222","status":"pending","createdAt":"2026-12-25T05:13:05.007Z","acceptedAt":null},"autoAccepted":false}
        """
        let pending = try decoder.decode(SendFriendRequestResult.self, from: Data(pendingJSON.utf8))
        XCTAssertFalse(pending.autoAccepted)
        XCTAssertEqual(pending.friendship.status, .pending)
        XCTAssertNil(pending.friendship.acceptedAt)
    }
}

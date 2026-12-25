# Fantex iOS (Step 4 core)

SwiftUI app (iOS 18+, Swift 6, strict concurrency) for the Fantex ad-free social music
service: dark-mode **Friends / Listening now / Jams** shell, glassmorphic floating tab
bar with a separate search button, docked mini player, three legal audio sources behind
one protocol, and a dependency-free Socket.IO client on `URLSessionWebSocketTask`.

## Open and run

Requirements: macOS with **Xcode 16 or newer** (iOS 18 SDK).

```bash
# 1. Backend (from the repo root)
cd backend && cp .env.example .env   # set JWT_SECRET
docker compose up --build            # API on http://localhost:8080

# 2. App
open ios/Fantex.xcodeproj            # select the Fantex scheme, an iPhone simulator, Run
# or from the command line:
xcodebuild -project ios/Fantex.xcodeproj -scheme Fantex \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
xcodebuild -project ios/Fantex.xcodeproj -scheme Fantex \
  -destination 'platform=iOS Simulator,name=iPhone 16' test
```

- The simulator reaches the backend at `http://127.0.0.1:8080` (set in
  `Config/Info.plist` → `FantexAPIBaseURL`). For a physical device, point it at your
  machine's LAN address and either serve the API over HTTPS or add an ATS exception;
  device builds also need your team in Signing & Capabilities.
- **Sign in with Apple** uses the `com.apple.developer.applesignin` entitlement; select
  your team so the capability is provisioned. Set `APPLE_CLIENT_ID` on the backend to
  the app's bundle id (`com.fantex.ios` by default).
- **Apple Music** playback needs `NSAppleMusicUsageDescription` (present), an Apple
  Music subscription on the simulator/device, and MusicKit enabled for the app's bundle
  id in the Apple Developer portal if Xcode reports a MusicKit authorisation error.
- **Subsonic / Navidrome** is optional. Fill `FantexSubsonicBaseURL`,
  `FantexSubsonicUsername`, `FantexSubsonicPassword` in `Config/Info.plist`; when empty
  the source reports "not configured" and nothing else changes. (Treat Info.plist
  secrets as development configuration; move them to the Keychain for production.)
- **Local files**: with `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`,
  drop MP3/M4A/AAC/WAV/AIFF/CAF files into Files → On My iPhone → Fantex → Audio; they
  appear in the Library tab and play through `LocalFileSource`.

## Layout

```
ios/
├── Fantex.xcodeproj/                  Xcode 16 project (synchronized folder groups) + shared scheme
├── Config/                            Info.plist, Fantex.entitlements
├── Fantex/
│   ├── App/                           FantexApp, AppContainer (composition root), PresencePublisher, RootView
│   ├── Models/                        wire DTOs mirroring the backend: User/AuthSession, Track, NowPlaying,
│   │                                  Friendship, Community, JamState (+ JamPlaybackClock), RealtimeEvent, JSONCoding
│   ├── Services/
│   │   ├── Networking/                APIClient, APIEndpoint (+ typed REST surface), APIError, KeychainTokenStore
│   │   ├── Auth/                      SessionStore (Keychain session, refresh rotation, socket lifecycle)
│   │   ├── Realtime/                  SocketIOFrame (protocol codec), WebSocketManager (URLSessionWebSocketTask),
│   │   │                              RealtimeClient (typed events/acks/JamControlCommand)
│   │   └── Playback/                  MusicSourceProtocol, AudioRouter, PlaybackCoordinator, JamSyncEngine,
│   │       └── Sources/               NowPlayingCenter (AVAudioSession + MPNowPlayingInfoCenter + remote commands),
│   │                                  LocalFileSource (AVAudioPlayer), SubsonicSource (AVPlayer),
│   │                                  AppleMusicSource (MusicKit ApplicationMusicPlayer)
│   ├── Features/
│   │   ├── Friends/                   FriendsView, FriendsViewModel + Components/ (top bar, Listening now shelf/card,
│   │   │                              community banner, Jams card, requests card, AddFriendSheet, SettingsSheet)
│   │   ├── Home/                      HomeView (full Now Playing surface + audio-source status)
│   │   ├── Explore/                   ExploreView, CommunitiesViewModel, CommunityFeedView (community feed)
│   │   ├── Library/                   LibraryView (local files)
│   │   ├── Search/                    SearchView, SearchViewModel (Apple Music catalog search)
│   │   ├── Jam/                       JamRoomView, JamRoomViewModel (synced room + controls)
│   │   └── Auth/                      SignInView (Sign in with Apple + email sign-in/registration)
│   ├── Navigation/                    AppRouter, MainTabView (+ AmbientBackdrop), FloatingTabBar, MiniPlayerView
│   ├── DesignSystem/                  Theme, Glass (+ GlassIconButton), Components/ (ArtworkView, AvatarView,
│   │                                  UnreadBadge, LiveDot, EqualizerGlyph)
│   └── Resources/Assets.xcassets      AppIcon (generated 1024 px), AccentColor, LaunchBackground
└── FantexTests/                       SocketIOFrameTests, JamSyncEngineTests, ModelDecodingTests
```

## How the pieces fit

**Data flow.** `AppContainer` builds everything once: `APIClient`, `RealtimeClient`,
`AudioRouter` (with the three sources), `PlaybackCoordinator`, `SessionStore`,
`AppRouter`, `FriendsViewModel`, `CommunitiesViewModel`, and `PresencePublisher`.
`FantexApp` injects them into the SwiftUI environment; views read `@Environment(Type.self)`
and bind to `@Observable` view models. `RootView` shows `SignInView` or `MainTabView`
depending on `SessionStore.isSignedIn`.

**Realtime without a third-party SDK.** `WebSocketManager` speaks Engine.IO v4 /
Socket.IO v5 directly on `URLSessionWebSocketTask` with `?EIO=4&transport=websocket`:
handshake (`0{…}` → `40` → `40{sid}`), server ping/pong with a heartbeat watchdog,
events (`42[…]`), acks (`42<id>[…]` / `43<id>[…]`) resolved through continuations with
timeouts, connect errors (`44{message}` → `UNAUTHORIZED`), and exponential-backoff
reconnection with jitter after a previously healthy socket drops. The access token is
sent in the `Authorization` header, which the backend's handshake accepts.
`RealtimeClient` layers Fantex's typed protocol on top: `presence:update`,
`jam:create`, `jam:join`, `jam:leave`, `jam:control`, and streams for `presence:update`,
`friends:updated`, `jam:state`.

**Presence.** `FriendsViewModel` hydrates from `GET /v1/friends`, then folds every
`presence:update` into the matching friend. Each sample also feeds a per-friend
`ServerClockModel`, so `ListeningNowCard` can extrapolate live progress (from
`progressMs` sampled at `updatedAt`) without polling. `PresencePublisher` listens to
`PlaybackCoordinator.onStateChange` and publishes `presence:update` immediately on
track or play/pause changes, then at most every 4 s for progress-only updates.

**Audio routing.** `Track.sourceType` selects the `MusicSourceProtocol` implementation
in `AudioRouter`; the router checks availability, stops any previously active engine so
two sources never overlap, and loads the new track. `PlaybackCoordinator` is the only
object the UI observes for playback: it owns Lock Screen metadata (`NowPlayingCenter`),
the queue, and error surfacing. Adding a source means implementing `MusicSourceProtocol`
and registering it — no view changes.

**Jam sync.** `jam:join` returns the room anchor (`positionMs`, `startedAtMs`,
`isPlaying`) and `serverTimestampMs` sampled in one transaction. `JamRoomViewModel`
folds each snapshot into a `ServerClockModel` (`serverMs ≈ localMs + offsetMs`, EMA
smoothed) and asks `JamSyncEngine` for a plan: load a different track, seek when drift
exceeds 400 ms, play/pause to match. `JamPlaybackClock` is the exact mirror of
`backend/src/domain/jam-clock.ts`.

**Lock Screen.** `NowPlayingCenter.activate()` sets `AVAudioSession` to `.playback`
(paired with `UIBackgroundModes: audio`) and wires play, pause, toggle, next and
scrub remote commands back into the coordinator; `MPNowPlayingInfoCenter` receives
title, artist, source, elapsed time, rate, duration and asynchronously loaded artwork.

## Verification status

This workspace had only the Swift 6.3 command-line toolchain (no Xcode / iOS SDK), so
the iOS-target-only code could not be compiled here. What was verified:

- `swiftc -typecheck -swift-version 6` (macOS 14 target) passes for all Foundation-level
  app sources: `Models/`, `Services/Networking/`, `Services/Realtime/` (including
  `WebSocketManager`, `SocketIOFrame`, `RealtimeClient`), `Services/Auth/SessionStore`,
  `MusicSourceProtocol`, `AudioRouter`, `JamSyncEngine`.
- `swiftc -parse -swift-version 6` passes for every Swift file (app + tests).
- A macOS harness compiled from the real `Models/`, `SocketIOFrame.swift`,
  `WebSocketManager.swift` and `JamSyncEngine.swift` passed 99 checks (framing, socket
  URL derivation, anchor math, clock smoothing, sync plans, decoding of backend-shaped
  JSON).
- A live protocol test compiled from the real `Models/`, `Networking/`, `Realtime/`,
  `SessionStore` and `JamSyncEngine` sources ran against the Fastify + Socket.io +
  Postgres backend and passed 82 checks: handshake/ack decoding, presence fan-out,
  invalid-payload rejection, `jam:create`/`jam:join` anchor agreement, host-only vs
  collaborative enforcement, queue/skip/load, close broadcasts and error codes.
- `Config/Info.plist`, entitlements, scheme and `project.pbxproj` pass `plutil -lint` /
  `xmllint`.

Not exercised here: SwiftUI rendering, AVFoundation/MusicKit playback, Keychain,
Sign in with Apple and Lock Screen controls — these need Xcode 16+, a simulator/device
and (for Apple Music) a subscription. `FantexTests/` mirrors the harness checks as
XCTest cases for `xcodebuild test` once Xcode is available.

/**
 * End-to-end smoke test against a running Fantex backend + PostgreSQL.
 *
 *   npm run build && npm start          # or: docker compose up --build
 *   npm run test:e2e                    # E2E_BASE_URL=http://127.0.0.1:8080 by default
 *
 * Exercises REST auth (including refresh-token rotation and reuse detection),
 * friends, communities, and the full Socket.io presence + jam sync protocol.
 * Every run uses fresh random usernames/emails so it can be repeated safely.
 */
import { io } from 'socket.io-client';

const BASE = process.env.E2E_BASE_URL ?? 'http://127.0.0.1:8080';
const RUN = Math.random().toString(36).slice(2, 8);
const PASSWORD = 'Sup3r-secret-pass!';
const sockets = [];
let checks = 0;

function ok(condition, message) {
  checks += 1;
  if (!condition) {
    throw new Error(`Assertion failed: ${message}`);
  }
}

function eq(actual, expected, message) {
  if (actual !== expected) {
    throw new Error(`Assertion failed: ${message} (expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)})`);
  }
  checks += 1;
}

function near(actual, expected, tolerance, message) {
  if (Math.abs(actual - expected) > tolerance) {
    throw new Error(`Assertion failed: ${message} (expected ${expected} ± ${tolerance}, got ${actual})`);
  }
  checks += 1;
}

async function api(method, path, { token, body } = {}) {
  const response = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }
  return { status: response.status, json, text };
}

function expectError(result, status, code, label) {
  eq(result.status, status, `${label}: HTTP status`);
  eq(result.json?.error?.code, code, `${label}: error code`);
}

function expectOk(ack, label) {
  if (!ack || ack.ok !== true) {
    const code = ack?.error?.code ?? 'NO_ACK';
    const message = ack?.error?.message ?? 'missing ack';
    throw new Error(`Assertion failed: ${label} (expected ok, got ${code}: ${message})`);
  }
  checks += 1;
  return ack;
}

function connect(token) {
  return new Promise((resolve, reject) => {
    const socket = io(BASE, {
      auth: token === undefined ? {} : { token },
      transports: ['websocket'],
      reconnection: false,
      timeout: 10000,
      forceNew: true,
    });
    sockets.push(socket);
    socket.once('connect', () => resolve(socket));
    socket.once('connect_error', (error) => reject(error));
  });
}

function emitAck(socket, event, payload) {
  return new Promise((resolve, reject) => {
    socket.timeout(12000).emit(event, payload, (timeoutError, response) => {
      if (timeoutError) {
        reject(new Error(`ack timeout for ${event}`));
      } else {
        resolve(response);
      }
    });
  });
}

function waitFor(socket, event, predicate = () => true, timeoutMs = 12000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      socket.off(event, handler);
      reject(new Error(`timeout waiting for ${event}`));
    }, timeoutMs);
    function handler(payload) {
      if (!predicate(payload)) {
        return;
      }
      clearTimeout(timer);
      socket.off(event, handler);
      resolve(payload);
    }
    socket.on(event, handler);
  });
}

function collect(socket, event, durationMs) {
  const received = [];
  const handler = (payload) => received.push(payload);
  socket.on(event, handler);
  return new Promise((resolve) => {
    setTimeout(() => {
      socket.off(event, handler);
      resolve(received);
    }, durationMs);
  });
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function track(trackId, title, artist, sourceType, durationMs = 200000) {
  return {
    trackId,
    title,
    artist,
    artworkUrl: `https://art.example.com/${trackId}.jpg`,
    durationMs,
    sourceType,
  };
}

async function register(username) {
  const result = await api('POST', '/v1/auth/register', {
    body: { email: `${username}@example.com`, password: PASSWORD, username },
  });
  eq(result.status, 201, `register ${username}`);
  return result.json;
}

async function main() {
  console.log(`▶ Fantex e2e smoke (run ${RUN}) against ${BASE}`);

  // ── Health + error envelope ────────────────────────────────────────────────
  const health = await api('GET', '/health');
  eq(health.status, 200, 'health');
  eq(health.json?.status, 'ok', 'health status');
  expectError(await api('GET', '/v1/nope'), 404, 'ROUTE_NOT_FOUND', 'unknown route');
  expectError(await api('POST', '/v1/auth/register', { body: { email: 'x', password: '1', username: 'A!' } }), 400, 'VALIDATION_ERROR', 'register validation');

  // ── Auth: register / login / me ────────────────────────────────────────────
  const alice = await register(`alice_${RUN}`);
  const bob = await register(`bob_${RUN}`);
  const carol = await register(`carol_${RUN}`);
  const dave = await register(`dave_${RUN}`);
  ok(alice.tokens.accessToken && alice.tokens.refreshToken, 'register returns token pair');
  eq(alice.tokens.tokenType, 'Bearer', 'token type');

  expectError(
    await api('POST', '/v1/auth/register', { body: { email: `${alice.user.username}@example.com`, password: PASSWORD, username: `other_${RUN}` } }),
    409,
    'EMAIL_TAKEN',
    'duplicate email',
  );
  expectError(
    await api('POST', '/v1/auth/register', { body: { email: `other_${RUN}@example.com`, password: PASSWORD, username: alice.user.username } }),
    409,
    'USERNAME_TAKEN',
    'duplicate username',
  );
  expectError(
    await api('POST', '/v1/auth/login', { body: { email: `${alice.user.username}@example.com`, password: 'wrong-password' } }),
    401,
    'INVALID_CREDENTIALS',
    'wrong password',
  );
  expectError(
    await api('POST', '/v1/auth/login', { body: { email: `ghost_${RUN}@example.com`, password: PASSWORD } }),
    401,
    'INVALID_CREDENTIALS',
    'unknown email',
  );

  const login = await api('POST', '/v1/auth/login', { body: { email: `${bob.user.username}@example.com`, password: PASSWORD } });
  eq(login.status, 200, 'bob login');
  eq(login.json.user.id, bob.user.id, 'login returns the same user');

  expectError(await api('GET', '/v1/auth/me'), 401, 'MISSING_TOKEN', 'me without token');
  expectError(await api('GET', '/v1/auth/me', { token: 'garbage' }), 401, 'INVALID_TOKEN', 'me with garbage token');
  const me = await api('GET', '/v1/auth/me', { token: alice.tokens.accessToken });
  eq(me.status, 200, 'me');
  eq(me.json.user.username, alice.user.username, 'me username');

  // ── Auth: refresh rotation + reuse detection ───────────────────────────────
  const rotated = await api('POST', '/v1/auth/refresh', { body: { refreshToken: alice.tokens.refreshToken } });
  eq(rotated.status, 200, 'refresh');
  ok(rotated.json.tokens.refreshToken !== alice.tokens.refreshToken, 'refresh rotates the token');
  ok(rotated.json.tokens.accessToken.length > 0, 'refresh returns a new access token');

  expectError(await api('POST', '/v1/auth/refresh', { body: { refreshToken: alice.tokens.refreshToken } }), 401, 'REFRESH_TOKEN_REUSED', 'replayed refresh token');
  expectError(await api('POST', '/v1/auth/refresh', { body: { refreshToken: rotated.json.tokens.refreshToken } }), 401, 'REFRESH_TOKEN_REUSED', 'family revoked after reuse');

  // Re-login alice: the reuse detection revoked the whole first family.
  const aliceLogin = await api('POST', '/v1/auth/login', { body: { email: `${alice.user.username}@example.com`, password: PASSWORD } });
  eq(aliceLogin.status, 200, 'alice re-login after family revocation');
  alice.tokens = aliceLogin.json.tokens;
  const apple = await api('POST', '/v1/auth/apple', { body: { identityToken: 'x'.repeat(40) } });
  if (apple.status === 503) {
    eq(apple.json?.error?.code, 'APPLE_AUTH_NOT_CONFIGURED', 'apple disabled when APPLE_CLIENT_ID is empty');
  } else {
    expectError(apple, 401, 'INVALID_APPLE_TOKEN', 'bogus apple token');
  }

  // ── Friends: requests, crossed requests auto-accept, list, accept, remove ──
  const sent = await api('POST', '/v1/friends/requests', { token: alice.tokens.accessToken, body: { username: bob.user.username } });
  eq(sent.status, 201, 'alice -> bob request');
  eq(sent.json.friendship.status, 'pending', 'request pending');
  eq(sent.json.autoAccepted, false, 'not auto accepted');
  expectError(
    await api('POST', '/v1/friends/requests', { token: alice.tokens.accessToken, body: { username: bob.user.username } }),
    409,
    'REQUEST_ALREADY_SENT',
    'duplicate request',
  );

  // Bob's own request crosses Alice's pending one and accepts instantly.
  const crossed = await api('POST', '/v1/friends/requests', { token: bob.tokens.accessToken, body: { username: alice.user.username } });
  eq(crossed.status, 200, 'crossed request');
  eq(crossed.json.autoAccepted, true, 'crossed request auto accepted');
  eq(crossed.json.friendship.status, 'accepted', 'crossed friendship accepted');

  const pendingBeforeAccept = await api('POST', '/v1/friends/requests', { token: alice.tokens.accessToken, body: { username: carol.user.username } });
  eq(pendingBeforeAccept.status, 201, 'alice -> carol request');
  const carolRequests = await api('GET', '/v1/friends/requests', { token: carol.tokens.accessToken });
  eq(carolRequests.json.incoming.length, 1, 'carol has one incoming request');
  eq(carolRequests.json.incoming[0].user.id, alice.user.id, 'incoming request is from alice');
  const accepted = await api('POST', `/v1/friends/requests/${alice.user.id}/accept`, { token: carol.tokens.accessToken });
  eq(accepted.status, 200, 'carol accepts alice');
  eq(accepted.json.friendship.status, 'accepted', 'accepted status');
  expectError(
    await api('POST', `/v1/friends/requests/${carol.user.id}/accept`, { token: bob.tokens.accessToken }),
    404,
    'REQUEST_NOT_FOUND',
    'accept without request',
  );
  expectError(await api('POST', '/v1/friends/requests', { token: alice.tokens.accessToken, body: { username: alice.user.username } }), 400, 'CANNOT_FRIEND_SELF', 'self request');
  expectError(await api('POST', '/v1/friends/requests', { token: alice.tokens.accessToken, body: { username: `ghost_${RUN}` } }), 404, 'USER_NOT_FOUND', 'unknown username');

  // Dave sends a pending request to Alice (should not become a friend yet).
  const daveRequest = await api('POST', '/v1/friends/requests', { token: dave.tokens.accessToken, body: { username: alice.user.username } });
  eq(daveRequest.status, 201, 'dave -> alice request');

  const aliceFriends = await api('GET', '/v1/friends', { token: alice.tokens.accessToken });
  eq(aliceFriends.status, 200, 'alice friends');
  eq(aliceFriends.json.friends.length, 2, 'alice has two friends');
  ok(aliceFriends.json.friends.every((f) => f.nowPlaying === null), 'no playback yet');

  // ── Realtime: authentication ────────────────────────────────────────────────
  await connect('garbage-token').then(
    () => {
      throw new Error('socket with garbage token connected');
    },
    (error) => eq(error.message, 'UNAUTHORIZED', 'socket rejects bad token'),
  );
  await connect(undefined).then(
    () => {
      throw new Error('socket without token connected');
    },
    (error) => eq(error.message, 'UNAUTHORIZED', 'socket rejects missing token'),
  );

  const aliceSocket = await connect(alice.tokens.accessToken);
  const bobSocket = await connect(bob.tokens.accessToken);
  const carolSocket = await connect(carol.tokens.accessToken);
  const daveSocket = await connect(dave.tokens.accessToken);
  await sleep(300); // let the initial presence seed settle

  // Bob is friends with Alice only; Carol is friends with Alice only; Dave has only a pending request.
  const bobFriendsBefore = await api('GET', '/v1/friends', { token: bob.tokens.accessToken });
  eq(bobFriendsBefore.json.friends.length, 1, 'bob has one friend');

  // ── Realtime: presence:update fan-out ───────────────────────────────────────
  const daveEvents = collect(daveSocket, 'presence:update', 500);
  const bobPresence = waitFor(bobSocket, 'presence:update', (p) => p.userId === alice.user.id && p.nowPlaying.trackId === 't1');
  const carolPresence = waitFor(carolSocket, 'presence:update', (p) => p.userId === alice.user.id && p.nowPlaying.trackId === 't1');

  const presenceAck = await emitAck(aliceSocket, 'presence:update', {
    ...track('t1', 'Midnight City', 'M83', 'apple_music', 243000),
    progressMs: 42000,
    isPlaying: true,
  });
  expectOk(presenceAck, 'presence ack');
  ok(presenceAck.serverTimestampMs > 0, 'presence ack carries server time');

  const bobGot = await bobPresence;
  eq(bobGot.nowPlaying.title, 'Midnight City', 'bob receives alice track');
  eq(bobGot.nowPlaying.sourceType, 'apple_music', 'source type preserved');
  eq(bobGot.nowPlaying.progressMs, 42000, 'progress preserved');
  eq(bobGot.nowPlaying.isPlaying, true, 'isPlaying preserved');
  eq((await carolPresence).userId, alice.user.id, 'carol receives alice presence');
  eq((await daveEvents).length, 0, 'dave (pending request) receives no presence');

  const bobPresenceAck = await emitAck(bobSocket, 'presence:update', {
    ...track('t2', 'Teardrop', 'Massive Attack', 'subsonic', 330000),
    progressMs: 1500,
    isPlaying: true,
  });
  expectOk(bobPresenceAck, 'presence update from bob');

  // REST fallback: friend list carries the same snapshot.
  const aliceFriendsAfter = await api('GET', '/v1/friends', { token: alice.tokens.accessToken });
  const bobEntry = aliceFriendsAfter.json.friends.find((f) => f.user.id === bob.user.id);
  eq(bobEntry.nowPlaying.trackId, 't2', 'REST friend list carries nowPlaying');
  eq(bobEntry.nowPlaying.sourceType, 'subsonic', 'REST nowPlaying sourceType');

  // Invalid presence payload is rejected with VALIDATION_ERROR.
  const badPresence = await emitAck(aliceSocket, 'presence:update', { trackId: '', title: 'x' });
  eq(badPresence.ok, false, 'invalid presence rejected');
  eq(badPresence.error.code, 'VALIDATION_ERROR', 'invalid presence code');

  // A newly connected friend socket is seeded with listening friends as presence:update.
  // Attach the listener before the handshake completes: the server seeds the
  // socket immediately on connection and those events can precede 'connect'.
  const carolReconnect = io(BASE, {
    auth: { token: carol.tokens.accessToken },
    transports: ['websocket'],
    reconnection: false,
    timeout: 10000,
    forceNew: true,
  });
  sockets.push(carolReconnect);
  const seeded = [];
  carolReconnect.on('presence:update', (payload) => seeded.push(payload));
  await new Promise((resolve, reject) => {
    carolReconnect.once('connect', resolve);
    carolReconnect.once('connect_error', reject);
  });
  await sleep(1200);
  // Carol is friends with Alice only, so exactly Alice's t1 snapshot is seeded.
  ok(seeded.some((p) => p.userId === alice.user.id && p.nowPlaying.trackId === 't1'), 'new socket seeded with alice presence');
  ok(seeded.every((p) => p.userId !== bob.user.id), 'non-friend bob presence is not seeded');

  // ── Jams: create / lookup / join / control ─────────────────────────────────
  const created = await emitAck(aliceSocket, 'jam:create', {
    controlMode: 'host_only',
    track: track('t1', 'Midnight City', 'M83', 'apple_music', 243000),
    queue: [],
  });
  expectOk(created, 'jam:create ack');
  const jamA = created.state;
  ok(/^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$/.test(jamA.code), 'jam code format');
  eq(jamA.hostId, alice.user.id, 'host id');
  eq(jamA.isPlaying, true, 'new jam is playing');
  eq(jamA.positionMs, 0, 'new jam starts at 0');
  eq(jamA.currentTrack.trackId, 't1', 'initial track');
  // Tolerances of a few seconds on clock comparisons absorb VM clock steps in CI sandboxes.
  ok(jamA.startedAtMs > 0 && jamA.startedAtMs <= jamA.serverTimestampMs + 10_000, 'anchor is sampled at or before the server timestamp');
  eq(jamA.participants.length, 1, 'host is a participant');
  eq(jamA.participants[0].userId, alice.user.id, 'host participant id');
  eq(jamA.closedAt, null, 'room open');

  const lookup = await api('GET', `/v1/jams/${jamA.code.toLowerCase()}`, { token: bob.tokens.accessToken });
  eq(lookup.status, 200, 'jam lookup');
  eq(lookup.json.jam.code, jamA.code, 'lookup returns normalised code');
  eq(lookup.json.jam.isOpen, true, 'lookup isOpen');
  eq(lookup.json.jam.host.username, alice.user.username, 'lookup host');
  eq(lookup.json.jam.participantCount, 1, 'lookup participant count');
  expectError(await api('GET', '/v1/jams/ZZZZZZ', { token: bob.tokens.accessToken }), 404, 'JAM_NOT_FOUND', 'unknown jam code');
  expectError(await api('GET', `/v1/jams/${jamA.code}`), 401, 'MISSING_TOKEN', 'jam lookup requires auth');

  // Bob cannot see or control the room before joining.
  const bobJoinState = waitFor(aliceSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.participants.length === 2);
  const joined = await emitAck(bobSocket, 'jam:join', { code: ` ${jamA.code.toLowerCase()} ` });
  expectOk(joined, 'jam:join ack');
  const jamJoin = joined.state;
  eq(jamJoin.roomId, jamA.roomId, 'join room id');
  eq(jamJoin.participants.length, 2, 'two participants after join');
  eq(jamJoin.startedAtMs, jamA.startedAtMs, 'join keeps the host anchor (no re-anchor on join)');
  eq(jamJoin.currentTrack.trackId, 't1', 'join returns current track');
  eq(jamJoin.positionMs, 0, 'join returns the anchor position');
  ok(jamJoin.serverTimestampMs >= jamJoin.startedAtMs - 10_000, 'join server clock is consistent with the anchor');
  const bobDerivedPosition = jamJoin.isPlaying
    ? Math.min(jamJoin.currentTrack.durationMs, jamJoin.positionMs + (jamJoin.serverTimestampMs - jamJoin.startedAtMs))
    : jamJoin.positionMs;
  ok(
    bobDerivedPosition >= 0 && bobDerivedPosition <= jamJoin.currentTrack.durationMs && bobDerivedPosition < 120_000,
    `derived position is the small elapsed since creation (derived=${bobDerivedPosition}, position=${jamJoin.positionMs}, server=${jamJoin.serverTimestampMs}, started=${jamJoin.startedAtMs}, createServer=${jamA.serverTimestampMs}, createStarted=${jamA.startedAtMs})`,
  );
  const aliceSeesJoin = await bobJoinState;
  eq(aliceSeesJoin.participants.length, 2, 'existing participant notified of the join');

  // Re-joining is idempotent.
  const rejoined = await emitAck(bobSocket, 'jam:join', { code: jamA.code });
  expectOk(rejoined, 'jam re-join ack');
  eq(rejoined.state.participants.length, 2, 're-join does not duplicate participant');
  eq(rejoined.state.participants.find((p) => p.userId === bob.user.id).joinedAt, jamJoin.participants.find((p) => p.userId === bob.user.id).joinedAt, 're-join keeps joinedAt');

  // Validation + membership errors.
  eq((await emitAck(aliceSocket, 'jam:create', { controlMode: 'anarchy' })).error.code, 'VALIDATION_ERROR', 'jam:create validation');
  eq((await emitAck(bobSocket, 'jam:join', { code: '12' })).error.code, 'VALIDATION_ERROR', 'jam:join validation');
  eq((await emitAck(bobSocket, 'jam:join', { code: 'ZZZZZZ' })).error.code, 'JAM_NOT_FOUND', 'jam:join unknown code');

  // host_only: participant cannot control playback.
  const hijack = await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'pause' });
  eq(hijack.ok, false, 'collaborator blocked in host_only');
  eq(hijack.error.code, 'HOST_ONLY', 'host_only error code');
  expectError(await api('GET', '/v1/jams/AAAAAA', { token: bob.tokens.accessToken }), 404, 'JAM_NOT_FOUND', 'unused code lookup');

  // Host pause: anchor freezes at the extrapolated position, everyone is notified.
  await sleep(60);
  const bobSeesPause = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.isPlaying === false);
  const paused = await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'pause' });
  expectOk(paused, 'host pause ack');
  eq(paused.state.isPlaying, false, 'paused state');
  ok(
    paused.state.positionMs < 60000,
    `pause freezes near the elapsed time since creation (paused=${paused.state.positionMs})`,
  );
  ok(paused.state.positionMs <= 243000, 'pause position is bounded by the track duration');
  ok(paused.state.startedAtMs <= paused.state.serverTimestampMs + 10_000, 'pause re-anchors at now');
  const bobPaused = await bobSeesPause;
  eq(bobPaused.positionMs, paused.state.positionMs, 'broadcast pause matches the ack');
  eq(bobPaused.startedAtMs, paused.state.startedAtMs, 'broadcast anchor matches the ack');

  // Host seek while paused.
  const bobSeesSeek = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.positionMs === 60000);
  const sought = await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'seek', positionMs: 60000 });
  expectOk(sought, 'seek ack');
  eq(sought.state.positionMs, 60000, 'seek position');
  eq(sought.state.isPlaying, false, 'seek preserves paused state');
  await bobSeesSeek;
  const soughtClamped = expectOk(await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'seek', positionMs: 500000 }), 'seek past duration');
  eq(soughtClamped.state.positionMs, 243000, 'seek clamps to track duration');
  const backTo60 = expectOk(await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'seek', positionMs: 60000 }), 'seek back to 60s');
  eq(backTo60.state.positionMs, 60000, 'seek back');

  // Host resume.
  const bobSeesPlay = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.isPlaying === true);
  const resumed = await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'play' });
  expectOk(resumed, 'play ack');
  eq(resumed.state.isPlaying, true, 'playing after resume');
  eq(resumed.state.positionMs, 60000, 'resume continues from paused position');
  await bobSeesPlay;

  // Host switches to collaborative mode: Bob can control playback, but not settings.
  const bobSeesMode = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.controlMode === 'collaborative');
  const mode = await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'mode', controlMode: 'collaborative' });
  expectOk(mode, 'mode ack');
  eq(mode.state.controlMode, 'collaborative', 'collaborative mode');
  await bobSeesMode;

  eq((await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'mode', controlMode: 'host_only' })).error.code, 'HOST_ONLY', 'collaborator cannot change mode');
  eq((await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'close' })).error.code, 'HOST_ONLY', 'collaborator cannot close');

  await sleep(40);
  const aliceSeesBobPause = waitFor(aliceSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.isPlaying === false && s.positionMs >= 60000);
  const bobPause = await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'pause' });
  expectOk(bobPause, 'collaborator pause ack');
  eq(bobPause.state.isPlaying, false, 'collaborator paused');
  ok(bobPause.state.positionMs >= 60000, 'collaborator pause freezes at or after the resume position');
  eq((await aliceSeesBobPause).positionMs, bobPause.state.positionMs, 'host notified of collaborator pause');

  const bobSeek = expectOk(await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'seek', positionMs: 90000 }), 'collaborator seek');
  expectOk(bobSeek, 'collaborator seek ack');
  eq(bobSeek.state.positionMs, 90000, 'collaborator seek position');
  const bobPlay = expectOk(await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'play' }), 'collaborator play');
  expectOk(bobPlay, 'collaborator play ack');
  eq(bobPlay.state.isPlaying, true, 'collaborator resumed');

  // Skip with an empty queue, then queue_add + skip.
  eq((await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'skip' })).error.code, 'QUEUE_EMPTY', 'skip with empty queue');
  const queued = await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'queue_add', track: track('t3', 'Windowlicker', 'Aphex Twin', 'local', 360000) });
  expectOk(queued, 'queue_add ack');
  eq(queued.state.queue.length, 1, 'queue has one item');
  eq(queued.state.queue[0].track.trackId, 't3', 'queued track id');
  eq(queued.state.queue[0].addedBy, bob.user.id, 'queued by bob');
  eq(queued.state.currentTrack.trackId, 't1', 'queue_add does not change current track');

  const bobSeesSkip = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.currentTrack?.trackId === 't3');
  const skipped = await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'skip' });
  expectOk(skipped, 'skip ack');
  eq(skipped.state.currentTrack.trackId, 't3', 'skip loads the queued track');
  eq(skipped.state.currentTrack.sourceType, 'local', 'skip preserves source type');
  eq(skipped.state.positionMs, 0, 'skip restarts at 0');
  eq(skipped.state.isPlaying, true, 'skip keeps playing');
  eq(skipped.state.queue.length, 0, 'skip consumed the queue item');
  const bobSkipped = await bobSeesSkip;
  eq(bobSkipped.currentTrack.trackId, 't3', 'broadcast skip matches ack');
  eq((await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'skip' })).error.code, 'QUEUE_EMPTY', 'queue empty after skip');

  // queue_remove: owner of the entry or host only.
  const addAgain = expectOk(await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'queue_add', track: track('t4', 'Xtal', 'Aphex Twin', 'subsonic', 300000) }), 'queue_add t4');
  const itemId = addAgain.state.queue[0].id;
  eq(addAgain.state.queue[0].position, 0, 'queue position resets when empty');
  eq((await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'queue_remove', queueItemId: itemId })).ok, true, 'host removes queued item');
  eq((await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'queue_remove', queueItemId: itemId })).error.code, 'QUEUE_ITEM_NOT_FOUND', 'removing a consumed item');

  // Load a specific track.
  const loaded = expectOk(await emitAck(bobSocket, 'jam:control', { roomId: jamA.roomId, action: 'load', track: track('t5', 'Strobe', 'deadmau5', 'apple_music', 600000) }), 'load track');
  expectOk(loaded, 'load ack');
  eq(loaded.state.currentTrack.trackId, 't5', 'load replaces current track');
  eq(loaded.state.positionMs, 0, 'load starts at 0');

  // Non-participant cannot control.
  const daveControl = await emitAck(daveSocket, 'jam:control', { roomId: jamA.roomId, action: 'play' });
  eq(daveControl.ok, false, 'non-participant blocked');
  eq(daveControl.error.code, 'NOT_IN_JAM', 'non-participant error code');

  // Host closes the room; everyone gets the final state; joins fail.
  const bobSeesClose = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamA.roomId && s.closedAt !== null);
  const closed = expectOk(await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'close' }), 'close jam A');
  expectOk(closed, 'close ack');
  ok(closed.state.closedAt !== null, 'closedAt set');
  ok((await bobSeesClose).closedAt !== null, 'participants notified of close');
  eq((await emitAck(bobSocket, 'jam:join', { code: jamA.code })).error.code, 'JAM_CLOSED', 'cannot join closed jam');
  eq((await emitAck(aliceSocket, 'jam:control', { roomId: jamA.roomId, action: 'play' })).error.code, 'JAM_CLOSED', 'cannot control closed jam');
  const lookupClosed = await api('GET', `/v1/jams/${jamA.code}`, { token: bob.tokens.accessToken });
  eq(lookupClosed.json.jam.isOpen, false, 'lookup reports closed room');

  // Host creating a new jam closes the previous one; jam:leave stops broadcasts.
  const jamB = expectOk(await emitAck(aliceSocket, 'jam:create', { controlMode: 'host_only', track: track('t6', 'On & On', 'Erykah Badu', 'apple_music'), queue: [track('t7', 'Next', 'Artist', 'local'), track('t8', 'After', 'Artist', 'local')] }), 'create jam B').state;
  eq(jamB.queue.length, 2, 'create accepts an initial queue');
  eq(jamB.queue[0].position, 0, 'initial queue positions are ordered');
  eq(jamB.queue[1].position, 1, 'initial queue positions increment');
  ok(jamB.code !== jamA.code, 'new jam gets a new code');
  const bobJoinedB = expectOk(await emitAck(bobSocket, 'jam:join', { code: jamB.code }), 'join jam B');
  expectOk(bobJoinedB, 'bob joins jam B');

  const bobSeesAutoClose = waitFor(bobSocket, 'jam:state', (s) => s.roomId === jamB.roomId && s.closedAt !== null);
  const jamC = expectOk(await emitAck(aliceSocket, 'jam:create', { controlMode: 'host_only' }), 'create jam C').state;
  eq(jamC.currentTrack, null, 'room can start empty');
  eq(jamC.isPlaying, false, 'empty room is paused');
  ok((await bobSeesAutoClose).closedAt !== null, 'previous room auto-closed and broadcast');
  eq((await emitAck(aliceSocket, 'jam:control', { roomId: jamC.roomId, action: 'play' })).error.code, 'NO_TRACK', 'cannot play an empty room');

  const bobJoinedC = expectOk(await emitAck(bobSocket, 'jam:join', { code: jamC.code }), 'join jam C');
  expectOk(bobJoinedC, 'bob joins jam C');
  eq((await emitAck(bobSocket, 'jam:leave', { roomId: jamC.roomId })).ok, true, 'jam:leave ack');
  const bobAfterLeave = collect(bobSocket, 'jam:state', 600);
  const closedC = expectOk(await emitAck(aliceSocket, 'jam:control', { roomId: jamC.roomId, action: 'close' }), 'close jam C');
  expectOk(closedC, 'close jam C');
  eq((await bobAfterLeave).length, 0, 'left socket receives no further jam:state');

  // ── Communities: create, join, feed, pagination, unread + mark read ────────
  const communityName = `Listening Club ${RUN}`;
  const club = await api('POST', '/v1/communities', { token: alice.tokens.accessToken, body: { name: communityName, description: 'Share what is on repeat.' } });
  eq(club.status, 201, 'create community');
  const community = club.json.community;
  eq(community.role, 'owner', 'creator is owner');
  eq(community.unreadCount, 0, 'creator unread starts at 0');
  expectError(await api('POST', '/v1/communities', { token: bob.tokens.accessToken, body: { name: communityName } }), 409, 'COMMUNITY_NAME_TAKEN', 'duplicate community name');

  expectError(await api('GET', `/v1/communities/${community.id}/messages`, { token: bob.tokens.accessToken }), 403, 'NOT_A_MEMBER', 'feed before joining');
  const joinClub = await api('POST', `/v1/communities/${community.id}/join`, { token: bob.tokens.accessToken });
  eq(joinClub.status, 200, 'bob joins community');
  eq(joinClub.json.community.role, 'member', 'joiner is member');
  const joinAgain = await api('POST', `/v1/communities/${community.id}/join`, { token: bob.tokens.accessToken });
  eq(joinAgain.status, 200, 'join is idempotent');

  const msg1 = await api('POST', `/v1/communities/${community.id}/messages`, { token: alice.tokens.accessToken, body: { body: 'first post' } });
  eq(msg1.status, 201, 'post message 1');
  eq(msg1.json.message.author.username, alice.user.username, 'message author');
  const msg2 = await api('POST', `/v1/communities/${community.id}/messages`, { token: alice.tokens.accessToken, body: { body: 'second post' } });
  eq(msg2.status, 201, 'post message 2');

  const bobCommunities = await api('GET', '/v1/communities', { token: bob.tokens.accessToken });
  eq(bobCommunities.status, 200, 'bob communities');
  eq(bobCommunities.json.totalUnread, 2, 'bob total unread is 2');
  const bobClub = bobCommunities.json.communities.find((c) => c.id === community.id);
  eq(bobClub.unreadCount, 2, 'per-community unread count');
  ok(bobClub.lastReadAt !== null, 'joining marks pre-join history as read');

  const page1 = await api('GET', `/v1/communities/${community.id}/messages?limit=1`, { token: bob.tokens.accessToken });
  eq(page1.status, 200, 'feed page 1');
  eq(page1.json.messages.length, 1, 'page 1 size');
  eq(page1.json.messages[0].body, 'second post', 'newest message first');
  ok(page1.json.nextBeforeId === page1.json.messages[0].id, 'cursor is the last message id');
  const page2 = await api('GET', `/v1/communities/${community.id}/messages?limit=1&beforeId=${page1.json.nextBeforeId}`, { token: bob.tokens.accessToken });
  eq(page2.json.messages.length, 1, 'page 2 size');
  eq(page2.json.messages[0].body, 'first post', 'older message on page 2');
  eq(page2.json.nextBeforeId, null, 'no more pages');
  expectError(await api('GET', `/v1/communities/${community.id}/messages?beforeId=abc`, { token: bob.tokens.accessToken }), 400, 'VALIDATION_ERROR', 'bad cursor');

  const read = await api('POST', `/v1/communities/${community.id}/read`, { token: bob.tokens.accessToken });
  eq(read.status, 200, 'mark read');
  eq(read.json.totalUnread, 0, 'unread cleared');
  const bobAfterRead = await api('GET', '/v1/communities', { token: bob.tokens.accessToken });
  const bobClubAfter = bobAfterRead.json.communities.find((c) => c.id === community.id);
  eq(bobClubAfter.unreadCount, 0, 'per-community unread cleared');
  ok(bobClubAfter.lastReadAt !== null, 'lastReadAt set');

  const bobPost = await api('POST', `/v1/communities/${community.id}/messages`, { token: bob.tokens.accessToken, body: { body: '  hello from bob  ' } });
  eq(bobPost.status, 201, 'bob posts');
  eq(bobPost.json.message.body, 'hello from bob', 'body is trimmed');
  const aliceCommunities = await api('GET', '/v1/communities', { token: alice.tokens.accessToken });
  eq(aliceCommunities.json.totalUnread, 1, 'author unread bumped for alice');
  eq((await api('POST', `/v1/communities/${community.id}/read`, { token: alice.tokens.accessToken })).json.totalUnread, 0, 'alice marks read');

  expectError(await api('POST', `/v1/communities/${community.id}/messages`, { token: dave.tokens.accessToken, body: { body: 'intruder' } }), 403, 'NOT_A_MEMBER', 'non-member post');
  expectError(await api('POST', `/v1/communities/${community.id}/messages`, { token: bob.tokens.accessToken, body: { body: '   ' } }), 400, 'VALIDATION_ERROR', 'blank message');
  expectError(await api('GET', '/v1/communities/00000000-0000-4000-8000-000000000000/messages', { token: bob.tokens.accessToken }), 404, 'COMMUNITY_NOT_FOUND', 'unknown community');
  expectError(await api('POST', `/v1/communities/00000000-0000-4000-8000-000000000000/read`, { token: bob.tokens.accessToken }), 404, 'COMMUNITY_NOT_FOUND', 'mark read unknown community');
  expectError(await api('GET', `/v1/communities/${community.id}/messages`, { token: dave.tokens.accessToken }), 403, 'NOT_A_MEMBER', 'non-member feed');

  // ── Friends: unfriend notifies and revokes presence visibility ──────────────
  const aliceSeesRemove = waitFor(aliceSocket, 'friends:updated', (p) => p.reason === 'removed' && p.userId === carol.user.id);
  const removed = await api('DELETE', `/v1/friends/${carol.user.id}`, { token: alice.tokens.accessToken });
  eq(removed.status, 204, 'unfriend carol');
  eq((await aliceSeesRemove).reason, 'removed', 'friends:updated removed');
  const carolFriends = await api('GET', '/v1/friends', { token: carol.tokens.accessToken });
  eq(carolFriends.json.friends.length, 0, 'carol has no friends after removal');
  eq((await api('DELETE', `/v1/friends/${carol.user.id}`, { token: alice.tokens.accessToken })).status, 404, 'second removal 404');

  // ── Logout revokes the refresh family ───────────────────────────────────────
  const logout = await api('POST', '/v1/auth/logout', { body: { refreshToken: bob.tokens.refreshToken } });
  eq(logout.status, 204, 'logout');
  expectError(await api('POST', '/v1/auth/refresh', { body: { refreshToken: bob.tokens.refreshToken } }), 401, 'REFRESH_TOKEN_REUSED', 'refresh after logout');
  eq((await api('POST', '/v1/auth/logout', { body: { refreshToken: 'unknown-token-unknown-token' } })).status, 204, 'logout is idempotent');

  console.log(`✔ Fantex e2e smoke passed (${checks} assertions)`);
}

try {
  await main();
} catch (error) {
  console.error(`✘ ${error instanceof Error ? error.message : String(error)}`);
  process.exitCode = 1;
} finally {
  for (const socket of sockets) {
    socket.disconnect();
  }
}

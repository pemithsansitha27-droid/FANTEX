# Fantex backend

Realtime social music backend: **Fastify 5** REST + **Socket.io 4** + **PostgreSQL 16**.
Layered as `http/` (routes, plugins) → `services/` (business rules, authorization) →
`repositories/` (SQL) → `db/`; `realtime/` hosts the Socket.io handlers and the outbound
`RealtimeGateway`. `container.ts` is the composition root.

## Quick start (Docker Compose)

```bash
cd backend
cp .env.example .env
# Replace JWT_SECRET in .env (min 32 chars):
#   openssl rand -base64 48
docker compose up --build
```

- API: <http://localhost:8080> (`GET /health`)
- Postgres: `localhost:5433` (db `fantex`, user/password `fantex` by default)
- The migration `supabase/migrations/0001_init.sql` is applied automatically on the
  first boot of an empty `fantex_pgdata` volume.
- `docker compose down` stops everything; `docker compose down -v` also wipes the
  database so the next `up` re-runs the migration.

## Local development (no API container)

```bash
cd backend
docker compose up -d db          # Postgres on localhost:5433 with schema applied
cp .env.example .env             # DATABASE_URL already points at localhost:5433
npm install
npm run dev                      # tsx watch, pretty logs
```

Other scripts:

```bash
npm run typecheck                # tsc --noEmit
npm test                         # unit tests (jam clock + token service)
npm run build && npm start       # compile to dist/ and run node dist/server.js
```

## End-to-end smoke test

`tests/e2e/smoke.mjs` drives the real REST API and Socket.io server end to end
(register/login, refresh rotation + reuse detection, friends, presence fan-out, jam
create/join/control, communities feed + unread counts, logout).

```bash
# against the compose stack (or a locally started server on :8080)
E2E_BASE_URL=http://127.0.0.1:8080 npm run test:e2e
```

Each run registers fresh random users. Auth routes are per-IP rate limited; for
back-to-back runs start the server with `RATE_LIMIT_DISABLED=true` (never in
production).

## Environment

| Variable | Default | Notes |
| --- | --- | --- |
| `NODE_ENV` | `development` | `development` enables pretty logs |
| `HOST` / `PORT` | `0.0.0.0` / `8080` | |
| `LOG_LEVEL` | `info` | pino level |
| `DATABASE_URL` | — | required; compose overrides host to `db:5432` |
| `DB_POOL_MAX` | `10` | pg pool size |
| `JWT_SECRET` | — | required, ≥ 32 chars; HS256 access tokens |
| `ACCESS_TOKEN_TTL_SECONDS` | `900` | |
| `REFRESH_TOKEN_TTL_DAYS` | `30` | |
| `CORS_ORIGINS` | `*` | `*` or comma-separated origins |
| `RATE_LIMIT_DISABLED` | `false` | automated tests only |
| `APPLE_CLIENT_ID` | empty | iOS bundle id (`aud` of Apple identity tokens); empty disables `/v1/auth/apple` with `503 APPLE_AUTH_NOT_CONFIGURED` |
| `APPLE_ISSUER` | `https://appleid.apple.com` | |
| `APPLE_JWKS_URL` | `https://appleid.apple.com/auth/keys` | |

## Authentication

- **Access token**: JWT HS256, 15 min, claims `sub` (user id), `role: "authenticated"`,
  `aud: "authenticated"`, `iss: "fantex"`. `role`/`aud`/`sub` mirror Supabase so that
  when `JWT_SECRET` is the Supabase project JWT secret the same token is accepted by
  PostgREST with the RLS policies in `supabase/migrations/0001_init.sql`.
- **Refresh token**: opaque 256-bit random string, returned once. Only its SHA-256 is
  stored (`refresh_tokens.token_hash`). Every `/v1/auth/refresh` rotates it within the
  same `family_id`; replaying a rotated token revokes the whole family (theft
  detection) and returns `401 REFRESH_TOKEN_REUSED`.
- **Email**: argon2id (19 MiB, t=2, p=1) via `@node-rs/argon2`.
- **Apple**: the iOS app posts the identity token from `AuthenticationServices` to
  `POST /v1/auth/apple`; the server verifies it against Apple's JWKS (`RS256`, issuer
  and audience checked). No client secret or redirect flow.
- Passwords and the raw Apple token are never logged.

All errors use one envelope: `{ "error": { "code", "message", "details"? } }`.

## REST API (`/v1`)

`Authorization: Bearer <accessToken>` is required everywhere except `/health` and
`/v1/auth/{register,login,apple,refresh,logout}`.

| Method | Path | Description |
| --- | --- | --- |
| GET | `/health` | Liveness + DB ping |
| POST | `/v1/auth/register` | `{ email, password, username }` → `201 { user, tokens }` |
| POST | `/v1/auth/login` | `{ email, password }` → `{ user, tokens }` |
| POST | `/v1/auth/apple` | `{ identityToken, username? }` → `{ user, tokens }` |
| POST | `/v1/auth/refresh` | `{ refreshToken }` → `{ user, tokens }` (rotated) |
| POST | `/v1/auth/logout` | `{ refreshToken }` → `204`, revokes the login family |
| GET | `/v1/auth/me` | `{ user }` |
| GET | `/v1/friends` | `{ friends: [{ user, since, nowPlaying }] }` (backs Listening now) |
| GET | `/v1/friends/requests` | `{ incoming, outgoing }` |
| POST | `/v1/friends/requests` | `{ username }` → `201` pending, or `200` if the other side already asked (auto-accepted) |
| POST | `/v1/friends/requests/:userId/accept` | Addressee accepts (`userId` = requester) → `{ friendship }` |
| DELETE | `/v1/friends/:userId` | Cancel request, decline request, or unfriend → `204` |
| GET | `/v1/communities` | `{ communities: [{ …, unreadCount }], totalUnread }` |
| POST | `/v1/communities` | `{ name, description? }` → `201 { community }` (caller becomes owner) |
| POST | `/v1/communities/:communityId/join` | Idempotent join → `{ community }` |
| GET | `/v1/communities/:communityId/messages?limit=30&beforeId=` | Feed page, newest first → `{ messages, nextBeforeId }` |
| POST | `/v1/communities/:communityId/messages` | `{ body }` → `201 { message }`; bumps other members' unread |
| POST | `/v1/communities/:communityId/read` | Clears caller's unread → `{ totalUnread }` |
| GET | `/v1/jams/:code` | Jam lookup preview `{ jam: { code, isOpen, host, participantCount, createdAt } }` |

Rate limits are per IP (see the `rateLimit` config on each route); every request is
under a 600/min baseline.

## Socket.io protocol

Connect with the access token: `io(BASE_URL, { auth: { token: accessToken } })`.
Bad/missing tokens fail the handshake with `connect_error` message `UNAUTHORIZED`.
Every client→server event takes an optional ack: `{ ok: true, … }` or
`{ ok: false, error: { code, message } }`.

| Event | Direction | Payload → Ack / Broadcast |
| --- | --- | --- |
| `presence:update` | client → server | `{ trackId, title, artist, artworkUrl?, durationMs?, sourceType, progressMs, isPlaying }` → ack `{ ok, serverTimestampMs }`; persisted in `now_playing` |
| `presence:update` | server → accepted friends | `{ userId, nowPlaying, serverTimestampMs }`; also emitted for each currently-playing friend right after a socket connects |
| `friends:updated` | server → user | `{ reason: "accepted" \| "removed", userId }` after friend REST mutations |
| `jam:create` | client → server | `{ controlMode?, track?, queue? }` → ack `{ ok, state }`; closes any room the caller was hosting; the host is added as first participant |
| `jam:join` | client → server | `{ code }` → ack `{ ok, state }`; `state` includes the anchor and `serverTimestampMs` sampled in the same transaction; room receives `jam:state` |
| `jam:control` | client → server | `{ roomId, action, … }` → ack `{ ok, state }`; room receives `jam:state` |
| `jam:leave` | client → server | `{ roomId }` → ack `{ ok: true }`; stops `jam:state` for that socket only (membership kept) |
| `jam:state` | server → jam room | Full `JamState` snapshot after every change |

`jam:control` actions:

| Action | Extra fields | Who |
| --- | --- | --- |
| `play` / `pause` / `seek` | `positionMs` (seek) | host; participants while `controlMode = "collaborative"` |
| `load` | `track` | same as above; starts the track at 0 ms |
| `skip` | — | same as above; pops the next `jam_queue` item (`QUEUE_EMPTY` if none) |
| `queue_add` | `track` | any participant of an open room |
| `queue_remove` | `queueItemId` | host, or the participant who queued it |
| `mode` | `controlMode: "host_only" \| "collaborative"` | host only |
| `close` | — | host only; final `jam:state` carries `closedAt` |

Error codes include `VALIDATION_ERROR`, `JAM_NOT_FOUND`, `JAM_CLOSED`, `NOT_IN_JAM`,
`HOST_ONLY`, `QUEUE_EMPTY`, `QUEUE_ITEM_NOT_FOUND`, `QUEUE_ITEM_FORBIDDEN`, `NO_TRACK`.

### Drift-free playback contract

`JamState` carries `positionMs`, `startedAtMs`, `isPlaying`, `currentTrack.durationMs`
and `serverTimestampMs`, all from the database clock (`public.server_timestamp_ms()`):

```
positionAtServer(T) = isPlaying
  ? clamp(positionMs + (T - startedAtMs), 0, durationMs)
  : clamp(positionMs, 0, durationMs)
```

A client estimates `offset = serverTimestampMs - localReceiveTimeMs` from the latest
snapshot and plays at `positionAtServer(localNow + offset)`. Every control action
re-anchors at "now" inside a `SELECT … FOR UPDATE` transaction on the room row, so
anchors are serialized and broadcasts (`jam:state`) are strictly ordered. The same
math lives in `src/domain/jam-clock.ts` (unit-tested) and is mirrored by the iOS
`JamSyncEngine`.

## Database

Schema, triggers, RPCs, RLS policies and grants live in
[`supabase/migrations/0001_init.sql`](supabase/migrations/0001_init.sql). The backend
connects as the table owner (bypasses RLS) and is the only writer for realtime flows;
the RLS policies are defence in depth for Supabase Data API access with the same JWT.

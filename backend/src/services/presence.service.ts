import type { Pool } from 'pg';
import { serverNowMs } from '../db/pool.js';
import { REALTIME_EVENTS } from '../domain/realtime.js';
import type { NowPlayingInput, PresenceUpdatePayload } from '../domain/types.js';
import type { NowPlayingRepository } from '../repositories/now-playing.repository.js';
import type { RealtimeGateway } from '../realtime/gateway.js';

export class PresenceService {
  constructor(
    private readonly pool: Pool,
    private readonly nowPlaying: NowPlayingRepository,
    private readonly gateway: RealtimeGateway,
  ) {}

  /**
   * Persists the caller's playback snapshot and pushes it to every accepted
   * friend as `presence:update`. The stored row also backs GET /v1/friends.
   */
  async update(userId: string, input: NowPlayingInput): Promise<PresenceUpdatePayload> {
    const nowPlaying = await this.nowPlaying.upsert(this.pool, userId, input);
    const serverTimestampMs = await serverNowMs(this.pool);
    const payload: PresenceUpdatePayload = { userId, nowPlaying, serverTimestampMs };

    await this.gateway.emitToFriends(userId, REALTIME_EVENTS.presenceUpdate, payload);
    return payload;
  }

  /** Every accepted friend currently playing, used to seed a freshly connected socket. */
  async listFriendsListening(userId: string): Promise<PresenceUpdatePayload[]> {
    const rows = await this.nowPlaying.listListeningFriends(this.pool, userId);
    if (rows.length === 0) {
      return [];
    }
    const serverTimestampMs = await serverNowMs(this.pool);
    return rows.map((row) => ({
      userId: row.userId,
      nowPlaying: row.nowPlaying,
      serverTimestampMs,
    }));
  }
}

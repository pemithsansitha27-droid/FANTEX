import type { Db } from '../db/pool.js';
import type { NowPlayingDto, NowPlayingInput, SourceType } from '../domain/types.js';

export type NowPlayingRow = {
  user_id: string;
  track_id: string;
  title: string;
  artist: string;
  artwork_url: string | null;
  duration_ms: number | null;
  source_type: SourceType;
  progress_ms: number;
  is_playing: boolean;
  updated_at: Date;
};

export function mapNowPlayingRow(row: NowPlayingRow): NowPlayingDto {
  return {
    trackId: row.track_id,
    title: row.title,
    artist: row.artist,
    artworkUrl: row.artwork_url,
    durationMs: row.duration_ms,
    sourceType: row.source_type,
    progressMs: row.progress_ms,
    isPlaying: row.is_playing,
    updatedAt: row.updated_at.toISOString(),
  };
}

const NOW_PLAYING_COLUMNS =
  'user_id, track_id, title, artist, artwork_url, duration_ms, source_type, progress_ms, is_playing, updated_at';

export class NowPlayingRepository {
  async upsert(db: Db, userId: string, input: NowPlayingInput): Promise<NowPlayingDto> {
    const { rows } = await db.query<NowPlayingRow>(
      `insert into public.now_playing
         (user_id, track_id, title, artist, artwork_url, duration_ms, source_type, progress_ms, is_playing)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
       on conflict (user_id) do update
         set track_id = excluded.track_id,
             title = excluded.title,
             artist = excluded.artist,
             artwork_url = excluded.artwork_url,
             duration_ms = excluded.duration_ms,
             source_type = excluded.source_type,
             progress_ms = excluded.progress_ms,
             is_playing = excluded.is_playing,
             updated_at = now()
       returning ${NOW_PLAYING_COLUMNS}`,
      [
        userId,
        input.trackId,
        input.title,
        input.artist,
        input.artworkUrl,
        input.durationMs,
        input.sourceType,
        input.progressMs,
        input.isPlaying,
      ],
    );
    return mapNowPlayingRow(rows[0]!);
  }

  /**
   * Accepted friends of `userId` who are currently playing something, newest
   * first. Used to seed a socket right after it connects.
   */
  async listListeningFriends(
    db: Db,
    userId: string,
  ): Promise<Array<{ userId: string; nowPlaying: NowPlayingDto }>> {
    const { rows } = await db.query<NowPlayingRow>(
      `select np.user_id, np.track_id, np.title, np.artist, np.artwork_url, np.duration_ms,
              np.source_type, np.progress_ms, np.is_playing, np.updated_at
         from public.friendships f
         join public.now_playing np
           on np.user_id = case when f.user_id = $1 then f.friend_id else f.user_id end
        where f.status = 'accepted'
          and (f.user_id = $1 or f.friend_id = $1)
          and np.is_playing = true
        order by np.updated_at desc`,
      [userId],
    );
    return rows.map((row) => ({ userId: row.user_id, nowPlaying: mapNowPlayingRow(row) }));
  }
}

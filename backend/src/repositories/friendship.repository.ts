import type { Db } from '../db/pool.js';
import type {
  FriendDto,
  FriendRequestDto,
  FriendshipDto,
  FriendshipStatus,
  NowPlayingDto,
  SourceType,
} from '../domain/types.js';
import type { UserRow } from './user.repository.js';

export type FriendshipRow = {
  user_id: string;
  friend_id: string;
  status: FriendshipStatus;
  created_at: Date;
  updated_at: Date;
  accepted_at: Date | null;
};

type FriendListRow = UserRow & {
  accepted_at: Date;
  np_track_id: string | null;
  np_title: string | null;
  np_artist: string | null;
  np_artwork_url: string | null;
  np_duration_ms: number | null;
  np_source_type: SourceType | null;
  np_progress_ms: number | null;
  np_is_playing: boolean | null;
  np_updated_at: Date | null;
};

type RequestRow = UserRow & { requested_at: Date };

export function mapFriendshipRow(row: FriendshipRow): FriendshipDto {
  return {
    requesterId: row.user_id,
    addresseeId: row.friend_id,
    status: row.status,
    createdAt: row.created_at.toISOString(),
    acceptedAt: row.accepted_at ? row.accepted_at.toISOString() : null,
  };
}

function mapFriendRow(row: FriendListRow): FriendDto {
  let nowPlaying: NowPlayingDto | null = null;
  if (row.np_track_id !== null && row.np_source_type !== null && row.np_updated_at !== null) {
    nowPlaying = {
      trackId: row.np_track_id,
      title: row.np_title ?? '',
      artist: row.np_artist ?? '',
      artworkUrl: row.np_artwork_url,
      durationMs: row.np_duration_ms,
      sourceType: row.np_source_type,
      progressMs: row.np_progress_ms ?? 0,
      isPlaying: row.np_is_playing ?? false,
      updatedAt: row.np_updated_at.toISOString(),
    };
  }

  return {
    user: {
      id: row.id,
      username: row.username,
      avatarUrl: row.avatar_url,
      createdAt: row.created_at.toISOString(),
    },
    since: row.accepted_at.toISOString(),
    nowPlaying,
  };
}

function mapRequestRow(row: RequestRow): FriendRequestDto {
  return {
    user: {
      id: row.id,
      username: row.username,
      avatarUrl: row.avatar_url,
      createdAt: row.created_at.toISOString(),
    },
    requestedAt: row.requested_at.toISOString(),
  };
}

export class FriendshipRepository {
  async findPair(db: Db, a: string, b: string): Promise<FriendshipRow | null> {
    const { rows } = await db.query<FriendshipRow>(
      `select user_id, friend_id, status, created_at, updated_at, accepted_at
         from public.friendships
        where (user_id = $1 and friend_id = $2) or (user_id = $2 and friend_id = $1)`,
      [a, b],
    );
    return rows[0] ?? null;
  }

  /** Returns null when the pair already has a row in either direction. */
  async insertPending(db: Db, requesterId: string, addresseeId: string): Promise<FriendshipRow | null> {
    const { rows } = await db.query<FriendshipRow>(
      `insert into public.friendships (user_id, friend_id)
       values ($1, $2)
       on conflict do nothing
       returning user_id, friend_id, status, created_at, updated_at, accepted_at`,
      [requesterId, addresseeId],
    );
    return rows[0] ?? null;
  }

  async accept(db: Db, requesterId: string, addresseeId: string): Promise<FriendshipRow | null> {
    const { rows } = await db.query<FriendshipRow>(
      `update public.friendships
          set status = 'accepted'
        where user_id = $1 and friend_id = $2 and status = 'pending'
        returning user_id, friend_id, status, created_at, updated_at, accepted_at`,
      [requesterId, addresseeId],
    );
    return rows[0] ?? null;
  }

  /** Deletes the pair row in either direction (cancel, decline, unfriend). */
  async remove(db: Db, a: string, b: string): Promise<FriendshipRow | null> {
    const { rows } = await db.query<FriendshipRow>(
      `delete from public.friendships
        where (user_id = $1 and friend_id = $2) or (user_id = $2 and friend_id = $1)
        returning user_id, friend_id, status, created_at, updated_at, accepted_at`,
      [a, b],
    );
    return rows[0] ?? null;
  }

  async listAcceptedFriends(db: Db, userId: string): Promise<FriendDto[]> {
    const { rows } = await db.query<FriendListRow>(
      `select u.id, u.username, u.avatar_url, u.created_at,
              f.accepted_at,
              np.track_id   as np_track_id,
              np.title      as np_title,
              np.artist     as np_artist,
              np.artwork_url as np_artwork_url,
              np.duration_ms as np_duration_ms,
              np.source_type as np_source_type,
              np.progress_ms as np_progress_ms,
              np.is_playing  as np_is_playing,
              np.updated_at  as np_updated_at
         from public.friendships f
         join public.users u
           on u.id = case when f.user_id = $1 then f.friend_id else f.user_id end
         left join public.now_playing np on np.user_id = u.id
        where f.status = 'accepted'
          and (f.user_id = $1 or f.friend_id = $1)
        order by f.accepted_at desc nulls last, u.username asc`,
      [userId],
    );
    return rows.map(mapFriendRow);
  }

  async listIncomingRequests(db: Db, userId: string): Promise<FriendRequestDto[]> {
    const { rows } = await db.query<RequestRow>(
      `select u.id, u.username, u.avatar_url, u.created_at, f.created_at as requested_at
         from public.friendships f
         join public.users u on u.id = f.user_id
        where f.friend_id = $1 and f.status = 'pending'
        order by f.created_at desc`,
      [userId],
    );
    return rows.map(mapRequestRow);
  }

  async listOutgoingRequests(db: Db, userId: string): Promise<FriendRequestDto[]> {
    const { rows } = await db.query<RequestRow>(
      `select u.id, u.username, u.avatar_url, u.created_at, f.created_at as requested_at
         from public.friendships f
         join public.users u on u.id = f.friend_id
        where f.user_id = $1 and f.status = 'pending'
        order by f.created_at desc`,
      [userId],
    );
    return rows.map(mapRequestRow);
  }

  async getAcceptedFriendIds(db: Db, userId: string): Promise<string[]> {
    const { rows } = await db.query<{ friend_id: string }>(
      `select case when user_id = $1 then friend_id else user_id end as friend_id
         from public.friendships
        where status = 'accepted' and (user_id = $1 or friend_id = $1)`,
      [userId],
    );
    return rows.map((row) => row.friend_id);
  }
}

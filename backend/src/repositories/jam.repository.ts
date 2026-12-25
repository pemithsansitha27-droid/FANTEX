import type { Pool } from 'pg';
import { withTransaction, type Db } from '../db/pool.js';
import { Errors } from '../domain/errors.js';
import type {
  JamControlMode,
  JamParticipantDto,
  JamQueueItemDto,
  SourceType,
  TrackInput,
} from '../domain/types.js';

export type JamRoomRow = {
  id: string;
  code: string;
  host_id: string;
  control_mode: JamControlMode;
  current_track_id: string | null;
  current_track_title: string | null;
  current_track_artist: string | null;
  current_track_artwork_url: string | null;
  current_track_duration_ms: number | null;
  current_source_type: SourceType | null;
  position_ms: number;
  /** bigint: pg returns it as a string to avoid precision loss. */
  started_at_ms: string;
  is_playing: boolean;
  created_at: Date;
  updated_at: Date;
  closed_at: Date | null;
};

type ParticipantRow = {
  user_id: string;
  joined_at: Date;
  username: string;
  avatar_url: string | null;
};

export type JamQueueRow = {
  id: string;
  room_id: string;
  position: number;
  track_id: string;
  title: string;
  artist: string;
  artwork_url: string | null;
  duration_ms: number | null;
  source_type: SourceType;
  added_by: string | null;
  created_at: Date;
};

export interface JamRoomPatch {
  controlMode?: JamControlMode;
  track?: TrackInput;
  positionMs?: number;
  startedAtMs?: number;
  isPlaying?: boolean;
}

export function roomCurrentTrack(room: JamRoomRow): TrackInput | null {
  if (room.current_track_id === null || room.current_source_type === null) {
    return null;
  }
  return {
    trackId: room.current_track_id,
    title: room.current_track_title ?? '',
    artist: room.current_track_artist ?? '',
    artworkUrl: room.current_track_artwork_url,
    durationMs: room.current_track_duration_ms,
    sourceType: room.current_source_type,
  };
}

export function queueRowToTrack(row: JamQueueRow): TrackInput {
  return {
    trackId: row.track_id,
    title: row.title,
    artist: row.artist,
    artworkUrl: row.artwork_url,
    durationMs: row.duration_ms,
    sourceType: row.source_type,
  };
}

function mapParticipant(row: ParticipantRow): JamParticipantDto {
  return {
    userId: row.user_id,
    username: row.username,
    avatarUrl: row.avatar_url,
    joinedAt: row.joined_at.toISOString(),
  };
}

function mapQueueItem(row: JamQueueRow): JamQueueItemDto {
  return {
    id: row.id,
    position: row.position,
    track: queueRowToTrack(row),
    addedBy: row.added_by,
    createdAt: row.created_at.toISOString(),
  };
}

export function normalizeJamCode(rawCode: string): string {
  return rawCode.trim().toUpperCase();
}

export class JamRepository {
  /**
   * Creates a room and (implicitly) closes every open room previously hosted by
   * the same user. The host participant row is inserted by the
   * jam_rooms_add_host_participant trigger. Code collisions surface as 23505 on
   * jam_rooms_code_key; JamService retries.
   */
  async createRoom(
    pool: Pool,
    hostId: string,
    input: { controlMode: JamControlMode; track: TrackInput | null; queue: TrackInput[] },
  ): Promise<{ room: JamRoomRow; closedRoomIds: string[] }> {
    return withTransaction(pool, async (tx) => {
      const closed = await tx.query<{ id: string }>(
        `update public.jam_rooms
            set closed_at = now()
          where host_id = $1 and closed_at is null
          returning id`,
        [hostId],
      );

      const track = input.track;
      const { rows } = await tx.query<JamRoomRow>(
        `insert into public.jam_rooms
           (host_id, control_mode, current_track_id, current_track_title, current_track_artist,
            current_track_artwork_url, current_track_duration_ms, current_source_type,
            position_ms, is_playing)
         values ($1, $2, $3, $4, $5, $6, $7, $8, 0, $9)
         returning *`,
        [
          hostId,
          input.controlMode,
          track?.trackId ?? null,
          track?.title ?? null,
          track?.artist ?? null,
          track?.artworkUrl ?? null,
          track?.durationMs ?? null,
          track?.sourceType ?? null,
          track !== null,
        ],
      );
      const room = rows[0]!;

      for (const [position, item] of input.queue.entries()) {
        await tx.query(
          `insert into public.jam_queue
             (room_id, position, track_id, title, artist, artwork_url, duration_ms, source_type, added_by)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
          [
            room.id,
            position,
            item.trackId,
            item.title,
            item.artist,
            item.artworkUrl,
            item.durationMs,
            item.sourceType,
            hostId,
          ],
        );
      }

      return { room, closedRoomIds: closed.rows.map((row) => row.id) };
    });
  }

  async findByCode(db: Db, rawCode: string): Promise<JamRoomRow | null> {
    const { rows } = await db.query<JamRoomRow>(
      'select * from public.jam_rooms where code = $1',
      [normalizeJamCode(rawCode)],
    );
    return rows[0] ?? null;
  }

  async findById(db: Db, roomId: string): Promise<JamRoomRow | null> {
    const { rows } = await db.query<JamRoomRow>(
      'select * from public.jam_rooms where id = $1',
      [roomId],
    );
    return rows[0] ?? null;
  }

  async lockById(db: Db, roomId: string): Promise<JamRoomRow | null> {
    const { rows } = await db.query<JamRoomRow>(
      'select * from public.jam_rooms where id = $1 for update',
      [roomId],
    );
    return rows[0] ?? null;
  }

  /**
   * Atomic join: locks the room row, validates it is still open, records
   * membership (idempotent) and reads the anchor and server clock in the same
   * transaction so the snapshot handed back can never be torn.
   */
  async joinByCode(
    pool: Pool,
    userId: string,
    rawCode: string,
  ): Promise<{ room: JamRoomRow; joinedAt: Date; serverTimestampMs: number }> {
    const code = normalizeJamCode(rawCode);
    return withTransaction(pool, async (tx) => {
      const { rows } = await tx.query<JamRoomRow>(
        'select * from public.jam_rooms where code = $1 for update',
        [code],
      );
      const room = rows[0];
      if (!room) {
        throw Errors.notFound('JAM_NOT_FOUND', 'No jam room exists for that code.');
      }
      if (room.closed_at !== null) {
        throw Errors.gone('JAM_CLOSED', 'That jam has ended.');
      }

      await tx.query(
        `insert into public.jam_participants (room_id, user_id)
         values ($1, $2)
         on conflict on constraint jam_participants_pkey do nothing`,
        [room.id, userId],
      );

      const joined = await tx.query<{ joined_at: Date }>(
        'select joined_at from public.jam_participants where room_id = $1 and user_id = $2',
        [room.id, userId],
      );
      const clock = await tx.query<{ now_ms: string }>(
        'select public.server_timestamp_ms() as now_ms',
      );

      return {
        room,
        joinedAt: joined.rows[0]!.joined_at,
        serverTimestampMs: Number(clock.rows[0]!.now_ms),
      };
    });
  }

  async getParticipants(db: Db, roomId: string): Promise<JamParticipantDto[]> {
    const { rows } = await db.query<ParticipantRow>(
      `select p.user_id, p.joined_at, u.username, u.avatar_url
         from public.jam_participants p
         join public.users u on u.id = p.user_id
        where p.room_id = $1
        order by p.joined_at asc, u.username asc`,
      [roomId],
    );
    return rows.map(mapParticipant);
  }

  async countParticipants(db: Db, roomId: string): Promise<number> {
    const { rows } = await db.query<{ count: number }>(
      'select count(*)::int as count from public.jam_participants where room_id = $1',
      [roomId],
    );
    return rows[0]?.count ?? 0;
  }

  async isParticipant(db: Db, roomId: string, userId: string): Promise<boolean> {
    const { rows } = await db.query<{ exists: boolean }>(
      `select exists (
         select 1 from public.jam_participants where room_id = $1 and user_id = $2
       ) as exists`,
      [roomId, userId],
    );
    return rows[0]?.exists === true;
  }

  /**
   * Partial update built from a fixed allow-list of columns; every value is
   * parameterized. The trigger keeps updated_at fresh.
   */
  async updateRoom(db: Db, roomId: string, patch: JamRoomPatch): Promise<JamRoomRow> {
    const assignments: string[] = [];
    const values: unknown[] = [];
    const set = (column: string, value: unknown): void => {
      values.push(value);
      assignments.push(`${column} = $${values.length}`);
    };

    if (patch.controlMode !== undefined) set('control_mode', patch.controlMode);
    if (patch.track !== undefined) {
      set('current_track_id', patch.track.trackId);
      set('current_track_title', patch.track.title);
      set('current_track_artist', patch.track.artist);
      set('current_track_artwork_url', patch.track.artworkUrl);
      set('current_track_duration_ms', patch.track.durationMs);
      set('current_source_type', patch.track.sourceType);
    }
    if (patch.positionMs !== undefined) set('position_ms', patch.positionMs);
    if (patch.startedAtMs !== undefined) set('started_at_ms', patch.startedAtMs);
    if (patch.isPlaying !== undefined) set('is_playing', patch.isPlaying);

    if (assignments.length === 0) {
      throw new Error('JamRepository.updateRoom called without any field to update');
    }

    values.push(roomId);
    const { rows } = await db.query<JamRoomRow>(
      `update public.jam_rooms
          set ${assignments.join(', ')}
        where id = $${values.length}
        returning *`,
      values,
    );
    const room = rows[0];
    if (!room) {
      throw Errors.notFound('JAM_NOT_FOUND', 'Jam room not found.');
    }
    return room;
  }

  async closeRoom(db: Db, roomId: string): Promise<JamRoomRow | null> {
    const { rows } = await db.query<JamRoomRow>(
      `update public.jam_rooms
          set closed_at = now()
        where id = $1 and closed_at is null
        returning *`,
      [roomId],
    );
    return rows[0] ?? null;
  }

  async listQueue(db: Db, roomId: string): Promise<JamQueueItemDto[]> {
    const { rows } = await db.query<JamQueueRow>(
      `select id, room_id, position, track_id, title, artist, artwork_url, duration_ms,
              source_type, added_by, created_at
         from public.jam_queue
        where room_id = $1
        order by position asc, created_at asc, id asc`,
      [roomId],
    );
    return rows.map(mapQueueItem);
  }

  /** Picks the next queued track and locks it until the surrounding transaction commits. */
  async nextQueueItemForUpdate(db: Db, roomId: string): Promise<JamQueueRow | null> {
    const { rows } = await db.query<JamQueueRow>(
      `select id, room_id, position, track_id, title, artist, artwork_url, duration_ms,
              source_type, added_by, created_at
         from public.jam_queue
        where room_id = $1
        order by position asc, created_at asc, id asc
        limit 1
        for update`,
      [roomId],
    );
    return rows[0] ?? null;
  }

  async deleteQueueItem(db: Db, itemId: string): Promise<void> {
    await db.query('delete from public.jam_queue where id = $1', [itemId]);
  }

  async findQueueItem(db: Db, roomId: string, itemId: string): Promise<JamQueueRow | null> {
    const { rows } = await db.query<JamQueueRow>(
      `select id, room_id, position, track_id, title, artist, artwork_url, duration_ms,
              source_type, added_by, created_at
         from public.jam_queue
        where id = $1 and room_id = $2`,
      [itemId, roomId],
    );
    return rows[0] ?? null;
  }

  async deleteQueueItemById(db: Db, roomId: string, itemId: string): Promise<JamQueueRow | null> {
    const { rows } = await db.query<JamQueueRow>(
      `delete from public.jam_queue
        where id = $1 and room_id = $2
        returning id, room_id, position, track_id, title, artist, artwork_url, duration_ms,
                  source_type, added_by, created_at`,
      [itemId, roomId],
    );
    return rows[0] ?? null;
  }

  /**
   * Appends to the end of the queue. Callers must hold the jam_rooms row lock
   * (JamService.control does) so the computed max(position) cannot race.
   */
  async appendQueueItem(
    db: Db,
    roomId: string,
    track: TrackInput,
    addedBy: string,
  ): Promise<JamQueueItemDto> {
    const { rows } = await db.query<JamQueueRow>(
      `insert into public.jam_queue
         (room_id, position, track_id, title, artist, artwork_url, duration_ms, source_type, added_by)
       values (
         $1,
         (select coalesce(max(position) + 1, 0) from public.jam_queue where room_id = $1),
         $2, $3, $4, $5, $6, $7, $8
       )
       returning id, room_id, position, track_id, title, artist, artwork_url, duration_ms,
                 source_type, added_by, created_at`,
      [
        roomId,
        track.trackId,
        track.title,
        track.artist,
        track.artworkUrl,
        track.durationMs,
        track.sourceType,
        addedBy,
      ],
    );
    return mapQueueItem(rows[0]!);
  }
}

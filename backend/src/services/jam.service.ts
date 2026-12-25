import type { Pool } from 'pg';
import { type Db, isUniqueViolation, serverNowMs, withTransaction } from '../db/pool.js';
import { Errors } from '../domain/errors.js';
import {
  pauseAnchor,
  playAnchor,
  seekAnchor,
  startAnchor,
  type PlaybackAnchor,
} from '../domain/jam-clock.js';
import { type JamControlInput, REALTIME_EVENTS } from '../domain/realtime.js';
import type { JamControlMode, JamLookupDto, JamStateDto, TrackInput } from '../domain/types.js';
import {
  type JamRoomPatch,
  type JamRoomRow,
  JamRepository,
  queueRowToTrack,
  roomCurrentTrack,
} from '../repositories/jam.repository.js';
import type { UserRepository } from '../repositories/user.repository.js';
import type { RealtimeGateway } from '../realtime/gateway.js';

const CODE_GENERATION_ATTEMPTS = 4;

export interface CreateJamInput {
  controlMode: JamControlMode;
  track?: TrackInput;
  queue: TrackInput[];
}

export class JamService {
  constructor(
    private readonly pool: Pool,
    private readonly jams: JamRepository,
    private readonly users: UserRepository,
    private readonly gateway: RealtimeGateway,
  ) {}

  /**
   * Creates a fresh jam room hosted by `hostId`. Any room the user was hosting
   * before is closed atomically and its participants receive a final
   * `jam:state` with `closedAt` set.
   */
  async createRoom(hostId: string, input: CreateJamInput): Promise<JamStateDto> {
    let created: { room: JamRoomRow; closedRoomIds: string[] } | null = null;

    for (let attempt = 1; attempt <= CODE_GENERATION_ATTEMPTS && created === null; attempt += 1) {
      try {
        created = await this.jams.createRoom(this.pool, hostId, {
          controlMode: input.controlMode,
          track: input.track ?? null,
          queue: input.queue,
        });
      } catch (error) {
        // A concurrent insert took the generated code between the trigger's
        // existence check and our insert. Retry; the transaction rolled back.
        if (isUniqueViolation(error, 'jam_rooms_code_key') && attempt < CODE_GENERATION_ATTEMPTS) {
          continue;
        }
        throw error;
      }
    }

    if (!created) {
      throw Errors.internal('Could not allocate a unique jam code.');
    }

    for (const roomId of created.closedRoomIds) {
      const closed = await this.jams.findById(this.pool, roomId);
      if (closed) {
        const state = await this.buildState(this.pool, closed, await serverNowMs(this.pool));
        this.gateway.emitToJam(roomId, REALTIME_EVENTS.jamState, state);
      }
    }

    return this.buildState(this.pool, created.room, await serverNowMs(this.pool));
  }

  /** Public preview for "Have a code?" lookups; does not reveal the playback state. */
  async lookupByCode(rawCode: string): Promise<JamLookupDto> {
    const room = await this.jams.findByCode(this.pool, rawCode);
    if (!room) {
      throw Errors.notFound('JAM_NOT_FOUND', 'No jam room exists for that code.');
    }
    const host = await this.users.findById(this.pool, room.host_id);
    if (!host) {
      throw Errors.notFound('JAM_NOT_FOUND', 'No jam room exists for that code.');
    }
    const participantCount = await this.jams.countParticipants(this.pool, room.id);

    return {
      code: room.code,
      isOpen: room.closed_at === null,
      host,
      participantCount,
      createdAt: room.created_at.toISOString(),
    };
  }

  /**
   * Joins by code and returns the authoritative snapshot with the clock sample
   * taken inside the same transaction, then tells the room someone arrived.
   */
  async joinRoom(userId: string, rawCode: string): Promise<JamStateDto> {
    const { room, serverTimestampMs } = await this.jams.joinByCode(this.pool, userId, rawCode);
    const state = await this.buildState(this.pool, room, serverTimestampMs);
    this.gateway.emitToJam(room.id, REALTIME_EVENTS.jamState, state);
    return state;
  }

  /**
   * Applies a playback/queue/room command.
   *
   * Concurrency: the jam_rooms row is locked `FOR UPDATE` for the whole
   * command, so anchors are computed strictly one after another. Every anchor
   * and the returned `serverTimestampMs` come from the database clock, and the
   * resulting snapshot is broadcast to the Socket.io room as `jam:state`.
   */
  async control(userId: string, input: JamControlInput): Promise<JamStateDto> {
    const state = await withTransaction(this.pool, async (tx) => {
      const room = await this.jams.lockById(tx, input.roomId);
      if (!room) {
        throw Errors.notFound('JAM_NOT_FOUND', 'Jam room not found.');
      }
      if (room.closed_at !== null) {
        throw Errors.gone('JAM_CLOSED', 'That jam has ended.');
      }

      const isHost = room.host_id === userId;
      const isMember = isHost || (await this.jams.isParticipant(tx, room.id, userId));
      if (!isMember) {
        throw Errors.forbidden('NOT_IN_JAM', 'Join this jam before interacting with it.');
      }

      const now = await serverNowMs(tx);
      const anchor: PlaybackAnchor = {
        positionMs: room.position_ms,
        startedAtMs: Number(room.started_at_ms),
        isPlaying: room.is_playing,
        durationMs: room.current_track_duration_ms,
      };

      let updated: JamRoomRow = room;

      if (input.action === 'queue_add' || input.action === 'queue_remove') {
        // Queue curation is open to every participant of an open room.
        if (input.action === 'queue_add') {
          await this.jams.appendQueueItem(tx, room.id, input.track, userId);
        } else {
          const item = await this.jams.findQueueItem(tx, room.id, input.queueItemId);
          if (!item) {
            throw Errors.notFound('QUEUE_ITEM_NOT_FOUND', 'That track is no longer in the queue.');
          }
          if (!isHost && item.added_by !== userId) {
            throw Errors.forbidden(
              'QUEUE_ITEM_FORBIDDEN',
              'Only the host or the participant who queued the track can remove it.',
            );
          }
          await this.jams.deleteQueueItem(tx, item.id);
        }
      } else {
        const hostOnly = input.action === 'mode' || input.action === 'close';
        const allowed = isHost || (room.control_mode === 'collaborative' && !hostOnly);
        if (!allowed) {
          throw Errors.forbidden(
            'HOST_ONLY',
            hostOnly
              ? 'Only the host can change this jam setting.'
              : 'Only the host can control playback in this jam.',
          );
        }

        let patch: JamRoomPatch | null = null;

        switch (input.action) {
          case 'play': {
            if (room.current_track_id === null) {
              throw Errors.conflict('NO_TRACK', 'Load a track before starting playback.');
            }
            const next = playAnchor(anchor, now);
            patch = { positionMs: next.positionMs, startedAtMs: next.startedAtMs, isPlaying: true };
            break;
          }
          case 'pause': {
            const next = pauseAnchor(anchor, now);
            patch = { positionMs: next.positionMs, startedAtMs: next.startedAtMs, isPlaying: false };
            break;
          }
          case 'seek': {
            const next = seekAnchor(anchor, input.positionMs, now);
            patch = { positionMs: next.positionMs, startedAtMs: next.startedAtMs, isPlaying: next.isPlaying };
            break;
          }
          case 'load': {
            const next = startAnchor(input.track.durationMs, now);
            patch = {
              track: input.track,
              positionMs: next.positionMs,
              startedAtMs: next.startedAtMs,
              isPlaying: true,
            };
            break;
          }
          case 'skip': {
            const queued = await this.jams.nextQueueItemForUpdate(tx, room.id);
            if (!queued) {
              throw Errors.conflict('QUEUE_EMPTY', 'The queue is empty; there is nothing to skip to.');
            }
            const track = queueRowToTrack(queued);
            const next = startAnchor(track.durationMs, now);
            await this.jams.deleteQueueItem(tx, queued.id);
            patch = {
              track,
              positionMs: next.positionMs,
              startedAtMs: next.startedAtMs,
              isPlaying: true,
            };
            break;
          }
          case 'mode': {
            patch = { controlMode: input.controlMode };
            break;
          }
          case 'close': {
            const closed = await this.jams.closeRoom(tx, room.id);
            updated = closed ?? room;
            break;
          }
        }

        if (patch) {
          updated = await this.jams.updateRoom(tx, room.id, patch);
        }
      }

      return this.buildState(tx, updated, await serverNowMs(tx));
    });

    this.gateway.emitToJam(state.roomId, REALTIME_EVENTS.jamState, state);
    return state;
  }

  private async buildState(db: Db, room: JamRoomRow, serverTimestampMs: number): Promise<JamStateDto> {
    const [participants, queue] = await Promise.all([
      this.jams.getParticipants(db, room.id),
      this.jams.listQueue(db, room.id),
    ]);

    return {
      roomId: room.id,
      code: room.code,
      hostId: room.host_id,
      controlMode: room.control_mode,
      currentTrack: roomCurrentTrack(room),
      positionMs: room.position_ms,
      startedAtMs: Number(room.started_at_ms),
      isPlaying: room.is_playing,
      participants,
      queue,
      closedAt: room.closed_at ? room.closed_at.toISOString() : null,
      createdAt: room.created_at.toISOString(),
      serverTimestampMs,
    };
  }
}

import type { Socket } from 'socket.io';
import { jamRoom, REALTIME_EVENTS } from '../domain/realtime.js';
import type { Ack, JamStateAck } from '../domain/realtime.js';
import { asAck, toAckFailure } from './ack.js';
import type { RealtimeDeps } from './io.js';
import { jamControlSchema, jamCreateSchema, jamJoinSchema, jamLeaveSchema } from './schemas.js';

export function registerJamHandlers(socket: Socket, userId: string, deps: RealtimeDeps): void {
  /**
   * `jam:create` -> ack `{ ok: true, state }`. The room is created with a
   * generated 6-character code, any previously hosted open room is closed, and
   * this socket subscribes to the room's `jam:state` broadcasts.
   */
  socket.on(REALTIME_EVENTS.jamCreate, async (payload: unknown, ack?: unknown) => {
    const respond = asAck(ack);
    try {
      const input = jamCreateSchema.parse(payload ?? {});
      const state = await deps.jams.createRoom(userId, input);
      await socket.join(jamRoom(state.roomId));
      respond({ ok: true, state } satisfies Ack<JamStateAck>);
    } catch (error) {
      respond(toAckFailure(error, deps.log, REALTIME_EVENTS.jamCreate));
    }
  });

  /**
   * `jam:join` -> ack `{ ok: true, state }`. `state` carries the current track,
   * the playback anchor (`positionMs`, `startedAtMs`, `isPlaying`) and
   * `serverTimestampMs` sampled in the same transaction, which is all a client
   * needs for drift-free synchronized playback. The room is also notified via
   * `jam:state` so existing participants see the new arrival.
   */
  socket.on(REALTIME_EVENTS.jamJoin, async (payload: unknown, ack?: unknown) => {
    const respond = asAck(ack);
    try {
      const input = jamJoinSchema.parse(payload);
      const state = await deps.jams.joinRoom(userId, input.code);
      await socket.join(jamRoom(state.roomId));
      respond({ ok: true, state } satisfies Ack<JamStateAck>);
    } catch (error) {
      respond(toAckFailure(error, deps.log, REALTIME_EVENTS.jamJoin));
    }
  });

  /**
   * `jam:control` -> ack `{ ok: true, state }` for the controller, plus a
   * `jam:state` broadcast to everyone in the room. Authorization (host-only vs
   * collaborative, host-only settings, queue rules) is enforced in JamService.
   */
  socket.on(REALTIME_EVENTS.jamControl, async (payload: unknown, ack?: unknown) => {
    const respond = asAck(ack);
    try {
      const input = jamControlSchema.parse(payload);
      const state = await deps.jams.control(userId, input);

      // A reconnected controller may act before re-joining the Socket.io room.
      const room = jamRoom(state.roomId);
      if (!socket.rooms.has(room)) {
        await socket.join(room);
      }

      respond({ ok: true, state } satisfies Ack<JamStateAck>);
    } catch (error) {
      respond(toAckFailure(error, deps.log, REALTIME_EVENTS.jamControl));
    }
  });

  /**
   * `jam:leave` -> ack `{ ok: true }`. Stops `jam:state` broadcasts for this
   * socket only; jam membership in the database is kept so the user can rejoin.
   */
  socket.on(REALTIME_EVENTS.jamLeave, async (payload: unknown, ack?: unknown) => {
    const respond = asAck(ack);
    try {
      const input = jamLeaveSchema.parse(payload);
      await socket.leave(jamRoom(input.roomId));
      respond({ ok: true });
    } catch (error) {
      respond(toAckFailure(error, deps.log, REALTIME_EVENTS.jamLeave));
    }
  });
}

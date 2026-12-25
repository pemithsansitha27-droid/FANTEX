import type { Socket } from 'socket.io';
import { REALTIME_EVENTS } from '../domain/realtime.js';
import type { Ack, PresenceUpdateAck } from '../domain/realtime.js';
import { asAck, toAckFailure } from './ack.js';
import type { RealtimeDeps } from './io.js';
import { presenceUpdateInputSchema } from './schemas.js';

export function registerPresenceHandlers(socket: Socket, userId: string, deps: RealtimeDeps): void {
  /**
   * `presence:update` (client -> server): persist the caller's playback snapshot
   * and broadcast it to accepted friends. Ack: `{ ok: true, serverTimestampMs }`.
   */
  socket.on(REALTIME_EVENTS.presenceUpdate, async (payload: unknown, ack?: unknown) => {
    const respond = asAck(ack);
    try {
      const input = presenceUpdateInputSchema.parse(payload);
      const result = await deps.presence.update(userId, input);
      respond({ ok: true, serverTimestampMs: result.serverTimestampMs } satisfies Ack<PresenceUpdateAck>);
    } catch (error) {
      respond(toAckFailure(error, deps.log, REALTIME_EVENTS.presenceUpdate));
    }
  });

  /**
   * Seed this socket with every accepted friend currently playing, as ordinary
   * `presence:update` events, so a fresh connection renders Listening now
   * without polling. Failures here must not tear down the connection.
   */
  void deps.presence
    .listFriendsListening(userId)
    .then((entries) => {
      for (const entry of entries) {
        socket.emit(REALTIME_EVENTS.presenceUpdate, entry);
      }
    })
    .catch((error: unknown) => {
      deps.log.warn({ err: error, userId }, 'presence seed failed');
    });
}

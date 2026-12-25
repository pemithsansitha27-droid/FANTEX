import type { FastifyBaseLogger } from 'fastify';
import type { Server } from 'socket.io';
import { jamRoom, userRoom } from '../domain/realtime.js';

/**
 * Outbound realtime fan-out used by services. Keeping this an interface lets
 * the services stay transport-agnostic and unit-testable.
 */
export interface RealtimeGateway {
  emitToUser(userId: string, event: string, payload: unknown): void;
  emitToFriends(userId: string, event: string, payload: unknown): Promise<void>;
  emitToJam(roomId: string, event: string, payload: unknown): void;
}

export type FriendIdResolver = (userId: string) => Promise<string[]>;

/**
 * Socket.io implementation. Constructed before the HTTP server exists;
 * attach() supplies the Socket.io server before listen(). Emits before
 * attach() are no-ops.
 */
export class SocketioGateway implements RealtimeGateway {
  private io: Server | null = null;

  constructor(
    private readonly resolveFriendIds: FriendIdResolver,
    private readonly log: FastifyBaseLogger,
  ) {}

  attach(io: Server): void {
    this.io = io;
  }

  emitToUser(userId: string, event: string, payload: unknown): void {
    this.io?.to(userRoom(userId)).emit(event, payload);
  }

  emitToJam(roomId: string, event: string, payload: unknown): void {
    this.io?.to(jamRoom(roomId)).emit(event, payload);
  }

  /**
   * Fan-out to every accepted friend's connected sockets. Friend IDs are read
   * on each call so newly accepted friendships work without re-joining rooms.
   * A lookup failure is logged and swallowed: realtime fan-out must never fail
   * the write that triggered it.
   */
  async emitToFriends(userId: string, event: string, payload: unknown): Promise<void> {
    if (!this.io) {
      return;
    }
    try {
      const friendIds = await this.resolveFriendIds(userId);
      if (friendIds.length === 0) {
        return;
      }
      this.io.to(friendIds.map(userRoom)).emit(event, payload);
    } catch (error) {
      this.log.error({ err: error, userId, event }, 'friend fan-out failed');
    }
  }
}

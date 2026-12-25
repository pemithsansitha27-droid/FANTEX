import type { Pool } from 'pg';
import { type Db, withTransaction } from '../db/pool.js';
import { Errors } from '../domain/errors.js';
import { REALTIME_EVENTS, type FriendsUpdatedPayload } from '../domain/realtime.js';
import type {
  FriendDto,
  FriendshipDto,
  FriendsRequestsDto,
} from '../domain/types.js';
import {
  type FriendshipRow,
  FriendshipRepository,
  mapFriendshipRow,
} from '../repositories/friendship.repository.js';
import type { UserRepository } from '../repositories/user.repository.js';
import type { RealtimeGateway } from '../realtime/gateway.js';

export interface SendFriendRequestResult {
  friendship: FriendshipDto;
  autoAccepted: boolean;
}

interface ResolvedRequest extends SendFriendRequestResult {
  requesterId: string;
  addresseeId: string;
  changed: boolean;
}

export class FriendshipService {
  constructor(
    private readonly pool: Pool,
    private readonly users: UserRepository,
    private readonly friendships: FriendshipRepository,
    private readonly gateway: RealtimeGateway,
  ) {}

  listFriends(userId: string): Promise<FriendDto[]> {
    return this.friendships.listAcceptedFriends(this.pool, userId);
  }

  async listRequests(userId: string): Promise<FriendsRequestsDto> {
    const [incoming, outgoing] = await Promise.all([
      this.friendships.listIncomingRequests(this.pool, userId),
      this.friendships.listOutgoingRequests(this.pool, userId),
    ]);
    return { incoming, outgoing };
  }

  /**
   * Sends a friend request by username. If the other user already has a pending
   * request out to the caller, the two requests cross and the friendship is
   * accepted immediately (no deadlock where both sides wait for the other).
   */
  async sendRequest(userId: string, rawUsername: string): Promise<SendFriendRequestResult> {
    const username = rawUsername.trim().toLowerCase();

    const resolved = await withTransaction<ResolvedRequest>(this.pool, async (tx) => {
      const target = await this.users.findByUsername(tx, username);
      if (!target) {
        throw Errors.notFound('USER_NOT_FOUND', 'No user with that username.');
      }
      if (target.id === userId) {
        throw Errors.badRequest('CANNOT_FRIEND_SELF', 'You cannot add yourself.');
      }

      const existing = await this.friendships.findPair(tx, userId, target.id);
      if (existing) {
        return this.resolveExistingPair(tx, existing, userId);
      }

      const inserted = await this.friendships.insertPending(tx, userId, target.id);
      if (inserted) {
        return {
          friendship: mapFriendshipRow(inserted),
          autoAccepted: false,
          requesterId: inserted.user_id,
          addresseeId: inserted.friend_id,
          changed: false,
        };
      }

      // Lost a race: a row appeared between findPair and insert.
      const raced = await this.friendships.findPair(tx, userId, target.id);
      if (!raced) {
        throw Errors.conflict('REQUEST_CONFLICT', 'Could not create the friend request. Try again.');
      }
      return this.resolveExistingPair(tx, raced, userId);
    });

    if (resolved.changed) {
      this.notifyBoth(resolved.requesterId, resolved.addresseeId, 'accepted');
    }

    return { friendship: resolved.friendship, autoAccepted: resolved.autoAccepted };
  }

  /** Only the addressee of a pending request can accept it. Idempotent once accepted. */
  async acceptRequest(userId: string, requesterId: string): Promise<FriendshipDto> {
    const outcome = await withTransaction(this.pool, async (tx) => {
      const accepted = await this.friendships.accept(tx, requesterId, userId);
      if (accepted) {
        return { friendship: mapFriendshipRow(accepted), changed: true };
      }
      const existing = await this.friendships.findPair(tx, userId, requesterId);
      if (existing && existing.status === 'accepted') {
        return { friendship: mapFriendshipRow(existing), changed: false };
      }
      throw Errors.notFound('REQUEST_NOT_FOUND', 'No pending friend request from that user.');
    });

    if (outcome.changed) {
      this.notifyBoth(outcome.friendship.requesterId, outcome.friendship.addresseeId, 'accepted');
    }
    return outcome.friendship;
  }

  /** Cancels a pending request, declines one, or removes an accepted friend. */
  async removeFriend(userId: string, otherUserId: string): Promise<void> {
    if (userId === otherUserId) {
      throw Errors.badRequest('INVALID_FRIEND', 'You cannot remove yourself.');
    }
    const removed = await this.friendships.remove(this.pool, userId, otherUserId);
    if (!removed) {
      throw Errors.notFound('FRIEND_NOT_FOUND', 'No friendship or request exists with that user.');
    }
    this.notifyBoth(userId, otherUserId, 'removed');
  }

  private async resolveExistingPair(
    tx: Db,
    existing: FriendshipRow,
    callerId: string,
  ): Promise<ResolvedRequest> {
    if (existing.status === 'accepted') {
      throw Errors.conflict('ALREADY_FRIENDS', 'You are already friends.');
    }
    if (existing.user_id === callerId) {
      throw Errors.conflict('REQUEST_ALREADY_SENT', 'Friend request already sent.');
    }

    // The other user asked first: accept on the caller's behalf.
    const accepted = await this.friendships.accept(tx, existing.user_id, existing.friend_id);
    if (!accepted) {
      throw Errors.conflict('REQUEST_CONFLICT', 'The friend request changed concurrently. Try again.');
    }
    return {
      friendship: mapFriendshipRow(accepted),
      autoAccepted: true,
      requesterId: accepted.user_id,
      addresseeId: accepted.friend_id,
      changed: true,
    };
  }

  private notifyBoth(a: string, b: string, reason: FriendsUpdatedPayload['reason']): void {
    const toA: FriendsUpdatedPayload = { reason, userId: b };
    const toB: FriendsUpdatedPayload = { reason, userId: a };
    this.gateway.emitToUser(a, REALTIME_EVENTS.friendsUpdated, toA);
    this.gateway.emitToUser(b, REALTIME_EVENTS.friendsUpdated, toB);
  }
}

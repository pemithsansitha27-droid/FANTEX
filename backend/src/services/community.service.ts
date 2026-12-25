import type { Pool } from 'pg';
import { type Db, isUniqueViolation, withTransaction } from '../db/pool.js';
import { Errors } from '../domain/errors.js';
import type {
  CommunityDto,
  CommunityListDto,
  CommunityMessageDto,
  CommunityMessagesPageDto,
} from '../domain/types.js';
import {
  type CommunityRow,
  CommunityRepository,
  type MembershipRow,
} from '../repositories/community.repository.js';

function toCommunityDto(community: CommunityRow, membership: MembershipRow): CommunityDto {
  return {
    id: community.id,
    name: community.name,
    description: community.description,
    avatarUrl: community.avatar_url,
    role: membership.role,
    unreadCount: membership.unread_count,
    lastReadAt: membership.last_read_at ? membership.last_read_at.toISOString() : null,
    joinedAt: membership.joined_at.toISOString(),
  };
}

export class CommunityService {
  constructor(
    private readonly pool: Pool,
    private readonly communities: CommunityRepository,
  ) {}

  async list(userId: string): Promise<CommunityListDto> {
    const [communities, totalUnread] = await Promise.all([
      this.communities.listForUser(this.pool, userId),
      this.communities.totalUnreadForUser(this.pool, userId),
    ]);
    return { communities, totalUnread };
  }

  /** Any authenticated user can create a community and becomes its owner. */
  async create(userId: string, input: { name: string; description?: string | null }): Promise<CommunityDto> {
    const name = input.name.trim();
    const description = input.description?.trim() ? input.description.trim() : null;

    try {
      return await withTransaction(this.pool, async (tx) => {
        const community = await this.communities.create(tx, { name, description, createdBy: userId });
        const membership = await this.communities.findMembership(tx, community.id, userId);
        if (!membership) {
          throw new Error('owner membership was not created');
        }
        return toCommunityDto(community, membership);
      });
    } catch (error) {
      if (isUniqueViolation(error, 'communities_name_key')) {
        throw Errors.conflict('COMMUNITY_NAME_TAKEN', 'A community with that name already exists.');
      }
      throw error;
    }
  }

  /** Idempotent join. History predating the join does not count as unread. */
  async join(userId: string, communityId: string): Promise<CommunityDto> {
    return withTransaction(this.pool, async (tx) => {
      const community = await this.communities.findById(tx, communityId);
      if (!community) {
        throw Errors.notFound('COMMUNITY_NOT_FOUND', 'Community not found.');
      }
      const membership = await this.communities.addMember(tx, communityId, userId);
      return toCommunityDto(community, membership);
    });
  }

  /** Newest-first page with a keyset cursor (`nextBeforeId`). */
  async listMessages(
    userId: string,
    communityId: string,
    options: { limit: number; beforeId: string | null },
  ): Promise<CommunityMessagesPageDto> {
    await this.requireMembership(this.pool, communityId, userId);

    const rows = await this.communities.listMessages(this.pool, communityId, {
      limit: options.limit + 1,
      beforeId: options.beforeId,
    });
    const hasMore = rows.length > options.limit;
    const page = hasMore ? rows.slice(0, options.limit) : rows;
    const last = page[page.length - 1];

    return {
      messages: page,
      nextBeforeId: hasMore && last ? last.id : null,
    };
  }

  async postMessage(userId: string, communityId: string, rawBody: string): Promise<CommunityMessageDto> {
    const body = rawBody.trim();
    if (body.length === 0) {
      throw Errors.badRequest('EMPTY_MESSAGE', 'Message body cannot be empty.');
    }
    await this.requireMembership(this.pool, communityId, userId);
    return this.communities.insertMessage(this.pool, { communityId, authorId: userId, body });
  }

  /** Clears the unread counter for one community and returns the new total badge. */
  async markRead(userId: string, communityId: string): Promise<{ totalUnread: number }> {
    await this.requireMembership(this.pool, communityId, userId);
    const totalUnread = await withTransaction(this.pool, async (tx) => {
      await this.communities.clearUnread(tx, communityId, userId);
      return this.communities.totalUnreadForUser(tx, userId);
    });
    return { totalUnread };
  }

  private async requireMembership(db: Db, communityId: string, userId: string): Promise<void> {
    const membership = await this.communities.findMembership(db, communityId, userId);
    if (membership) {
      return;
    }
    const community = await this.communities.findById(db, communityId);
    if (!community) {
      throw Errors.notFound('COMMUNITY_NOT_FOUND', 'Community not found.');
    }
    throw Errors.forbidden('NOT_A_MEMBER', 'Join the community to access its feed.');
  }
}

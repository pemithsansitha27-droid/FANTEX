import type { Db } from '../db/pool.js';
import type {
  CommunityDto,
  CommunityMessageDto,
  CommunityRole,
} from '../domain/types.js';

export type CommunityRow = {
  id: string;
  name: string;
  description: string | null;
  avatar_url: string | null;
  created_by: string | null;
  created_at: Date;
  updated_at: Date;
};

export type MembershipRow = {
  community_id: string;
  user_id: string;
  role: CommunityRole;
  unread_count: number;
  last_read_at: Date | null;
  joined_at: Date;
};

type MembershipWithCommunityRow = CommunityRow & {
  role: CommunityRole;
  unread_count: number;
  last_read_at: Date | null;
  joined_at: Date;
};

type MessageWithAuthorRow = {
  id: string;
  community_id: string;
  author_id: string;
  body: string;
  created_at: Date;
  username: string;
  avatar_url: string | null;
  author_created_at: Date;
};

function toCommunityDto(row: MembershipWithCommunityRow): CommunityDto {
  return {
    id: row.id,
    name: row.name,
    description: row.description,
    avatarUrl: row.avatar_url,
    role: row.role,
    unreadCount: row.unread_count,
    lastReadAt: row.last_read_at ? row.last_read_at.toISOString() : null,
    joinedAt: row.joined_at.toISOString(),
  };
}

function toMessageDto(row: MessageWithAuthorRow): CommunityMessageDto {
  return {
    id: String(row.id),
    communityId: row.community_id,
    author: {
      id: row.author_id,
      username: row.username,
      avatarUrl: row.avatar_url,
      createdAt: row.author_created_at.toISOString(),
    },
    body: row.body,
    createdAt: row.created_at.toISOString(),
  };
}

const COMMUNITY_COLUMNS = 'id, name, description, avatar_url, created_by, created_at, updated_at';
const MEMBERSHIP_COLUMNS = 'community_id, user_id, role, unread_count, last_read_at, joined_at';

export class CommunityRepository {
  async listForUser(db: Db, userId: string): Promise<CommunityDto[]> {
    const { rows } = await db.query<MembershipWithCommunityRow>(
      `select c.id, c.name, c.description, c.avatar_url, c.created_by, c.created_at, c.updated_at,
              m.role, m.unread_count, m.last_read_at, m.joined_at
         from public.community_members m
         join public.communities c on c.id = m.community_id
        where m.user_id = $1
        order by c.name asc`,
      [userId],
    );
    return rows.map(toCommunityDto);
  }

  async totalUnreadForUser(db: Db, userId: string): Promise<number> {
    const { rows } = await db.query<{ total: number }>(
      'select coalesce(sum(unread_count), 0)::int as total from public.community_members where user_id = $1',
      [userId],
    );
    return rows[0]?.total ?? 0;
  }

  async findById(db: Db, communityId: string): Promise<CommunityRow | null> {
    const { rows } = await db.query<CommunityRow>(
      `select ${COMMUNITY_COLUMNS} from public.communities where id = $1`,
      [communityId],
    );
    return rows[0] ?? null;
  }

  async create(
    db: Db,
    input: { name: string; description: string | null; createdBy: string },
  ): Promise<CommunityRow> {
    const { rows } = await db.query<CommunityRow>(
      `insert into public.communities (name, description, created_by)
       values ($1, $2, $3)
       returning ${COMMUNITY_COLUMNS}`,
      [input.name, input.description, input.createdBy],
    );
    return rows[0]!;
  }

  /**
   * Idempotent join. The creator's owner membership is created by the
   * communities_add_owner trigger; everyone else lands here as a member.
   */
  async addMember(db: Db, communityId: string, userId: string): Promise<MembershipRow> {
    await db.query(
      `insert into public.community_members (community_id, user_id, last_read_at)
       values ($1, $2, clock_timestamp())
       on conflict (community_id, user_id) do nothing`,
      [communityId, userId],
    );
    const membership = await this.findMembership(db, communityId, userId);
    if (!membership) {
      throw new Error('community membership was not persisted');
    }
    return membership;
  }

  async findMembership(db: Db, communityId: string, userId: string): Promise<MembershipRow | null> {
    const { rows } = await db.query<MembershipRow>(
      `select ${MEMBERSHIP_COLUMNS} from public.community_members
        where community_id = $1 and user_id = $2`,
      [communityId, userId],
    );
    return rows[0] ?? null;
  }

  async findMembershipWithCommunity(
    db: Db,
    communityId: string,
    userId: string,
  ): Promise<CommunityDto | null> {
    const { rows } = await db.query<MembershipWithCommunityRow>(
      `select c.id, c.name, c.description, c.avatar_url, c.created_by, c.created_at, c.updated_at,
              m.role, m.unread_count, m.last_read_at, m.joined_at
         from public.community_members m
         join public.communities c on c.id = m.community_id
        where m.community_id = $1 and m.user_id = $2`,
      [communityId, userId],
    );
    return rows[0] ? toCommunityDto(rows[0]) : null;
  }

  /** Newest first. `beforeId` is an exclusive keyset cursor on the identity column. */
  async listMessages(
    db: Db,
    communityId: string,
    options: { limit: number; beforeId: string | null },
  ): Promise<CommunityMessageDto[]> {
    const { rows } = await db.query<MessageWithAuthorRow>(
      `select m.id, m.community_id, m.author_id, m.body, m.created_at,
              u.username, u.avatar_url, u.created_at as author_created_at
         from public.community_messages m
         join public.users u on u.id = m.author_id
        where m.community_id = $1
          and ($2::bigint is null or m.id < $2::bigint)
        order by m.id desc
        limit $3`,
      [communityId, options.beforeId, options.limit],
    );
    return rows.map(toMessageDto);
  }

  async insertMessage(
    db: Db,
    input: { communityId: string; authorId: string; body: string },
  ): Promise<CommunityMessageDto> {
    const { rows } = await db.query<MessageWithAuthorRow>(
      `with inserted as (
         insert into public.community_messages (community_id, author_id, body)
         values ($1, $2, $3)
         returning id, community_id, author_id, body, created_at
       )
       select i.id, i.community_id, i.author_id, i.body, i.created_at,
              u.username, u.avatar_url, u.created_at as author_created_at
         from inserted i
         join public.users u on u.id = i.author_id`,
      [input.communityId, input.authorId, input.body],
    );
    return toMessageDto(rows[0]!);
  }

  async clearUnread(db: Db, communityId: string, userId: string): Promise<void> {
    await db.query(
      `update public.community_members
          set unread_count = 0, last_read_at = clock_timestamp()
        where community_id = $1 and user_id = $2`,
      [communityId, userId],
    );
  }
}

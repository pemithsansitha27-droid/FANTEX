import type { Db } from '../db/pool.js';
import type { UserDto } from '../domain/types.js';

export type UserRow = {
  id: string;
  username: string;
  avatar_url: string | null;
  created_at: Date;
};

export function mapUserRow(row: UserRow): UserDto {
  return {
    id: row.id,
    username: row.username,
    avatarUrl: row.avatar_url,
    createdAt: row.created_at.toISOString(),
  };
}

const USER_COLUMNS = 'id, username, avatar_url, created_at';

export class UserRepository {
  async findById(db: Db, id: string): Promise<UserDto | null> {
    const { rows } = await db.query<UserRow>(
      `select ${USER_COLUMNS} from public.users where id = $1`,
      [id],
    );
    return rows[0] ? mapUserRow(rows[0]) : null;
  }

  async findByUsername(db: Db, username: string): Promise<UserDto | null> {
    const { rows } = await db.query<UserRow>(
      `select ${USER_COLUMNS} from public.users where username = $1`,
      [username],
    );
    return rows[0] ? mapUserRow(rows[0]) : null;
  }

  async usernameExists(db: Db, username: string): Promise<boolean> {
    const { rows } = await db.query<{ exists: boolean }>(
      'select exists (select 1 from public.users where username = $1) as exists',
      [username],
    );
    return rows[0]?.exists === true;
  }

  async create(db: Db, input: { username: string; avatarUrl?: string | null }): Promise<UserDto> {
    const { rows } = await db.query<UserRow>(
      `insert into public.users (username, avatar_url)
       values ($1, $2)
       returning ${USER_COLUMNS}`,
      [input.username, input.avatarUrl ?? null],
    );
    return mapUserRow(rows[0]!);
  }
}

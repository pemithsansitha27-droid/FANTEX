import type { Db } from '../db/pool.js';

export type AuthProvider = 'email' | 'apple';

export type AuthIdentityRow = {
  id: string;
  user_id: string;
  provider: AuthProvider;
  provider_user_id: string;
  email: string | null;
  password_hash: string | null;
  created_at: Date;
};

export type RefreshTokenRow = {
  id: string;
  user_id: string;
  family_id: string;
  token_hash: string;
  expires_at: Date;
  revoked_at: Date | null;
  replaced_by_token_id: string | null;
  created_at: Date;
};

const IDENTITY_COLUMNS =
  'id, user_id, provider, provider_user_id, email, password_hash, created_at';
const REFRESH_COLUMNS =
  'id, user_id, family_id, token_hash, expires_at, revoked_at, replaced_by_token_id, created_at';

export class AuthRepository {
  async findIdentityByProvider(
    db: Db,
    provider: AuthProvider,
    providerUserId: string,
  ): Promise<AuthIdentityRow | null> {
    const { rows } = await db.query<AuthIdentityRow>(
      `select ${IDENTITY_COLUMNS} from public.auth_identities
        where provider = $1 and provider_user_id = $2`,
      [provider, providerUserId],
    );
    return rows[0] ?? null;
  }

  /** Email/password identity only; used by login. */
  async findEmailIdentityByEmail(db: Db, email: string): Promise<AuthIdentityRow | null> {
    const { rows } = await db.query<AuthIdentityRow>(
      `select ${IDENTITY_COLUMNS} from public.auth_identities
        where provider = 'email' and lower(email) = lower($1)`,
      [email],
    );
    return rows[0] ?? null;
  }

  /** Any identity (email or Apple) verified for this email; used for collision checks. */
  async findIdentityByEmail(db: Db, email: string): Promise<AuthIdentityRow | null> {
    const { rows } = await db.query<AuthIdentityRow>(
      `select ${IDENTITY_COLUMNS} from public.auth_identities
        where lower(email) = lower($1)
        order by (provider = 'email') desc
        limit 1`,
      [email],
    );
    return rows[0] ?? null;
  }

  async createIdentity(
    db: Db,
    input: {
      userId: string;
      provider: AuthProvider;
      providerUserId: string;
      email: string | null;
      passwordHash: string | null;
    },
  ): Promise<AuthIdentityRow> {
    const { rows } = await db.query<AuthIdentityRow>(
      `insert into public.auth_identities (user_id, provider, provider_user_id, email, password_hash)
       values ($1, $2, $3, $4, $5)
       returning ${IDENTITY_COLUMNS}`,
      [input.userId, input.provider, input.providerUserId, input.email, input.passwordHash],
    );
    return rows[0]!;
  }

  async insertRefreshToken(
    db: Db,
    input: {
      userId: string;
      familyId: string;
      tokenHash: string;
      expiresAt: Date;
      userAgent: string | null;
    },
  ): Promise<RefreshTokenRow> {
    const { rows } = await db.query<RefreshTokenRow>(
      `insert into public.refresh_tokens (user_id, family_id, token_hash, expires_at, user_agent)
       values ($1, $2, $3, $4, $5)
       returning ${REFRESH_COLUMNS}`,
      [input.userId, input.familyId, input.tokenHash, input.expiresAt, input.userAgent],
    );
    return rows[0]!;
  }

  /** Row-locks the token so concurrent refreshes with the same token serialize. */
  async findRefreshTokenByHashForUpdate(db: Db, tokenHash: string): Promise<RefreshTokenRow | null> {
    const { rows } = await db.query<RefreshTokenRow>(
      `select ${REFRESH_COLUMNS} from public.refresh_tokens
        where token_hash = $1
        for update`,
      [tokenHash],
    );
    return rows[0] ?? null;
  }

  async markRefreshTokenRotated(db: Db, oldTokenId: string, newTokenId: string): Promise<void> {
    await db.query(
      `update public.refresh_tokens
          set revoked_at = now(), replaced_by_token_id = $2
        where id = $1 and revoked_at is null`,
      [oldTokenId, newTokenId],
    );
  }

  async revokeFamily(db: Db, familyId: string): Promise<void> {
    await db.query(
      'update public.refresh_tokens set revoked_at = now() where family_id = $1 and revoked_at is null',
      [familyId],
    );
  }
}

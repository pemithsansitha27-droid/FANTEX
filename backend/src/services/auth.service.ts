import { randomBytes } from 'node:crypto';
import { Algorithm, hash, verify } from '@node-rs/argon2';
import type { Pool } from 'pg';
import { type Db, isUniqueViolation, serverNowMs, withTransaction } from '../db/pool.js';
import { type AppError, Errors } from '../domain/errors.js';
import type { AuthSessionDto, UserDto } from '../domain/types.js';
import type { AuthRepository } from '../repositories/auth.repository.js';
import type { UserRepository } from '../repositories/user.repository.js';
import { hashRefreshToken, type NewRefreshToken, type TokenService } from './token.service.js';
import type { AppleAuthService } from './apple-auth.service.js';

export interface RegisterInput {
  email: string;
  password: string;
  username: string;
}

export interface LoginInput {
  email: string;
  password: string;
}

export interface AppleSignInInput {
  identityToken: string;
  username?: string;
}

/** OWASP Password Storage Cheat Sheet minimum for Argon2id: 19 MiB, t=2, p=1. */
const ARGON2_OPTIONS = {
  algorithm: Algorithm.Argon2id,
  memoryCost: 19_456,
  timeCost: 2,
  parallelism: 1,
  outputLen: 32,
} as const;

type RefreshOutcome =
  | { ok: true; session: AuthSessionDto }
  | { ok: false; error: AppError };

function randomAppleHandle(): string {
  return `apple_${randomBytes(4).toString('hex')}`;
}

export class AuthService {
  private dummyHashPromise: Promise<string> | null = null;

  constructor(
    private readonly pool: Pool,
    private readonly users: UserRepository,
    private readonly identities: AuthRepository,
    private readonly tokens: TokenService,
    private readonly apple: AppleAuthService,
  ) {}

  async register(input: RegisterInput, userAgent: string | null): Promise<AuthSessionDto> {
    const email = input.email.trim().toLowerCase();
    const username = input.username.trim().toLowerCase();
    const passwordHash = await hash(input.password, ARGON2_OPTIONS);

    try {
      return await withTransaction(this.pool, async (tx) => {
        if (await this.identities.findEmailIdentityByEmail(tx, email)) {
          throw Errors.conflict('EMAIL_TAKEN', 'An account with this email already exists.');
        }
        if (await this.users.usernameExists(tx, username)) {
          throw Errors.conflict('USERNAME_TAKEN', 'That username is already taken.');
        }

        const user = await this.users.create(tx, { username });
        await this.identities.createIdentity(tx, {
          userId: user.id,
          provider: 'email',
          providerUserId: email,
          email,
          passwordHash,
        });
        return this.createSession(tx, user, userAgent);
      });
    } catch (error) {
      // Lost a race against a concurrent registration.
      if (isUniqueViolation(error, 'users_username_key')) {
        throw Errors.conflict('USERNAME_TAKEN', 'That username is already taken.');
      }
      if (isUniqueViolation(error)) {
        throw Errors.conflict('EMAIL_TAKEN', 'An account with this email already exists.');
      }
      throw error;
    }
  }

  async login(input: LoginInput, userAgent: string | null): Promise<AuthSessionDto> {
    const email = input.email.trim().toLowerCase();
    const identity = await this.identities.findEmailIdentityByEmail(this.pool, email);

    if (!identity || identity.password_hash === null) {
      // Equalize timing so unknown emails are not distinguishable from bad passwords.
      await verify(await this.getDummyHash(), input.password).catch(() => false);
      throw Errors.unauthorized('INVALID_CREDENTIALS', 'Email or password is incorrect.');
    }

    const valid = await verify(identity.password_hash, input.password).catch(() => false);
    if (!valid) {
      throw Errors.unauthorized('INVALID_CREDENTIALS', 'Email or password is incorrect.');
    }

    return this.sessionForUser(identity.user_id, userAgent);
  }

  async signInWithApple(input: AppleSignInInput, userAgent: string | null): Promise<AuthSessionDto> {
    const apple = await this.apple.verifyIdentityToken(input.identityToken);

    const existing = await this.identities.findIdentityByProvider(this.pool, 'apple', apple.subject);
    if (existing) {
      return this.sessionForUser(existing.user_id, userAgent);
    }

    const email = apple.email ? apple.email.trim().toLowerCase() : null;
    if (email && (await this.identities.findIdentityByEmail(this.pool, email))) {
      throw Errors.conflict(
        'ACCOUNT_LINK_REQUIRED',
        'An account already exists for this email. Sign in with your existing method.',
      );
    }

    const requestedUsername = input.username?.trim().toLowerCase();
    if (requestedUsername && (await this.users.usernameExists(this.pool, requestedUsername))) {
      throw Errors.conflict('USERNAME_TAKEN', 'That username is already taken.');
    }

    for (let attempt = 0; attempt < 5; attempt += 1) {
      const candidate = requestedUsername ?? randomAppleHandle();
      try {
        return await withTransaction(this.pool, async (tx) => {
          // A concurrent request from the same Apple account may have won.
          const raced = await this.identities.findIdentityByProvider(tx, 'apple', apple.subject);
          if (raced) {
            const user = await this.users.findById(tx, raced.user_id);
            if (!user) {
              throw Errors.unauthorized('ACCOUNT_NOT_FOUND', 'Account no longer exists.');
            }
            return this.createSession(tx, user, userAgent);
          }

          const user = await this.users.create(tx, { username: candidate });
          await this.identities.createIdentity(tx, {
            userId: user.id,
            provider: 'apple',
            providerUserId: apple.subject,
            email,
            passwordHash: null,
          });
          return this.createSession(tx, user, userAgent);
        });
      } catch (error) {
        if (isUniqueViolation(error, 'users_username_key')) {
          if (requestedUsername) {
            throw Errors.conflict('USERNAME_TAKEN', 'That username is already taken.');
          }
          continue; // random handle collided; draw another
        }
        if (
          isUniqueViolation(error, 'auth_identities_email_key') ||
          isUniqueViolation(error, 'auth_identities_provider_subject_key')
        ) {
          const again = await this.identities.findIdentityByProvider(this.pool, 'apple', apple.subject);
          if (again) {
            return this.sessionForUser(again.user_id, userAgent);
          }
          throw Errors.conflict(
            'ACCOUNT_LINK_REQUIRED',
            'An account already exists for this email. Sign in with your existing method.',
          );
        }
        throw error;
      }
    }

    throw Errors.internal('Could not allocate a unique username.');
  }

  /**
   * Rotates a refresh token. Presenting an already-rotated token is treated as
   * theft: the whole token family is revoked (and the revocation is committed
   * before the error is raised) so neither the attacker nor the victim can keep
   * using it.
   */
  async refresh(refreshToken: string, userAgent: string | null): Promise<AuthSessionDto> {
    const tokenHash = hashRefreshToken(refreshToken);

    const outcome = await withTransaction<RefreshOutcome>(this.pool, async (tx) => {
      const row = await this.identities.findRefreshTokenByHashForUpdate(tx, tokenHash);
      if (!row) {
        return { ok: false, error: Errors.unauthorized('INVALID_REFRESH_TOKEN', 'Refresh token is invalid.') };
      }

      if (row.revoked_at !== null) {
        await this.identities.revokeFamily(tx, row.family_id);
        return {
          ok: false,
          error: Errors.unauthorized(
            'REFRESH_TOKEN_REUSED',
            'Refresh token reuse detected. All sessions from this login were revoked.',
          ),
        };
      }

      const nowMs = await serverNowMs(tx);
      if (row.expires_at.getTime() <= nowMs) {
        return {
          ok: false,
          error: Errors.unauthorized('REFRESH_TOKEN_EXPIRED', 'Session has expired. Sign in again.'),
        };
      }

      const next = this.tokens.newRefreshToken(row.family_id, new Date(nowMs));
      const inserted = await this.identities.insertRefreshToken(tx, {
        userId: row.user_id,
        familyId: row.family_id,
        tokenHash: next.tokenHash,
        expiresAt: next.expiresAt,
        userAgent,
      });
      await this.identities.markRefreshTokenRotated(tx, row.id, inserted.id);

      const user = await this.users.findById(tx, row.user_id);
      if (!user) {
        return { ok: false, error: Errors.unauthorized('ACCOUNT_NOT_FOUND', 'Account no longer exists.') };
      }

      return {
        ok: true,
        session: { user, tokens: await this.tokens.issueTokens(user.id, next) },
      };
    });

    if (!outcome.ok) {
      throw outcome.error;
    }
    return outcome.session;
  }

  /** Revokes the login family that the refresh token belongs to. Always succeeds. */
  async logout(refreshToken: string): Promise<void> {
    const tokenHash = hashRefreshToken(refreshToken);
    await withTransaction(this.pool, async (tx) => {
      const row = await this.identities.findRefreshTokenByHashForUpdate(tx, tokenHash);
      if (row) {
        await this.identities.revokeFamily(tx, row.family_id);
      }
    });
  }

  async me(userId: string): Promise<UserDto> {
    const user = await this.users.findById(this.pool, userId);
    if (!user) {
      throw Errors.unauthorized('ACCOUNT_NOT_FOUND', 'Account no longer exists.');
    }
    return user;
  }

  private async sessionForUser(userId: string, userAgent: string | null): Promise<AuthSessionDto> {
    return withTransaction(this.pool, async (tx) => {
      const user = await this.users.findById(tx, userId);
      if (!user) {
        throw Errors.unauthorized('ACCOUNT_NOT_FOUND', 'Account no longer exists.');
      }
      return this.createSession(tx, user, userAgent);
    });
  }

  private async createSession(tx: Db, user: UserDto, userAgent: string | null): Promise<AuthSessionDto> {
    const refresh: NewRefreshToken = this.tokens.newRefreshToken();
    await this.identities.insertRefreshToken(tx, {
      userId: user.id,
      familyId: refresh.familyId,
      tokenHash: refresh.tokenHash,
      expiresAt: refresh.expiresAt,
      userAgent,
    });
    return { user, tokens: await this.tokens.issueTokens(user.id, refresh) };
  }

  private getDummyHash(): Promise<string> {
    this.dummyHashPromise ??= hash('fantex-timing-equalizer-not-a-real-password', ARGON2_OPTIONS);
    return this.dummyHashPromise;
  }
}

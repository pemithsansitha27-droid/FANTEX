import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { SignJWT, jwtVerify } from 'jose';
import { Errors } from '../domain/errors.js';
import type { AuthTokensDto } from '../domain/types.js';

export interface AccessToken {
  token: string;
  expiresAt: Date;
}

export interface NewRefreshToken {
  /** Opaque secret returned to the client once. Only its hash is stored. */
  token: string;
  tokenHash: string;
  familyId: string;
  expiresAt: Date;
}

export interface TokenServiceOptions {
  secret: string;
  accessTtlSeconds: number;
  refreshTtlDays: number;
}

const ISSUER = 'fantex';
/**
 * "authenticated" mirrors Supabase's access-token audience/role pair, so when
 * JWT_SECRET is the Supabase project secret the same access token is accepted
 * by PostgREST and the RLS policies apply (role = authenticated, sub = user id).
 */
const AUDIENCE = 'authenticated';

export function hashRefreshToken(token: string): string {
  return createHash('sha256').update(token).digest('hex');
}

export class TokenService {
  private readonly key: Uint8Array;

  constructor(private readonly options: TokenServiceOptions) {
    this.key = new TextEncoder().encode(options.secret);
  }

  async signAccessToken(userId: string, now: Date = new Date()): Promise<AccessToken> {
    const expiresAt = new Date(now.getTime() + this.options.accessTtlSeconds * 1000);
    const issuedAt = Math.floor(now.getTime() / 1000);

    const token = await new SignJWT({ role: 'authenticated' })
      .setProtectedHeader({ alg: 'HS256', typ: 'JWT' })
      .setSubject(userId)
      .setIssuer(ISSUER)
      .setAudience(AUDIENCE)
      .setIssuedAt(issuedAt)
      .setExpirationTime(Math.floor(expiresAt.getTime() / 1000))
      .sign(this.key);

    return { token, expiresAt };
  }

  async verifyAccessToken(token: string): Promise<{ userId: string }> {
    try {
      const { payload } = await jwtVerify(token, this.key, {
        algorithms: ['HS256'],
        issuer: ISSUER,
        audience: AUDIENCE,
      });
      if (typeof payload.sub !== 'string' || payload.sub.length === 0 || payload.role !== 'authenticated') {
        throw new Error('unexpected claims');
      }
      return { userId: payload.sub };
    } catch {
      throw Errors.unauthorized('INVALID_TOKEN', 'Access token is missing, expired, or invalid.');
    }
  }

  /** Reuse `familyId` when rotating; omit it to start a new login family. */
  newRefreshToken(familyId: string = randomUUID(), now: Date = new Date()): NewRefreshToken {
    const token = randomBytes(32).toString('base64url');
    return {
      token,
      tokenHash: hashRefreshToken(token),
      familyId,
      expiresAt: new Date(now.getTime() + this.options.refreshTtlDays * 86_400_000),
    };
  }

  async issueTokens(userId: string, refresh: NewRefreshToken): Promise<AuthTokensDto> {
    const access = await this.signAccessToken(userId);
    return {
      tokenType: 'Bearer',
      accessToken: access.token,
      accessTokenExpiresAt: access.expiresAt.toISOString(),
      refreshToken: refresh.token,
      refreshTokenExpiresAt: refresh.expiresAt.toISOString(),
    };
  }
}

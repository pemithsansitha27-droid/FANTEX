import { describe, expect, it } from 'vitest';
import { decodeJwt } from 'jose';
import { TokenService, hashRefreshToken } from '../../src/services/token.service.js';

const USER_ID = '11111111-1111-4111-8111-111111111111';
const SECRET = 'unit-test-secret-unit-test-secret-0123456789';

function makeTokens(): TokenService {
  return new TokenService({ secret: SECRET, accessTtlSeconds: 900, refreshTtlDays: 30 });
}

describe('TokenService access tokens', () => {
  it('signs an HS256 token carrying sub, role and audience for the configured TTL', async () => {
    const service = makeTokens();
    const before = Math.floor(Date.now() / 1000);
    const { token, expiresAt } = await service.signAccessToken(USER_ID);

    expect(expiresAt.getTime()).toBeGreaterThanOrEqual((before + 900) * 1000);
    const claims = decodeJwt(token);
    expect(claims.sub).toBe(USER_ID);
    expect(claims.role).toBe('authenticated');
    expect(claims.aud).toBe('authenticated');
    expect(claims.iss).toBe('fantex');
    expect((claims.exp ?? 0) - (claims.iat ?? 0)).toBe(900);
    expect(claims.exp).toBe(Math.floor(expiresAt.getTime() / 1000));

    await expect(service.verifyAccessToken(token)).resolves.toEqual({ userId: USER_ID });
  });

  it('derives expiry from the supplied clock', async () => {
    const service = makeTokens();
    const now = new Date('2026-01-01T00:00:00.000Z');
    const { token, expiresAt } = await service.signAccessToken(USER_ID, now);

    expect(expiresAt.toISOString()).toBe('2026-01-01T00:15:00.000Z');
    expect(decodeJwt(token).exp).toBe(Math.floor(expiresAt.getTime() / 1000));
  });

  it('rejects an expired token with INVALID_TOKEN', async () => {
    const service = makeTokens();
    const { token } = await service.signAccessToken(USER_ID, new Date(Date.now() - 3_600_000));
    await expect(service.verifyAccessToken(token)).rejects.toMatchObject({ code: 'INVALID_TOKEN', statusCode: 401 });
  });

  it('rejects a token signed with a different secret', async () => {
    const other = new TokenService({ secret: 'another-secret-another-secret-0123456789', accessTtlSeconds: 900, refreshTtlDays: 30 });
    const { token } = await other.signAccessToken(USER_ID);
    await expect(makeTokens().verifyAccessToken(token)).rejects.toMatchObject({ code: 'INVALID_TOKEN' });
  });

  it('rejects a tampered payload', async () => {
    const service = makeTokens();
    const { token } = await service.signAccessToken(USER_ID);
    const [header, payload, signature] = token.split('.');
    const forgedPayload = Buffer.from(
      JSON.stringify({ ...decodeJwt(token), sub: '22222222-2222-4222-8222-222222222222' }),
    ).toString('base64url');
    await expect(service.verifyAccessToken(`${header}.${forgedPayload}.${signature}`)).rejects.toMatchObject({
      code: 'INVALID_TOKEN',
    });
    expect(payload).toBeDefined();
  });

  it('rejects garbage input', async () => {
    await expect(makeTokens().verifyAccessToken('not-a-jwt')).rejects.toMatchObject({ code: 'INVALID_TOKEN' });
  });
});

describe('TokenService refresh tokens', () => {
  it('mints an opaque token whose stored hash is sha256 hex', () => {
    const service = makeTokens();
    const refresh = service.newRefreshToken();

    expect(refresh.token.length).toBeGreaterThanOrEqual(43);
    expect(refresh.tokenHash).toMatch(/^[0-9a-f]{64}$/);
    expect(refresh.tokenHash).toBe(hashRefreshToken(refresh.token));
    expect(refresh.familyId).toMatch(/^[0-9a-f-]{36}$/);
    expect(refresh.expiresAt.getTime()).toBeGreaterThan(Date.now() + 29 * 86_400_000);
  });

  it('keeps the family when rotating and draws a new secret each time', () => {
    const service = makeTokens();
    const first = service.newRefreshToken();
    const rotated = service.newRefreshToken(first.familyId);

    expect(rotated.familyId).toBe(first.familyId);
    expect(rotated.token).not.toBe(first.token);
    expect(rotated.tokenHash).not.toBe(first.tokenHash);
  });

  it('issues a bearer token DTO pairing access and refresh tokens', async () => {
    const service = makeTokens();
    const refresh = service.newRefreshToken();
    const dto = await service.issueTokens(USER_ID, refresh);

    expect(dto.tokenType).toBe('Bearer');
    expect(dto.refreshToken).toBe(refresh.token);
    expect(dto.refreshTokenExpiresAt).toBe(refresh.expiresAt.toISOString());
    await expect(service.verifyAccessToken(dto.accessToken)).resolves.toEqual({ userId: USER_ID });
  });
});

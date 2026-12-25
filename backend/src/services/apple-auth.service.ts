import { createRemoteJWKSet, jwtVerify } from 'jose';
import { Errors } from '../domain/errors.js';

export interface AppleIdentity {
  subject: string;
  email: string | null;
  emailVerified: boolean;
}

export interface AppleAuthOptions {
  /** iOS bundle id; the `aud` claim of Apple identity tokens. Empty disables the endpoint. */
  clientId: string;
  issuer: string;
  jwksUrl: string;
}

/**
 * Verifies "Sign in with Apple" identity tokens (RS256, Apple's JWKS). No
 * client secret or redirect flow is involved: the iOS app obtains the identity
 * token from AuthenticationServices and posts it to /v1/auth/apple.
 */
export class AppleAuthService {
  private readonly jwks: ReturnType<typeof createRemoteJWKSet> | null;

  constructor(private readonly options: AppleAuthOptions) {
    this.jwks = options.clientId ? createRemoteJWKSet(new URL(options.jwksUrl)) : null;
  }

  get configured(): boolean {
    return this.jwks !== null;
  }

  async verifyIdentityToken(identityToken: string): Promise<AppleIdentity> {
    if (!this.jwks) {
      throw Errors.serviceUnavailable(
        'APPLE_AUTH_NOT_CONFIGURED',
        'Apple Sign-In is not configured on this server.',
      );
    }

    try {
      const { payload } = await jwtVerify(identityToken, this.jwks, {
        algorithms: ['RS256'],
        issuer: this.options.issuer,
        audience: this.options.clientId,
      });

      if (typeof payload.sub !== 'string' || payload.sub.length === 0) {
        throw new Error('identity token has no subject');
      }

      return {
        subject: payload.sub,
        email: typeof payload.email === 'string' ? payload.email : null,
        emailVerified: payload.email_verified === true || payload.email_verified === 'true',
      };
    } catch {
      throw Errors.unauthorized('INVALID_APPLE_TOKEN', 'Apple identity token could not be verified.');
    }
  }
}

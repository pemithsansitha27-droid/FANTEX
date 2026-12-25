import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { Errors } from '../../domain/errors.js';
import type { TokenService } from '../../services/token.service.js';

declare module 'fastify' {
  interface FastifyRequest {
    /** Set by the `authenticate` preHandler from the verified access token's `sub`. */
    userId: string;
  }

  interface FastifyInstance {
    authenticate(request: FastifyRequest, reply: FastifyReply): Promise<void>;
  }
}

export function registerAuthPlugin(app: FastifyInstance, tokens: TokenService): void {
  app.decorateRequest('userId', '');

  app.decorate('authenticate', async (request: FastifyRequest, reply: FastifyReply) => {
    const header = request.headers.authorization;
    const token = header?.startsWith('Bearer ') ? header.slice('Bearer '.length).trim() : '';

    if (!token) {
      reply.header('www-authenticate', 'Bearer');
      throw Errors.unauthorized('MISSING_TOKEN', 'Authorization: Bearer <access token> is required.');
    }

    const { userId } = await tokens.verifyAccessToken(token);
    request.userId = userId;
  });
}

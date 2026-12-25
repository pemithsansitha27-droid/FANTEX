import type { FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import { emailSchema, passwordSchema, usernameSchema } from '../../domain/schemas.js';
import type { AuthService } from '../../services/auth.service.js';
import { parse, userAgentOf } from '../validation.js';

export interface AuthRoutesOptions {
  service: AuthService;
}

const registerBody = z.object({
  email: emailSchema,
  password: passwordSchema,
  username: usernameSchema,
});

const loginBody = z.object({
  email: emailSchema,
  password: z.string().min(1, 'Password is required.').max(128),
});

const appleBody = z.object({
  identityToken: z.string().min(20).max(8192),
  username: usernameSchema.optional(),
});

const refreshBody = z.object({
  refreshToken: z.string().min(20).max(512),
});

const logoutBody = z.object({
  refreshToken: z.string().min(1).max(512),
});

export const authRoutes: FastifyPluginAsync<AuthRoutesOptions> = async (app, opts) => {
  const { service } = opts;

  app.post(
    '/register',
    { config: { rateLimit: { max: 30, timeWindow: '10 minutes' } } },
    async (request, reply) => {
      const body = parse(registerBody, request.body);
      const session = await service.register(body, userAgentOf(request.headers['user-agent']));
      return reply.status(201).send(session);
    },
  );

  app.post(
    '/login',
    { config: { rateLimit: { max: 30, timeWindow: '5 minutes' } } },
    async (request) => {
      const body = parse(loginBody, request.body);
      return service.login(body, userAgentOf(request.headers['user-agent']));
    },
  );

  app.post(
    '/apple',
    { config: { rateLimit: { max: 30, timeWindow: '10 minutes' } } },
    async (request) => {
      const body = parse(appleBody, request.body);
      return service.signInWithApple(
        {
          identityToken: body.identityToken,
          ...(body.username === undefined ? {} : { username: body.username }),
        },
        userAgentOf(request.headers['user-agent']),
      );
    },
  );

  app.post(
    '/refresh',
    { config: { rateLimit: { max: 120, timeWindow: '5 minutes' } } },
    async (request) => {
      const body = parse(refreshBody, request.body);
      return service.refresh(body.refreshToken, userAgentOf(request.headers['user-agent']));
    },
  );

  app.post('/logout', async (request, reply) => {
    const body = parse(logoutBody, request.body);
    await service.logout(body.refreshToken);
    return reply.status(204).send();
  });

  app.get('/me', { preHandler: app.authenticate }, async (request) => {
    return { user: await service.me(request.userId) };
  });
};

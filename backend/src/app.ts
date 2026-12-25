import cors from '@fastify/cors';
import rateLimit from '@fastify/rate-limit';
import Fastify, { type FastifyBaseLogger, type FastifyInstance } from 'fastify';
import type { Container } from './container.js';
import { registerAuthPlugin } from './http/plugins/auth.plugin.js';
import { registerErrorHandler } from './http/plugins/error-handler.plugin.js';
import { authRoutes } from './http/routes/auth.routes.js';
import { communityRoutes } from './http/routes/communities.routes.js';
import { friendsRoutes } from './http/routes/friends.routes.js';
import { healthRoutes } from './http/routes/health.routes.js';
import { jamRoutes } from './http/routes/jams.routes.js';

/**
 * Builds the HTTP application (no listening socket, no Socket.io). HTTP route
 * tests can call this with a container backed by a test database and use
 * `app.inject()`.
 */
export async function buildApp(container: Container, log: FastifyBaseLogger): Promise<FastifyInstance> {
  const { config } = container;

  const app = Fastify({
    loggerInstance: log,
    trustProxy: config.nodeEnv === 'production',
    bodyLimit: 256 * 1024,
  });

  await app.register(cors, {
    origin: config.corsOrigins === '*' ? true : config.corsOrigins,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization'],
    maxAge: 86_400,
  });

  // Baseline per-IP limit for every route; sensitive routes tighten it via
  // `config.rateLimit` in their route options. RATE_LIMIT_DISABLED=true skips
  // this registration for automated test suites only.
  if (!config.rateLimitDisabled) {
    await app.register(rateLimit, {
      global: true,
      max: 600,
      timeWindow: '1 minute',
    });
  }

  registerErrorHandler(app);
  registerAuthPlugin(app, container.tokens);

  await app.register(healthRoutes, { pool: container.pool });
  await app.register(authRoutes, { prefix: '/v1/auth', service: container.services.auth });
  await app.register(friendsRoutes, { prefix: '/v1/friends', service: container.services.friendships });
  await app.register(communityRoutes, {
    prefix: '/v1/communities',
    service: container.services.communities,
  });
  await app.register(jamRoutes, { prefix: '/v1/jams', service: container.services.jams });

  return app;
}

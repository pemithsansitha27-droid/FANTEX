import type { FastifyPluginAsync } from 'fastify';
import type { Pool } from 'pg';

export interface HealthRoutesOptions {
  pool: Pool;
}

export const healthRoutes: FastifyPluginAsync<HealthRoutesOptions> = async (app, opts) => {
  app.get('/health', { config: { rateLimit: false } }, async () => {
    await opts.pool.query('select 1');
    return { status: 'ok', serverTimestampMs: Date.now() };
  });
};

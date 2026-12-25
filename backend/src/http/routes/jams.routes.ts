import type { FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import type { JamService } from '../../services/jam.service.js';
import { parse } from '../validation.js';

export interface JamRoutesOptions {
  service: JamService;
}

const codeParams = z.object({
  code: z.string().trim().min(1).max(12),
});

export const jamRoutes: FastifyPluginAsync<JamRoutesOptions> = async (app, opts) => {
  const { service } = opts;

  app.addHook('preHandler', app.authenticate);

  /**
   * Jam room lookup by join code (case-insensitive). Returns a public preview
   * only; playback state is handed out by the `jam:join` socket event.
   * Tightly rate-limited because codes are short.
   */
  app.get(
    '/:code',
    { config: { rateLimit: { max: 30, timeWindow: '1 minute' } } },
    async (request) => {
      const { code } = parse(codeParams, request.params);
      return { jam: await service.lookupByCode(code) };
    },
  );
};

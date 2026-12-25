import type { FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import type { CommunityService } from '../../services/community.service.js';
import { parse } from '../validation.js';

export interface CommunityRoutesOptions {
  service: CommunityService;
}

const communityParams = z.object({
  communityId: z.uuid('communityId must be a UUID.'),
});

const createBody = z.object({
  name: z.string().trim().min(1).max(80),
  description: z.string().trim().max(500).optional(),
});

const messagesQuery = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(30),
  beforeId: z
    .string()
    .regex(/^\d+$/, 'beforeId must be a message id.')
    .optional(),
});

const messageBody = z.object({
  body: z.string().trim().min(1).max(2000),
});

export const communityRoutes: FastifyPluginAsync<CommunityRoutesOptions> = async (app, opts) => {
  const { service } = opts;

  app.addHook('preHandler', app.authenticate);

  /** Caller's communities with per-community unread counts and the total badge. */
  app.get('/', async (request) => {
    return service.list(request.userId);
  });

  /** Create a community; the caller becomes its owner member. */
  app.post('/', async (request, reply) => {
    const body = parse(createBody, request.body);
    const community = await service.create(request.userId, {
      name: body.name,
      ...(body.description === undefined ? {} : { description: body.description }),
    });
    return reply.status(201).send({ community });
  });

  /** Idempotent join. History predating the join is not counted as unread. */
  app.post('/:communityId/join', async (request) => {
    const { communityId } = parse(communityParams, request.params);
    return { community: await service.join(request.userId, communityId) };
  });

  /** Community feed page, newest first; pass `beforeId = nextBeforeId` for older messages. */
  app.get('/:communityId/messages', async (request) => {
    const { communityId } = parse(communityParams, request.params);
    const query = parse(messagesQuery, request.query);
    return service.listMessages(request.userId, communityId, {
      limit: query.limit,
      beforeId: query.beforeId ?? null,
    });
  });

  /** Post to the feed; members' unread counters are bumped by a database trigger. */
  app.post(
    '/:communityId/messages',
    { config: { rateLimit: { max: 120, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const { communityId } = parse(communityParams, request.params);
      const body = parse(messageBody, request.body);
      const message = await service.postMessage(request.userId, communityId, body.body);
      return reply.status(201).send({ message });
    },
  );

  /** Mark the community read; returns the new total unread badge. */
  app.post('/:communityId/read', async (request) => {
    const { communityId } = parse(communityParams, request.params);
    return service.markRead(request.userId, communityId);
  });
};

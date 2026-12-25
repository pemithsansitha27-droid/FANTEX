import type { FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import type { FriendshipService } from '../../services/friendship.service.js';
import { parse } from '../validation.js';

export interface FriendsRoutesOptions {
  service: FriendshipService;
}

const sendRequestBody = z.object({
  username: z.string().trim().min(3).max(24),
});

const userParams = z.object({
  userId: z.uuid('userId must be a UUID.'),
});

export const friendsRoutes: FastifyPluginAsync<FriendsRoutesOptions> = async (app, opts) => {
  const { service } = opts;

  // Every route in this plugin requires a valid access token.
  app.addHook('preHandler', app.authenticate);

  /** Friends with profile + last known playback snapshot (backs the Listening now shelf). */
  app.get('/', async (request) => {
    return { friends: await service.listFriends(request.userId) };
  });

  /** Pending incoming and outgoing friend requests. */
  app.get('/requests', async (request) => {
    return service.listRequests(request.userId);
  });

  /**
   * Send a friend request by username. 201 when a request is now pending, 200
   * when the other side had already requested and the friendship was accepted
   * immediately.
   */
  app.post(
    '/requests',
    { config: { rateLimit: { max: 60, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const { username } = parse(sendRequestBody, request.body);
      const result = await service.sendRequest(request.userId, username);
      return reply.status(result.autoAccepted ? 200 : 201).send(result);
    },
  );

  /** Accept an incoming request (`userId` is the requester). */
  app.post('/requests/:userId/accept', async (request) => {
    const { userId } = parse(userParams, request.params);
    return { friendship: await service.acceptRequest(request.userId, userId) };
  });

  /** Cancel a sent request, decline an incoming one, or unfriend an accepted friend. */
  app.delete('/:userId', async (request, reply) => {
    const { userId } = parse(userParams, request.params);
    await service.removeFriend(request.userId, userId);
    return reply.status(204).send();
  });
};

import type { FastifyBaseLogger } from 'fastify';
import type { Pool } from 'pg';
import type { AppConfig } from './config/env.js';
import { SocketioGateway } from './realtime/gateway.js';
import { AuthRepository } from './repositories/auth.repository.js';
import { CommunityRepository } from './repositories/community.repository.js';
import { FriendshipRepository } from './repositories/friendship.repository.js';
import { JamRepository } from './repositories/jam.repository.js';
import { NowPlayingRepository } from './repositories/now-playing.repository.js';
import { UserRepository } from './repositories/user.repository.js';
import { AppleAuthService } from './services/apple-auth.service.js';
import { AuthService } from './services/auth.service.js';
import { CommunityService } from './services/community.service.js';
import { FriendshipService } from './services/friendship.service.js';
import { JamService } from './services/jam.service.js';
import { PresenceService } from './services/presence.service.js';
import { TokenService } from './services/token.service.js';

export interface Repositories {
  users: UserRepository;
  authIdentities: AuthRepository;
  friendships: FriendshipRepository;
  nowPlaying: NowPlayingRepository;
  communities: CommunityRepository;
  jams: JamRepository;
}

export interface Services {
  auth: AuthService;
  presence: PresenceService;
  friendships: FriendshipService;
  communities: CommunityService;
  jams: JamService;
}

export interface Container {
  config: AppConfig;
  pool: Pool;
  tokens: TokenService;
  gateway: SocketioGateway;
  repositories: Repositories;
  services: Services;
}

/**
 * Composition root: the only place where concrete repositories, services and
 * the realtime gateway are wired together. Routes and socket handlers receive
 * these instances; nothing constructs its own dependencies.
 */
export function createContainer(input: {
  config: AppConfig;
  pool: Pool;
  log: FastifyBaseLogger;
}): Container {
  const { config, pool, log } = input;

  const repositories: Repositories = {
    users: new UserRepository(),
    authIdentities: new AuthRepository(),
    friendships: new FriendshipRepository(),
    nowPlaying: new NowPlayingRepository(),
    communities: new CommunityRepository(),
    jams: new JamRepository(),
  };

  const tokens = new TokenService({
    secret: config.jwtSecret,
    accessTtlSeconds: config.accessTokenTtlSeconds,
    refreshTtlDays: config.refreshTokenTtlDays,
  });

  // The gateway resolves friend IDs on every fan-out, so friendships accepted
  // after a socket connected work without re-subscribing.
  const gateway = new SocketioGateway(
    (userId) => repositories.friendships.getAcceptedFriendIds(pool, userId),
    log,
  );

  const appleAuth = new AppleAuthService(config.apple);

  const services: Services = {
    auth: new AuthService(pool, repositories.users, repositories.authIdentities, tokens, appleAuth),
    presence: new PresenceService(pool, repositories.nowPlaying, gateway),
    friendships: new FriendshipService(pool, repositories.users, repositories.friendships, gateway),
    communities: new CommunityService(pool, repositories.communities),
    jams: new JamService(pool, repositories.jams, repositories.users, gateway),
  };

  return { config, pool, tokens, gateway, repositories, services };
}

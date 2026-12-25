import type { Server as HttpServer } from 'node:http';
import type { FastifyBaseLogger } from 'fastify';
import { Server, type Socket } from 'socket.io';
import type { AppConfig } from '../config/env.js';
import { SOCKET_ERROR_CODES } from '../domain/realtime.js';
import { userRoom } from '../domain/realtime.js';
import type { JamService } from '../services/jam.service.js';
import type { PresenceService } from '../services/presence.service.js';
import type { TokenService } from '../services/token.service.js';
import { registerJamHandlers } from './jam.handlers.js';
import { registerPresenceHandlers } from './presence.handlers.js';

export interface RealtimeDeps {
  config: AppConfig;
  log: FastifyBaseLogger;
  tokens: TokenService;
  presence: PresenceService;
  jams: JamService;
}

/**
 * Accepts the access token from `io(url, { auth: { token } })`. The "Bearer "
 * prefix is tolerated so clients can reuse their Authorization header value.
 */
function extractToken(socket: Socket): string | null {
  const authToken: unknown = socket.handshake.auth?.token;
  if (typeof authToken === 'string' && authToken.trim().length > 0) {
    return authToken.trim().replace(/^Bearer\s+/i, '');
  }
  const header = socket.handshake.headers.authorization;
  if (typeof header === 'string' && header.startsWith('Bearer ')) {
    const token = header.slice('Bearer '.length).trim();
    return token.length > 0 ? token : null;
  }
  return null;
}

export function createRealtimeServer(httpServer: HttpServer, deps: RealtimeDeps): Server {
  const io = new Server(httpServer, {
    cors: {
      origin: deps.config.corsOrigins === '*' ? true : deps.config.corsOrigins,
      methods: ['GET', 'POST'],
    },
    transports: ['websocket', 'polling'],
    pingInterval: 20_000,
    pingTimeout: 25_000,
  });

  // Handshake authentication: the token is verified before any handler is
  // registered, and the user id is pinned on socket.data so handlers never
  // trust a client-supplied sender id.
  io.use(async (socket, next) => {
    try {
      const token = extractToken(socket);
      if (!token) {
        next(new Error(SOCKET_ERROR_CODES.unauthorized));
        return;
      }
      const { userId } = await deps.tokens.verifyAccessToken(token);
      socket.data.userId = userId;
      next();
    } catch {
      next(new Error(SOCKET_ERROR_CODES.unauthorized));
    }
  });

  io.on('connection', (socket) => {
    const userId = socket.data.userId as string;

    // Personal room: every device of the user receives friend/presence events.
    socket.join(userRoom(userId));

    registerPresenceHandlers(socket, userId, deps);
    registerJamHandlers(socket, userId, deps);
  });

  return io;
}

import type { FastifyBaseLogger } from 'fastify';
import { pino } from 'pino';
import { buildApp } from './app.js';
import { type AppConfig, loadConfig } from './config/env.js';
import { createContainer } from './container.js';
import { createPool } from './db/pool.js';
import { createRealtimeServer } from './realtime/io.js';

function createLogger(config: AppConfig): FastifyBaseLogger {
  if (config.nodeEnv === 'development') {
    return pino({
      level: config.logLevel,
      transport: {
        target: 'pino-pretty',
        options: { colorize: true, translateTime: 'SYS:HH:MM:ss', ignore: 'pid,hostname' },
      },
    });
  }
  return pino({ level: config.logLevel });
}

async function main(): Promise<void> {
  const config = loadConfig(process.env);
  const log = createLogger(config);

  const pool = createPool({
    connectionString: config.databaseUrl,
    max: config.dbPoolMax,
    onIdleError: (error) => log.error({ err: error }, 'idle database client error'),
  });

  // Fail fast (and let orchestrators restart us) if the database is unreachable.
  await pool.query('select 1');

  const container = createContainer({ config, pool, log });
  const app = await buildApp(container, log);

  const io = createRealtimeServer(app.server, {
    config,
    log,
    tokens: container.tokens,
    presence: container.services.presence,
    jams: container.services.jams,
  });
  container.gateway.attach(io);

  let shuttingDown = false;
  const shutdown = async (signal: NodeJS.Signals): Promise<void> => {
    if (shuttingDown) {
      return;
    }
    shuttingDown = true;
    log.info({ signal }, 'shutting down');

    const forceExit = setTimeout(() => {
      log.error('graceful shutdown timed out');
      process.exit(1);
    }, 10_000);
    forceExit.unref();

    try {
      io.disconnectSockets(true);
      await app.close();
      io.close();
      await pool.end();
      clearTimeout(forceExit);
      process.exit(0);
    } catch (error) {
      log.error({ err: error }, 'graceful shutdown failed');
      process.exit(1);
    }
  };

  process.once('SIGINT', () => void shutdown('SIGINT'));
  process.once('SIGTERM', () => void shutdown('SIGTERM'));

  await app.listen({ host: config.host, port: config.port });
  log.info({ port: config.port, env: config.nodeEnv }, 'fantex api listening');
}

main().catch((error: unknown) => {
  console.error(error);
  process.exit(1);
});

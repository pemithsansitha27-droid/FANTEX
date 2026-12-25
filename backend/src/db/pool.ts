import pg from 'pg';
import type { Pool, PoolClient } from 'pg';

/** Anything that can run a query: the pool for single statements, a client inside a transaction. */
export type Db = Pool | PoolClient;

export interface PoolOptions {
  connectionString: string;
  max: number;
  onIdleError: (error: Error) => void;
}

export function createPool(options: PoolOptions): Pool {
  const pool = new pg.Pool({
    connectionString: options.connectionString,
    max: options.max,
    idleTimeoutMillis: 30_000,
    connectionTimeoutMillis: 5_000,
    application_name: 'fantex-api',
  });
  // An idle client error (e.g. DB restart) must not crash the process; the pool
  // discards the client and the next query reconnects.
  pool.on('error', options.onIdleError);
  return pool;
}

export async function withTransaction<T>(pool: Pool, fn: (client: PoolClient) => Promise<T>): Promise<T> {
  const client = await pool.connect();
  try {
    await client.query('begin');
    const result = await fn(client);
    await client.query('commit');
    return result;
  } catch (error) {
    try {
      await client.query('rollback');
    } catch {
      // The connection is already unusable; release() destroys it.
    }
    throw error;
  } finally {
    client.release();
  }
}

/**
 * Server wall clock in epoch milliseconds, read from Postgres so every
 * playback anchor and `serverTimestampMs` in a payload comes from one clock
 * even when the API and database run on different hosts.
 */
export async function serverNowMs(db: Db): Promise<number> {
  const { rows } = await db.query<{ now_ms: string }>('select public.server_timestamp_ms() as now_ms');
  const value = rows[0]?.now_ms;
  if (value === undefined) {
    throw new Error('server_timestamp_ms() returned no rows');
  }
  return Number(value);
}

export function isUniqueViolation(error: unknown, constraint?: string): boolean {
  if (typeof error !== 'object' || error === null) {
    return false;
  }
  const candidate = error as { code?: unknown; constraint?: unknown };
  return candidate.code === '23505' && (constraint === undefined || candidate.constraint === constraint);
}

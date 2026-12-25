import type { FastifyBaseLogger } from 'fastify';
import { ZodError } from 'zod';
import { isAppError } from '../domain/errors.js';
import { type AckFailure, SOCKET_ERROR_CODES } from '../domain/realtime.js';

export type SocketAck = (response: unknown) => void;

/** Socket.io acks are optional; when the client omitted the callback this is a no-op. */
export function asAck(ack: unknown): SocketAck {
  return typeof ack === 'function' ? (ack as SocketAck) : () => {};
}

/**
 * Maps thrown errors to the `{ ok: false, error }` ack shape. AppError keeps
 * its code/message; validation errors surface the first issue; anything else is
 * logged and becomes INTERNAL_ERROR without leaking details to the client.
 */
export function toAckFailure(error: unknown, log: FastifyBaseLogger, event: string): AckFailure {
  if (isAppError(error)) {
    return { ok: false, error: { code: error.code, message: error.message } };
  }

  if (error instanceof ZodError) {
    const first = error.issues[0];
    return {
      ok: false,
      error: {
        code: SOCKET_ERROR_CODES.validation,
        message: first
          ? `${first.path.join('.') || 'payload'}: ${first.message}`
          : 'Invalid payload.',
      },
    };
  }

  log.error({ err: error, event }, 'socket handler failed');
  return {
    ok: false,
    error: { code: SOCKET_ERROR_CODES.internal, message: 'Unexpected server error.' },
  };
}

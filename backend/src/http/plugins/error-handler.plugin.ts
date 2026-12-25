import type { FastifyInstance } from 'fastify';
import { ZodError } from 'zod';
import { isAppError } from '../../domain/errors.js';
import { toIssues } from '../validation.js';

interface ErrorEnvelope {
  error: {
    code: string;
    message: string;
    details?: unknown;
  };
}

function envelope(code: string, message: string, details?: unknown): ErrorEnvelope {
  return {
    error: {
      code,
      message,
      ...(details === undefined ? {} : { details }),
    },
  };
}

/**
 * Every error leaves the API as `{ "error": { code, message, details? } }`.
 * AppError keeps its status/code/message; zod errors become 400 VALIDATION_ERROR;
 * Fastify client errors (bad JSON, payload too large, rate limit) keep their
 * 4xx status with a stable code; anything else is logged and becomes a 500
 * without leaking internals.
 */
export function registerErrorHandler(app: FastifyInstance): void {
  app.setNotFoundHandler((request, reply) => {
    void reply
      .status(404)
      .send(envelope('ROUTE_NOT_FOUND', `Route ${request.method} ${request.url} does not exist.`));
  });

  app.setErrorHandler((error, request, reply) => {
    const thrown: unknown = error;

    if (isAppError(thrown)) {
      return reply
        .status(thrown.statusCode)
        .send(envelope(thrown.code, thrown.message, thrown.details));
    }

    if (thrown instanceof ZodError) {
      return reply
        .status(400)
        .send(envelope('VALIDATION_ERROR', 'Request validation failed.', toIssues(thrown)));
    }

    // FastifyError / @fastify/rate-limit errors carry statusCode, code, message.
    const candidate = (
      typeof thrown === 'object' && thrown !== null ? thrown : {}
    ) as { statusCode?: unknown; message?: unknown; code?: unknown };

    const statusCode = typeof candidate.statusCode === 'number' ? candidate.statusCode : 500;
    const message =
      typeof candidate.message === 'string' && candidate.message.length > 0
        ? candidate.message
        : 'Request failed.';
    const code = typeof candidate.code === 'string' ? candidate.code : 'BAD_REQUEST';

    if (statusCode === 429) {
      return reply.status(429).send(envelope('RATE_LIMITED', message));
    }

    if (statusCode >= 400 && statusCode < 500) {
      return reply.status(statusCode).send(envelope(code, message));
    }

    request.log.error({ err: thrown }, 'unhandled request error');
    return reply.status(500).send(envelope('INTERNAL_ERROR', 'Unexpected server error.'));
  });
}

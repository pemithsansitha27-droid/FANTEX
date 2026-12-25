/**
 * Application error with a stable machine-readable code and an HTTP status.
 * Services throw these; the HTTP error plugin and the socket ack helper map
 * them to responses without leaking internals.
 */
export class AppError extends Error {
  readonly code: string;
  readonly statusCode: number;
  readonly details?: unknown;

  constructor(code: string, statusCode: number, message: string, details?: unknown) {
    super(message);
    this.name = 'AppError';
    this.code = code;
    this.statusCode = statusCode;
    this.details = details;
  }
}

export const Errors = {
  badRequest: (code: string, message: string, details?: unknown): AppError =>
    new AppError(code, 400, message, details),
  unauthorized: (code = 'UNAUTHORIZED', message = 'Authentication is required.'): AppError =>
    new AppError(code, 401, message),
  forbidden: (code = 'FORBIDDEN', message = 'You do not have access to this resource.'): AppError =>
    new AppError(code, 403, message),
  notFound: (code = 'NOT_FOUND', message = 'Resource not found.'): AppError =>
    new AppError(code, 404, message),
  conflict: (code: string, message: string): AppError => new AppError(code, 409, message),
  gone: (code: string, message: string): AppError => new AppError(code, 410, message),
  tooManyRequests: (code = 'RATE_LIMITED', message = 'Too many requests. Try again shortly.'): AppError =>
    new AppError(code, 429, message),
  serviceUnavailable: (code: string, message: string): AppError => new AppError(code, 503, message),
  internal: (message = 'Unexpected server error.'): AppError => new AppError('INTERNAL_ERROR', 500, message),
} as const;

export function isAppError(error: unknown): error is AppError {
  return error instanceof AppError;
}

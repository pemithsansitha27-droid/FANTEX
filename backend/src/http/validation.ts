import { z } from 'zod';
import { Errors } from '../domain/errors.js';

export interface ValidationIssue {
  path: string;
  message: string;
}

export function toIssues(error: z.ZodError): ValidationIssue[] {
  return error.issues.map((issue) => ({
    path: issue.path.join('.'),
    message: issue.message,
  }));
}

/** Parses `data`, throwing the AppError shape the HTTP error handler renders. */
export function parse<T extends z.ZodType>(schema: T, data: unknown): z.infer<T> {
  const result = schema.safeParse(data);
  if (!result.success) {
    throw Errors.badRequest('VALIDATION_ERROR', 'Request validation failed.', toIssues(result.error));
  }
  return result.data;
}

export function userAgentOf(header: string | undefined): string | null {
  if (!header) {
    return null;
  }
  return header.slice(0, 512);
}

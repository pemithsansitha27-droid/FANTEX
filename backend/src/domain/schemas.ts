import { z } from 'zod';
import { SOURCE_TYPES } from './types.js';

/**
 * Shared zod input schemas. Output types intentionally match the domain
 * input types (TrackInput / NowPlayingInput / etc.) so parsed payloads can be
 * passed straight into services.
 */

const httpUrl = z
  .string()
  .trim()
  .max(2048)
  .refine((value) => /^https?:\/\/\S+$/i.test(value), 'Must be an http(s) URL.');

export const usernameSchema = z
  .string()
  .trim()
  .min(3, 'Username must be at least 3 characters.')
  .max(24, 'Username must be at most 24 characters.')
  .transform((value) => value.toLowerCase())
  .refine(
    (value) => /^[a-z0-9_]{3,24}$/.test(value),
    'Username may contain only lowercase letters, digits, and underscore.',
  );

export const emailSchema = z
  .string()
  .trim()
  .max(254)
  .transform((value) => value.toLowerCase())
  .refine((value) => /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(value), 'Enter a valid email address.');

export const passwordSchema = z
  .string()
  .min(8, 'Password must be at least 8 characters.')
  .max(128, 'Password must be at most 128 characters.');

export const sourceTypeSchema = z.enum(SOURCE_TYPES);

export const trackInputSchema = z.object({
  trackId: z.string().trim().min(1).max(256),
  title: z.string().trim().min(1).max(300),
  artist: z.string().trim().min(1).max(300),
  artworkUrl: httpUrl.nullable().optional().transform((value) => value ?? null),
  durationMs: z
    .number()
    .int()
    .positive()
    .max(86_400_000)
    .nullable()
    .optional()
    .transform((value) => value ?? null),
  sourceType: sourceTypeSchema,
});

export const nowPlayingInputSchema = trackInputSchema.extend({
  progressMs: z.number().int().min(0).max(86_400_000),
  isPlaying: z.boolean(),
});

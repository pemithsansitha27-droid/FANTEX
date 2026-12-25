import { z } from 'zod';
import { nowPlayingInputSchema, trackInputSchema } from '../domain/schemas.js';

/** Payload the client sends with `presence:update`. */
export const presenceUpdateInputSchema = nowPlayingInputSchema;

export const jamCreateSchema = z.object({
  controlMode: z.enum(['host_only', 'collaborative']).default('host_only'),
  track: trackInputSchema.optional(),
  queue: z.array(trackInputSchema).max(100).default([]),
});

export const jamJoinSchema = z.object({
  code: z.string().trim().min(4).max(12),
});

const roomIdSchema = z.uuid('roomId must be a UUID.');

export const jamLeaveSchema = z.object({
  roomId: roomIdSchema,
});

export const jamControlSchema = z.discriminatedUnion('action', [
  z.object({ roomId: roomIdSchema, action: z.literal('play') }),
  z.object({ roomId: roomIdSchema, action: z.literal('pause') }),
  z.object({ roomId: roomIdSchema, action: z.literal('skip') }),
  z.object({ roomId: roomIdSchema, action: z.literal('close') }),
  z.object({
    roomId: roomIdSchema,
    action: z.literal('seek'),
    positionMs: z.number().int().min(0).max(86_400_000),
  }),
  z.object({ roomId: roomIdSchema, action: z.literal('load'), track: trackInputSchema }),
  z.object({
    roomId: roomIdSchema,
    action: z.literal('mode'),
    controlMode: z.enum(['host_only', 'collaborative']),
  }),
  z.object({ roomId: roomIdSchema, action: z.literal('queue_add'), track: trackInputSchema }),
  z.object({
    roomId: roomIdSchema,
    action: z.literal('queue_remove'),
    queueItemId: z.uuid('queueItemId must be a UUID.'),
  }),
]);

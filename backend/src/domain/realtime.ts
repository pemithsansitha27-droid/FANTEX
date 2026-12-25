import type {
  JamControlMode,
  JamStateDto,
  TrackInput,
} from './types.js';

/**
 * Socket.io wire protocol shared by the handlers, the services and the iOS
 * client. Event names are the single source of truth in REALTIME_EVENTS.
 */
export const REALTIME_EVENTS = {
  /** client -> server: publish my playback snapshot; server -> friends: someone is listening */
  presenceUpdate: 'presence:update',
  /** server -> client: a friendship was accepted or removed; refetch friends */
  friendsUpdated: 'friends:updated',
  /** client -> server (ack): create a room, host joins as first participant */
  jamCreate: 'jam:create',
  /** client -> server (ack): join by 6-char code, returns anchor + server clock */
  jamJoin: 'jam:join',
  /** client -> server (ack): stop receiving a room's broadcasts (membership is kept) */
  jamLeave: 'jam:leave',
  /** client -> server (ack): play/pause/seek/skip/load/mode/queue_add/queue_remove/close */
  jamControl: 'jam:control',
  /** server -> room: authoritative room snapshot after any change */
  jamState: 'jam:state',
} as const;

export const SOCKET_ERROR_CODES = {
  unauthorized: 'UNAUTHORIZED',
  validation: 'VALIDATION_ERROR',
  internal: 'INTERNAL_ERROR',
} as const;

export type AckSuccess<T extends object = Record<never, never>> = { ok: true } & T;
export type AckFailure = { ok: false; error: { code: string; message: string } };
export type Ack<T extends object = Record<never, never>> = AckSuccess<T> | AckFailure;

export interface PresenceUpdateAck {
  serverTimestampMs: number;
}

export interface JamStateAck {
  state: JamStateDto;
}

export interface JamCreateInput {
  controlMode: JamControlMode;
  track?: TrackInput;
  queue: TrackInput[];
}

export interface JamJoinInput {
  code: string;
}

export type JamControlInput =
  | { roomId: string; action: 'play' | 'pause' | 'skip' | 'close' }
  | { roomId: string; action: 'seek'; positionMs: number }
  | { roomId: string; action: 'load'; track: TrackInput }
  | { roomId: string; action: 'mode'; controlMode: JamControlMode }
  | { roomId: string; action: 'queue_add'; track: TrackInput }
  | { roomId: string; action: 'queue_remove'; queueItemId: string };

export type JamControlAction = JamControlInput['action'];

export interface FriendsUpdatedPayload {
  reason: 'accepted' | 'removed';
  userId: string;
}

/** Socket.io room names. One per user (fan-out target) and one per jam room. */
export const userRoom = (userId: string): string => `user:${userId}`;
export const jamRoom = (roomId: string): string => `jam:${roomId}`;

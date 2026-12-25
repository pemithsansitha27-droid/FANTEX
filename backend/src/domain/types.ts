/**
 * Transport-agnostic domain DTOs. Field names are camelCase on the wire; the
 * repositories are the only layer that knows about snake_case columns.
 */

export const SOURCE_TYPES = ['apple_music', 'subsonic', 'local'] as const;
export type SourceType = (typeof SOURCE_TYPES)[number];

export type JamControlMode = 'host_only' | 'collaborative';
export type FriendshipStatus = 'pending' | 'accepted';
export type CommunityRole = 'owner' | 'admin' | 'member';

export interface UserDto {
  id: string;
  username: string;
  avatarUrl: string | null;
  createdAt: string;
}

export interface TrackInput {
  trackId: string;
  title: string;
  artist: string;
  artworkUrl: string | null;
  durationMs: number | null;
  sourceType: SourceType;
}

export type TrackDto = TrackInput;

export interface NowPlayingInput extends TrackInput {
  progressMs: number;
  isPlaying: boolean;
}

export interface NowPlayingDto extends NowPlayingInput {
  updatedAt: string;
}

export interface PresenceUpdatePayload {
  userId: string;
  nowPlaying: NowPlayingDto;
  serverTimestampMs: number;
}

export interface FriendDto {
  user: UserDto;
  since: string;
  nowPlaying: NowPlayingDto | null;
}

export interface FriendRequestDto {
  user: UserDto;
  requestedAt: string;
}

export interface FriendsRequestsDto {
  incoming: FriendRequestDto[];
  outgoing: FriendRequestDto[];
}

export interface FriendshipDto {
  requesterId: string;
  addresseeId: string;
  status: FriendshipStatus;
  createdAt: string;
  acceptedAt: string | null;
}

export interface CommunityDto {
  id: string;
  name: string;
  description: string | null;
  avatarUrl: string | null;
  role: CommunityRole;
  unreadCount: number;
  lastReadAt: string | null;
  joinedAt: string;
}

export interface CommunityListDto {
  communities: CommunityDto[];
  totalUnread: number;
}

export interface CommunityMessageDto {
  id: string;
  communityId: string;
  author: UserDto;
  body: string;
  createdAt: string;
}

export interface CommunityMessagesPageDto {
  messages: CommunityMessageDto[];
  nextBeforeId: string | null;
}

export interface JamParticipantDto {
  userId: string;
  username: string;
  avatarUrl: string | null;
  joinedAt: string;
}

export interface JamQueueItemDto {
  id: string;
  position: number;
  track: TrackDto;
  addedBy: string | null;
  createdAt: string;
}

/**
 * Full room snapshot. `positionMs` + `startedAtMs` + `isPlaying` are the
 * drift-free playback anchor: position at server time T is
 * `isPlaying ? positionMs + (T - startedAtMs) : positionMs` (clamped to the
 * track duration). `serverTimestampMs` is sampled from the same DB clock as
 * `startedAtMs`, so clients derive their clock offset from one payload.
 */
export interface JamStateDto {
  roomId: string;
  code: string;
  hostId: string;
  controlMode: JamControlMode;
  currentTrack: TrackDto | null;
  positionMs: number;
  startedAtMs: number;
  isPlaying: boolean;
  participants: JamParticipantDto[];
  queue: JamQueueItemDto[];
  closedAt: string | null;
  createdAt: string;
  serverTimestampMs: number;
}

export interface JamLookupDto {
  code: string;
  isOpen: boolean;
  host: UserDto;
  participantCount: number;
  createdAt: string;
}

export interface AuthTokensDto {
  tokenType: 'Bearer';
  accessToken: string;
  accessTokenExpiresAt: string;
  refreshToken: string;
  refreshTokenExpiresAt: string;
}

export interface AuthSessionDto {
  user: UserDto;
  tokens: AuthTokensDto;
}

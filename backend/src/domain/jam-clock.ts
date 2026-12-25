/**
 * Pure playback-anchor math shared by the jam sync service, unit tests and
 * (mirrored in Swift) the iOS JamSyncEngine.
 *
 * Contract
 *   positionAt(anchor, T) = isPlaying
 *     ? clamp(positionMs + (T - startedAtMs), 0, durationMs)
 *     : clamp(positionMs, 0, durationMs)
 *
 * `startedAtMs` is a server-clock epoch millisecond timestamp at which
 * `positionMs` was sampled. Every mutation re-anchors at "now", so the full
 * playback state is always exactly these four fields.
 */

export interface PlaybackAnchor {
  positionMs: number;
  startedAtMs: number;
  isPlaying: boolean;
  durationMs: number | null;
}

export function clampPosition(positionMs: number, durationMs: number | null): number {
  const floored = Math.max(0, Math.floor(positionMs));
  if (durationMs !== null && durationMs > 0) {
    return Math.min(floored, durationMs);
  }
  return floored;
}

export function positionAt(anchor: PlaybackAnchor, atServerMs: number): number {
  if (!anchor.isPlaying) {
    return clampPosition(anchor.positionMs, anchor.durationMs);
  }
  const elapsed = Math.max(0, atServerMs - anchor.startedAtMs);
  return clampPosition(anchor.positionMs + elapsed, anchor.durationMs);
}

/** Freeze playback at the position reached at `atServerMs`. Idempotent. */
export function pauseAnchor(anchor: PlaybackAnchor, atServerMs: number): PlaybackAnchor {
  return {
    positionMs: positionAt(anchor, atServerMs),
    startedAtMs: atServerMs,
    isPlaying: false,
    durationMs: anchor.durationMs,
  };
}

/**
 * Resume from the frozen position, or restart from 0 if the track had already
 * reached its end. Already-playing anchors are simply re-anchored.
 */
export function playAnchor(anchor: PlaybackAnchor, atServerMs: number): PlaybackAnchor {
  if (anchor.isPlaying) {
    return {
      positionMs: positionAt(anchor, atServerMs),
      startedAtMs: atServerMs,
      isPlaying: true,
      durationMs: anchor.durationMs,
    };
  }
  const atEnd =
    anchor.durationMs !== null && anchor.durationMs > 0 && anchor.positionMs >= anchor.durationMs;
  return {
    positionMs: atEnd ? 0 : clampPosition(anchor.positionMs, anchor.durationMs),
    startedAtMs: atServerMs,
    isPlaying: true,
    durationMs: anchor.durationMs,
  };
}

/** Jump to `targetMs` while preserving the play/pause state. */
export function seekAnchor(anchor: PlaybackAnchor, targetMs: number, atServerMs: number): PlaybackAnchor {
  return {
    positionMs: clampPosition(targetMs, anchor.durationMs),
    startedAtMs: atServerMs,
    isPlaying: anchor.isPlaying,
    durationMs: anchor.durationMs,
  };
}

/** Anchor for a freshly loaded or skipped-to track. */
export function startAnchor(durationMs: number | null, atServerMs: number): PlaybackAnchor {
  return {
    positionMs: 0,
    startedAtMs: atServerMs,
    isPlaying: true,
    durationMs,
  };
}

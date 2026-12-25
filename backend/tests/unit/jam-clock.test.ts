import { describe, expect, it } from 'vitest';
import {
  clampPosition,
  pauseAnchor,
  playAnchor,
  positionAt,
  seekAnchor,
  startAnchor,
  type PlaybackAnchor,
} from '../../src/domain/jam-clock.js';

const playing: PlaybackAnchor = {
  positionMs: 42_000,
  startedAtMs: 1_000_000,
  isPlaying: true,
  durationMs: 243_000,
};

const paused: PlaybackAnchor = { ...playing, isPlaying: false };

describe('clampPosition', () => {
  it('floors, clamps negatives to zero and caps at a known duration', () => {
    expect(clampPosition(1500.9, null)).toBe(1500);
    expect(clampPosition(-500, null)).toBe(0);
    expect(clampPosition(300_000, 243_000)).toBe(243_000);
    expect(clampPosition(10_000, 243_000)).toBe(10_000);
  });
});

describe('positionAt', () => {
  it('extrapolates from the anchor while playing', () => {
    expect(positionAt(playing, 1_000_000)).toBe(42_000);
    expect(positionAt(playing, 1_012_500)).toBe(54_500);
  });

  it('returns the frozen position while paused, regardless of elapsed time', () => {
    expect(positionAt(paused, 1_000_000)).toBe(42_000);
    expect(positionAt(paused, 9_999_999)).toBe(42_000);
  });

  it('never extrapolates backwards if the clock sample precedes the anchor', () => {
    expect(positionAt(playing, 900_000)).toBe(42_000);
  });

  it('caps at the track duration when playing past the end', () => {
    expect(positionAt(playing, 99_999_999)).toBe(243_000);
  });

  it('does not cap when the duration is unknown', () => {
    expect(positionAt({ ...playing, durationMs: null }, 2_000_000)).toBe(1_042_000);
  });
});

describe('pauseAnchor', () => {
  it('freezes the extrapolated position and re-anchors at now', () => {
    const next = pauseAnchor(playing, 1_010_000);
    expect(next).toEqual({
      positionMs: 52_000,
      startedAtMs: 1_010_000,
      isPlaying: false,
      durationMs: 243_000,
    });
    expect(positionAt(next, 5_000_000)).toBe(52_000);
  });

  it('is idempotent', () => {
    const once = pauseAnchor(playing, 1_010_000);
    const twice = pauseAnchor(once, 1_020_000);
    expect(twice.positionMs).toBe(once.positionMs);
    expect(twice.isPlaying).toBe(false);
  });
});

describe('playAnchor', () => {
  it('resumes from the frozen position', () => {
    const next = playAnchor(paused, 2_000_000);
    expect(next).toEqual({
      positionMs: 42_000,
      startedAtMs: 2_000_000,
      isPlaying: true,
      durationMs: 243_000,
    });
    expect(positionAt(next, 2_005_000)).toBe(47_000);
  });

  it('restarts from zero when the paused track had reached its end', () => {
    const atEnd: PlaybackAnchor = { ...paused, positionMs: 243_000 };
    expect(playAnchor(atEnd, 2_000_000).positionMs).toBe(0);
  });

  it('re-anchors without jumping when already playing', () => {
    const next = playAnchor(playing, 1_005_000);
    expect(next.positionMs).toBe(47_000);
    expect(next.startedAtMs).toBe(1_005_000);
    expect(positionAt(next, 1_005_000)).toBe(47_000);
  });
});

describe('seekAnchor', () => {
  it('jumps while preserving the playing state and re-anchors at now', () => {
    const next = seekAnchor(playing, 90_000, 1_005_000);
    expect(next).toEqual({ positionMs: 90_000, startedAtMs: 1_005_000, isPlaying: true, durationMs: 243_000 });
    expect(positionAt(next, 1_006_000)).toBe(91_000);

    const stillPaused = seekAnchor(paused, 90_000, 1_005_000);
    expect(stillPaused.isPlaying).toBe(false);
    expect(positionAt(stillPaused, 1_500_000)).toBe(90_000);
  });

  it('clamps to [0, duration]', () => {
    expect(seekAnchor(playing, -10, 0).positionMs).toBe(0);
    expect(seekAnchor(playing, 999_999, 0).positionMs).toBe(243_000);
  });
});

describe('startAnchor', () => {
  it('starts a new track at zero from the given server time', () => {
    expect(startAnchor(180_000, 7_000)).toEqual({
      positionMs: 0,
      startedAtMs: 7_000,
      isPlaying: true,
      durationMs: 180_000,
    });
  });
});

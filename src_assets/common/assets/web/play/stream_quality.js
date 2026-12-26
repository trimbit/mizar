/**
 * Turns raw WebRTC samples into one calm, explainable verdict: good / fair / poor plus the
 * main reason. Low FPS on its own is never a fault: hosts stop sending frames when nothing
 * on screen changes.
 */

export const STREAM_QUALITY_LEVELS = ['good', 'fair', 'poor'];

/** [fair, poor] thresholds, inclusive. Listed in tie-break order. */
export const STREAM_QUALITY_THRESHOLDS = {
  loss: [2, 8],
  latency: [80, 180],
  decode: [30, 60],
  freeze: [1, 3],
};

/** A nearly idle stream carries so few packets that one loss reads as a huge percentage. */
const LOSS_MIN_BITRATE_MBPS = 0.5;
const FREEZE_WINDOW_MS = 10_000;
/** How long a new verdict must hold before it is shown; slower to recover than to warn. */
const WORSEN_HOLD_MS = 2_000;
const RECOVER_HOLD_MS = 4_000;

function rank(level) {
  return STREAM_QUALITY_LEVELS.indexOf(level);
}

function finite(val) {
  const n = Number(val);
  return Number.isFinite(n) && n > 0 ? n : 0;
}

/** Instantaneous verdict for one sample, without smoothing. */
export function classifyStreamQuality(sample = {}, { recentFreezes = 0 } = {}) {
  const values = {
    loss: finite(sample.bitrateMbps) >= LOSS_MIN_BITRATE_MBPS ? finite(sample.lossPct) : 0,
    latency: finite(sample.rttMs),
    decode: finite(sample.decodeMs),
    freeze: finite(recentFreezes),
  };
  let verdict = { level: 'good', reason: '', value: 0 };
  for (const [reason, [fair, poor]] of Object.entries(STREAM_QUALITY_THRESHOLDS)) {
    const value = values[reason];
    const level = value >= poor ? 'poor' : value >= fair ? 'fair' : 'good';
    if (rank(level) > rank(verdict.level)) verdict = { level, reason, value };
  }
  return verdict;
}

export function createStreamQualityTracker() {
  let current = { level: 'good', reason: '', value: 0 };
  let pendingDirection = 0;
  let pendingSince = 0;
  let lastFreezeCount = null;
  /** @type {number[]} */
  let freezeTimes = [];

  function reset() {
    current = { level: 'good', reason: '', value: 0 };
    pendingDirection = 0;
    lastFreezeCount = null;
    freezeTimes = [];
    return current;
  }

  function push(sample, nowMs) {
    const freezeCount = finite(sample?.freezeCount);
    if (lastFreezeCount !== null) {
      const added = Math.min(10, Math.max(0, freezeCount - lastFreezeCount));
      for (let i = 0; i < added; i += 1) freezeTimes.push(nowMs);
    }
    lastFreezeCount = freezeCount;
    freezeTimes = freezeTimes.filter((at) => nowMs - at < FREEZE_WINDOW_MS);

    const next = classifyStreamQuality(sample, { recentFreezes: freezeTimes.length });
    const direction = Math.sign(rank(next.level) - rank(current.level));
    if (direction === 0) {
      pendingDirection = 0;
      // Same severity: keep the number live, but only swap the reason once the old one clears.
      const values = classifyReasonValue(sample, current.reason, freezeTimes.length);
      current = values ?? next;
      return current;
    }
    if (direction !== pendingDirection) {
      pendingDirection = direction;
      pendingSince = nowMs;
      return current;
    }
    if (nowMs - pendingSince >= (direction > 0 ? WORSEN_HOLD_MS : RECOVER_HOLD_MS)) {
      pendingDirection = 0;
      current = next;
    }
    return current;
  }

  /** Refresh the current reason's value if it still justifies the current level. */
  function classifyReasonValue(sample, reason, recentFreezes) {
    if (!reason) return null;
    const only = { bitrateMbps: sample?.bitrateMbps };
    if (reason === 'loss') only.lossPct = sample?.lossPct;
    if (reason === 'latency') only.rttMs = sample?.rttMs;
    if (reason === 'decode') only.decodeMs = sample?.decodeMs;
    const verdict = classifyStreamQuality(only, { recentFreezes: reason === 'freeze' ? recentFreezes : 0 });
    return verdict.level === current.level ? verdict : null;
  }

  return { push, reset };
}

/**
 * Merge connection state and stream quality into what the status area shows.
 * @param {string} connectionState
 * @param {{ level?: string, reason?: string, value?: number } | null} quality
 * @param {{ shownStats?: Record<string, boolean>, awaitingPicture?: boolean }} [options] stats already visible next
 *   to the text, and whether the first frame is still missing
 * @returns {{ tone: 'ok' | 'warn' | 'err', labelKey: string, value: string, hintKey: string, degraded: boolean }}
 */
export function describeStreamStatus(connectionState, quality, { shownStats = {}, awaitingPicture = false } = {}) {
  if (connectionState === 'failed' || connectionState === 'closed') {
    return { tone: 'err', labelKey: 'play.status_offline', value: '', hintKey: '', degraded: true };
  }
  if (connectionState === 'disconnected') {
    return { tone: 'err', labelKey: 'play.status_reconnecting', value: '', hintKey: '', degraded: true };
  }
  if (connectionState !== 'connected') {
    return { tone: 'warn', labelKey: 'play.status_connecting', value: '', hintKey: '', degraded: true };
  }
  if (awaitingPicture) {
    return { tone: 'warn', labelKey: 'play.status_waiting', value: '', hintKey: '', degraded: true };
  }
  const level = quality?.level || 'good';
  if (level === 'good') {
    return { tone: 'ok', labelKey: 'play.status_good', value: '', hintKey: '', degraded: false };
  }
  const reason = quality.reason;
  const n = finite(quality.value);
  const value =
    reason === 'loss' && !shownStats.loss
      ? `${n.toFixed(1)}%`
      : reason === 'latency' && !shownStats.rtt
        ? `${n.toFixed(0)} ms`
        : reason === 'decode' && !shownStats.decode
          ? `${n.toFixed(0)} ms`
          : '';
  return {
    tone: level === 'poor' ? 'err' : 'warn',
    labelKey: `play.status_${reason}`,
    value,
    hintKey: `play.status_${reason}_hint`,
    degraded: true,
  };
}

// The reactor's moods and the small pure helpers that move between them.
// Nothing here touches the graphics, so it can be tested on its own.

/** How each assistant state looks. Colours match the flat reactor: blue, cyan, indigo. */
export const MOODS = {
  idle:      { color: [0.12, 0.52, 1.00], spin: 0.30, energy: 0.14, glow: 0.60, orbit: 0, fps: 30 },
  listening: { color: [0.24, 0.90, 1.00], spin: 0.55, energy: 0.40, glow: 0.95, orbit: 0, fps: 60 },
  thinking:  { color: [0.40, 0.46, 1.00], spin: 1.80, energy: 0.34, glow: 0.85, orbit: 1, fps: 60 },
  speaking:  { color: [0.24, 0.80, 1.00], spin: 0.70, energy: 0.30, glow: 1.00, orbit: 0, fps: 60 },
};

export const STATE_NAMES = Object.keys(MOODS);

export function isState(name) {
  return typeof name === 'string' && Object.hasOwn(MOODS, name);
}

export const clamp = (value, low, high) => Math.min(Math.max(value, low), high);
export const clamp01 = (value) => clamp(value, 0, 1);

/** Moves `current` toward `target`, smoothly and the same at any frame rate. */
export function ease(current, target, dt, rate) {
  return current + (target - current) * (1 - Math.exp(-Math.max(dt, 0) * rate));
}

export function easeColor(current, target, dt, rate) {
  return current.map((channel, index) => ease(channel, target[index], dt, rate));
}

/** How much "energy" the reactor should show: a base for the mood, plus the voice. */
export function targetEnergy(stateName, time, measuredLevel) {
  const mood = MOODS[stateName] ?? MOODS.idle;
  let energy = mood.energy;
  if (stateName === 'listening') {
    // Without a measured level, breathe as if hearing something.
    const level = measuredLevel ?? 0.5 + 0.5 * Math.sin(time * 2.3) * Math.sin(time * 0.7 + 1);
    energy += 0.35 * clamp01(level);
  } else if (stateName === 'speaking' && measuredLevel != null) {
    energy += 0.3 * clamp01(measuredLevel);
  } else if (stateName === 'idle') {
    energy += 0.05 * Math.sin(time * 0.9);
  }
  return energy;
}

/** A pulse that jumps up and fades, for each spoken word. */
export class Pulse {
  value = 0;
  kick(strength = 1) { this.value = Math.min(1.4, this.value + 0.55 * clamp(strength, 0, 2)); }
  step(dt) { this.value *= Math.exp(-Math.max(dt, 0) * 5.5); return this.value; }
}

/** Steps the picture quality down when frames take too long, and never back up on its own. */
export function nextPixelRatio(current, averageFrameMs, target = 26) {
  if (averageFrameMs <= target) return current;
  if (current > 1.5) return 1.5;
  if (current > 1) return 1;
  return 1;
}

/** Parses and limits a level sent from the app. Anything that isn't a number is 0. */
export function sanitiseLevel(value) {
  const number = Number(value);
  return Number.isFinite(number) ? clamp01(number) : 0;
}

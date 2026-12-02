import test from 'node:test';
import assert from 'node:assert/strict';
import {
  MOODS, STATE_NAMES, isState, ease, easeColor, targetEnergy, Pulse, nextPixelRatio, sanitiseLevel, clamp,
} from '../src/params.js';

test('there are exactly the four states the app has, each fully described', () => {
  assert.deepEqual(STATE_NAMES, ['idle', 'listening', 'thinking', 'speaking']);
  for (const name of STATE_NAMES) {
    const mood = MOODS[name];
    assert.equal(mood.color.length, 3, name);
    assert.ok(mood.color.every((c) => c >= 0 && c <= 1), name);
    assert.ok(mood.spin > 0 && mood.fps >= 15 && mood.fps <= 60, name);
  }
});

test('only real state names are accepted', () => {
  for (const name of STATE_NAMES) assert.equal(isState(name), true);
  for (const bad of ['', 'Idle', 'sleeping', null, undefined, 3, {}, '__proto__', 'constructor', 'toString']) {
    assert.equal(isState(bad), false, String(bad));
  }
});

test('easing approaches the target and never overshoots, at any frame rate', () => {
  let value = 0;
  for (let i = 0; i < 600; i += 1) {
    value = ease(value, 1, 1 / 60, 4);
    assert.ok(value <= 1);
  }
  assert.ok(value > 0.999);
  // Ten big steps and a hundred small ones cover the same time and land in the same place.
  let coarse = 0; for (let i = 0; i < 10; i += 1) coarse = ease(coarse, 1, 0.1, 3);
  let fine = 0; for (let i = 0; i < 100; i += 1) fine = ease(fine, 1, 0.01, 3);
  assert.ok(Math.abs(coarse - fine) < 1e-9);
  assert.equal(ease(0.3, 1, -5, 4), 0.3, 'a negative time step does nothing');
});

test('colours ease channel by channel', () => {
  const [r, g, b] = easeColor([0, 0, 0], [1, 0.5, 0.25], 100, 4);
  assert.ok(Math.abs(r - 1) < 1e-6 && Math.abs(g - 0.5) < 1e-6 && Math.abs(b - 0.25) < 1e-6);
});

test('energy follows the voice while listening and speaking, and breathes when idle', () => {
  assert.ok(targetEnergy('listening', 0, 1) > targetEnergy('listening', 0, 0));
  assert.ok(targetEnergy('speaking', 0, 1) > targetEnergy('speaking', 0, 0));
  assert.ok(targetEnergy('listening', 1, null) >= MOODS.listening.energy);
  assert.notEqual(targetEnergy('idle', 0, null), targetEnergy('idle', 2, null));
  assert.equal(targetEnergy('nonsense', 0, 0.5), MOODS.idle.energy);
  assert.ok(targetEnergy('listening', 0, 99) <= MOODS.listening.energy + 0.35 + 1e-9, 'a huge level is limited');
});

test('a pulse jumps and fades, and is limited', () => {
  const pulse = new Pulse();
  pulse.kick(); pulse.kick(); pulse.kick(); pulse.kick();
  assert.ok(pulse.value <= 1.4);
  const before = pulse.value;
  assert.ok(pulse.step(0.1) < before);
  for (let i = 0; i < 200; i += 1) pulse.step(0.05);
  assert.ok(pulse.value < 1e-6);
});

test('quality only ever steps down', () => {
  assert.equal(nextPixelRatio(2, 10), 2);
  assert.equal(nextPixelRatio(2, 40), 1.5);
  assert.equal(nextPixelRatio(1.5, 40), 1);
  assert.equal(nextPixelRatio(1, 90), 1);
  assert.equal(nextPixelRatio(1.5, 10), 1.5);
});

test('levels from the app are always a number from 0 to 1', () => {
  assert.equal(sanitiseLevel(0.4), 0.4);
  assert.equal(sanitiseLevel('0.25'), 0.25);
  for (const bad of [NaN, Infinity, -Infinity, undefined, null, 'x', {}, [], () => 1]) {
    const value = sanitiseLevel(bad);
    assert.ok(value >= 0 && value <= 1 && Number.isFinite(value), String(bad));
  }
  assert.equal(sanitiseLevel(5), 1);
  assert.equal(sanitiseLevel(-5), 0);
  assert.equal(clamp(5, 0, 1), 1);
});

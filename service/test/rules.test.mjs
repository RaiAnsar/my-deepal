import test from 'node:test';
import assert from 'node:assert/strict';
import { evaluate, DEFAULT_SETTINGS, formatDuration } from '../src/rules.mjs';
import { buildState } from '../src/state.mjs';
import { live, rest, NOW } from './fixtures.mjs';

const base = () => buildState({ live: live(), rest: rest(), prev: null, now: NOW });
const change = (state, fn) => { const next = structuredClone(state); fn(next); return next; };
const ids = result => result.alerts.map(a => a.id);
const stopped = (percent, plugged = true) => s => Object.assign(s.battery, { charging: false, chargeState: plugged ? 'plugged' : 'unplugged', plugged, percent, currentA: null, minutesToFull: null });

test('nothing on the first read or when nothing changes', () => {
  assert.deepEqual(ids(evaluate(null, base(), {}, DEFAULT_SETTINGS, NOW)), []);
  assert.deepEqual(ids(evaluate(base(), base(), {}, DEFAULT_SETTINGS, NOW)), []);
});

test('fully charged', () => {
  const result = evaluate(base(), change(base(), stopped(100)), {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(result), ['charge_complete']);
  assert.equal(result.alerts[0].title, 'Fully charged');
  assert.equal(result.alerts[0].body, '100% · 111 km electric + 598 km fuel');
});

test('charging cut short, then resumed', () => {
  const cut = change(base(), stopped(71));
  const first = evaluate(base(), cut, {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(first), ['charge_interrupted']);
  assert.equal(first.alerts[0].title, 'Charging stopped at 71%');
  const again = evaluate(cut, base(), first.memory, DEFAULT_SETTINGS, NOW + 600);
  assert.equal(again.alerts[0].title, 'Charging resumed');
  assert.equal(again.alerts[0].body, '66% · about 3 h 49 min to full');
});

test('pulling the plug is not an alert', () => {
  assert.deepEqual(ids(evaluate(base(), change(base(), stopped(80, false)), {}, DEFAULT_SETTINGS, NOW)), []);
});

test('left unlocked: once, after the grace period, reset by locking', () => {
  const unlocked = change(base(), s => { s.locked = false; });
  let r = evaluate(base(), unlocked, {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(r), []);
  r = evaluate(unlocked, unlocked, r.memory, DEFAULT_SETTINGS, NOW + 601);
  assert.deepEqual(ids(r), ['left_unlocked']);
  r = evaluate(unlocked, unlocked, r.memory, DEFAULT_SETTINGS, NOW + 1200);
  assert.deepEqual(ids(r), []);
  r = evaluate(unlocked, base(), r.memory, DEFAULT_SETTINGS, NOW + 1300);
  assert.equal(r.memory.unlockedAlerted, false);
});

test('unlocked while the car is on is not an alert', () => {
  const driving = change(base(), s => { s.locked = false; s.powerOn = true; });
  const r = evaluate(driving, driving, { unlockedSince: NOW - 3600 }, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(r), []);
});

test('left open names what is open', () => {
  const open = change(base(), s => { s.openings.windows.frontLeft = true; s.openings.trunk = true; });
  const r = evaluate(open, open, { openSince: NOW - 700 }, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(r), ['left_open']);
  assert.equal(r.alerts[0].title, '2 things are open');
  assert.match(r.alerts[0].body, /^Driver window, Trunk\./);
});

test('tire pressure: once per tire until it recovers', () => {
  const low = change(base(), s => { s.tires.rearRight.bar = 2.05; });
  let r = evaluate(base(), low, {}, DEFAULT_SETTINGS, NOW);
  assert.equal(r.alerts[0].title, 'Rear right tire pressure');
  assert.equal(r.alerts[0].body, '30 psi.');
  // The minimum is 32 psi (2.2 bar): a tire that shows 32 is fine, one that shows 31 is not.
  assert.deepEqual(ids(evaluate(base(), change(base(), s => { s.tires.rearRight.bar = 2.18; }), {}, DEFAULT_SETTINGS, NOW)), []);
  assert.deepEqual(ids(evaluate(base(), change(base(), s => { s.tires.rearRight.bar = 2.17; }), {}, DEFAULT_SETTINGS, NOW)), ['tire_pressure']);
  r = evaluate(low, low, r.memory, DEFAULT_SETTINGS, NOW + 300);
  assert.deepEqual(ids(r), []);
  r = evaluate(low, base(), r.memory, DEFAULT_SETTINGS, NOW + 600);
  assert.equal(r.memory.tires.rearRight, false);
});

test('warning light: needs the car on and two reads in a row', () => {
  const lit = change(base(), s => { s.powerOn = true; s.warnings.battery12v = true; });
  let r = evaluate(base(), lit, {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(r), []);
  r = evaluate(lit, lit, r.memory, DEFAULT_SETTINGS, NOW + 120);
  assert.equal(r.alerts[0].title, '12 V battery warning');
  r = evaluate(lit, lit, r.memory, DEFAULT_SETTINGS, NOW + 240);
  assert.deepEqual(ids(r), []);
  const off = change(lit, s => { s.powerOn = false; });
  assert.deepEqual(ids(evaluate(base(), off, {}, DEFAULT_SETTINGS, NOW)), []);
});

test('low battery only when unplugged, low fuel, key fob', () => {
  const low = change(base(), s => { stopped(18, false)(s); s.fuel.percent = 12; s.fuel.rangeKm = 90; s.keyBatteryLow = true; });
  const r = evaluate(change(base(), stopped(22, false)), low, {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(r), ['low_battery', 'low_fuel', 'key_battery']);
  assert.deepEqual(ids(evaluate(low, low, r.memory, DEFAULT_SETTINGS, NOW + 300)), []);
});

test('cabin ready after a remote start', () => {
  const warming = change(base(), s => { s.climate.on = true; s.climate.insideC = 19; });
  const memory = { climateRemote: { startedAt: NOW, targetC: 26 } };
  assert.deepEqual(ids(evaluate(base(), warming, memory, DEFAULT_SETTINGS, NOW + 120)), []);
  const ready = change(warming, s => { s.climate.insideC = 25.5; });
  const r = evaluate(warming, ready, memory, DEFAULT_SETTINGS, NOW + 600);
  assert.deepEqual(ids(r), ['cabin_ready']);
  assert.equal(r.memory.climateRemote, null);
});

test('a switched-off alert stays quiet', () => {
  const settings = { ...DEFAULT_SETTINGS, alerts: { ...DEFAULT_SETTINGS.alerts, charge_complete: false } };
  assert.deepEqual(ids(evaluate(base(), change(base(), stopped(100)), {}, settings, NOW)), []);
});

test('durations', () => {
  assert.equal(formatDuration(229), '3 h 49 min');
  assert.equal(formatDuration(120), '2 h');
  assert.equal(formatDuration(7), '7 min');
});

test('waiting for the schedule or reaching a custom limit is not a power cut', () => {
  const next = change(base(), stopped(80));
  next.battery.chargeState = 'scheduled';
  assert.deepEqual(ids(evaluate(base(), next, {}, DEFAULT_SETTINGS, NOW)), []);
  next.battery.chargeState = 'plugged';
  next.battery.limitPercent = 80;
  const result = evaluate(base(), next, {}, DEFAULT_SETTINGS, NOW);
  assert.deepEqual(ids(result), ['charge_complete']);
  assert.equal(result.alerts[0].title, 'Charge limit reached');
});

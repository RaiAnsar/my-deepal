import test from 'node:test';
import assert from 'node:assert/strict';
import { buildState, nextPollDelay, relativeHumidity, historyReading, fingerprint, driveSample } from '../src/state.mjs';
import condition from '../src/deepal/condition.js';
import { evaluate } from '../src/rules.mjs';
import { live, rest, NOW } from './fixtures.mjs';

test('a live read while AC charging', () => {
  const s = buildState({ live: live(), rest: rest(), prev: null, now: NOW });
  assert.deepEqual(s.battery, { percent: 66, rangeKm: 111, chargeState: 'charging_ac', charging: true, plugged: true, currentA: 12.3, minutesToFull: 229 });
  assert.deepEqual(s.fuel, { percent: 67, rangeKm: 598 });
  assert.equal(s.totalRangeKm, 709);
  assert.equal(s.awake, true);
  assert.equal(s.powerOn, false);
  assert.equal(s.locked, true);
  assert.equal(s.climate.on, false);
  assert.equal(s.climate.humidityPercent, 48);
  assert.deepEqual(s.comfort, { seatHeat: { driver: 0, passenger: 0 }, seatVent: { driver: 0, passenger: 0 }, steeringWheelHeat: false });
  assert.deepEqual(s.tires.rearLeft, { bar: 2.87, alarm: false });
  assert.equal(s.warnings.battery12v, null);
});

test('the REST snapshot alone still tells charging from plugged', () => {
  const charging = buildState({ live: null, rest: rest(), prev: null, now: NOW });
  assert.equal(charging.battery.chargeState, 'charging_ac');
  assert.equal(charging.awake, false);
  const done = rest();
  done.raw.charge.chargeConStatus = 1;
  assert.equal(buildState({ live: null, rest: done, prev: null, now: NOW }).battery.chargeState, 'plugged');
});

test('a sleeping car keeps what the last live read knew', () => {
  const prev = buildState({ live: live(), rest: rest(), prev: null, now: NOW });
  const later = buildState({ live: null, rest: rest(), prev, now: NOW + 900 });
  assert.deepEqual(later.fuel, { percent: 67, rangeKm: 598 });
  assert.equal(later.odometerKm, 1055.9);
  assert.equal(later.climate.on, false);
  assert.equal(later.keyBatteryLow, false);
  const nothing = buildState({ live: null, rest: null, prev, now: NOW + 1800 });
  assert.equal(nothing.awake, false);
  assert.equal(nothing.battery.percent, 66);
  assert.equal(buildState({ live: null, rest: null, prev: null, now: NOW }), null);
});

// What the car sent when the charge of 2026-12-13 finished: still code 3, but 100 %, 0 A and 0 minutes left.
const finished = () => Object.assign(live(), { socPercent: 100, rangeKm: 166, chargeCurrentA: 0, remainingChargeTimeMin: 0 });

test('a finished charge is plugged in, not charging, although the car still says charging', () => {
  const before = buildState({ live: Object.assign(live(), { socPercent: 98, chargeCurrentA: 12.2, remainingChargeTimeMin: 10 }), rest: rest(), prev: null, now: NOW });
  assert.equal(before.battery.charging, true);
  const done = buildState({ live: finished(), rest: rest(), prev: before, now: NOW + 120 });
  assert.deepEqual(done.battery, { percent: 100, rangeKm: 166, chargeState: 'plugged', charging: false, plugged: true, currentA: null, minutesToFull: null });
  const { alerts } = evaluate(before, done, {}, undefined, NOW + 120);
  assert.deepEqual(alerts.map(a => [a.id, a.title, a.body]), [['charge_complete', 'Fully charged', '100% · 166 km electric + 598 km fuel']]);
  // Later reads of the same thing say nothing more.
  const again = buildState({ live: finished(), rest: rest(), prev: done, now: NOW + 420 });
  assert.equal(again.battery.chargeState, 'plugged');
  assert.deepEqual(evaluate(done, again, {}, undefined, NOW + 420).alerts, []);
});

test('no current below 100 % counts as stopped on the second read in a row', () => {
  const charging = buildState({ live: live(), rest: rest(), prev: null, now: NOW });
  const stalled = () => Object.assign(live(), { chargeCurrentA: 0, remainingChargeTimeMin: 0 });
  const first = buildState({ live: stalled(), rest: rest(), prev: charging, now: NOW + 120 });
  assert.equal(first.battery.chargeState, 'charging_ac');
  assert.equal(first.battery.currentA, 0);
  assert.deepEqual(evaluate(charging, first, {}, undefined, NOW + 120).alerts, []);
  const second = buildState({ live: stalled(), rest: rest(), prev: first, now: NOW + 240 });
  assert.equal(second.battery.chargeState, 'plugged');
  assert.deepEqual(evaluate(first, second, {}, undefined, NOW + 240).alerts.map(a => a.id), ['charge_interrupted']);
  // A blip: the current is back on the next read.
  const back = buildState({ live: live(), rest: rest(), prev: first, now: NOW + 240 });
  assert.equal(back.battery.charging, true);
  assert.deepEqual(evaluate(first, back, {}, undefined, NOW + 240).alerts, []);
  // Plugged in with the code on but no current yet is not charging.
  const waiting = buildState({ live: stalled(), rest: rest(), prev: second, now: NOW + 360 });
  assert.equal(waiting.battery.charging, false);
});

test('the REST snapshot of a full battery is not charging', () => {
  const full = rest();
  full.socPercent = 100;
  assert.equal(buildState({ live: null, rest: full, prev: null, now: NOW }).battery.chargeState, 'plugged');
});

test('poll cadence', () => {
  const charging = buildState({ live: live(), rest: rest(), prev: null, now: NOW });
  assert.equal(nextPollDelay(charging, null, NOW), 120);
  const idle = structuredClone(charging);
  Object.assign(idle.battery, { charging: false, chargeState: 'plugged' });
  assert.equal(nextPollDelay(idle, NOW - 60, NOW), 300);
  assert.equal(nextPollDelay(idle, NOW - 7200, NOW), 900);
  // A car that stopped reporting an hour ago keeps its flags, but they no longer earn fast reads.
  assert.equal(nextPollDelay(charging, NOW + 3540, NOW + 3600), 300);
  assert.equal(nextPollDelay(charging, NOW, NOW + 3600), 900);
  const driving = structuredClone(idle);
  driving.powerOn = true;
  assert.equal(nextPollDelay(driving, null, NOW), 120);
});

test('relative humidity', () => {
  assert.equal(relativeHumidity(6.95, 17), 48);
  assert.equal(relativeHumidity(null, 17), null);
});

test('distance changes are recorded without changing the polling or alert fingerprint', () => {
  const s = buildState({ live: live(), rest: null, prev: null, now: NOW });
  const first = historyReading(null, s, NOW, true);
  assert.equal(first.odometerKm, 1055.9);
  assert.equal(first.percent, 66);
  assert.equal(first.charge, 'charging_ac');
  assert.equal(historyReading(s, { ...s, polledAt: NOW + 120 }, NOW + 120, true), null);
  const moved = { ...s, odometerKm: 1056.1 };
  assert.equal(fingerprint(s), fingerprint(moved));
  assert.deepEqual(historyReading(s, moved, NOW + 240, true), { ...first, t: NOW + 240, odometerKm: 1056.1 });
  assert.equal(historyReading(s, { ...s, powerOn: true }, NOW + 360, false).power, true);
});

test('distance-only updates are throttled on a drive, never a stop or a battery change', () => {
  const parked = buildState({ live: Object.assign(live(), { chargingStatus: 0 }), rest: null, prev: null, now: NOW });
  const start = { ...parked, powerOn: true };
  const moved = { ...start, odometerKm: start.odometerKm + 1 };
  assert.ok(historyReading(parked, start, NOW, true, NOW - 15));
  assert.equal(historyReading(start, moved, NOW + 120, true, NOW), null);
  assert.equal(historyReading(start, moved, NOW + 900, true, NOW).odometerKm, moved.odometerKm);
  const changed = { ...moved, battery: { ...moved.battery, percent: 65 } };
  assert.equal(historyReading(start, changed, NOW + 120, true, NOW).percent, 65);
  assert.equal(historyReading(start, { ...moved, powerOn: false }, NOW + 120, true, NOW).power, false);
});

function tripReport() {
  const report = live();
  report.raw.timeEstimated = false;
  report.raw.invalidDriveGauges = false;
  return report;
}

test('fuel evidence needs a genuine recent report and matching gauges, never the dashboard fallback', () => {
  const report = tripReport();
  assert.deepEqual(driveSample(report, NOW), {driveReportedAt: NOW - 7, fuelPercent: 67, engineRunning: false});
  for (const sample of [null, live(), rest(), {...report, lastUpdated: null}, {...report, lastUpdated: NOW - 180},
    {...report, lastUpdated: NOW + 31}]) assert.equal(driveSample(sample, NOW), null);
  for (const change of [{fuelPercent: null}, {fuelPercent: 255}, {fuelPercent: -1}, {odometerKm: null},
    {socPercent: null}, {powerStatus: null}, {chargingStatus: null}, {raw: {...report.raw, vehicleStatus: {engineSts: 255}}}]) {
    assert.equal(driveSample({...report, ...change}, NOW).fuelPercent, null);
  }
  const params = {remainingFuel: 50, engineStatus: 0, totalOdometer: 100, powerStatusFeedBack: 2, soc: 88, ChrgSts: 0};
  const fallback = condition.parseCondition(condition.normalizeS05Params(params));
  assert.equal(driveSample(fallback, fallback.lastUpdated), null);
  const normalized = extra => condition.parseCondition(condition.normalizeS05Params({...params, lastUpdatedTime: NOW*1000, ...extra}));
  assert.equal(driveSample(normalized({}), NOW).fuelPercent, 50);
  for (const fields of [{engineStatus: ' '}, {remainingFuel: 50.9}, {ChrgSts: 6}, {powerStatusFeedBack: 255}]) {
    assert.equal(driveSample(normalized(fields), NOW).fuelPercent, null);
  }
  assert.equal(driveSample({...report, fuelPercent: 0}, NOW).fuelPercent, 0);
});

test('preserve intermediate fuel and engine changes, a refuel while parked and lapses in live coverage', () => {
  const report = {...tripReport(), powerStatus: 1, chargingStatus: 0};
  const s = buildState({ live: report, rest: null, prev: null, now: NOW });
  const before = driveSample(report, NOW);
  const read = (sample, seconds = 120, state = s) =>
    historyReading(state, state, NOW + seconds, Boolean(sample), NOW, sample, before);
  assert.equal(read(before), null);
  assert.equal(read({...before, driveReportedAt: NOW + 300}, 300).fuelPercent, 67);
  assert.equal(read({...before, engineRunning: true}).engineRunning, true);
  assert.equal(read({...before, fuelPercent: 66}).fuelPercent, 66);
  assert.equal(read({...before, fuelPercent: 92}, 120, {...s, powerOn: false}).fuelPercent, 92);
  const lost = read(null);
  assert.equal(lost.live, false);
  assert.equal(lost.fuelPercent, undefined);
  assert.equal(historyReading(s, s, NOW + 240, true, NOW + 120, before, null).fuelPercent, 67);
  assert.equal(historyReading(s, s, NOW + 360, false, NOW + 240, null, null), null);
});

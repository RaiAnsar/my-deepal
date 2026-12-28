import test from 'node:test';
import assert from 'node:assert/strict';
import { activityStep, chargingContent, activityPayload } from '../src/activity.mjs';
import { buildState } from '../src/state.mjs';
import { live, rest, NOW } from './fixtures.mjs';

const charging = () => buildState({ live: live(), rest: rest(), prev: null, now: NOW });
const stopped = (percent, plugged = true) => {
  const s = charging();
  Object.assign(s.battery, { charging: false, chargeState: plugged ? 'plugged' : 'unplugged', plugged, percent, currentA: null, minutesToFull: null });
  return s;
};

test('starts when charging begins, updates only when something visible changed', () => {
  const start = activityStep(charging(), null, 99, NOW);
  assert.equal(start.action, 'start');
  assert.equal(activityStep(charging(), start.activity, 99, NOW + 120).action, null);
  const later = charging();
  later.battery.percent = 67;
  later.battery.minutesToFull = 220;
  const update = activityStep(later, start.activity, 99, NOW + 240);
  assert.equal(update.action, 'update');
  assert.deepEqual(update.activity.sent, { percent: 67, minutesToFull: 220, phase: 'charging' });
});

test('ends as complete and lingers an hour', () => {
  const { activity } = activityStep(charging(), null, 99, NOW);
  const end = activityStep(stopped(100), activity, 99, NOW + 9000);
  assert.deepEqual([end.action, end.phase, end.dismissAt, end.activity], ['end', 'complete', NOW + 9000 + 3600, null]);
});

test('a power cut shows as interrupted, resumes, and gives up after six hours', () => {
  const { activity } = activityStep(charging(), null, 99, NOW);
  const cut = activityStep(stopped(71), activity, 99, NOW + 600);
  assert.deepEqual([cut.action, cut.phase], ['update', 'interrupted']);
  assert.equal(activityStep(stopped(71), cut.activity, 99, NOW + 900).action, null);
  assert.deepEqual([activityStep(charging(), cut.activity, 99, NOW + 1200).action, activityStep(charging(), cut.activity, 99, NOW + 1200).phase], ['update', 'charging']);
  assert.equal(activityStep(stopped(71), cut.activity, 99, NOW + 600 + 6 * 3600 + 1).action, 'end');
});

test('unplugging ends it at once; no activity, nothing to do', () => {
  const { activity } = activityStep(charging(), null, 99, NOW);
  const end = activityStep(stopped(80, false), activity, 99, NOW + 60);
  assert.deepEqual([end.action, end.dismissAt], ['end', NOW + 60]);
  assert.equal(activityStep(stopped(80), null, 99, NOW).action, null);
});

test('content and payload', () => {
  const content = chargingContent(charging(), 'charging', NOW);
  assert.deepEqual(content, { percent: 66, phase: 'charging', minutesToFull: 229, endsAt: charging().updatedAt + 229 * 60, currentA: 12.3, rangeKm: 111, updatedAt: charging().updatedAt });
  assert.equal(chargingContent(stopped(100), 'complete', NOW).endsAt, null);
  const start = activityPayload({ action: 'start', content, vehicleName: 'S05', alert: { title: 'Charging', body: '66%' } }, NOW);
  assert.equal(start.aps['attributes-type'], 'ChargingAttributes');
  assert.deepEqual(start.aps.attributes, { vehicleName: 'S05' });
  const end = activityPayload({ action: 'end', content, dismissAt: NOW + 3600 }, NOW);
  assert.equal(end.aps['dismissal-date'], NOW + 3600);
  assert.equal(end.aps.attributes, undefined);
});

test('an old poll cannot slide the estimate or renew stale data', () => {
  const state = charging();
  state.updatedAt = NOW - 60;
  state.battery.rangeKm = 111.7;
  const content = chargingContent(state, 'charging');
  assert.equal(content.updatedAt, NOW - 60);
  assert.equal(content.rangeKm, 112);
  assert.equal(content.endsAt, NOW - 60 + content.minutesToFull * 60);
  const { aps } = activityPayload({ action: 'start', content }, NOW);
  assert.equal(aps['input-push-token'], 1);
  assert.equal(aps['stale-date'], NOW - 60 + 1800);
  assert.equal(activityStep(state, null, 99, NOW + 1800).action, null);
  const { activity } = activityStep(state, null, 99, NOW);
  assert.equal(activityStep(state, activity, 99, NOW + 900).action, null);
  state.updatedAt += 900;
  const renewed = activityStep(state, activity, 99, NOW + 900);
  assert.equal(renewed.action, 'update');
  assert.equal(activityStep(state, renewed.activity, 99, NOW + 1000).action, null);
});

test('an out-of-order stop cannot end a newer charge', () => {
  const { activity } = activityStep({ ...charging(), updatedAt: NOW }, null, 99, NOW);
  const stop = stopped(90, false);
  stop.updatedAt = NOW - 10;
  assert.equal(activityStep(stop, activity, 99, NOW + 10).action, null);
});

test('a confirmed stop ends charging even without a battery percentage', () => {
  const { activity } = activityStep(charging(), null, 99, NOW);
  const end = activityStep(stopped(null), activity, 99, NOW + 30);
  assert.equal(end.action, 'end');
  assert.equal(end.dismissAt, NOW + 30);
  assert.equal(activityStep(stopped(null), null, 99, NOW).action, null);
});

test('allow small clock differences and skip unknown charge levels', () => {
  const state = charging();
  state.updatedAt = NOW + 60;
  const start = activityStep(state, null, 99, NOW);
  assert.equal(start.action, 'start');
  state.updatedAt = NOW + 121;
  assert.equal(activityStep(state, null, 99, NOW).action, null);
  state.updatedAt = NOW + 120;
  state.battery.percent = null;
  assert.equal(activityStep(state, start.activity, 99, NOW).action, null);
});

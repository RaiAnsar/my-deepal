import test from 'node:test';
import assert from 'node:assert/strict';
import { chargePlan, planChange, climateSettings, climateReceipt } from '../src/charging.mjs';
import { buildState } from '../src/state.mjs';
import { loginRegion, regionOf, checkChallenge } from '../src/region.mjs';
import DeepalClient from '../src/deepal/DeepalClient.js';
import { live, rest, NOW } from './fixtures.mjs';

const env = { COUNTRY: 'PK', ENVIRONMENT: 'release_ase' };
const region = { country: 'GB', environment: 'release_eu' };

test('Worker sends requests in manual mode and rejects redirects before parsing or retrying', async t => {
  const client = new DeepalClient({ ...region, session: { accessToken: 'fixture', refreshToken: 'fixture' } });
  let status = 200;
  const calls = t.mock.method(globalThis, 'fetch', async (_url, init) => {
    if (init.redirect !== 'manual') throw new TypeError('Unsupported or unsafe redirect mode');
    if (status === 200) return Response.json({ success: true, data: 'ok' });
    if (status === 0) return { status, type: 'opaqueredirect' };
    // Even a response that looks like an auth failure must not trigger a refresh.
    return Response.json({ success: false, msg: 'token expired' }, {
      status, headers: { location: 'https://elsewhere.invalid/' },
    });
  });
  assert.equal(await client._request('/fixture'), 'ok');
  for (status of [0, 301, 302, 303, 307, 308]) {
    const count = calls.mock.callCount();
    await assert.rejects(client._authed('/fixture', {}), error =>
      error instanceof DeepalClient.errors.DeepalConnectionError && error.statusCode === status);
    assert.equal(calls.mock.callCount(), count + 1);
  }
  const before = client.getSession();
  const count = calls.mock.callCount();
  await assert.rejects(client.refreshTokens({ force: true }), DeepalClient.errors.DeepalConnectionError);
  assert.equal(calls.mock.callCount(), count + 1);
  assert.deepEqual(client.getSession(), before);
});

test('login, verification and restart use the selected gateway, including function config', () => {
  for (const [environment, prefix] of Object.entries({ release_eu:'/intl-app-gw', release_ase:'/appgw', release_ase_connect:'/ca-appgw', release_znm:'/intl-app-gw' })) {
    const chosen = loginRegion({ ...region, environment }, null, env);
    const session = new DeepalClient(chosen).getSession();
    const client = new DeepalClient(regionOf(session, env));
    assert.equal(client.country, 'GB');
    assert.equal(client.environment, environment);
    for (const key of ['functions','sendEmailCode','loginByEmailCode','refreshToken','charge']) assert.ok(client.paths[key].startsWith(prefix + '/'));
  }
  assert.equal(loginRegion(undefined, null, env).country, 'PK');
  const saved = { ...region, accessToken: 'existing' };
  assert.deepEqual(loginRegion(undefined, saved, env), region);
  for (const bad of [{country:'UPPER'}, {environment:'constructor'}, {environment:'https://example.invalid'}, {country:null}]) {
    assert.throws(() => loginRegion({ ...region, ...bad }, null, env));
  }
  assert.throws(() => loginRegion({ ...region, country: 'NO' }, saved, env));
  assert.throws(() => loginRegion({ ...region, environment: 'release_ase' }, saved, env));
});

test('an older email challenge or expired code cannot verify another request', () => {
  const pending = { challenge:'latest', expiresAt:100 };
  checkChallenge(pending, 'latest', 99);
  assert.throws(() => checkChallenge(pending, undefined, 99));
  assert.throws(() => checkChallenge(pending, 'old', 99));
  assert.throws(() => checkChallenge(pending, 'latest', 100));
});

test('climate off always sends Boolean false with valid supported fields and no state dependency', async () => {
  const client = new DeepalClient(region);
  client._signedCommand = (...args) => args[2];
  const state = { climate: { targetC: 31.75 } };
  assert.deepEqual(client.setAirConditioner('test', ...climateSettings({ on:false }, state, { climateMinutes: 0 })),
    { command:'air', enabled:false, runTime:30, targetTemp:220, windMode:1 });
  assert.deepEqual(climateSettings({ on:true, tempC:24 }, state, { climateMinutes:15 }), [true,24,15]);
  assert.throws(() => climateSettings({ on:'false' }, state, {}));
  const prev = buildState({ live:live(), now:NOW });
  prev.climate.on = true;
  assert.equal(buildState({ rest:{ ...rest(), climateOn:false }, prev, now:NOW+1 }).climate.on, false);
});

const charge = { chargePlanList:[] };
const on = { enabled:true, revision:chargePlan(charge).revision, start:'2300', end:'0600', timeZone:'GMT+05:00' };
const plan = { planId:'1', isValid:1, startTime:'2300', endTime:'0600', endSwitch:1, timeZone:on.timeZone };

test('charging waits for a scheduled window, with a reported limit and REST plan', () => {
  const snapshot = rest();
  snapshot.raw.charge.chargePlanList = [plan];
  snapshot.chargeLimitPercent = 85;
  for (const status of [5,8]) {
    const s = buildState({ live:{ ...live(), chargingStatus:status }, rest:snapshot, now:NOW });
    assert.equal(s.battery.charging, false);
    assert.equal(s.battery.plugged, true);
    assert.equal(s.battery.schedule.enabled, true);
    assert.equal(s.battery.limitPercent, 85);
    if (status === 8) assert.equal(s.battery.chargeState, 'scheduled');
  }
});

test('one overnight or open-ended plan, never an ambiguous or stale deletion', () => {
  const client = new DeepalClient(region);
  client._signedCommand = (...args) => args;
  const [path,,payload,options] = client.setChargePlan('test', planChange(charge, on));
  assert.ok(path.endsWith('/charge/add-plan'));
  assert.equal(options.serialType, '2');
  assert.equal(payload.endTime, '0600');
  assert.equal(payload.endSwitch, 1);
  assert.equal(payload.timeZone, on.timeZone);
  const open = planChange(charge, { ...on, end:null }).payload;
  assert.equal(open.endSwitch, 0);
  assert.ok(!Object.hasOwn(open,'endTime'));
  const existing = { chargePlanList:[plan] };
  const off = { enabled:false, revision:chargePlan(existing).revision };
  assert.equal(planChange(existing, off).payload.planId, '1');
  assert.throws(() => planChange(existing, on));
  assert.throws(() => planChange({ chargePlanList:[{ ...plan, startTime:'2215' }] }, off));
  for (const list of [[plan, plan],[plan,{ ...plan,isValid:0 }],[null],[{}]]) {
    const source = { chargePlanList:list };
    assert.equal(chargePlan(source).editable, false);
    assert.throws(() => planChange(source, { enabled:false }));
  }
  assert.equal(chargePlan({}), null);
  for (const bad of [{start:'2400'}, {start:'2359',end:'2359'}, {end:'005'}, {timeZone:'GMT+14:30'}, {enabled:1}]) {
    assert.throws(() => planChange(charge,{ ...on, ...bad }));
  }
});

test('old Worker defaults are accepted while new region selections require both fields', () => {
  assert.deepEqual(regionOf(null, {}), region);
  assert.deepEqual(regionOf(null, {...env, COUNTRY:'pk'}), {country:'PK',environment:'release_ase'});
  for (const value of [null, {}, {country:'GB'}, {environment:'release_eu'}, {...region,country:'gb'}]) {
    assert.throws(() => loginRegion(value, null, env));
  }
});

test('live-only updates retain saved plans, limits and their original report time', () => {
  const snapshot = rest();
  snapshot.raw.charge.chargePlanList = [plan];
  snapshot.chargeLimitPercent = 85;
  const prev = buildState({ rest:snapshot, now:NOW });
  const later = buildState({ live:live(), prev, now:NOW+120 });
  assert.deepEqual(later.battery.schedule, prev.battery.schedule);
  assert.equal(later.battery.schedule.reportedAt, snapshot.lastUpdated);
  assert.equal(later.battery.limitPercent, 85);
  assert.equal(later.battery.limitReportedAt, snapshot.lastUpdated);
  assert.equal(buildState({ rest:rest(), prev:later, now:NOW+180 }).battery.schedule, undefined);
  assert.equal(chargePlan({ chargePlanList:[{...plan,isValid:undefined,startSwitch:1,endSwitch:0}] }).editable, false);
});

test('newer unrelated readings cannot confirm an earlier HVAC state', () => {
  const prev = buildState({ live:live(), now:NOW });
  const later = buildState({ rest:{ ...rest(), lastUpdated:NOW+60, climateOn:null }, prev, now:NOW+60 });
  assert.equal(later.climate.reportedAt, prev.climate.reportedAt);
  const fresh = buildState({ rest:{...rest(), lastUpdated:NOW+90, climateOn:false}, prev, now:NOW+90 });
  assert.equal(fresh.climate.reportedAt, NOW+90);
});

test('only a later matching car report can confirm a specific climate request', () => {
  const stop = { id:'stop', after:500, on:false };
  const reading = {reportedAt:501, on:false};
  const report = (climate=reading,polledAt=502,updatedAt=501) => ({climate,polledAt,updatedAt});
  for (const c of [{reportedAt:500,on:false},{reportedAt:501,on:true},{on:false}])
    assert.deepEqual(climateReceipt(report(c),stop,502),{});
  assert.equal(climateReceipt(report(),stop,502).climate.confirmedRequestId,stop.id);
  assert.equal(climateReceipt(report(),{...stop,failed:true},502).climate.failedRequestId,stop.id);
  assert.equal(reading.confirmedRequestId,undefined);
  for (const [now,poll,updated] of [[500,500],[502,500],[502,505],[621,621],[502,502,500],[502,502,503]]) {
    assert.deepEqual(climateReceipt(report(reading,poll,updated),stop,now),{});
  }
});

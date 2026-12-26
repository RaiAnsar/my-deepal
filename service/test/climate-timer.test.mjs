import assert from 'node:assert/strict';
import { constants, generateKeyPairSync, publicEncrypt } from 'node:crypto';
import { registerHooks } from 'node:module';
import test from 'node:test';
import DeepalClient from '../src/deepal/DeepalClient.js';
import { schedulePoll } from '../src/climate-timer.mjs';
import { live, NOW } from './fixtures.mjs';

const hooks = registerHooks({
  resolve(name,context,next) {
    if (name === 'cloudflare:workers') return {
      url:'data:text/javascript,export class DurableObject { constructor(ctx,env){this.ctx=ctx;this.env=env} }',
      shortCircuit:true,
    };
    return next(name,context);
  },
});
const { Car } = await import('../src/car.mjs');
hooks.deregister();

class Store extends Map {
  put(k,v) { this.set(k,structuredClone(v)); }
  transaction(fn) { return fn(this); }
  setAlarm(t) { this.alarm = t; }
  getAlarm() { return this.alarm; }
}
const body = {type:'climateTimer',enabled:true,confirmed:true,startAt:NOW+600,tempC:28,minutes:15};
function fixture() {
  const storage = new Store([
    ['vehicle',{carId:'fixture'}],['functions',{codes:['ACSW']}],['meta',{session:'ok'}],
  ]);
  const sent = [];
  const car = new Car({storage,waitUntil:()=>{}},{});
  car.poll = async () => live();
  const client = {
    async setAirConditioner(id,on,temp,duration,check) {
      if (check) await check();
      sent.push([id,on,temp,duration]);
      return 'simulated';
    },
    waitForCommand:async () => ({status:'success'}),
  };
  car.client = async () => client;
  return {car,client,storage,sent};
}
test.beforeEach(t => t.mock.timers.enable({apis:['Date','setTimeout'],now:NOW*1000}));

test('only an explicit, bounded timer can be saved and normal reads never delay it', async () => {
  const {car,storage,sent} = fixture();
  for (const change of [{confirmed:false},{minutes:65},{minutes:12},{minutes:0},{tempC:17},{tempC:33},
      {tempC:'28'},{startAt:NOW+59},{startAt:NOW+86401},{startAt:null},{enabled:1}]) {
    assert.equal((await car.command({...body,...change})).ok,false);
  }
  assert.equal(storage.has('climateTimer'),false);
  car.hosted = true;
  storage.put('grant',{expires:body.startAt});
  assert.equal((await car.command(body)).ok,false);
  storage.put('grant',{expires:body.startAt+60});
  storage.setAlarm((NOW+120)*1000);
  assert.equal((await car.command(body)).ok,true);
  assert.equal(storage.getAlarm(),(NOW+120)*1000);
  await schedulePoll(car,(NOW+900)*1000);
  assert.equal(storage.getAlarm(),body.startAt*1000);
  await car.alarm();
  assert.deepEqual(sent,[]);
  assert.equal(storage.get('climateTimer').status,'scheduled');
});

test('due timer passes its own temperature and duration exactly once, even after an alarm retry', async t => {
  const {car,storage,sent} = fixture();
  assert.equal((await car.command(body)).ok,true);
  t.mock.timers.tick(600000);
  await car.alarm();
  await car.alarm();
  assert.deepEqual(sent,[['fixture',true,28,15]]);
  assert.equal(storage.get('climateTimer').status,'accepted');
  assert.equal((await car.getState()).climateTimer.carId,undefined);
  t.mock.timers.tick(3600000);
  assert.equal((await car.getState()).climateTimer.status,'idle');
});

test('missing, stale, contradictory or unsafe reports and changed authorization skip the start', async t => {
  for (const change of [
    c => c.poll = async () => null,
    (c,r) => r.lastUpdated = NOW-86400,
    (c,r) => r.lastUpdated = NOW+601,
    (c,r) => r.raw.timeEstimated = true,
    (c,r) => r.locked = null,
    (c,r) => r.locked = false,
    (c,r) => r.powerStatus = 1,
    (c,r) => r.raw.door.hood = null,
    (c,r) => r.raw.door.doors[2] = 1,
    (c,r) => r.raw.door.passengerLock = 1,
    (c,r) => r.climateOn = true,
    c => c.store.put('state',{locked:false}),
    c => c.store.put('vehicle',{carId:'changed'}),
    c => c.store.put('meta',{session:'expired'}),
    c => c.busy.add('login'),
    c => c.changing = true,
    c => c.store.put('functions',{codes:['FlashHonk']}),
    c => c.env.CLIMATE_TIMERS = 'off',
    () => t.mock.timers.tick(121000),
  ]) {
    t.mock.timers.setTime(NOW*1000);
    const {car,storage,sent} = fixture();
    assert.equal((await car.command(body)).ok,true);
    t.mock.timers.tick(600000);
    const report = live();
    car.poll = async () => report;
    change(car,report);
    await car.alarm();
    assert.equal(storage.get('climateTimer').status,'skipped',String(change));
    assert.deepEqual(sent,[]);
  }
});

test('Stop, explicit cancellation and grant expiry disarm a start waiting for its serial number', async t => {
  for (const action of ['Stop','Cancel','Expired']) {
    t.mock.timers.setTime(NOW*1000);
    const {car,storage,client,sent} = fixture();
    const timer = (await car.command(body)).state.climateTimer;
    const original = client.setAirConditioner;
    const prepared = Promise.withResolvers(), release = Promise.withResolvers();
    client.setAirConditioner = async (...args) => {
      if (args[1]) { prepared.resolve(); await release.promise; }
      return original(...args);
    };
    t.mock.timers.tick(600000);
    const due = car.alarm();
    await prepared.promise;
    let stop;
    if (action === 'Stop') {
      stop = car.command({type:'climate',on:false});
      await new Promise(resolve => setImmediate(resolve));
      assert.equal(storage.has('climateTimer'),false);
      assert.equal((await car.command({...body,startAt:NOW+900})).ok,false);
    } else if (action === 'Cancel') {
      assert.equal((await car.command({type:'climateTimer',enabled:false,id:timer.id})).ok,true);
    } else {
      car.hosted = true;
      storage.put('grant',{expires:body.startAt});
    }
    release.resolve();
    await due;
    await stop;
    assert.deepEqual(sent.map(x=>x[1]),action==='Stop' ? [false] : []);
  }
});

test('a lost response leaves the claim unconfirmed and cannot replay the command', async t => {
  const {car,client,storage,sent} = fixture();
  client.waitForCommand = async () => { throw Error('simulated offline'); };
  await car.command(body);
  t.mock.timers.tick(600000);
  await car.alarm();
  await car.alarm();
  assert.equal(storage.get('climateTimer').status,'unconfirmed');
  assert.equal(sent.length,1);
});

test('timed starts check cancellation after signing and never retry an ambiguous rejection', async () => {
  const {publicKey,privateKey} = generateKeyPairSync('rsa',{modulusLength:2048});
  const client = new DeepalClient({country:'PK',environment:'release_ase'});
  client.privateKeyPem = privateKey.export({type:'pkcs8',format:'pem'});
  const calls = [];
  client._authed = async path => {
    assert.equal(path,client.paths.serialNo);
    calls.push('serial');
    return publicEncrypt({key:publicKey,padding:constants.RSA_PKCS1_PADDING},Buffer.from('fixture')).toString('base64');
  };
  client._request = async (path,data,options) => {
    assert.equal(path,client.paths.airConditioner);
    assert.ok(options.auth && data.sign);
    calls.push('send');
    throw new DeepalClient.errors.DeepalAuthError('ambiguous');
  };
  const start = check => client.setAirConditioner('fixture',true,24,15,check);
  await assert.rejects(start(() => { calls.push('cancel'); throw Error('cancelled'); }),/cancelled/);
  await assert.rejects(start(() => calls.push('claim')),/ambiguous/);
  assert.deepEqual(calls,['serial','cancel','serial','claim','send']);
});

test('a lost session disarms pending starts even when polling stops before the timer is due', async t => {
  for (const session of ['none','expired']) {
    t.mock.timers.setTime(NOW*1000);
    const {car,storage,sent} = fixture();
    await car.command(body);
    await car.patchMeta({session});
    assert.equal(storage.get('climateTimer').status,'skipped');
    t.mock.timers.tick(601000);
    assert.equal((await car.getState()).climateTimer.status,'skipped');
    await car.alarm();
    assert.equal(sent.length,0);
  }
});

test('an overdue timer cannot block a new one if its alarm was lost', async t => {
  const {car} = fixture();
  const old = (await car.command(body)).state.climateTimer;
  t.mock.timers.tick(721000);
  assert.equal((await car.getState()).climateTimer.status,'skipped');
  const next = await car.command({...body,startAt:NOW+1020});
  assert.ok(next.ok);
  assert.notEqual(next.state.climateTimer.id,old.id);
});

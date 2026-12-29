import test from 'node:test';
import assert from 'node:assert/strict';
import * as mod from 'node:module';

// A Durable Object can't run directly in Node. Replace only its base class on
// Node 22.15+ and exercise the same command queue without a network connection.
async function loadCar(t) {
  const hook = mod.registerHooks({
    resolve(spec, context, next) {
      if (spec === 'cloudflare:workers') return {
        url: 'data:text/javascript,export class DurableObject { constructor(ctx,env){this.ctx=ctx;this.env=env} }', shortCircuit:true,
      };
      return next(spec, context);
    },
  });
  t.after(() => hook.deregister());
  const { Car } = await import('../src/car.mjs');
  return Car;
}

test('a stop follows a slow start exactly once, even after the first caller returns', { skip: !mod.registerHooks }, async t => {
  const Car = await loadCar(t);
  const background = [];
  const car = new Car({ storage:new Map(), waitUntil: task => background.push(task) }, {});
  const sent = [];
  let release;
  const start = new Promise(resolve => { release = resolve; });
  car.getState = async () => ({});
  car.performCommand = async body => {
    sent.push(body.on);
    if (body.on) await start;
    return { ok:true, result:'success' };
  };
  const command = on => car.command({ type:'climate', on, waitSeconds:on ? 0 : 1 });
  const starting = await command(true);
  assert.equal(starting.result, 'pending');
  assert.ok(starting.climateRequestId);
  const stop = command(false);
  assert.equal((await command(true)).ok, false);
  assert.equal((await command(false)).ok, false);
  assert.deepEqual(sent, [true]);
  release();
  const stopped = await stop;
  assert.equal(stopped.result, 'success');
  assert.notEqual(stopped.climateRequestId, starting.climateRequestId);
  await Promise.all(background);
  assert.deepEqual(sent, [true,false]);
});

test('a Stop network error waits for one read before warning, with no wake or retry', { skip: !mod.registerHooks }, async t => {
  const Car = await loadCar(t);
  const tick = async ms => {
    t.mock.timers.tick(ms);
    await new Promise(resolve => setImmediate(resolve));
  };
  t.mock.timers.enable({ apis:['Date','setTimeout'], now:1700000000000 });
  for (const scenario of ['off','during','at send','still on','missing','old','future','poll failed','slow','refused','start']) {
    const alerts = [], tasks = [], sent = [];
    const now = () => Math.floor(Date.now()/1000);
    const sentAt = now();
    const storage = new Map([
      ['state', { polledAt:now()-600, climate:{on:false,reportedAt:now()-600} }],
      ['vehicle', {carId:'fixture'}],
      ['meta', {session:'ok'}],
    ]);
    const car = new Car({
      storage:{ get:key => storage.get(key), put:(key,value) => storage.set(key,value) },
      waitUntil:task => tasks.push(task),
    }, { COUNTRY:'PK', ENVIRONMENT:'release_ase' });
    let reads = 0, wakes = 0;
    car.wake = async () => { wakes++; };
    car.capabilities = async () => null;
    car.getSettings = async () => ({ alerts:{command_failed:true} });
    car.notify = async alert => alerts.push(alert);
    car.client = async () => ({
      setAirConditioner:async (_,on) => { sent.push(on); return 'fixture'; },
      waitForCommand:async () => {
        await new Promise(resolve => setTimeout(resolve, 32000));
        return { status:'failed', raw:{resultCode:scenario === 'refused' ? 1032 : '-1'} };
      },
    });
    car.poll = async () => {
      reads++;
      if (scenario === 'poll failed') throw new Error('unavailable');
      if (scenario === 'slow') await new Promise(resolve => setTimeout(resolve, 16000));
      const reportedAt = { during:sentAt+10, 'at send':sentAt, old:sentAt-600, future:now()+300 }[scenario] ?? now();
      storage.set('state', { polledAt:now(), updatedAt:now(), climate:{ on:scenario === 'missing' ? null : scenario === 'still on', reportedAt } });
    };
    const reply = car.command({ type:'climate', on:scenario === 'start', tempC:28, waitSeconds:6 });
    await tick(0);
    await tick(6000);
    const pending = await reply;
    assert.equal(pending.result,'pending',scenario);
    await tick(26000);
    if (!['start','refused'].includes(scenario)) assert.equal(alerts.length,0,scenario);
    await tick(4000);
    if (scenario === 'slow') {
      await tick(11000);
      assert.equal(alerts.length,1);
      await tick(5000);
    }
    await Promise.all(tasks);
    const { climate } = await car.getState();
    assert.equal(reads,1,scenario);
    assert.equal(wakes,0,scenario);
    assert.deepEqual(sent,[scenario === 'start'],scenario);
    if (scenario === 'off' || scenario === 'during') {
      assert.equal(alerts.length,0);
      assert.equal(climate.confirmedRequestId,pending.climateRequestId);
    } else {
      assert.equal(climate.failedRequestId,pending.climateRequestId,scenario);
      assert.equal(car.store.get('lastClimate').failure,scenario === 'refused' ? 'refused' : 'network');
      assert.equal(alerts.length,1,scenario);
      assert.equal(alerts[0].id,'command_failed');
    }
  }
});

test('delayed window failures expose only a short numeric code and the requested direction', { skip: !mod.registerHooks }, async t => {
  const Car = await loadCar(t);
  t.mock.timers.enable({apis:['Date','setTimeout'],now:1700000000000});
  for (const [open,code,suffix] of [[true,1032,' (1032)'],[false,'-1',' (-1)'],[false,'sensitive text','']]) {
    const messages=[], background=[], sent=[];
    const car=new Car({storage:{get:key=>key==='state'?{updatedAt:Date.now()/1000}:undefined},
      waitUntil:task=>background.push(task)},{});
    car.hosted=true;
    car.vehicle=async()=>({carId:'fixture'});
    car.capabilities=async()=>({windows:true});
    car.getSettings=async()=>({alerts:{command_failed:true}});
    car.getState=async()=>({});
    car.notify=async alert=>messages.push(alert);
    car.wake=async()=>assert.fail('unexpected wake');
    car.append=async()=>{};
    car.client=async()=>({
      setWindows:async (_,value)=>{ sent.push(value);return 'fixture'; },
      waitForCommand:async()=>{
        await new Promise(resolve=>setTimeout(resolve,20000));
        return {status:'failed',message:'sensitive text',raw:{resultCode:code}};
      },
    });
    const pending=car.performCommand({type:'windows',open,waitSeconds:15},undefined,null,{rcToken:'fixture'});
    await new Promise(resolve=>setImmediate(resolve));
    t.mock.timers.tick(15000);
    assert.equal((await pending).result,'pending');
    t.mock.timers.tick(5000);
    await Promise.all(background);
    assert.deepEqual(sent,[open]);
    assert.equal(messages.length,1);
    assert.equal(messages[0].body,(open?'Open':'Close')+' windows · Changan reported a failure'+suffix);
  }
});

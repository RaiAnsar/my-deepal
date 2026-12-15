import test from 'node:test';
import assert from 'node:assert/strict';
import * as mod from 'node:module';

// A Durable Object can't run directly in Node. Replace only its base class on
// Node 22.15+ and exercise the same command queue without a network connection.
test('a stop follows a slow start exactly once, even after the first caller returns', { skip: !mod.registerHooks }, async t => {
  const hook = mod.registerHooks({
    resolve(spec, context, next) {
      if (spec === 'cloudflare:workers') return {
        url: 'data:text/javascript,export class DurableObject { constructor(ctx){this.ctx=ctx} }', shortCircuit:true,
      };
      return next(spec, context);
    },
  });
  t.after(() => hook.deregister());
  const { Car } = await import('../src/car.mjs');
  const background = [];
  const car = new Car({ waitUntil: task => background.push(task) }, {});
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

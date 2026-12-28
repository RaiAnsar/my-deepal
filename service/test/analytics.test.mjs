import test from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { DatabaseSync } from 'node:sqlite';

const hooks = registerHooks({
  resolve(name,context,next) {
    if (name === 'cloudflare:workers') return {
      url:'data:text/javascript,export class DurableObject {}',shortCircuit:true,
    };
    return next(name,context);
  },
});
const { Analytics } = await import('../src/analytics-store.mjs');
hooks.deregister();

// Run the same SQL as the Durable Object, with an in-memory SQLite database.
function setup(t) {
  const db = new DatabaseSync(':memory:');
  t.after(()=>db.close());
  const sql = {exec(query,...args) {
    if (!args.length && /CREATE TABLE/.test(query)) { db.exec(query); return; }
    const stmt = db.prepare(query);
    if (!stmt.columns().length) return stmt.run(...args);
    return {one:()=>stmt.get(...args),toArray:()=>stmt.all(...args)};
  }};
  const storage = {sql,transactionSync(callback) {
    db.exec('BEGIN');
    try { callback(); db.exec('COMMIT'); }
    catch(error) { db.exec('ROLLBACK'); throw error; }
  }};
  return {db,analytics:new Analytics({storage},{})};
}

test('analytics count identities across retries, UTC days and platforms and retain unattributed failures',t=>{
  const {db,analytics} = setup(t);
  t.mock.timers.enable({apis:['Date'],now:new Date('2026-12-20T23:59:59Z')});
  const record = (platform,stage,reason,identity,account='',extra={}) =>
    analytics.record({platform,stage,reason,identity,account,...extra});
  record('ios','request','success','email-one');
  record('ios','verify','invalid_code','email-one');
  record('ios','verify','invalid_code','email-one');
  record('android','request','success','email-one');
  record('android','verify','success','email-one','acct-one');
  record('ios','verify','expired','');
  t.mock.timers.setTime(new Date('2026-12-21T00:00:01Z').getTime());
  record('ios','verify','success','email-one','acct-one');
  record('ios',undefined,undefined,'','acct-one');
  record('android',undefined,undefined,'','acct-one');
  record('android','vehicles','no_vehicle','email-two');
  record('android','verify','account_not_registered','email-three','',{
    country:'PK',environment:'release_ase',changanCode:'CAC_1_1_01_024',httpStatus:200,
  });
  record('web','request','success','email-one');

  const {from,to,firstRecordedAt,platforms:{all,ios,android,web}} = analytics.report(7);
  assert.equal(from,'2026-12-15');
  assert.equal(to,'2026-12-21');
  assert.equal(firstRecordedAt,'2026-12-20T23:59:59.000Z');
  assert.equal(all.verifiedActiveAccounts,1);
  assert.equal(ios.verifiedActiveAccounts,1);
  assert.equal(android.verifiedActiveAccounts,1);
  assert.equal(web.verifiedActiveAccounts,0);
  assert.equal(all.uniqueLoginUsers,3);
  assert.equal(all.uniqueRequestUsers,1);
  assert.equal(all.codeRequestAttempts,3);
  assert.equal(all.verifyAttempts,7);
  assert.equal(all.uniqueSuccessfulUsers,1);
  assert.equal(all.successfulLogins,2);
  assert.equal(all.failedAttempts,5);
  assert.equal(all.uniqueFailedUsers,3);
  assert.equal(all.uniqueFailedWithoutSuccessfulLogin,2);
  assert.equal(all.unattributedFailedAttempts,1);
  assert.equal(ios.uniqueFailedWithoutSuccessfulLogin,0);
  assert.equal(android.uniqueFailedWithoutSuccessfulLogin,2);
  assert.equal(ios.failures.find(r=>r.reason==='invalid_code').attempts,2);
  assert.equal(ios.failures.find(r=>r.reason==='invalid_code').uniqueUsers,1);
  assert.equal(android.failures.find(r=>r.reason==='account_not_registered').changanCode,'CAC_1_1_01_024');
  assert.equal(analytics.report(1).platforms.all.failedAttempts,2);
  assert.equal(db.prepare('SELECT count(*) AS rows FROM activity').get().rows,3);
  assert.throws(()=>analytics.report(2));
  assert.doesNotMatch(JSON.stringify(analytics.report(7)),/email-one|acct-one/);
  t.mock.timers.setTime(new Date('2027-03-20T00:00:00Z').getTime());
  analytics.prune();
  assert.equal(analytics.report(90).platforms.all.verifiedActiveAccounts,1);
  assert.equal(db.prepare('SELECT min(day) AS day FROM login').get().day,'2026-12-21');
  t.mock.timers.setTime(new Date('2027-03-21T00:00:00Z').getTime());
  analytics.prune();
  assert.equal(db.prepare('SELECT count(*) AS rows FROM login').get().rows,0);
  assert.equal(analytics.report(90).platforms.all.failedAttempts,0);
});

test('freshness deduplicates cached views across devices and days, tolerates late writes and expires',t=>{
  const {analytics,db} = setup(t);
  t.mock.timers.enable({apis:['Date'],now:new Date('2026-12-20T23:59:59Z')});
  const read = (account,age,reason,offset=0,platform='ios') => analytics.record({
    platform,account,reading:{age,reason,stale:age==='5hPlus',seen:Date.now()+offset},
  });
  read('one','5hPlus','repeatedReport');
  read('one','5hPlus','repeatedReport');
  read('two','5hPlus','connectionError');
  read('three','unknown','sessionExpired');
  read('four','fresh','current',-3600000);
  t.mock.timers.setTime(new Date('2026-12-21T00:00:01Z').getTime());
  read('one','fresh','current',0,'android');
  read('one','5hPlus','pollFailed',-100);
  const {freshness,lastHour} = analytics.report(7);
  assert.deepEqual(freshness,{observed:4,fresh:2,stale:1,unknown:1,everStale:2,recovered:1,
    staleByAge:{'5hPlus':1},staleByReason:{connectionError:1},unknownByReason:{sessionExpired:1}});
  assert.equal(lastHour.observed,3);
  assert.equal(lastHour.stale,1);
  assert.equal(analytics.report(1).freshness.observed,1);
  assert.doesNotMatch(JSON.stringify(freshness),/"one"|"two"|"three"/);
  t.mock.timers.setTime(new Date('2027-03-21T00:00:00Z').getTime());
  analytics.prune();
  assert.equal(db.prepare('SELECT count(*) AS n FROM freshness').get().n,0);
});

test('an empty analytics installation has zero counts and no start date',t=>{
  const {analytics}=setup(t);
  const report=analytics.report(7);
  assert.equal(report.firstRecordedAt,null);
  for (const platform of Object.values(report.platforms)) {
    assert.deepEqual(platform.failures,[]);
    assert.ok(Object.entries(platform).filter(([key])=>key!=='failures').every(([,value])=>value===0));
  }
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { generateKeyPairSync } from 'node:crypto';
import { community, canPush } from '../src/hosted.mjs';
import { sendPush } from '../src/apns.mjs';

const hooks = registerHooks({
  resolve(name,context,next) {
    if (name === 'cloudflare:workers') return {
      url:'data:text/javascript,export class DurableObject { constructor(ctx,env){this.ctx=ctx;this.env=env} }',
      shortCircuit:true,
    };
    return next(name,context);
  },
});
const { Car, default: worker } = await import('../src/index.mjs');
hooks.deregister();

class Store extends Map {
  put(key,value) {
    const entries = typeof key === 'string' ? [[key,value]] : Object.entries(key);
    for (const [k,v] of entries) this.set(k,structuredClone(v));
  }
  setAlarm(t) { this.alarm = t; }
  getAlarm() { return this.alarm; }
  deleteAlarm() { this.alarm = null; }
  deleteAll() { this.clear(); }
}

const region = {environment:'release_ase',country:'PK'};
const origin = 'https://host.invalid';
function setup() {
  const objects = new Map();
  const sent = [];
  const limit = { limit:async () => ({success:true}) };
  const env = {LOGIN_LIMIT:limit,APP_LIMIT:limit, CAR:{
    idFromName: name => name,
    get(id) {
      assert.ok(id.startsWith('community:'));
      if (!objects.has(id)) {
        const car = new Car({storage:new Store(), id},env);
        car.makeClient = session => ({
          async requestEmailCode(email) { sent.push([email,session]); },
          async loginWithEmailCode(email,code) {
            if (code!=='123456') throw Error('unverified');
            session = {...session,userId:email.split('@')[0],accessToken:'private-upstream'};
          },
          getSession() { return session; },
          async getVehicles() {
            if (session.userId==='multi') return [{carId:'1'},{carId:'2'}];
            return [{carId:session.userId,nickName:session.userId}];
          },
        });
        car.poll = async () => car.store.put('state',{odometerKm:45});
        objects.set(id,car);
      }
      return objects.get(id);
    },
  }};
  async function call(route, {body,access,web=false,cookie,view,from=origin,method}={}) {
    const data = body && JSON.stringify(body);
    const headers = {'X-My-Deepal-Client':web?'web':'ios'};
    if (data) Object.assign(headers,{'Content-Type':'application/json','Content-Length':String(Buffer.byteLength(data))});
    if (web) headers.origin = from;
    if (cookie) headers.cookie = cookie;
    if (view) headers['X-My-Deepal-View'] = view;
    if (access) headers.authorization = 'Bearer '+access;
    const response = await community(new Request(origin+'/community/v1/'+route,{
      method:method || (data?'POST':'GET'),headers,body:data,
    }),env);
    const content = await response.text();
    assert.ok(!content.includes('private-upstream'));
    return {status:response.status,data:JSON.parse(content),cookie:response.headers.get('set-cookie')};
  }
  const request = (email,options={}) => call('login/request',{body:{email,region},...options});
  async function login(name,web=false,where=region) {
    const {data} = await request(name+'@example.invalid',{body:{email:name+'@example.invalid',region:where},web});
    const result = await call('login/verify',{web,body:{challenge:data.challenge,code:'123456'}});
    return {...result,access:result.data.access,view:result.data.state?.binding};
  }
  const owner = grant => objects.get('community:owner:'+grant.access.split('.')[0]);
  return {call,request,login,owner,sent,objects,env};
}

test('a disabled hosted beta cannot fall through to the private token route', async () => {
  const response = await worker.fetch(new Request(origin+'/community/v1/state'),{APP_TOKEN:'private',HOSTED_BETA:'off'});
  assert.equal(response.status,503);
});

test('only the verified identity chooses a car and a region, and legacy routes stay private', async () => {
  const {login,call,sent} = setup();
  const a = await login('one');
  const eu = {country:'GB',environment:'release_eu'};
  const b = await login('two',false,eu);
  assert.equal(a.data.state.vehicle.name,'one');
  assert.equal(b.data.state.vehicle.name,'two');
  assert.deepEqual(sent[1][1],eu);
  assert.equal((await call('state',a)).data.region.country,'PK');
  assert.equal((await call('state',b)).data.region.country,'GB');
  assert.equal((await call('state',{access:a.access.split('.')[0]+'.'+b.access.split('.')[1]})).status,401);
  assert.equal((await call('state')).status,401);
  for (const route of ['session','pin']) assert.equal((await call(route,{...a,body:{},method:'PUT'})).status,404);
  assert.equal((await call('command',{...a,body:{type:'lock'}})).data.error,'unsupported');
  assert.equal((await login('multi')).status,400);
});

test('the email challenge is single-use, rate limited, region bound and has a bounded number of attempts', async () => {
  const {call,request,sent,env} = setup();
  const email = 'ONE@example.invalid';
  const {data:{challenge}} = await request(email);
  assert.equal((await request(email.toLowerCase())).status,429);
  assert.equal(sent.length,1);
  for (let i=0;i<5;i++) assert.equal((await call('login/verify',{body:{challenge,code:'0000'}})).status,400);
  assert.equal((await call('login/verify',{body:{challenge,code:'123456'}})).status,400);
  const next = (await request('next@example.invalid')).data.challenge;
  const body = {challenge:next,code:'123456',region:{environment:'release_eu',country:'GB'}};
  assert.equal((await call('login/verify',{body})).data.state.region.country,'PK');
  assert.equal((await call('login/verify',{body})).status,400);
  env.LOGIN_LIMIT = {limit:async () => ({success:false})};
  assert.equal((await request('limited@example.invalid')).status,429);
});

test('web grants stay HttpOnly and a stale tab cannot operate on a different owner',async () => {
  const {login,call} = setup();
  const a = await login('one',true);
  const b = await login('two',true);
  assert.equal(a.access,undefined);
  assert.match(a.cookie,/Secure; HttpOnly; SameSite=Strict/);
  assert.equal((await call('state',{web:true,cookie:a.cookie})).data.binding,a.view);
  assert.equal((await call('state',{web:true,cookie:a.cookie,from:'https://other.invalid'})).status,401);
  assert.equal((await call('logout',{web:true,cookie:b.cookie,view:a.view,body:{}})).status,401);
  const result = await call('logout',{web:true,cookie:b.cookie,view:b.view,body:{}});
  assert.match(result.cookie,/Max-Age=0/);
  assert.equal((await call('state',{web:true,cookie:b.cookie})).status,401);
});

test('device reassignment, sign-in rotation, expiry and sign-out revoke the previous grant',async () => {
  const {login,call,owner,objects} = setup();
  const a = await login('one');
  const b = await login('two');
  const token = 'ac'.repeat(32);
  const body = {token,environment:'production',liveActivityStartToken:'bc'.repeat(32)};
  assert.equal((await call('devices',{...a,body})).data.ok,true);
  assert.equal(await canPush(owner(a),token),true);
  assert.equal((await call('devices',{...b,body})).data.ok,true);
  assert.equal(await canPush(owner(a),token),false);
  assert.equal(await canPush(owner(b),token),true);
  const again = await login('one');
  assert.equal(again.data.localScope,a.data.localScope);
  assert.notEqual(again.data.localScope,b.data.localScope);
  assert.equal(await canPush(owner(b),token),true);
  assert.equal((await call('state',a)).status,401);
  assert.equal((await call('logout',{...a,body:{}})).status,401);
  assert.equal((await call('state',again)).status,200);
  owner(again).store.get('grant').expires = 0;
  assert.equal((await call('state',again)).status,401);
  await owner(again).alarm();
  assert.equal(owner(again).store.size,0);
  const car = owner(b);
  let complete;
  car.track(new Promise(resolve => { complete = resolve; }).then(() => car.store.put('history',[{t:1}])));
  const ending = call('logout',{...b,body:{}});
  await new Promise(resolve => setImmediate(resolve));
  complete();
  assert.equal((await ending).data.ok,true);
  assert.equal(car.store.size,0);
  assert.equal(car.store.getAlarm(),null);
  for (const [id,slot] of objects) {
    if (id.startsWith('community:push:')) assert.equal(slot.store.size,0);
  }
  assert.equal(await canPush(car,token),false);
});

test('Apple production and development use distinct providers without calling Apple',async t => {
  const key = () => generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({type:'pkcs8',format:'pem'});
  const env = {APNS_KEY:key(),APNS_KEY_ID:'prod',APNS_SANDBOX_KEY:key(),APNS_SANDBOX_KEY_ID:'dev',
    APNS_TOPIC:'invalid.sample',APNS_TEAM_ID:'test'};
  const requests = [];
  t.mock.method(globalThis,'fetch',async (url,{headers}) => {
    const kid = JSON.parse(Buffer.from(headers.authorization.split(' ')[1].split('.')[0],'base64url')).kid;
    requests.push([new URL(url).host,kid,headers['apns-topic']]);
    return new Response('',{status:200});
  });
  for (const environment of ['production','development','production']) {
    await sendPush(env,{token:'test',environment},{payload:{aps:{}}});
  }
  assert.deepEqual(requests,[['api.push.apple.com','prod','invalid.sample'],
    ['api.sandbox.push.apple.com','dev','invalid.sample'],['api.push.apple.com','prod','invalid.sample']]);
});

import { DeepalAPIError } from '../src/deepal/errors.js';
import test from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { generateKeyPairSync,sign,randomBytes } from 'node:crypto';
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
  transaction(fn) { return fn(this); }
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
          async requestSmsCode(phone,dial) { sent.push([phone,dial,session]); },
          async loginWithSmsCode(phone,code,dial) {
            assert.equal(phone,'3001234567');
            assert.equal(dial,'92');
            assert.deepEqual(session,region);
            if (code !== '123456') throw new DeepalAPIError('unverified',{statusCode:200});
            session = {...session,userId:'one',accessToken:'private-upstream'};
          },
          async requestEmailCode(email) { sent.push([email,session]); },
          async loginWithEmailCode(email,code) {
            if (code!=='123456') throw new DeepalAPIError('unverified', {statusCode:200});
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
  async function call(route, {body,access,web=false,cookie,view,from=origin,method,android=false,userAgent}={}) {
    const data = body && JSON.stringify(body);
    const headers = {'X-My-Deepal-Client':web?'web':android?'android':'ios'};
    if (data) Object.assign(headers,{'Content-Type':'application/json','Content-Length':String(Buffer.byteLength(data))});
    if (web) headers.origin = from;
    if (cookie) headers.cookie = cookie;
    if (view) headers['X-My-Deepal-View'] = view;
    if (access) headers.authorization = 'Bearer '+access;
    if (userAgent) headers['User-Agent'] = userAgent;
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

test('SMS shares the cooldown across national and international input and binds verification to the original destination',async () => {
  const {call,sent,login} = setup();
  const send = phone => call('login/request',{body:{phone,region}});
  for (const phone of ['+44 7700 900123','+92','300abc1234567',12345678,null,'+92 300 1234567 ext 1']) {
    assert.equal((await send(phone)).status,400);
  }
  assert.equal((await call('login/request',{body:{phone:'03001234567',email:'a@b.co',region}})).status,400);
  assert.deepEqual(sent,[]);
  const email = await login('one');
  const {data:{challenge}} = await send('0300 123-4567');
  assert.ok(challenge && !challenge.includes('3001234567'));
  assert.deepEqual(sent.at(-1),['3001234567','92',region]);
  for (const alias of ['+92 300 1234567','00923001234567','3001234567']) {
    assert.equal((await send(alias)).status,429);
  }
  const verify = code => call('login/verify',{body:{challenge,code,email:'two@example.invalid',phone:'other'}});
  assert.equal((await verify('1234')).status,400);
  const result = await verify('123456');
  assert.equal(result.status,200);
  assert.equal(result.data.access.split('.')[0],email.access.split('.')[0]);
  assert.equal((await verify('123456')).status,400);
  assert.equal((await call('state',email)).status,401);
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
  const state = (await call('state',{web:true,cookie:a.cookie})).data;
  assert.equal(state.binding,a.view);
  assert.match(state.localScope,/^[a-f0-9]{64}$/);
  assert.equal(state.localScope,a.data.state.localScope);
  assert.notEqual(state.localScope,b.data.state.localScope);
  const rotated = await login('one',true);
  assert.notEqual(a.view,rotated.view);
  assert.equal(rotated.data.state.localScope,state.localScope);
  assert.equal((await call('state',{web:true,cookie:a.cookie})).status,401);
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

test('old Android CO and native Colombia sign-ins keep one Latin America device through verification',async t => {
  const {call,objects,env} = setup();
  const seen = [];
  t.mock.method(globalThis,'fetch',async (url,init) => {
    seen.push({url,headers:init.headers,body:JSON.parse(init.body)});
    return Response.json({success:true,data:seen.length%2 ? {} : {userId:'test',token:'private-upstream'}});
  });
  const code = new Car({storage:new Store(),id:'test'},env);
  const get = env.CAR.get;
  env.CAR.get = id => id.startsWith('community:code:') ? code : get(id);
  for (const web of [true,false]) {
    const region = {country:'CO',environment:web?'release_ase':'release_znm'};
    const {data} = await call('login/request',{body:{email:'owner@example.invalid',region},web});
    assert.equal(data.region.environment,'release_znm');
    const result = await call('login/verify',{web,body:{challenge:data.challenge,code:' 012-345 '}});
    assert.equal(result.status,200);
    assert.deepEqual(result.data.state.region,data.region);
    const [send,verify] = seen.slice(-2);
    assert.equal(send.headers.deviceid,verify.headers.deviceid);
    assert.equal(verify.body.salesCountry,'CO');
    assert.equal(verify.body.authCode,'012345');
    for (const req of [send,verify]) {
      assert.equal(req.headers.selectcountry,'CO');
      assert.ok(req.url.startsWith('https://m.mx.changanauto.link/intl-app-gw/'));
    }
  }
  assert.equal(seen.length,4);
  assert.equal(objects.size,1);
});

test('separate challenge and service errors, never echo an upstream message or issue a grant',async () => {
  const {request,call,objects} = setup();
  const {data:{challenge}} = await request('one@example.invalid');
  const car = [...objects.values()][0];
  const pending = car.store.get('code');
  const verify = async (reason,status) => {
    const response = await call('login/verify',{body:{challenge,code:'123456'}});
    assert.equal(response.data.error,reason);
    assert.equal(response.status,status);
    assert.ok(!response.cookie && !response.data.access && !response.data.message.includes('sensitive'));
  };
  car.store.put('code',{...pending,sent:pending.sent-601});
  await verify('expired',400);
  car.store.put('code',{...pending,digest:'other'});
  await verify('expired',400);
  car.store.put('code',pending);
  car.busy.add('code');
  await verify('busy',409);
  car.busy.clear();
  const {DeepalRateLimitError,DeepalConnectionError} = await import('../src/deepal/errors.js');
  for (const [err,reason,status] of [
    [new DeepalRateLimitError('sensitive'),'slow_down',429],
    [new DeepalConnectionError('sensitive'),'unavailable',502],
    [new DeepalAPIError('sensitive',{statusCode:503}),'unavailable',502],
    [new DeepalAPIError('sensitive',{statusCode:200}),'rejected',400],
  ]) {
    car.makeClient = () => ({loginWithEmailCode(){throw err;}});
    await verify(reason,status);
    if (status!==400) {
      assert.equal(car.store.get('code').attempts,0);
      await verify('slow_down',429);
      car.store.put('code',pending);
    }
  }
  car.makeClient = () => ({loginWithEmailCode(){},getSession(){return {accessToken:'sensitive'};}});
  await verify('incomplete',502);
  assert.equal(objects.size,1);
});

test('web history and alerts need the current view binding and owner cookie', async () => {
  const {call,login} = setup();
  const a = await login('a',true), b = await login('b',true);
  for (const route of ['events','history']) {
    for (const view of [undefined,b.view]) assert.equal((await call(route,{web:true,cookie:a.cookie,view})).status,401);
    assert.deepEqual((await call(route,{web:true,cookie:a.cookie,view:a.view})).data,[]);
  }
});

test('a failed resend keeps the old nonce, deadline, retry budget and account cooldown',async () => {
  const {request,objects,call} = setup();
  const email='resend@example.invalid';
  const {data:{challenge}} = await request(email);
  const car = [...objects.values()][0], old = car.store.get('code');
  const initial = {...old,sent:old.sent-120,attempts:2};
  car.store.put('code',initial);
  const make = car.makeClient;
  car.makeClient = () => ({requestEmailCode(){throw Error('connection failed');}});
  assert.equal((await request(email)).status,502);
  assert.equal((await request(email)).status,429);
  assert.equal(car.store.get('code').attempts,2);
  assert.equal(car.store.alarm,(initial.sent+600)*1000);
  car.makeClient = make;
  assert.equal((await call('login/verify',{body:{challenge,code:'123456'}})).status,200);
});

test('timer creation and cancellation stay bound to the current owner, car and sign-in', async () => {
  const {call,login,objects} = setup();
  const a = await login('a',true);
  const b = await login('b',true);
  const car = [...objects.values()].find(c=>c.store.get('vehicle')?.carId==='a');
  car.store.put('functions',{codes:['ACSW']});
  const schedule = {type:'climateTimer',enabled:true,confirmed:true,startAt:Math.floor(Date.now()/1000)+600,tempC:25,minutes:15};
  const post = (body, view=a.view) => call('command',{web:true,cookie:a.cookie,view,body});
  assert.equal((await post(schedule,b.view)).status,401);
  const {data} = await post(schedule);
  assert.equal(data.state.climateTimer.status,'scheduled');
  assert.equal(data.state.climateTimer.carId,undefined);
  assert.equal((await post(schedule)).data.ok,false);
  const cancel = {type:'climateTimer',enabled:false,id:data.state.climateTimer.id};
  assert.equal((await post({...cancel,id:'wrong'})).data.ok,false);
  assert.equal((await post(cancel)).data.ok,true);
  assert.equal((await post(schedule)).data.ok,true);
  assert.equal((await post(cancel)).data.ok,false);
  await login('a',true);
  assert.equal((await post(schedule)).status,401);
  assert.equal(car.store.get('climateTimer'),null);
});

function phone() {
  const pair = generateKeyPairSync('ec',{namedCurve:'prime256v1'});
  const publicKey = pair.publicKey.export({type:'spki',format:'der'}).toString('base64');
  return {publicKey, confirm(challenge,action,safeCode='') {
    const msg = ['mydeepal/control/v1',challenge,action,publicKey,safeCode].join('\n');
    return {challenge,safeCode,signature:sign('sha256',Buffer.from(msg),pair.privateKey).toString('base64')};
  }};
}
async function controlFixture() {
  const api = setup();
  api.env.HOSTED_CONTROLS='on';
  const a=await api.login('driver'), car=api.owner(a);
  const safe=randomBytes(256).toString('base64');
  const device=phone(), sent=[];
  const ticket=async (action='unlock',key=device,grant=a) =>
    (await api.call('control/challenge',{...grant,body:{action,publicKey:key.publicKey}})).data;
  const confirm=async (proof,grant=a) => (await api.call('control/confirm',{...grant,body:proof})).data;
  car.store.put('functions',{codes:['DoorLock','TrunkAutoSW','WindowSW']});
  car.deepal.exchangeControlCode=async code=>{
    if (code!==safe) throw new DeepalAPIError('rejected '+code);
    return 'secret-rc';
  };
  car.observeAccess=()=>{};
  car.performCommand=async (body,_,job,auth)=>{
    assert.equal(auth.rcToken,'secret-rc');
    await auth.beforeSend();
    sent.push(body);
    return {ok:true,result:'success',message:'secret-rc'};
  };
  return {...api,a,car,device,ticket,safe,confirm,sent};
}

test('protected actions require one biometric key proof per direction, with encrypted grant-scoped authorization',async ()=>{
  const {a,call,car,ticket,device,safe,confirm,sent}=await controlFixture();
  const state=(await call('state',a)).data;
  assert.equal(state.capabilities.lock,false);
  assert.deepEqual(state.secureControls,{lock:true,windows:true,trunk:true});
  const setup=await ticket('setup');
  assert.equal(setup.needsPin,true);
  assert.equal((await confirm(device.confirm(setup.challenge,'setup',safe))).ok,true);
  assert.equal(sent.length,0);
  for (const [action,type,value] of [['lock','lock',true],['unlock','lock',false],['openWindows','windows',true],
      ['closeWindows','windows',false],['openTrunk','trunk',true],['closeTrunk','trunk',false]]) {
    const android={...a,android:true};
    const next=await ticket(action,device,android);
    assert.equal(next.needsPin,false);
    const proof=device.confirm(next.challenge,action);
    assert.deepEqual(await confirm(proof,android),{ok:true,result:'success'});
    assert.equal((await confirm(proof)).error,'expired');
    assert.deepEqual(sent.at(-1),{type,[type==='lock'?'locked':'open']:value,waitSeconds:15});
  }
  assert.equal(sent.length,6);
  assert.equal((await ticket('lock',phone())).needsPin,true);
  assert.equal(car.deepal.controlPin,undefined);
  assert.equal(car.deepal.rcToken,undefined);
  assert.ok(!JSON.stringify([...car.store]).includes('secret-rc'));
  assert.ok(!JSON.stringify([...car.store]).includes(safe));
  assert.equal(car.store.has('pin'),false);
});
test('no protected command via the web, legacy API, disabled flag, wrong action, wrong key or replay',async ()=>{
  const {ticket,device,a,call,car,confirm,safe,sent,env,login}=await controlFixture();
  const b=await login('other',true);
  assert.equal((await call('control/challenge',{web:true,cookie:b.cookie,view:b.view,body:{}})).status,401);
  for(const type of ['lock','windows','trunk'])
    assert.equal((await call('command',{...a,body:{type,locked:false,open:true}})).data.error,'unsupported');
  env.HOSTED_CONTROLS='off';
  assert.equal((await ticket()).error,'unsupported');
  assert.equal((await call('state',a)).data.secureControls,undefined);
  env.HOSTED_CONTROLS='on';
  assert.equal((await ticket('anything')).error,'unsupported');
  for(const makeProof of [
    ch=>device.confirm(ch,'lock',safe),ch=>phone().confirm(ch,'unlock',safe),
    ch=>device.confirm(ch,'unlock','123456'),ch=>device.confirm(ch,'unlock'),
  ]){
    const {challenge}=await ticket();
    assert.equal((await confirm(makeProof(challenge))).ok,false);
    assert.equal((await confirm(device.confirm(challenge,'unlock',safe))).error,'expired');
  }
  const {challenge}=await ticket();
  car.store.get('controlRequest').until=1;
  assert.equal((await confirm(device.confirm(challenge,'unlock',safe))).error,'expired');
  const valid=await ticket();
  car.store.put('functions',{codes:['WindowSW']});
  assert.equal((await confirm(device.confirm(valid.challenge,'unlock',safe))).ok,false);
  assert.equal((await ticket()).error,'unsupported');
  assert.equal(sent.length,0);
});
test('authorization cannot cross vehicles or grants, and invalid codes hit a persistent limit',async ()=>{
  const {ticket,a,car,device,safe,confirm,sent,login,call}=await controlFixture();
  const old=await ticket();
  const proof=device.confirm(old.challenge,'unlock',safe);
  const other=await login('other');
  assert.equal((await confirm(proof,other)).ok,false);
  const results=await Promise.all([confirm(proof),confirm(proof)]);
  assert.equal(results.filter(r=>r.ok).length,1);
  assert.equal(sent.length,1);
  const next=await ticket();
  const exchange = car.deepal.exchangeControlCode;
  const rotated=await login('driver');
  car.deepal.exchangeControlCode=exchange;
  assert.equal((await call('state',a)).status,401);
  assert.equal((await confirm(device.confirm(next.challenge,'unlock'),rotated)).ok,false);
  assert.equal((await ticket('lock',device,rotated)).needsPin,true);
  const bad=randomBytes(256).toString('base64');
  for(let i=0;i<4;i++){
    const t=await ticket('lock',device,rotated);
    const r=await confirm(device.confirm(t.challenge,'lock',bad),rotated);
    assert.deepEqual(r,{ok:false,error:i===3?'rate_limited':'pin_required'});
  }
  assert.equal(sent.length,1);
  assert.ok(!JSON.stringify([...car.store]).includes(bad));
});

test('only a later car report relates to the exact dispatched request, even on connection loss',async ()=>{
  const {car,ticket,confirm,device,safe,login}=await controlFixture();
  const challenge=await ticket('openWindows');
  assert.ok(challenge.requestId && challenge.requestId !== challenge.challenge);
  assert.equal(car.store.get('lastAccess'),null);
  let sends=0, observed;
  car.observeAccess=attempt=>{ observed=attempt; };
  car.performCommand=async (body,_,job,auth)=>{
    await auth.beforeSend();
    sends++;
    throw new Error('lost reply');
  };
  assert.equal((await confirm(device.confirm(challenge.challenge,'openWindows',safe))).error,'failed');
  assert.equal(observed.id,challenge.requestId);
  assert.equal(sends,1);
  const now=Math.floor(Date.now()/1000);
  const after=now-10, at=now-2;
  const set = (changes={})=>car.store.put('state',{polledAt:at,updatedAt:at,accessReportedAt:at,...changes});
  car.store.put('lastAccess',{...observed,after});
  for (const data of [{polledAt:after},{updatedAt:after,accessReportedAt:after},{updatedAt:at-1},
    {accessReportedAt:null},{accessReportedAt:now+20,updatedAt:now+20}]) {
    set(data);
    assert.equal((await car.getState()).accessReport,undefined);
  }
  set();
  assert.deepEqual((await car.getState()).accessReport,{id:challenge.requestId,action:'openWindows',at});
  car.store.put('lastAccess',{...observed,after:now-150});
  assert.equal((await car.getState()).accessReport,undefined);
  await login('driver');
  assert.equal(car.store.get('lastAccess'),null);
});

test('bounded status reads after protected dispatch never wake, retry or cross into another request',async ()=>{
  const {car}=await controlFixture();
  const attempt={id:'one',action:'lock',after:Math.floor(Date.now()/1000)};
  car.store.put('lastAccess',attempt);
  const delays=[];
  let reads=0;
  car.poll=async ()=>{ reads++; };
  car.wake=()=>assert.fail('wake');
  car.performCommand=()=>assert.fail('retry');
  await car.readAccess(attempt,ms=>delays.push(ms));
  assert.equal(reads,2);
  assert.deepEqual(delays,[4000,12000]);
  await car.readAccess(attempt,()=>car.store.put('lastAccess',{...attempt,id:'two'}));
  assert.equal(reads,2);
  car.changing=true;
  await car.readAccess({id:'two'},()=>{});
  assert.equal(reads,2);
});

function diagnosticFixture(t) {
  const api = setup();
  const {env,objects} = api;
  Object.assign(env,{APP_TOKEN:'operator-only',HOSTED_BETA:'on',LOGIN_DIAGNOSTICS:'on'});
  const get = env.CAR.get;
  env.CAR.get = id => {
    const car = get(id);
    if (id.startsWith('community:code:')) car.makeClient = Car.prototype.makeClient;
    return car;
  };
  const requests = [];
  let reply;
  t.mock.method(globalThis,'fetch',async (url,init) => {
    requests.push({url,headers:init.headers,body:JSON.parse(init.body)});
    return reply();
  });
  const email = 'tester@example.invalid';
  const send = async (web=false) => {
    reply = () => Response.json({success:true,data:{}});
    return (await api.request(email,{web})).data.challenge;
  };
  const verify = (challenge,web=false,code='018-725') => api.call('login/verify',{web,body:{challenge,code}});
  const support = ref => objects.get('community:signin-support:'+ref);
  return {...api,requests,email,send,verify,support,setReply:fn=>{reply=fn;}};
}

test('PK native and web failures expose only a reference, and only the operator can retrieve the safe record',async t=>{
  const {env,send,verify,requests,setReply,support,email,objects} = diagnosticFixture(t);
  const {timingSafeEqual} = await import('node:crypto');
  // Workerd supplies this WebCrypto extension. Keep the stub local to this test.
  Object.defineProperty(crypto.subtle,'timingSafeEqual',{value:(a,b)=>timingSafeEqual(new Uint8Array(a),new Uint8Array(b)),configurable:true});
  t.after(()=>delete crypto.subtle.timingSafeEqual);
  const lookup = (reference,token='operator-only',headers={},path='/v1/support/sign-in') => {
    const body = JSON.stringify({reference});
    return worker.fetch(new Request(origin+path,{method:'POST',body,headers:{
      'Content-Type':'application/json','Content-Length':String(body.length),authorization:'Bearer '+token,...headers,
    }}),env);
  };
  const refs = new Set();
  for (const web of [false,true]) {
    const challenge = await send(web);
    setReply(()=>Response.json({success:false,code:'CAC_1_1_01_099',
      msg:'Verification code 018725 incorrect for '+email+' secret-token',data:{token:'secret-token'}}));
    const {data,status,cookie} = await verify(challenge,web);
    const {reference} = data;
    assert.equal(status,400);
    assert.equal(cookie,null);
    assert.match(reference,/^MD(?:-[A-HJ-NP-Z2-9]{4}){3}$/);
    assert.ok(!refs.has(reference));
    refs.add(reference);
    assert.deepEqual(Object.keys(data).sort(),['error','message','reference']);
    assert.equal(data.error,'rejected');
    assert.ok(data.message.includes(reference));
    assert.doesNotMatch(data.message,/country|018725|tester|secret-token|CAC_/i);
    const [request,verification] = requests.slice(-2);
    assert.equal(request.headers.deviceid,verification.headers.deviceid);
    assert.equal(verification.body.salesCountry,'PK');
    assert.equal(verification.body.authCode,'018725');
    assert.ok([request,verification].every(r=>r.headers.selectcountry==='PK' && r.url.startsWith('https://m.iov.changanauto.sg/appgw/')));
    assert.equal((await lookup(reference,'wrong')).status,401);
    assert.equal((await lookup(reference,'operator-only',{origin})).status,404);
    assert.equal((await lookup(reference,'operator-only',{},'/community/v1/support/sign-in')).status,404);
    assert.equal((await lookup('main')).status,404);
    const response = await lookup(reference);
    assert.equal(response.status,200);
    assert.equal(response.headers.get('cache-control'),'no-store');
    const record = await response.json();
    assert.match(record.minuteUTC,/^\d{4}-\d\d-\d\dT\d\d:\d\dZ$/);
    assert.deepEqual(record,{...region,stage:'verify',minuteUTC:record.minuteUTC,reason:'rejected',
      detail:'invalid_code',httpStatus:200,changanCode:'CAC_1_1_01_099'});
    const {store} = support(reference);
    assert.deepEqual([...store],[['failure',{record,expires:store.alarm/1000}]]);
    assert.ok(Math.abs(store.alarm-Date.now()-48*3600*1000)<2000);
    assert.doesNotMatch(JSON.stringify([...objects.values()].map(c=>[...c.store])),/018725|secret-token/);
    assert.equal(await support(reference).saveSignInFailure({}),false);
    env.LOGIN_DIAGNOSTICS='off';
    assert.equal((await lookup(reference)).status,404);
    env.LOGIN_DIAGNOSTICS='on';
    await support(reference).alarm();
    assert.ok(store.has('failure'));
    store.get('failure').expires=1;
    if (web) await support(reference).alarm();
    assert.equal((await lookup(reference)).status,404);
    assert.equal(store.size,0);
    const pending = objects.get('community:code:'+challenge.split('.')[0]).store;
    assert.equal(pending.get('code').attempts,1);
    pending.delete('code');
  }
  assert.equal(requests.length,4);
  assert.equal(objects.size,3);
});

test('diagnostics keep HTTP errors and filter untrusted codes, malformed replies and failed session creation',async t=>{
  for (const [status,code,reason,kept] of [
    [401,'APP_1_1_02_004','rejected','APP_1_1_02_004'],
    [403,'CAC_1_1_01_099','rejected','CAC_1_1_01_099'],
    [429,'CAC_1_1_01_033','slow_down','CAC_1_1_01_033'],
    [503,'gateway timeout','unavailable',null],
    [200,18725,'rejected',null], [200,'018725','rejected',null],
    [200,'CAC_1_0_18_725','rejected',null], [200,'x@example.invalid','rejected',null],
    [200,'token-contents','rejected',null], [200,'46000','rejected','46000'],
    [200,46000,'rejected',null],
    [200,'incomplete','incomplete','APP_1_1_02_003'], [200,'malformed','unavailable',null],
  ]) {
    const {send,verify,setReply,support,requests} = diagnosticFixture(t);
    const challenge = await send();
    setReply(()=>code==='malformed' ? new Response('018725') : Response.json(code==='incomplete'
      ? {success:true,data:{},code:'APP_1_1_02_003'} : {success:false,code,msg:'018725'},{status}));
    const {data,cookie} = await verify(challenge,false,code===46000?'046000':'018725');
    assert.equal(data.error,reason);
    assert.ok(!cookie && !data.access);
    const record = await support(data.reference).readSignInFailure();
    assert.equal(record.changanCode,kept);
    assert.equal(record.httpStatus,status);
    if (code==='malformed') assert.equal(record.detail,'malformed_response');
    assert.equal(requests.length,2);
    t.mock.restoreAll();
  }
});

test('an unregistered account is identified even before a code is sent',async t=>{
  const {request,email,setReply,support} = diagnosticFixture(t);
  setReply(()=>Response.json({success:false,code:'CAC_1_1_01_024',msg:email}));
  const {data} = await request(email);
  assert.equal(data.error,'account_not_registered');
  assert.equal((await support(data.reference).readSignInFailure()).stage,'request');
  assert.ok(!data.challenge && !data.message.includes(email));
});

test('known Changan verification rejections give specific guidance without exposing the provider response',async t=>{
  for (const [code,reason,word] of [
    ['CAC_1_1_01_024','account_not_registered','selected country and server'],
    ['CAC_1_1_01_053','invalid_code','newest message'],
    ['APP_1_1_07_002','invalid_code','newest message'],
  ]) {
    const {send,verify,setReply,support,requests} = diagnosticFixture(t);
    const challenge = await send();
    setReply(()=>Response.json({success:false,code,msg:'private-email and verification code 018725'}));
    const {data,status,cookie} = await verify(challenge);
    assert.equal(status,400);
    assert.equal(data.error,reason);
    assert.ok(data.message.includes(word) && data.message.includes(data.reference));
    assert.doesNotMatch(data.message,/private-email|018725|CAC_|APP_/);
    assert.ok(!cookie && !data.access);
    const record = await support(data.reference).readSignInFailure();
    assert.equal(record.reason,reason);
    assert.equal(record.changanCode,code);
    assert.equal(requests.length,2);
    t.mock.restoreAll();
  }
});

test('delivery and vehicle lookup failures get distinct references and no grant',async t=>{
  const {request,email,send,verify,setReply,support,env,objects} = diagnosticFixture(t);
  setReply(()=>Response.json({success:false,code:46000,msg:email}));
  const delivery = await request('other@example.invalid');
  const deliveryRecord = await support(delivery.data.reference).readSignInFailure();
  assert.equal(deliveryRecord.stage,'request');
  assert.equal(deliveryRecord.changanCode,'46000');
  assert.ok(!delivery.data.challenge && !delivery.data.message.includes(email));
  const challenge = await send();
  setReply(()=>Response.json({success:true,data:{userId:'tester',token:'secret-token'}}));
  const get = env.CAR.get;
  env.CAR.get = id=>{
    const car=get(id);
    if (id.startsWith('community:owner:')) car.makeClient=()=>({
      getVehicles(){throw new DeepalAPIError('secret-token',{code:'APP_1_1_02_003',statusCode:403});},
    });
    return car;
  };
  const {data,cookie,status}=await verify(challenge,true);
  assert.equal(status,502);
  assert.equal(data.error,'vehicles');
  assert.ok(!cookie && !data.access && !data.message.includes('secret-token'));
  const record=await support(data.reference).readSignInFailure();
  assert.equal(record.stage,'vehicles');
  assert.equal(record.changanCode,'APP_1_1_02_003');
  assert.ok([...objects.values()].every(car=>!car.store.has('grant') && !car.store.has('session')));
  assert.equal((await verify(challenge)).data.error,'expired');
});

test('local failures and successes create no records, and support outages preserve the attempt limit',async t=>{
  const {send,verify,setReply,objects,env,requests}=diagnosticFixture(t);
  assert.equal((await verify('bad')).data.error,'expired');
  const challenge=await send();
  assert.equal((await verify(challenge,false,'abc')).data.error,'invalid_request');
  assert.equal(objects.size,1);
  const get=env.CAR.get;
  env.CAR.get=id=>id.startsWith('community:signin-support:') ?
    {saveSignInFailure(){throw new Error('sensitive');}} : get(id);
  setReply(()=>Response.json({success:false,code:'CAC_1_1_01_099'}));
  for(let i=0;i<6;i++) {
    const {data,status}=await verify(challenge);
    assert.equal(status,400);
    assert.equal(data.error,i===5?'attempts':'rejected');
    assert.ok(!data.reference && !data.access && !data.message.includes('sensitive'));
  }
  assert.equal(requests.length,6);
  env.CAR.get=get;
  [...objects.values()][0].store.delete('code');
  const next = await send();
  setReply(()=>Response.json({success:true,data:{userId:'test',token:'secret-token'}}));
  const success=await verify(next);
  assert.equal(success.status,200);
  assert.ok(success.data.access);
  assert.equal(objects.size,2);
});

test('only a still-usable sign-in challenge can ask the user to wait for a busy operation',async ()=>{
  const {env,request,call,objects}=setup();
  env.LOGIN_DIAGNOSTICS='on';
  const {data:{challenge}}=await request('busy@example.invalid');
  const code=[...objects.values()][0];
  const verify=()=>call('login/verify',{body:{challenge,code:'123456'}});
  code.busy.add('code');
  assert.equal((await verify()).data.error,'busy');
  code.busy.clear();
  const get=env.CAR.get;
  env.CAR.get=id=>{
    const car=get(id);
    if (id.startsWith('community:owner:')) car.changing=true;
    return car;
  };
  const {data}=await verify();
  assert.equal(data.error,'expired');
  assert.match(data.message,/Request a new code/);
  assert.ok(!data.access && !data.reference && !code.store.has('code'));
  assert.equal((await verify()).data.error,'expired');
  assert.equal(objects.size,2);
});

function enableAnalytics(env) {
  const events = [];
  Object.assign(env,{
    LOGIN_ANALYTICS:'on', ANALYTICS_KEY:'test-only-key-'.repeat(4),
    ANALYTICS_STORE:{idFromName:name=>name,get:()=>({
      record:event=>events.push(event),report:days=>({days}),
    })},
  });
  return events;
}

test('analytics use stable pseudonyms across platforms and retry attempts, while keeping rejected challenges anonymous',async () => {
  const {env,request,call,objects} = setup();
  const events = enableAnalytics(env);
  const email = 'Analytics@example.invalid';
  const requested = await request(email);
  const challenge = requested.data.challenge;
  const verify = (code,options={}) => call('login/verify',{body:{challenge,code},...options});
  const android = {web:true,userAgent:'Mozilla/5.0 Android MyDeepalAndroid/5'};
  assert.equal((await verify('000000',android)).status,400);
  assert.equal((await verify('000000',android)).status,400);
  assert.equal((await call('login/verify',{body:{challenge:challenge.split('.')[0]+'.'+'a'.repeat(64),code:'123456'}})).status,400);
  const login = await verify('123456',android);
  assert.equal(login.status,200);
  assert.equal((await call('state',{...android,cookie:login.cookie,view:login.data.state.binding})).status,200);
  assert.equal((await call('state',{...android,cookie:login.cookie,view:login.data.state.binding,userAgent:'Dalvik/2.1.0 (Linux; U; Android 15)'})).status,200);
  assert.equal((await call('state',{web:true,from:'https://wrong.invalid'})).status,401);
  assert.equal((await call('state',{access:'a'.repeat(64)+'.'+'b'.repeat(64)})).status,401);
  assert.equal((await request(email,{web:true,userAgent:'Mozilla/5.0 (iPhone)'})).status,200);

  assert.deepEqual(events.map(e=>[e.platform,e.stage,e.reason]),[
    ['ios','request','success'],['android','verify','rejected'],['android','verify','rejected'],
    ['ios','verify','expired'],['android','verify','success'],
    ['android',undefined,'unavailable'],['android',undefined,'unavailable'],['web','request','success'],
  ]);
  const identity = events[0].identity;
  const account = events[4].account;
  assert.match(identity,/^[a-f0-9]{64}$/);
  assert.match(account,/^[a-f0-9]{64}$/);
  assert.notEqual(identity,challenge.split('.')[0]);
  for (const i of [1,2,4,7]) assert.equal(events[i].identity,identity);
  assert.equal(events[3].identity,'');
  for (const i of [5,6]) assert.equal(events[i].account,account);
  assert.notEqual(account,[...objects.keys()].find(id=>id.startsWith('community:owner:')).split(':').at(-1));
  assert.doesNotMatch(JSON.stringify(events),/analytics@example|123456|000000|private-upstream|challengeKnown|accessToken/i);
  assert.ok(!Object.hasOwn(login.data,'analytics'));
});

test('failure analytics retain sanitized provider categories even without reference diagnostics',async t=>{
  const {env,send,verify,setReply} = diagnosticFixture(t);
  env.LOGIN_DIAGNOSTICS='off';
  const events = enableAnalytics(env);
  const challenge = await send();
  setReply(()=>Response.json({success:false,code:'CAC_1_1_01_024',msg:'private email and verification code 018725'}));
  const {data} = await verify(challenge);
  assert.deepEqual(Object.keys(data).sort(),['error','message']);
  const failure=events[1];
  assert.equal(failure.reason,'account_not_registered');
  assert.equal(failure.stage,'verify');
  assert.equal(failure.country,'PK');
  assert.equal(failure.environment,'release_ase');
  assert.equal(failure.changanCode,'CAC_1_1_01_024');
  assert.equal(failure.httpStatus,200);
  assert.equal(failure.identity,events[0].identity);
  assert.doesNotMatch(JSON.stringify(failure),/private email|018725/);
});

test('analytics account for validation failures and never interrupt a sign-in during a metrics outage',async t=>{
  const {env,request,login,call} = setup();
  const events = enableAnalytics(env);
  await request('bad');
  await request('valid@example.invalid',{body:{email:'valid@example.invalid',region:{country:'PK',environment:'bad'}}});
  await call('login/verify',{body:{challenge:'junk',code:'123456'}});
  assert.deepEqual(events.map(e=>e.reason),['invalid_email','invalid_region','expired']);
  assert.equal(events[0].identity,'');
  assert.equal(events[1].identity,'');
  assert.equal(events[2].identity,'');
  const limit = env.LOGIN_LIMIT;
  env.LOGIN_LIMIT = {limit:async ()=>({success:false})};
  assert.equal((await request('limited@example.invalid')).status,429);
  assert.equal(events.length,3);
  env.LOGIN_LIMIT = limit;
  t.mock.method(console,'warn',()=>{});
  env.ANALYTICS_STORE.get=()=>({record:()=>{throw new Error('storage failure')}});
  assert.equal((await login('outage')).status,200);
  assert.ok(console.warn.mock.callCount()>=2);
  env.LOGIN_ANALYTICS='off';
  assert.equal((await login('disabled')).status,200);
  assert.equal(console.warn.mock.callCount(),2);
});

test('analytics reports require the private token, enabled flags, and a supported date range',async t=>{
  const {env} = setup();
  Object.assign(env,{APP_TOKEN:'operator-only',HOSTED_BETA:'on'});
  enableAnalytics(env);
  const {timingSafeEqual} = await import('node:crypto');
  Object.defineProperty(crypto.subtle,'timingSafeEqual',{value:(a,b)=>timingSafeEqual(new Uint8Array(a),new Uint8Array(b)),configurable:true});
  t.after(()=>delete crypto.subtle.timingSafeEqual);
  const report=(query='',token='operator-only',headers={})=>worker.fetch(new Request(origin+'/v1/analytics'+query,{
    headers:{authorization:'Bearer '+token,...headers},
  }),env);
  assert.equal((await report('','wrong')).status,401);
  assert.equal((await report('', 'operator-only',{origin})).status,404);
  assert.equal((await report('?days=3')).status,400);
  const response = await report('?days=30');
  assert.deepEqual(await response.json(),{days:30});
  assert.equal(response.headers.get('cache-control'),'no-store');
  env.LOGIN_ANALYTICS='off';
  assert.equal((await report()).status,404);
});

test('an unexpected owner RPC failure retains the known email and the same public error',async ()=>{
  const {env,request,call} = setup();
  const events = enableAnalytics(env);
  const get = env.CAR.get;
  env.CAR.get = id=>{
    const car=get(id);
    if (id.startsWith('community:owner:')) car.acceptOwner=()=>{throw new Error('private internal failure')};
    return car;
  };
  const {data:{challenge}} = await request('owner-rpc@example.invalid');
  const result = await call('login/verify',{body:{challenge,code:'123456'}});
  assert.equal(result.status,502);
  assert.deepEqual(result.data,{error:'failed',message:'The sign-in service is unavailable. Wait a minute and try again.'});
  assert.equal(events[1].stage,'vehicles');
  assert.equal(events[1].reason,'unavailable');
  assert.equal(events[1].identity,events[0].identity);
  assert.equal(events[1].country,'PK');
  assert.equal(events[1].account,'');
});

test('a locally started Live Activity receives updates and retries failed delivery', async () => {
  const store = new Store();
  const target = { token: 'existing' };
  store.put('activityToken', target);
  const messages = [];
  const car = {
    store, env: { APNS_KEY: 'test', APNS_KEY_ID: 'test', APNS_TEAM_ID: 'test', APNS_TOPIC: 'test' }, diagnostic() {},
    async push(device, message) {
      assert.equal(device.token, target.token);
      messages.push(message.payload.aps);
      return { ok: messages.length > 1 };
    },
  };
  const state = { updatedAt: 1000, battery: { charging: true, percent: 45 } };
  const poll = now => Car.prototype.updateActivity.call(car, state, {}, {}, now);
  await poll(1000);
  assert.equal(store.get('activity'), undefined);
  await poll(1120);
  await poll(1240);
  assert.deepEqual(messages.map(m => m.event), ['update', 'update']);
  assert.deepEqual(store.get('activityToken'), target);
  assert.equal(store.get('activity').phase, 'charging');
});

test('a push start waits for registration and retries a transient failure', async () => {
  const store = new Store();
  let calls = 0;
  const car = {
    store, env: { APNS_KEY: 'test', APNS_KEY_ID: 'test', APNS_TEAM_ID: 'test', APNS_TOPIC: 'test' }, diagnostic() {},
    async push() { return { ok: ++calls === 2 }; },
  };
  const state = { updatedAt: 1000, battery: { charging: true, percent: 45 } };
  const poll = now => Car.prototype.updateActivity.call(car, state, {}, {}, now);
  await poll(1000);
  assert.equal(store.get('activity'), undefined);
  store.put('devices', { phone: { liveActivityStartToken: 'start' } });
  await poll(1120);
  assert.equal(store.get('activity'), undefined);
  await poll(1240);
  await poll(1360);
  assert.equal(calls, 2);
  assert.equal(store.get('activity').phase, 'charging');
});

async function chargingPhones(...tokens) {
  const store = new Store();
  const events = [];
  const car = {
    store, env: { APNS_KEY: 'test', APNS_KEY_ID: 'test', APNS_TEAM_ID: 'test', APNS_TOPIC: 'test' }, diagnostic() {},
    async push(device, message) {
      events.push([device.token, message.payload.aps.event]);
      return { ok: true };
    },
  };
  for (const token of tokens) {
    await Car.prototype.registerDevice.call(car, { token, liveActivityStartToken: 'start-' + token });
  }
  const poll = (updatedAt, charging) => Car.prototype.updateActivity.call(car,
    { updatedAt, battery: { charging, plugged: charging, percent: 45 } }, {}, {}, updatedAt);
  const register = (deviceToken, token) => Car.prototype.setLiveActivity.call(car, { deviceToken, token });
  return { store, events, poll, register, car };
}

test('unplugging before token registration still delivers the end when the token arrives', async () => {
  const phone = 'a'.repeat(64);
  const token = 'b'.repeat(64);
  const { events, store, poll, register } = await chargingPhones(phone);
  await poll(1000, true);
  await poll(1120, false);
  await poll(1240, false);
  await register(phone, token);
  await poll(1360, false);
  assert.deepEqual(events, [['start-' + phone, 'start'], [token, 'end']]);
  assert.equal(store.get('activityToken'), undefined);
  assert.equal(store.get('activity'), undefined);
});

test('an undelivered end cannot block another charge or linger indefinitely', async () => {
  const { events, store, poll } = await chargingPhones('a'.repeat(64));
  await poll(1000, true);
  await poll(1120, false);
  await poll(1240, true);
  assert.deepEqual(events.map(e => e[1]), ['start', 'start']);
  await poll(1360, false);
  await poll(3160, false);
  assert.equal(store.get('activity'), undefined);
});

test('self-hosted phones start and update independently', async () => {
  const first = 'a'.repeat(64), second = 'b'.repeat(64);
  const one = 'c'.repeat(64), two = 'd'.repeat(64);
  const { events, register, poll } = await chargingPhones(first, second);
  await register(second, two);
  await poll(1000, true);
  await register(first, one);
  await poll(1900, true);
  await poll(2020, false);
  assert.deepEqual(events, [['start-' + first, 'start'], [two, 'update'],
    [one, 'update'], [two, 'update'], [one, 'end'], [two, 'end']]);
});

test('retiring one device keeps another phone’s activity token attached', async () => {
  const a = 'a'.repeat(64), b = 'b'.repeat(64), update = 'e'.repeat(64);
  const { store, register, poll, events } = await chargingPhones(a, b);
  await register(b, update);
  const phones = store.get('devices');
  delete phones[a];
  store.put('devices', phones);
  await poll(1000, true);
  assert.deepEqual(events, [[update, 'update']]);
});

test('a phone cannot replace another activity while waiting for device registration', async () => {
  const a = 'a'.repeat(64), b = 'b'.repeat(64), update = 'c'.repeat(64);
  const { register, store } = await chargingPhones(a, b);
  await register(a, update);
  assert.equal((await register(undefined, 'd'.repeat(64))).error, 'unknown_device');
  assert.equal(store.get('activityToken').token, update);
});

test('a dismissed activity stays closed until the next charge', async () => {
  const a = 'a'.repeat(64);
  const { register, car, poll, events } = await chargingPhones(a);
  await poll(1000, true);
  await register(a, 'b'.repeat(64));
  const push = car.push;
  car.push = async () => ({ ok: false, gone: true });
  await poll(1900, true);
  car.push = push;
  await poll(2000, true);
  assert.equal(events.length, 1);
  await poll(2100, false);
  await poll(2200, true);
  assert.equal(events.length, 2);
});

test('a replacement phone starts its own activity after APNs retires the original', async () => {
  const a = 'a'.repeat(64), b = 'b'.repeat(64);
  const { car, poll, events } = await chargingPhones(a);
  await poll(1000, true);
  const push = car.push;
  car.push = async () => ({ gone: true });
  car.append = async () => {};
  await Car.prototype.notify.call(car, { id: 'test' });
  car.push = push;
  await Car.prototype.registerDevice.call(car, { token: b, liveActivityStartToken: 'second' });
  await poll(1200, true);
  assert.deepEqual(events, [['start-' + a, 'start'], ['second', 'start']]);
});

import { live as liveFixture, rest as restFixture } from './fixtures.mjs';
import { DeepalAPIError, DeepalCommandAuthError, DeepalCommandSigningError, DeepalCommandNotReady, DeepalConnectionError } from '../src/deepal/errors.js';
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
        const car = new Car({storage:new Store(), id, waitUntil() {}},env);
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
async function savedControl() {
  const fixture = await controlFixture();
  const {ticket,confirm,device,safe,car} = fixture;
  const setup = await ticket('setup');
  assert.equal((await confirm(device.confirm(setup.challenge,'setup',safe))).ok,true);
  delete car.performCommand;
  car.store.put('state',{updatedAt:Math.floor(Date.now()/1000)});
  car.wake=async()=>assert.fail('unexpected wake');
  car.deepal.waitForCommand=async()=>({status:'success'});
  return fixture;
}

test('saved authorization refusal offers one fresh PIN challenge for the identical action, never a replay',async()=>{
  for (const [action,method,value] of [['lock','setLocked',true],['unlock','setLocked',false],
      ['openWindows','setWindows',true],['closeWindows','setWindows',false],
      ['openTrunk','setTrunk',true],['closeTrunk','setTrunk',false]]) {
    const {car,ticket,confirm,device,safe,a,call}=await savedControl();
    const grant=action.startsWith('open') ? {...a,android:true} : a;
    const code=value?'073':'074';
    let sends=0;
    car.deepal[method]=async (_,direction,auth)=>{
      assert.equal(direction,value);
      await auth.beforeSend();
      if (++sends===1) throw new DeepalCommandAuthError('private-vendor-detail',{code:'HW_1_1_01_'+code});
      return 'test';
    };
    const first=await ticket(action,device,grant);
    assert.equal(first.needsPin,false);
    const old=device.confirm(first.challenge,action);
    const response=await confirm(old,grant);
    assert.equal(response.error,'pin_required');
    const next=response.renewal;
    assert.equal(next.needsPin,true);
    assert.notEqual(next.challenge,first.challenge);
    assert.notEqual(next.requestId,first.requestId);
    assert.equal(car.store.has('controlKey'),false);
    assert.equal((await confirm(old,grant)).error,'expired');
    const state=(await call('state',a)).data;
    assert.ok(state.supportReport.includes('saved authorization declined ('+code+')'));
    assert.ok(!JSON.stringify(state).includes(next.challenge));
    assert.doesNotMatch(JSON.stringify([state.supportReport,response]),/private-vendor-detail|secret-rc/);
    assert.equal(sends,1);
    const proof=device.confirm(next.challenge,action,safe);
    assert.equal((await confirm(proof,grant)).ok,true);
    assert.equal((await confirm(proof,grant)).error,'expired');
    assert.equal(car.store.get('lastAccess').id,next.requestId);
    assert.equal(sends,2);
  }
});

test('an authorization expiring during approval requires new proof, never accepting a direction or key change',async()=>{
  for (const bad of ['direction','device','no PIN','late']) {
    const {car,device,ticket,safe,confirm}=await savedControl();
    const first=await ticket();
    car.store.get('controlKey').expires=1;
    const {renewal}=await confirm(device.confirm(first.challenge,'unlock'));
    assert.ok(renewal.needsPin);
    if (bad==='late') car.store.get('controlRequest').until=1;
    const proof=(bad==='device'?phone():device).confirm(renewal.challenge,bad==='direction'?'lock':'unlock',bad==='no PIN'?'':safe);
    assert.equal((await confirm(proof)).error,bad==='late'?'expired':'invalid_request');
    assert.equal(car.store.get('lastAccess'),null);
    assert.equal(car.store.has('controlKey'),false);
  }
});

test('signing, ambiguous replies, failed checks and a fresh refusal cannot request another PIN automatically',async()=>{
  const denied=new DeepalCommandAuthError('private detail',{code:'HW_1_1_01_073'});
  for (const [caseName,err,error,label] of [
    ['missing',new DeepalCommandNotReady(),'control_signing','signing key missing'],
    ['signing',new DeepalCommandSigningError('private detail',{code:'COMMON_1_1_01_001'}),'control_signing','command signing rejected'],
    ['serial',new DeepalCommandSigningError(),'control_signing','command signing failed'],
    ['network',new DeepalConnectionError(),'failed','connection error'],
    ['timeout',new DeepalCommandAuthError('',{code:'HW_1_1_01_073',statusCode:408}),'failed','connection error'],
    ['gateway',new DeepalCommandAuthError('',{code:'HW_1_1_01_074',statusCode:503}),'failed','connection error'],
    ['lookup',denied,'failed','Result check · authorization required'],
    ['fresh',denied,'control_refused','new authorization declined (073)'],
    ['pin',new DeepalAPIError(),'pin_required','PIN verification declined'],
    ['pinTimeout',new DeepalAPIError('',{statusCode:408}),'unavailable','Preparation · failed'],
    ['pinGateway',new DeepalAPIError('',{statusCode:502}),'unavailable','Preparation · failed'],
  ]) {
    const {car,ticket,confirm,device,safe,call,a}=await savedControl();
    const checkingPIN=caseName.startsWith('pin');
    const entered=caseName==='fresh'||checkingPIN;
    if (entered) car.store.delete('controlKey');
    let sends=0;
    car.deepal.setLocked=async()=>{ sends++; if (caseName==='lookup') return 'test'; throw err; };
    car.deepal.waitForCommand=async()=>{throw err};
    if (checkingPIN) car.deepal.exchangeControlCode=async()=>{ throw err };
    const t=await ticket();
    const response=await confirm(device.confirm(t.challenge,'unlock',entered?safe:''));
    assert.deepEqual(response,{ok:false,error});
    assert.equal(sends,checkingPIN?0:1);
    assert.equal(car.store.has('controlRequest'),false);
    assert.equal(car.store.has('controlKey'),!entered);
    assert.ok((await call('state',a)).data.supportReport.includes(label),caseName);
  }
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

test('window verification follows a late report, stops on target and ignores stale or incomplete readings',async ()=>{
  const {car}=await controlFixture();
  const now=Math.floor(Date.now()/1000);
  const attempt={id:'windows',action:'closeWindows',after:now-20};
  car.store.put('lastAccess',attempt);
  car.wake=()=>assert.fail('wake');
  car.performCommand=()=>assert.fail('retry');
  const check=async (changes={},at=now-1)=>{
    const delays=[];
    const closed={frontLeft:false,frontRight:false,rearLeft:false,rearRight:false};
    car.poll=async ()=>car.store.put('state',{polledAt:now,updatedAt:now,accessReportedAt:at,
      openings:{windows:closed,windowsUncertain:false,...changes}});
    await car.readAccess(attempt,ms=>delays.push(ms));
    return delays;
  };
  assert.deepEqual(await check(),[4000]);
  for (const changes of [{windowsUncertain:true},{windowsConflict:true},{windows:{frontLeft:false}},
    {windows:{frontLeft:false,frontRight:false,rearLeft:true,rearRight:false}}]) {
    assert.deepEqual(await check(changes),[4000,12000,30000]);
  }
  assert.deepEqual(await check({},attempt.after),[4000,12000,30000]);
  attempt.action='openWindows';
  const opened={frontLeft:true,frontRight:true,rearLeft:true,rearRight:true};
  assert.deepEqual(await check({windows:opened}),[4000]);
  assert.deepEqual(await check(),[4000,12000,30000]);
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

test('Pakistan SMS uses the Singapore gateway and the same destination and device at verification',async t=>{
  const {call,requests,setReply,verify} = diagnosticFixture(t);
  setReply(()=>Response.json({success:true,data:'SUC'}));
  const {data:{challenge}} = await call('login/request',{body:{phone:'+92 300 1234567',region}});
  assert.ok(challenge);
  setReply(()=>Response.json({success:false,code:'CAC_1_1_01_053'}));
  assert.equal((await verify(challenge)).data.error,'invalid_code');
  assert.equal(requests.length,2);
  const [send,check] = requests;
  assert.equal(send.url,'https://m.iov.changanauto.sg/appgw/intl-app-auth/api/login/send-auth-code');
  assert.equal(check.url,'https://m.iov.changanauto.sg/appgw/intl-app-auth/api/login/login-by-mobile-code');
  assert.deepEqual(Object.keys(send.body).sort(),['countryCode','mobile']);
  assert.ok(send.headers.deviceid);
  assert.equal(check.headers.deviceid,send.headers.deviceid);
  assert.equal(check.body.salesCountry,'PK');
  for (const {headers,body} of requests) {
    assert.equal(headers.selectcountry,'PK');
    assert.equal(headers.appid,'ca');
    assert.equal(headers.authorization,undefined);
    assert.equal(body.countryCode,'92');
    assert.ok(body.mobile && !body.mobile.includes('3001234567'));
  }
});

test('a declined SMS request gives a linked-email option without exposing details or retrying',async t=>{
  const {call,requests,setReply,support} = diagnosticFixture(t);
  const code = 'CAC_1_1_01_036';
  setReply(()=>Response.json({success:false,code,msg:'private 3001234567'}));
  const send = phone => call('login/request',{body:{phone,region}});
  const {status,data} = await send('3001234567');
  assert.equal(status,400);
  assert.equal(data.error,'rejected');
  assert.match(data.message,/SMS.*Email/);
  assert.ok(data.reference && data.message.includes(data.reference));
  assert.ok(!data.challenge);
  const record = await support(data.reference).readSignInFailure();
  assert.equal(record.stage,'request');
  assert.equal(record.changanCode,code);
  assert.equal(record.reason,'rejected');
  assert.doesNotMatch(JSON.stringify([data,record]),/private|3001234567/);
  assert.equal((await send('03001234567')).status,429);
  assert.equal(requests.length,1);
});

test('opaque send failures retain only recognized hints, without guessing from the vendor code',async t=>{
  const {call,setReply,support} = diagnosticFixture(t);
  for (const [index,[hint,expected]] of [
    ['Request denied',null],
    ['Captcha required','captcha_mentioned'],
    ['Too many requests','limit_mentioned'],
    ['Invalid mobile number','phone_format_mentioned'],
  ].entries()) {
    const phone = '300123456'+index;
    setReply(()=>Response.json({success:false,code:'CAC_1_1_01_036',msg:hint+' private '+phone}));
    const {data} = await call('login/request',{body:{phone,region}});
    const record = await support(data.reference).readSignInFailure();
    assert.equal(record.detail,expected);
    assert.equal(record.reason,'rejected');
    assert.doesNotMatch(JSON.stringify([data,record]),/private|300123456|captcha required/i);
  }
});

test('Changan send limits in a response body tell users to wait for SMS and email',async t=>{
  for (const [status,code] of [[200,'CAC_1_1_01_051'],[403,'CAC_1_1_01_051'],[403,'CAC_1_1_01_033']]) {
    const {call,request,email,setReply,support,requests} = diagnosticFixture(t);
    setReply(()=>Response.json({success:false,code,msg:'private'},{status}));
    for (const result of [await call('login/request',{body:{phone:'03001234567',region}}),await request(email)]) {
      assert.equal(result.status,429);
      assert.equal(result.data.error,'slow_down');
      assert.match(result.data.message,/Wait/);
      assert.doesNotMatch(result.data.message,/private|CAC_|registered/);
      assert.ok(!result.data.challenge);
      const record = await support(result.data.reference).readSignInFailure();
      assert.equal(record.changanCode,code);
      assert.equal(record.reason,'limited');
    }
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

test('visible state rechecks stale reports once per car without waking, even on failure', async () => {
  const {call,login,owner} = setup();
  const a = await login('visible');
  const car = owner(a);
  let count = 0;
  car.poll = async () => { count++; throw new Error('offline'); };
  const route = 'state?foreground=1';
  await call('state',a);
  assert.equal((await call(route)).status,401);
  car.store.put('state',{polledAt:Math.floor(Date.now()/1000)});
  await call(route,a);
  car.store.put('state',{polledAt:1});
  car.busy.add('battery');
  await call(route,a);
  car.busy.clear();
  assert.equal(count,0);
  await Promise.all([call(route,a),call(route,a)]);
  assert.equal((await call(route,a)).data.polledAt,1);
  assert.equal(count,1);
  car.store.put('foregroundCheckAt',1);
  await call(route,a);
  assert.equal(count,2);
});


async function refreshFixture() {
  const { call, login, owner } = setup();
  const auth = await login('refresh');
  const car = owner(auth);
  delete car.poll;
  car.store.delete('state');
  car.functions = async () => null;
  car.store.put('vehicle', { carId:'fixture', protocolType:'MQTT' });
  car.notify = async () => {};
  car.updateActivity = async () => {};
  const at = Math.floor(Date.now()/1000) - 2;
  const sample = (lastUpdated, socPercent) => ({...liveFixture(), lastUpdated, accessTime:lastUpdated, socPercent});
  const old = sample(at - 5*3600, 48);
  const recent = sample(at, 52);
  const client = {
    wakeAndWaitForReport: async () => recent,
    getMqttCondition: async () => old,
    getRestCondition: async () => ({...restFixture(),lastUpdated:old.lastUpdated - 10}),
  };
  car.client = async () => client;
  await car.poll();
  assert.equal(car.store.get('state')?.updatedAt,old.lastUpdated,JSON.stringify(car.store.get('meta')));
  const refresh = async () => (await call('command', {...auth,body:{type:'refresh'}})).data;
  return {car, client, old, recent, refresh};
}

test('a cached lock expires on read, without changing alert memory or suppressing a fresh unlock', async () => {
  const {car,old,recent} = await refreshFixture();
  const saved = car.store.get('state');
  const memory = structuredClone(car.store.get('memory'));
  for (const locked of [true,false]) {
    car.store.put('state',{...saved,locked,accessReportedAt:old.lastUpdated});
    assert.equal((await car.getState()).locked,null);
    assert.equal(car.store.get('state').locked,locked);
    const at = recent.lastUpdated;
    car.store.put('state',{...saved,locked,accessReportedAt:at,updatedAt:at});
    assert.equal((await car.getState()).locked,locked);
    for (const accessReportedAt of [null,undefined,at-900,at+60]) {
      car.store.put('state',{...saved,locked,accessReportedAt,updatedAt:at});
      assert.equal((await car.getState()).locked,null);
    }
  }
  assert.deepEqual(car.store.get('memory'),memory);
});

test('support text separates stale sources and climate errors without waking or exposing account data', async () => {
  const {car,client,old} = await refreshFixture();
  const secret = 'private-upstream';
  const now = Math.floor(Date.now()/1000);
  car.store.put('lastClimate',{id:secret,failed:true,at:now,failure:'network'});
  await car.poll();
  const before = await car.getState();
  assert.match(before.supportReport,/Vehicle report · 30\d min ago/);
  assert.match(before.supportReport,/Live same timestamp · Cloud older/);
  assert.match(before.supportReport,/Last climate request · network error \(-1\)/);
  client.getMqttCondition = async () => { throw new Error(secret); };
  client.getRestCondition = async () => ({lastUpdated:old.lastUpdated});
  await car.poll();
  client.getRestCondition = async () => { throw new Error(secret); };
  await car.poll();
  const saved = structuredClone(car.store.get('meta'));
  const {supportReport} = await car.getState();
  assert.match(supportReport,/Live failed · Cloud failed · Check failed/);
  assert.match(supportReport,/Live failed · Cloud same timestamp/);
  assert.equal(supportReport.match(/Live /g).length,3);
  assert.doesNotMatch(supportReport,/private-upstream|fixture|plate|@|socPercent|locked|code|carId/);
  assert.doesNotMatch(JSON.stringify(saved.recentChecks),/private-upstream|fixture/);
  assert.deepEqual(car.store.get('meta'),saved);
  car.store.put('meta',{...saved,session:'expired'});
  assert.equal((await car.getState()).supportReport,undefined);
});

test('poll diagnostics distinguish provider repeats, live failures and invalid reports', async () => {
  const {car,client,old,recent} = await refreshFixture();
  const health = async () => (await car.getState(true)).readingHealth;
  assert.equal((await health()).age,'5hPlus');
  await car.poll();
  assert.equal((await health()).reason,'repeatedReport');
  client.getMqttCondition = async () => { throw new Error('private-upstream'); };
  await car.poll();
  assert.equal((await health()).reason,'liveReadFailed');
  client.getMqttCondition = async () => ({...recent,raw:{timeEstimated:true}});
  await car.poll();
  assert.equal((await health()).reason,'invalidTime');
  client.getMqttCondition = async () => ({...old,lastUpdated:old.lastUpdated-1});
  await car.poll();
  assert.equal((await health()).reason,'olderPacket');
  client.getMqttCondition = async () => recent;
  await car.poll();
  assert.equal((await health()).age,'fresh');
  assert.equal((await health()).reason,'current');
});

test('verified state reads count only age and fixed outcomes, including failed and overdue checks', async () => {
  const {env,login,owner,call} = setup();
  const grant = await login('telemetry');
  const car = owner(grant);
  const events = enableAnalytics(env);
  const now = Math.floor(Date.now()/1000);
  const updatedAt = now - 18001;
  car.store.put('state',{updatedAt,accessReportedAt:updatedAt,polledAt:now,locked:false});
  for (const [meta,reason] of [
    [{pollResult:'repeatedReport'},'repeatedReport'],
    [{pollResult:'private-upstream'},'unknown'],
    [{checkedAt:now-1201},'pollOverdue'],
    [{session:'expired'},'sessionExpired'],
  ]) {
    car.store.put('meta',{session:'ok',...meta,lastError:'private-upstream'});
    const {data,status} = await call('state',grant);
    assert.equal(status,200);
    assert.equal(data.updatedAt,updatedAt);
    assert.equal(data.locked,null);
    assert.equal(data.readingHealth,undefined);
    if (meta.session === 'expired') assert.equal(data.supportReport,undefined);
    else assert.match(data.supportReport,/Vehicle report · 30\d min ago/);
    const {seen,...reading} = events.at(-1).reading;
    assert.ok(Number.isSafeInteger(seen));
    assert.deepEqual(reading,{age:'5hPlus',reason,stale:true});
  }
  assert.doesNotMatch(JSON.stringify(events),/private-upstream|locked|updatedAt|accessReportedAt|supportReport|recentChecks/);
  assert.equal(events.length,4);
});

test('manual refresh keeps the wake report even if the next passive read only gets frozen REST', async () => {
  const {car,client,recent,refresh} = await refreshFixture();
  let reads = 0, wakes = 0;
  client.wakeAndWaitForReport = async () => { wakes++; return recent; };
  client.getMqttCondition = async () => { reads++; throw new Error('offline'); };
  const reply = await refresh();
  assert.equal(reply.message, 'New report received.');
  assert.equal(reply.state.updatedAt,recent.lastUpdated);
  assert.equal(reply.state.battery.percent,52);
  assert.equal(reads,0);
  const before = structuredClone(car.store.get('history'));
  const retry = await refresh();
  assert.deepEqual(car.store.get('history'),before);
  assert.equal(retry.result,'cooldown');
  assert.equal(wakes,1);
  assert.equal(reads,1);
  assert.equal(retry.state.updatedAt,recent.lastUpdated);
  assert.equal(retry.state.battery.percent,52);
  assert.equal(retry.state.accessReportedAt,null);
  assert.equal(retry.state.locked,null);
  assert.equal((await car.getState()).awake,false);
});

test('a wake with no new timestamp cannot turn an old report into a new one', async () => {
  const {client,old,recent,refresh} = await refreshFixture();
  client.wakeAndWaitForReport = async () => ({...recent,raw:{timeEstimated:true}});
  const reply = await refresh();
  assert.equal(reply.state.updatedAt,old.lastUpdated);
  assert.match(reply.message,/No newer report/);
});

test('slow wake returns pending and saves the report for the next dashboard read', async t => {
  const {car,client,recent,refresh} = await refreshFixture();
  t.mock.timers.enable({apis:['setTimeout']});
  const gate = Promise.withResolvers();
  client.wakeAndWaitForReport = (id, previous, timeout) => timeout >= 30000 ? gate.promise : null;
  const reply = car.command({type:'refresh'});
  await new Promise(resolve => setImmediate(resolve));
  t.mock.timers.tick(12000);
  assert.equal((await reply).result,'pending');
  t.mock.timers.tick(18000);
  gate.resolve(recent);
  await Promise.all(car.tasks);
  assert.equal((await car.getState()).updatedAt,recent.lastUpdated);
});

test('a passive reading in flight cannot lose or roll back a manual report', async () => {
  for (const offset of [-1, 1]) {
    const {car,client,recent,refresh} = await refreshFixture();
    const gate = Promise.withResolvers();
    client.getMqttCondition = () => gate.promise;
    const before = car.poll();
    const manual = refresh();
    await new Promise(resolve => setImmediate(resolve));
    gate.resolve({...recent,lastUpdated:recent.lastUpdated + offset});
    await before;
    assert.equal((await manual).state.updatedAt,recent.lastUpdated + Math.max(0,offset));
  }
});

test('a passive read during a wake save waits for its own vehicle report', async () => {
  const {car,client,recent,refresh} = await refreshFixture();
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  car.updateActivity = () => { entered.resolve(); return gate.promise; };
  let reads = 0;
  client.getMqttCondition = async () => {
    reads++;
    return {...recent,lastUpdated:recent.lastUpdated + 1};
  };
  const manual = refresh();
  await entered.promise;
  const passive = car.poll();
  gate.resolve();
  await manual;
  assert.equal((await passive).lastUpdated, recent.lastUpdated + 1);
  assert.equal(reads, 1);
});

test('passive reads reject partial packets with a local clock and delayed older data', async () => {
  const {car,client,old,recent} = await refreshFixture();
  for (const sample of [{...recent,raw:{timeEstimated:true}}, {...old,lastUpdated:old.lastUpdated-10}]) {
    client.getMqttCondition = async () => sample;
    assert.equal(await car.poll(),null);
    const state = await car.getState();
    assert.equal(state.updatedAt,old.lastUpdated);
    assert.equal(state.battery.percent,48);
    assert.equal(state.awake,false);
    assert.equal(state.accessReportedAt,null);
  }
});

test('a small clock offset does not discard the wake reply or confirm access', async () => {
  const {client,recent,refresh} = await refreshFixture();
  const at = Math.floor(Date.now()/1000) + 5;
  client.wakeAndWaitForReport = async () => ({...recent,lastUpdated:at,accessTime:at});
  client.getMqttCondition = async () => { throw new Error('offline'); };
  client.getRestCondition = async () => { throw new Error('unavailable'); };
  const reply = await refresh();
  assert.equal(reply.state.updatedAt,at);
  assert.equal(reply.state.battery.percent,52);
  assert.equal(reply.state.accessReportedAt,null);
});

test('remote control support distinguishes request, result lookup and provider reply without retrying', async () => {
  const {call,login,owner} = setup();
  const account = await login('driver');
  const car = owner(account);
  const sent = [];
  car.store.put('state',{updatedAt:Math.floor(Date.now()/1000)});
  car.wake = async () => assert.fail('unexpected wake');
  const authorization = {rcToken:'private-upstream'};
  car.deepal.flashHonk = async () => {
    sent.push('flash');
    throw new DeepalAPIError('private-upstream',{code:'private-upstream'});
  };
  car.deepal.setLocked = async () => { sent.push('lock'); return 'door'; };
  car.deepal.setWindows = async () => { sent.push('windows'); return 'glass'; };
  car.deepal.setTrunk = async () => { sent.push('trunk'); return 'boot'; };
  car.deepal.waitForCommand = async (_,id) => {
    if (id === 'door') throw new DeepalAPIError('private-upstream');
    if (id === 'boot') return {status:'success'};
    return {status:'failed',raw:{resultCode:-1,vin:'private-upstream'},message:'private-upstream'};
  };
  const run = type => car.performCommand({type},undefined,null,authorization);
  assert.equal((await call('command',{...account,body:{type:'flash'}})).data.ok,false);
  assert.equal((await run('lock')).ok,false);
  assert.equal((await run('windows')).ok,false);
  assert.equal((await run('trunk')).ok,true);
  const report = (await call('state',account)).data.supportReport;
  assert.match(report,/Flash · Request · API error/);
  assert.match(report,/Doors · Result check · API error/);
  assert.match(report,/Windows · Provider reply · network error \(-1\)/);
  assert.match(report,/Boot · Provider reply · acknowledged/);
  assert.deepEqual(sent,['flash','lock','windows','trunk']);
  assert.doesNotMatch(JSON.stringify(car.store.get('controlChecks')),/private-upstream|door|glass|vin/);
  assert.doesNotMatch((await login('driver')).data.state.supportReport,/Provider reply/);
});

test('optional control checks are bounded, expire from reports and cannot break a command',async () => {
  const {login,owner} = setup();
  const car = owner(await login('driver'));
  const {recordControl,controlOutcome} = await import('../src/support-report.mjs');
  const now = Math.floor(Date.now()/1000);
  for (const type of ['horn','flash','windows','trunk','lock','private-upstream']) {
    await recordControl(car.store,type,'reply','refused',now);
  }
  assert.deepEqual(car.store.get('controlChecks').map(c=>c.type),['lock','trunk','windows','flash','horn']);
  await recordControl(car.store,'lock','reply','private-upstream',now);
  assert.equal(car.store.get('controlChecks')[0].outcome,'refused');
  assert.equal(controlOutcome({status:'pending'}),'timedOut');
  assert.equal(controlOutcome({status:'already_done'}),'already');
  car.store.put('controlChecks',car.store.get('controlChecks').map(check=>({...check,at:now-86400})));
  assert.doesNotMatch((await car.getState()).supportReport,/Provider reply/);
  car.store.transaction = async () => { throw Error('storage fault'); };
  car.deepal.setTrunk = async () => 'fixture';
  car.deepal.waitForCommand = async () => ({status:'success'});
  car.store.put('state',{updatedAt:now});
  const reply = await car.performCommand({type:'trunk'},undefined,null,{rcToken:'fixture'});
  assert.equal(reply.ok,true);
});

test('support distinguishes a fresh access report from a provider reply without revealing position',async () => {
  const {login,owner} = setup();
  const car = owner(await login('driver'));
  const now = Math.floor(Date.now()/1000);
  car.store.put('lastAccess',{id:'private-upstream',action:'unlock',after:now-20});
  car.store.put('state',{updatedAt:now,polledAt:now,accessReportedAt:now-20,locked:false});
  assert.match((await car.getState()).supportReport,/waiting for newer reading/);
  car.store.put('state',{updatedAt:now,polledAt:now,accessReportedAt:now-10,locked:false});
  const report = (await car.getState()).supportReport;
  assert.match(report,/newer reading received/);
  assert.doesNotMatch(report,/private-upstream|unlock|locked/);
  car.store.put('lastAccess',{id:'private-upstream',action:'unlock',after:now-130});
  assert.doesNotMatch((await car.getState()).supportReport,/Latest access/);
});

test('sign out drains a delayed control reply before deleting reports',async t => {
  const {login,owner,call} = setup();
  const account = await login('driver');
  const car = owner(account);
  car.store.put('state',{updatedAt:Math.floor(Date.now()/1000)});
  const delayed = Promise.withResolvers();
  const started = Promise.withResolvers();
  car.deepal.setTrunk = async () => 'fixture';
  car.deepal.waitForCommand = async () => { started.resolve(); return delayed.promise; };
  const result = await car.performCommand({type:'trunk',waitSeconds:0},undefined,null,{rcToken:'fixture'});
  assert.equal(result.result,'pending');
  await started.promise;
  const logout = call('logout',{...account,body:{}});
  await t.waitFor(() => assert.equal(car.changing,true));
  delayed.resolve({status:'success'});
  assert.equal((await logout).data.ok,true);
  assert.equal(car.store.has('controlChecks'),false);
  assert.doesNotMatch((await login('driver')).data.state.supportReport,/Provider reply/);
});

test('newer cloud data beats a repeated live report without inventing live access or drive evidence', async () => {
  const {car,client,recent,old} = await refreshFixture();
  const cloud = {...restFixture(),lastUpdated:recent.lastUpdated,socPercent:53,accessTime:recent.lastUpdated};
  client.getRestCondition = async () => cloud;
  client.wakeAndWaitForReport = async () => assert.fail('passive checks must not wake the car');
  await car.poll();
  const state = await car.getState(true);
  assert.equal(state.updatedAt,recent.lastUpdated);
  assert.equal(state.battery.percent,53);
  assert.equal(state.awake,false);
  assert.equal(state.locked,null);
  assert.equal(state.accessReportedAt,null);
  assert.equal(state.openings.windows,null);
  assert.equal(state.openings.trunk,null);
  assert.equal(state.readingHealth.age,'fresh');
  assert.match(state.supportReport,/Live same timestamp · Cloud newer/);
  assert.equal(car.store.get('meta').pollResult,'restReport');
  assert.equal(car.store.get('meta').lastDriveSample,null);
  // A late poll must not undo the advance. A tie should restore live detail.
  client.getRestCondition = async () => ({...cloud,lastUpdated:old.lastUpdated});
  await car.poll();
  assert.equal((await car.getState()).battery.percent,53);
  client.getRestCondition = async () => cloud;
  client.getMqttCondition = async () => recent;
  await car.poll();
  const live = await car.getState();
  assert.equal(live.battery.percent,52);
  assert.equal(live.awake,true);
  assert.equal(live.locked,true);
});

test('near-simultaneous cloud and live readings retain live access and a consistent drive sample',async()=>{
  const {car,client,recent}=await refreshFixture();
  const at=recent.lastUpdated-20;
  const packet={...recent,lastUpdated:at,accessTime:at,raw:{...recent.raw,timeEstimated:false,invalidDriveGauges:false}};
  client.getMqttCondition=async()=>packet;
  client.getRestCondition=async()=>({...restFixture(),lastUpdated:at+20,socPercent:53,locked:false});
  await car.poll();
  const state=await car.getState();
  assert.equal(state.updatedAt,at+20);
  assert.equal(state.battery.percent,53);
  assert.equal(state.accessReportedAt,at);
  assert.equal(state.locked,true);
  assert.equal(state.awake,true);
  const reading=car.store.get('history').at(-1);
  assert.equal(reading.driveReportedAt,at);
  assert.equal(reading.percent,52);
  assert.equal(reading.fuelPercent,67);
  const count=car.store.get('history').length;
  await car.poll();
  assert.equal((await car.getState()).locked,true);
  assert.equal(car.store.get('meta').pollResult,'repeatedReport');
  assert.equal(car.store.get('history').length,count);
  client.getMqttCondition=async()=>({...packet,lastUpdated:at+10,accessTime:at+10,locked:false});
  client.getRestCondition=async()=>null;
  await car.poll();
  const next=await car.getState();
  assert.equal(next.updatedAt,at+20);
  assert.equal(next.battery.percent,53);
  assert.equal(next.accessReportedAt,at+10);
  assert.equal(next.locked,false);
  assert.equal(car.store.get('meta').pollResult,'liveReport');
  assert.match(next.supportReport,/Live newer · Cloud no report/);
});

test('a cloud-only timestamp does not suppress the first live gauges or mislabel later repeats',async t=>{
  const {car,client,recent}=await refreshFixture();
  const at=recent.lastUpdated-10;
  client.getMqttCondition=async()=>{ throw new Error('temporary failure'); };
  client.getRestCondition=async()=>({...restFixture(),lastUpdated:at,socPercent:53});
  await car.poll();
  assert.equal(car.store.get('state').updatedAt,at);
  assert.equal(car.store.get('meta').lastDriveSample,null);
  client.getMqttCondition=async()=>({...recent,lastUpdated:at,accessTime:at,
    raw:{...recent.raw,timeEstimated:false,invalidDriveGauges:false}});
  client.getRestCondition=async()=>({...restFixture(),lastUpdated:at+5,socPercent:54});
  await car.poll();
  assert.equal(car.store.get('history').at(-1).driveReportedAt,at);
  assert.equal(car.store.get('history').at(-1).fuelPercent,67);
  await car.poll();
  t.mock.timers.enable({apis:['Date'],now:(at+240)*1000});
  await car.poll();
  assert.equal(car.store.get('meta').pollResult,'repeatedReport');
  assert.equal(car.store.get('state').awake,false);
  assert.equal(car.store.get('history').filter(row=>row.driveReportedAt===at).length,1);
});

test('undated first cloud readings are display only and cannot be used for access or history',async()=>{
  const {car,client,recent}=await refreshFixture();
  car.store.delete('state');
  car.store.delete('history');
  client.getMqttCondition=async()=>null;
  for (const changes of [{lastUpdated:null},{lastUpdated:recent.lastUpdated,raw:{timeEstimated:true}},
    {lastUpdated:recent.lastUpdated+60}]) {
    client.getRestCondition=async()=>({...restFixture(),...changes});
    assert.equal(await car.poll(),null);
    const state=await car.getState();
    assert.equal(state.updatedAt,null);
    assert.equal(state.battery.percent,66);
    assert.equal(state.locked,null);
    assert.equal(state.awake,false);
    assert.equal(car.store.has('history'),false);
    assert.match(state.supportReport,/Cloud invalid time/);
  }
});

test('invalid or estimated cloud times cannot supersede a valid report', async () => {
  const {car,client,old,recent} = await refreshFixture();
  for (const changes of [{lastUpdated:recent.lastUpdated+3600},{lastUpdated:String(recent.lastUpdated)},
    {lastUpdated:recent.lastUpdated,raw:{timeEstimated:true}}, {lastUpdated:null}]) {
    client.getRestCondition = async () => ({...restFixture(),...changes});
    await car.poll();
    const state = await car.getState();
    assert.equal(state.updatedAt,old.lastUpdated);
    assert.match(state.supportReport,/Cloud invalid time/);
  }
});

test('old openings expire on read without changing stored readings or authorization',async () => {
  const {car,old,recent} = await refreshFixture();
  const saved = car.store.get('state');
  const openings = {...saved.openings,trunk:true,windows:{frontLeft:true}};
  car.store.put('state',{...saved,openings,updatedAt:recent.lastUpdated,accessReportedAt:old.lastUpdated});
  const stale = await car.getState();
  assert.equal(stale.openings.windows,null);
  assert.equal(stale.openings.windowsUncertain,true);
  assert.equal(stale.openings.trunk,null);
  assert.deepEqual(car.store.get('state').openings,openings);
  car.store.put('state',{...saved,openings,updatedAt:recent.lastUpdated,accessReportedAt:recent.lastUpdated});
  const fresh = await car.getState();
  assert.deepEqual(fresh.openings,openings);
  assert.deepEqual(stale.secureControls,fresh.secureControls);
});

test('support history retains both directions and short failure codes only, including with stale telemetry',async () => {
  const {login,owner} = setup();
  const car = owner(await login('controls'));
  const at = Math.floor(Date.now()/1000)-18000;
  car.store.put('state',{updatedAt:at,locked:true,openings:{trunk:false}});
  car.wake = async () => false;
  const sent = [];
  car.deepal.waitForCommand = async () => ({status:'failed',raw:{resultCode:'073',message:'private-upstream'}});
  for (const [type,field,method,positive,negative] of [
    ['lock','locked','setLocked','Lock','Unlock'],['windows','open','setWindows','Open','Close'],
    ['trunk','open','setTrunk','Open','Close']]) {
    car.deepal[method] = async (_,value) => { sent.push([type,value]); return 'private-upstream'; };
    for (const value of [true,false]) {
      const result = await car.performCommand({type,[field]:value},undefined,null,{rcToken:'private-upstream'});
      assert.equal(result.ok,false);
      assert.deepEqual(sent.pop(),[type,value]);
      assert.equal(sent.length,0);
      const state = await car.getState();
      assert.ok(state.supportReport.includes('failure reply (073) · '+(value?positive:negative)));
      assert.doesNotMatch(state.supportReport,/private-upstream/);
    }
  }
  const {recordControl} = await import('../src/support-report.mjs');
  for (const code of ['123456','private-upstream',{},['073']]) {
    await recordControl(car.store,'climate','reply','refused',Math.floor(Date.now()/1000),{on:false,pin:'private-upstream'},code);
  }
  const checks = car.store.get('controlChecks');
  assert.equal(checks.filter(c=>c.type==='climate').length,4);
  assert.ok(checks.filter(c=>c.type==='climate').every(c=>c.direction==='Stop' && !('code' in c)));
  assert.equal(checks.filter(c=>c.type==='windows').length,2);
  car.store.put('controlChecks',[{...checks[0],direction:'private-upstream',code:'123456'},checks[1]]);
  const {supportReport} = await car.getState();
  assert.match(supportReport,/Climate · Provider reply · failure reply · Stop/);
  assert.doesNotMatch(supportReport,/private-upstream|123456/);
});

test('a window reply requires all four newer positions, even for already done',async t=>{
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  for (const scenario of ['open','closed','unchanged','partial','stale','conflict','late']) {
    const {car,device,ticket,confirm} = await savedControl();
    const open = scenario === 'open';
    const action = open ? 'openWindows' : 'closeWindows';
    const request = await ticket(action);
    const at = () => Math.floor(Date.now()/1000);
    const before = at();
    const state = () => ({
      polledAt:at(),updatedAt:at(),accessReportedAt:at(),
      openings:{windowsUncertain:false,windowsConflict:false,
        windows:{frontLeft:open,frontRight:open,rearLeft:open,rearRight:open}},
    });
    let sends=0;
    car.deepal.setWindows=async (_,value,auth)=>{
      assert.equal(value,open);
      await auth.beforeSend();
      sends++;
      return 'window';
    };
    car.deepal.waitForCommand=async()=>{
      t.mock.timers.tick(2000);
      const report=state();
      if (scenario==='partial') report.openings.windows.rearRight=null;
      if (scenario==='conflict') report.openings.windowsConflict=true;
      if (scenario==='stale') report.accessReportedAt=before;
      if (scenario==='unchanged'||scenario==='late') report.openings.windows.frontLeft=true;
      car.store.put('state',report);
      return {status:scenario==='unchanged'?'already_done':'success'};
    };
    const result=await confirm(device.confirm(request.challenge,action));
    const match=['open','closed'].includes(scenario);
    assert.equal(result.result,match?'success':'pending',scenario);
    const observed=match?'matched':['unchanged','late'].includes(scenario)?'different':'waiting';
    assert.equal(car.store.get('controlChecks')[0].observed,observed,scenario);
    if (scenario==='late') {
      t.mock.timers.tick(4000);
      await car.checkObservations(state());
      assert.match((await car.getState()).supportReport,/Windows .*Close · newer report matched/);
    }
    assert.equal(sends,1);
  }
});

test('a day of separate control histories keeps opposite directions and links only the right late result',async()=>{
  const {login,owner}=setup();
  const car=owner(await login('driver'));
  const {recordControl,recordObservation}=await import('../src/support-report.mjs');
  const at=Math.floor(Date.now()/1000);
  const add=(type,body,code)=>recordControl(car.store,type,'reply',code?'refused':'acknowledged',at,body,code,'cooldown','waiting');
  const close=await add('windows',{open:false});
  await add('climate',{on:false},1023);
  await add('seatHeat',{driver:0},2001);
  for (let i=0;i<8;i++) {
    await add('windows',{open:true});
    await add('climate',{on:true});
    await add('seatHeat',{passenger:2});
  }
  await recordObservation(car.store,close,'different');
  const report=(await car.getState()).supportReport;
  assert.equal(car.store.get('controlChecks').length,12);
  assert.equal(report.match(/newer report differs/g).length,1);
  assert.match(report,/Windows .*Close · wake cooldown · newer report differs/);
  assert.match(report,/Seat heat .*failure reply \(2001\) · Off/);
  assert.match(report,/Climate .*failure reply \(1023\) · Stop/);
  for (let i=0;i<10;i++) await recordControl(car.store,'windows','preparing','busy',at,{open:true});
  const checks=car.store.get('controlChecks');
  assert.equal(checks.filter(c=>c.outcome==='busy').length,1);
  assert.ok(checks.some(c=>c.seq===close && c.observed==='different'));
});

test('a heater request awaiting its missing MQTT reading cannot be overtaken by Off',async t=>{
  t.mock.timers.enable({apis:['Date','setTimeout'],now:Date.now()});
  const tick=async ms=>{t.mock.timers.tick(ms);await new Promise(r=>setImmediate(r));};
  const {login,owner,call}=setup();
  const a=await login('driver'),car=owner(a);
  car.capabilities=async()=>null;
  car.store.put('vehicle',{carId:'fixture',protocolType:'MQTT'});
  const at=()=>Math.floor(Date.now()/1000);
  car.store.put('state',{updatedAt:at(),awake:true,comfortReportedAt:{seatHeat:{driver:null}}});
  const waking=Promise.withResolvers(),started=Promise.withResolvers();
  const calls=[];
  car.deepal.wakeAndWaitForReport=async()=>{calls.push('wake');started.resolve();return waking.promise;};
  car.deepal.setSeatHeat=async(_,levels,before)=>{await before();calls.push(levels.driver);return 'id';};
  car.deepal.waitForCommand=async()=>({status:'success'});
  car.poll=async()=>car.store.put('state',{updatedAt:at(),polledAt:at(),comfort:{seatHeat:{driver:2}},
    comfortReportedAt:{seatHeat:{driver:at()}}});
  const heat=driver=>call('command',{...a,body:{type:'seatHeat',driver}});
  const first=heat(2);
  await started.promise;
  assert.deepEqual(calls,['wake']);
  const next=await heat(0);
  assert.equal(next.status,409);
  assert.equal(next.data.error,'busy');
  assert.match(next.data.message,/current request/);
  waking.resolve(null);
  await tick(0);
  await tick(4000);
  assert.equal((await first).data.result,'success');
  assert.deepEqual(calls,['wake',2]);
  assert.equal(car.busy.has('seatHeat'),false);
  assert.match((await car.getState()).supportReport,/Seat heat .*another request in progress · Off/);
});

test('stale heater commands share the wake cooldown and verify the requested seat only',async t=>{
  t.mock.timers.enable({apis:['Date','setTimeout'],now:Date.now()});
  const tick=async ms=>{t.mock.timers.tick(ms);await new Promise(r=>setImmediate(r));};
  const {login,owner}=setup();
  const car=owner(await login('driver'));
  car.capabilities=async()=>null;
  car.store.put('vehicle',{carId:'fixture',protocolType:'MQTT'});
  const at=()=>Math.floor(Date.now()/1000);
  const seat=(driver,reportedAt)=>({polledAt:at(),updatedAt:at(),comfort:{seatHeat:{driver,passenger:0}},
    comfortReportedAt:{seatHeat:{driver:reportedAt,passenger:at()}}});
  let wakes=0, sends=0;
  car.deepal.wakeAndWaitForReport=async()=>{wakes++;return null;};
  car.deepal.setSeatHeat=async(_,levels,before)=>{
    assert.equal(levels.driver,0);
    await before();
    sends++;
    return 'seat';
  };
  for (const scenario of ['refused','same','different','matched']) {
    const old=at()-1260;
    car.store.put('state',seat(2,old));
    car.deepal.waitForCommand=async()=>scenario==='refused'?{status:'failed',raw:{resultCode:2001}}:{status:'success'};
    car.poll=async()=>car.store.put('state',seat(scenario==='different'?2:0,scenario==='same'?old:at()));
    const request=car.command({type:'seatHeat',driver:0});
    await tick(0);
    await tick(4000);
    const response=await request;
    assert.equal(response.result,({refused:'failed',same:'pending',different:'pending',matched:'success'})[scenario]);
    if (scenario==='refused') assert.match(response.state.supportReport,/Seat heat .*failure reply \(2001\) · Off/);
    else assert.match(response.state.supportReport,/Seat heat .*Off · wake cooldown/);
  }
  await tick(12000);
  await Promise.all(car.tasks);
  assert.equal(wakes,1);
  assert.equal(sends,4);
});

test('climate Stop stays pending until its own newer Off measurement, including a late passive read',async t=>{
  t.mock.timers.enable({apis:['Date','setTimeout'],now:Date.now()});
  const tick=async ms=>{t.mock.timers.tick(ms);await new Promise(r=>setImmediate(r));};
  const at=()=>Math.floor(Date.now()/1000);
  const {login,owner,call}=setup();
  const a=await login('driver'),car=owner(a);
  car.capabilities=async()=>null;
  car.store.put('vehicle',{carId:'fixture',protocolType:'MQTT'});
  const report=(on,reportedAt)=>car.store.put('state',{updatedAt:at(),polledAt:at(),climate:{on,reportedAt}});
  const old=at()-1260;
  report(false,old);
  const calls=[];
  car.deepal.wakeAndWaitForReport=async()=>{calls.push('wake');return null;};
  car.deepal.setAirConditioner=async(_,on,temp,minutes,before)=>{
    assert.equal(on,false);
    await before();
    calls.push('stop');
    return 'climate';
  };
  car.deepal.waitForCommand=async()=>({status:'success'});
  car.poll=async()=>{
    report(false,calls.includes('read')?at():old);
    calls.push('read');
  };
  const response=(await call('command',{...a,body:{type:'climate',on:false}})).data;
  assert.equal(response.result,'pending');
  assert.ok(response.climateRequestId);
  await tick(4000);
  const first=(await call('state',a)).data;
  assert.equal(first.climate.confirmedRequestId,undefined);
  assert.match(first.supportReport,/Climate .*Stop .*unconfirmed/);
  await tick(12000);
  await Promise.all(car.tasks);
  const later=(await call('state',a)).data;
  assert.equal(later.climate.confirmedRequestId,response.climateRequestId);
  assert.match(later.supportReport,/Climate .*Stop .*newer report matched/);
  assert.deepEqual(calls,['wake','stop','read','read']);
  await tick(121000);
  const past=await car.getState();
  assert.equal(past.climate.confirmedRequestId,undefined);
  assert.match(past.supportReport,/Last climate request · later report matched/);
});

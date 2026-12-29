import { loginContact, sendLoginCode, verifyLoginCode } from './login-contact.mjs';
// The public API never falls back to the private "main" object or its bearer token.
// Namespace prefixes are fixed here. No URL, car ID or session from a caller selects a car.
import { timingSafeEqual } from 'node:crypto';
import { DeepalConnectionError, DeepalRateLimitError, DeepalAPIError, DeepalAuthError, DeepalIncompleteLoginError } from './deepal/errors.js';
import { control } from './controls.mjs';
import { loginRegion } from './region.mjs';
import { signInFailure, expireSignInFailure } from './signin-support.mjs';
import { analyticsEnabled, clientPlatform, recordAnalytics } from './analytics.mjs';

const ttl = 30 * 86400;
const now = () => Math.floor(Date.now() / 1000);
const cookie = '__Host-mydeepal';
const encode = s => new TextEncoder().encode(s);
const hex = bytes => Array.from(new Uint8Array(bytes), n => n.toString(16).padStart(2, '0')).join('');
const hash = async s => hex(await crypto.subtle.digest('SHA-256', encode(s)));
const random = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const split = s => typeof s === 'string' && /^[a-f0-9]{64}\.[a-f0-9]{64}$/.test(s) ? s.split('.') : [];
const json = (value, status = 200, headers = {}) => Response.json(value, {status, headers:{
  'Cache-Control': 'private, no-store', 'Referrer-Policy': 'no-referrer', ...headers,
}});
const deny = () => json({error:'unauthorized', message:'Please sign in again.'},401);
const reject = message => json({error:'invalid_request', message},400);
const limited = () => json({error:'slow_down', message:'Please wait a minute before trying again.'},429);
const select = (env, kind, id) => env.CAR.get(env.CAR.idFromName('community:' + kind + ':' + id));
const setCookie = grant => ({'Set-Cookie': cookie + '=' + grant + '; Max-Age=' + (grant ? ttl : 0) + '; Path=/; Secure; HttpOnly; SameSite=Strict'});
const controlRoutes = new Set(['POST control/challenge','POST control/confirm']);
const allowed = new Set([...controlRoutes,'GET state','GET settings','GET events','GET history','PUT settings',
  'POST devices','POST live-activity','POST command','POST logout']);

// Registered sales countries on the Latin America cluster. Older clients
// preselected Singapore even when the user entered CO. Never try a second
// cluster with an email or a code, or change the region of a paired service.
const latin = new Set(['BR','CL','CO','CR','EC','MX','PE']);
const signInErrors = {
  expired: 'This sign-in expired, was replaced or was already used. Request a new code.',
  attempts: 'Too many attempts. Request a new code.',
  invalid_code: 'Changan did not accept this verification code. Request a new code in My Deepal and use the newest message. Codes requested in the official app may be different.',
  account_not_registered: 'Changan could not find this account in the selected country and server. Check both and use the phone number or email linked in the official app.',
  rejected: 'Changan declined this sign-in. Check your account details and use the latest code requested in My Deepal.',
  limited: 'Please wait a minute before trying again.',
  no_vehicle: 'Link one car in the official app and try again.',
  incomplete: 'Changan returned incomplete account details. Request a new code.',
  unavailable: 'Sign-in is temporarily unavailable. Wait a minute and try again.',
  vehicles: 'Couldn’t load your cars from Changan. Wait a minute and sign in again.',
  busy: 'A sign-in is already in progress. Wait for it to finish.',
};
function loginFailure(reason, reference, stage, sms = false) {
  const status = reason === 'limited' ? 429 : reason === 'busy' ? 409 :
    ['unavailable','incomplete','vehicles'].includes(reason) ? 502 : 400;
  let message = signInErrors[reason];
  if (stage === 'request' && reason === 'rejected') {
    message = sms
      ? 'Changan declined the SMS request. If your car account has a linked email, choose Email and request a code there.'
      : 'Changan declined the email code request. Check your registered email and country.';
  }
  if (stage === 'request' && reason === 'limited') {
    message = 'Changan has temporarily limited code requests. Wait before requesting another code.';
  }
  return json({error:reason === 'limited' ? 'slow_down' : reason, reference,
    message:reference ? message + ' Reference ' + reference : message},status);
}
function classify(error, stage) {
  if (error instanceof DeepalRateLimitError) return 'limited';
  if (error instanceof DeepalConnectionError || error?.statusCode >= 500) return 'unavailable';
  if (error instanceof DeepalIncompleteLoginError) return 'incomplete';
  if (error instanceof DeepalAuthError && !error.statusCode) return 'incomplete';
  if (error instanceof DeepalAPIError || error instanceof DeepalAuthError) {
    // The code-send gateway can return a limit in a JSON failure with HTTP 200.
    if (stage === 'request' && ['CAC_1_1_01_033','CAC_1_1_01_051'].includes(error.code)) return 'limited';
    if (error.code === 'CAC_1_1_01_024') return 'account_not_registered';
    if (stage === 'verify') {
      if (['CAC_1_1_01_053','APP_1_1_07_002'].includes(error.code)) return 'invalid_code';
    }
    return 'rejected';
  }
  return 'unavailable';
}

export async function community(request, env, ctx) {
  if (!analyticsEnabled(env)) return communityRequest(request,env,{});
  const metric = {reason:'unavailable'};
  try {
    return await communityRequest(request,env,metric);
  } finally {
    const write = recordAnalytics(env,metric);
    if (ctx) ctx.waitUntil(write);
    else await write;
  }
}

async function communityRequest(request, env, metric) {
  const url = new URL(request.url);
  const route = request.method + ' ' + url.pathname.slice('/community/v1/'.length);
  if (route === 'GET health') return json({ok:true,version:2});
  const login = route === 'POST login/request' || route === 'POST login/verify';
  if (!login && !allowed.has(route)) return json({error:'not_found'},404);
  const origin = request.headers.get('origin');
  const protectedRoute = controlRoutes.has(route);
  const clientName = request.headers.get('x-my-deepal-client');
  const native = !origin && (clientName === 'ios' || (protectedRoute && clientName === 'android'));
  if (protectedRoute && !native) return deny();
  // The web app uses only a same-origin, HttpOnly cookie. No CORS or form posts.
  if (origin && origin !== url.origin) return deny();
  if (request.method !== 'GET' && !native && origin !== url.origin) return deny();
  if (!native && request.headers.get('x-my-deepal-client') !== 'web') return deny();
  if (analyticsEnabled(env)) {
    metric.platform = clientPlatform(request,clientName);
    if (login) metric.stage = route.endsWith('/request') ? 'request' : 'verify';
  }
  const fail = (reason,response) => {
    metric.reason = reason;
    return response;
  };
  const ip = request.headers.get('cf-connecting-ip') || 'local';
  if (!(await (login ? env.LOGIN_LIMIT : env.APP_LIMIT).limit({key:ip})).success) {
    // Do not let traffic rejected by the edge limiter flood the analytics DO.
    metric.stage = undefined;
    return limited();
  }
  let body = {};
  if (request.method !== 'GET') {
    if (!request.headers.get('content-type')?.startsWith('application/json') ||
        !/^\d+$/.test(request.headers.get('content-length') || '') ||
        Number(request.headers.get('content-length')) > 4096) return fail('invalid_request',reject('Invalid request size or format.'));
    body = await request.json().catch(() => null);
    if (!body || typeof body !== 'object' || Array.isArray(body)) return fail('invalid_request',reject('Invalid request.'));
  }
  try {
    if (route === 'POST login/request') {
      const sms = body.phone !== undefined;
      const invalidContact = () => sms
        ? fail('invalid_phone',reject('Enter the registered phone number for this country, including the area code.'))
        : fail('invalid_email',reject('Check your email and region.'));
      if (!sms && !loginContact(body)) return invalidContact();
      if (!body.region) return fail('invalid_region',reject('Check your registered country and server.'));
      let region;
      try { region = loginRegion(body.region, null, env); }
      catch { return fail('invalid_region',reject('Check your registered country and gateway.')); }
      if (latin.has(region.country)) {
        if (!['release_ase','release_znm'].includes(region.environment)) return fail('invalid_region',reject('Choose Latin America for this registered country.'));
        region.environment = 'release_znm';
      }
      Object.assign(metric,region);
      const contact = loginContact(body,region.country);
      if (!contact) return invalidContact();
      const address = await hash(sms ? 'sms:+' + contact.countryCode + contact.phone : contact.email);
      const nonce = random();
      const ok = await select(env,'code',address).beginCode(contact,region,await hash(nonce));
      // Local validation and cooldown failures alone cannot establish an
      // account identity. Count addresses that reach the provider step.
      if (ok) metric.identity = address;
      if (ok?.error) {
        Object.assign(metric,ok.analytics);
        return fail(ok.error,loginFailure(ok.error,ok.reference,'request',sms));
      }
      return ok ? fail('success',json({challenge:address+'.'+nonce,region})) : fail('limited',limited());
    }
    if (route === 'POST login/verify') {
      const [address,nonce] = split(body.challenge);
      const code = typeof body.code === 'string' ? body.code.replace(/[\s-]/g,'') : '';
      if (!address) return fail('expired',loginFailure('expired'));
      if (!/^\d{4,8}$/.test(code)) return fail('invalid_code_format',reject('Enter the digits from your verification code.'));
      const result = await select(env,'code',address).finishCode(await hash(nonce),code);
      if (!result || result.error) {
        const {analytics,challengeKnown} = result || {};
        if (challengeKnown) metric.identity = address;
        Object.assign(metric,analytics);
        const response = result?.unexpected
          ? json({error:'failed',message:'The sign-in service is unavailable. Wait a minute and try again.'},502)
          : loginFailure(result?.error || 'expired',result?.reference);
        return fail(analytics?.reason || result?.error || 'expired',response);
      }
      Object.assign(metric,{identity:address,account:split(result.access)[0],reason:'success'},result.state?.region);
      if (native) return json(result);
      const binding = await hash('view:' + result.access);
      return json({state:{...result.state,binding,localScope:result.localScope}},200,setCookie(result.access));
    }
    const bearer = request.headers.get('authorization') || '';
    const web = (request.headers.get('cookie') || '').split(/;\s*/).find(v => v.startsWith(cookie+'='));
    const [account,secret] = split(native ? (bearer.startsWith('Bearer ') ? bearer.slice(7) : '') : web?.slice(cookie.length+1));
    if (!account) return deny();
    // Browsers can have two tabs open across a change of owner. Never operate
    // on a different car from the one shown in the active tab.
    const binding = native ? null : await hash('view:' + account + '.' + secret);
    const view = request.headers.get('x-my-deepal-view');
    if (!native && (view || route !== 'GET state') && binding !== view) return deny();
    if (!native && !['GET state','GET history','GET events','POST logout','POST command'].includes(route)) return deny();
    if (route === 'GET state' && url.searchParams.get('foreground') === '1') body.foreground = true;
    const wrapping = protectedRoute ? await hash('mydeepal/control/wrap/v1:' + secret) : null;
    const result = await select(env,'owner',account).access(await hash(secret),route,body,wrapping);
    if (!result) return deny();
    if (result.error === 'busy') return json({error:'busy',message:'Wait for the current request to finish, then try again.'},409);
    if (route === 'GET state' && !result.error) {
      metric.account = account;
      metric.reading = result.readingHealth;
      delete result.readingHealth;
    }
    if (!native && route === 'GET state') result.binding = binding;
    return json(result,200,route==='POST logout' && !native ? setCookie('') : {});
  } catch {
    metric.reason = 'unavailable';
    return json({error:'failed',message:login ? 'The sign-in service is unavailable. Wait a minute and try again.' : 'Request failed. Check the latest report before trying again.'},502);
  }
}

// A pending code lives in a separate object for up to ten minutes. Only the
// upstream verified identity can choose the destination of a successful sign-in.
export async function beginCode(car,contact,region,digest) {
  if (car.busy.has('code')) return false;
  return car.exclusive('code',async () => {
    const previous = await car.store.get('code');
    if (previous && (previous.lastRequest ?? previous.sent) + 60 > now()) return false;
    const sent = now();
    // A failed resend must not replace a usable challenge, reset the
    // guessing budget or extend the original ten-minute lifetime.
    const keep = previous?.digest && previous.sent + 600 > sent;
    await car.store.setAlarm(((keep ? previous.sent : sent)+600)*1000);
    await car.store.put('code',keep ? {...previous,lastRequest:sent} : {sent});
    const client = car.makeClient(region);
    try { await sendLoginCode(client,contact); }
    catch (err) { return signInFailure(car.env,'request',region,classify(err,'request'),err); }
    await car.store.setAlarm((sent+600)*1000);
    await car.store.put('code',{sent,...contact,digest,session:client.getSession(),attempts:0});
    return true;
  });
}

export async function finishCode(car,digest,code) {
  // A syntactically valid challenge is not evidence of an account. Attribute
  // failures only when the nonce matches the stored challenge.
  const knownFailure = (pending,result,stage='verify') => {
    if (!analyticsEnabled(car.env) || pending?.digest !== digest) return result;
    return {...result,challengeKnown:true,analytics:{
      stage,country:pending.session?.country,environment:pending.session?.environment,
      ...result.analytics,
    }};
  };
  if (car.busy.has('code')) {
    const current = await car.store.get('code');
    return knownFailure(current,{error:current?.digest === digest ? 'busy' : 'expired'});
  }
  return car.exclusive('code',async () => {
    const pending = await car.store.get('code');
    const failed = (result,stage) => knownFailure(pending,result,stage);
    if (!pending || pending.sent + 600 <= now() || pending.digest !== digest) return failed({error:'expired'});
    if (pending.attempts >= 5) return failed({error:'attempts'});
    if (pending.retryAfter > now()) return failed({error:'limited'});
    let stage = 'verify';
    try {
      await car.store.put('code',{...pending,attempts:pending.attempts+1});
      const client = car.makeClient(pending.session);
      try { await verifyLoginCode(client,pending,code); }
      catch (err) {
        const reason = classify(err,'verify');
        if (reason === 'unavailable' || reason === 'limited') {
          await car.store.put('code',{...pending,retryAfter:now()+60});
        }
        return failed(await signInFailure(car.env,'verify',pending.session,reason,err,code));
      }
      await car.store.delete('code');
      await car.store.deleteAlarm();
      const session = client.getSession();
      if (!session.accessToken || !session.userId ||
          !['number','string'].includes(typeof session.userId) || !String(session.userId).trim()) {
        return failed(await signInFailure(car.env,'verify',pending.session,'incomplete'));
      }
      stage = 'vehicles';
      const account = await hash(JSON.stringify([session.environment,session.country,String(session.userId)]));
      const secret = random();
      const accepted = await select(car.env,'owner',account).acceptOwner(session,await hash(secret));
      if (!accepted) return failed(await signInFailure(car.env,'vehicles',session,'no_vehicle'));
      // Unlike contention on the code lock above, this challenge was already
      // consumed at Changan. Waiting cannot make it usable again.
      if (accepted.error === 'busy') return failed({error:'expired'},stage);
      if (accepted.error) return failed(accepted);
      return {...accepted,access:account+'.'+secret};
    }
    catch (err) {
      if (!analyticsEnabled(car.env)) throw err;
      // Preserve the existing generic 502 while retaining the confirmed
      // challenge in analytics even if a storage or owner RPC fails.
      return failed({error:'unavailable',unexpected:true,analytics:{stage,reason:'unavailable'}});
    }
  });
}

async function releasePush(car) {
  const grant = await car.store.get('grant');
  if (!grant) return;
  const digest = await hash(grant.digest);
  const devices = Object.values(await car.store.get('devices') || {});
  const tokens = devices.flatMap(device => [device.token,device.liveActivityStartToken]);
  tokens.push((await car.store.get('activityToken'))?.token);
  // An unreachable slot retains only a digest until its own expiry. Always
  // finish revocation even when one of those cleanup requests fails.
  await Promise.allSettled(tokens.filter(Boolean).map(async token =>
    (await pushSlot(car,token)).unlinkPush(digest)));
}

export async function erase(car) {
  await releasePush(car);
  car.observations?.clear();
  car.deepal = null;
  await car.store.deleteAlarm();
  await car.store.deleteAll();
}

// Drain prior reads and command callbacks before rotating or deleting an account.
export async function changeOwner(car,operation) {
  if (car.changing) return {error:'busy'};
  car.changing = true;
  try {
    while (car.tasks.size) await Promise.allSettled([...car.tasks]);
    return await operation();
  } finally { car.changing = false; }
}

// Same opaque account + vehicle partition used by native iOS. Never a grant.
async function energyScope(session,vehicle) {
  if (session?.userId == null || !vehicle?.carId) return null;
  return hash(JSON.stringify([session.environment,session.country,String(session.userId),String(vehicle.carId)]));
}

export async function acceptOwner(car,session,digest) {
  const result = await changeOwner(car,async () => {
    const client = car.makeClient(session);
    let vehicles;
    try { vehicles = await client.getVehicles(); }
    catch (err) {
      return signInFailure(car.env,'vehicles',session,classify(err),err);
    }
    if (vehicles.length !== 1 || !vehicles[0].carId) return null;
    const vehicle = vehicles[0];
    const localScope = await energyScope(session,vehicle);
    car.observations?.clear();
    const previous = await car.store.get('vehicle');
    // A changed vehicle must never inherit another vehicle's history or preferences.
    const priorGrant = await car.store.get('grant');
    if ((previous && previous.carId !== vehicle.carId) || (priorGrant && priorGrant.expires <= now())) await erase(car);
    else await releasePush(car);
    const expires = now()+ttl;
    await car.store.setAlarm((now()+15)*1000);
    await car.store.put({controlKey:null,controlRequest:null,grant:{digest,expires}, session:client.getSession(),vehicle,
      devices:{},activity:null,activityToken:null,lastClimate:null,lastAccess:null,controlChecks:[],climateTimer:null,meta:{session:'ok',failures:0}});
    car.deepal = client;
    await car.poll();
    return {state:await car.getState(),localScope};
  });
  if (result?.error && result.error !== 'busy') return {...result,error:'vehicles'};
  return result;
}

const tokenOK = value => typeof value === 'string' && /^[0-9a-f]{32,512}$/i.test(value);
const hostedCommands = new Set(['refresh','climate','climateTimer','seatHeat','seatVent','chargeSchedule','chargeLimit','steeringHeat','flash','horn','find']);
async function valid(car,digest) {
  const grant = await car.store.get('grant');
  return grant && grant.expires > now() && timingSafeEqual(encode(digest),encode(grant.digest));
}
export function access(car,digest,route,body,wrapping) {
  if (route === 'POST logout') return valid(car,digest).then(ok => ok ? changeOwner(car,async () => {
    if (!await valid(car,digest)) return null;
    await erase(car);
    return {ok:true};
  }) : null);
  if (car.changing) return {error:'busy'};
  return car.track((async () => {
    if (!await valid(car,digest)) return null;
    if (controlRoutes.has(route)) return control(car,digest,wrapping,route,body);
    switch (route) {
      case 'GET state': {
        const state = await car.getState(analyticsEnabled(car.env));
        const localScope = await energyScope(await car.store.get('session'),await car.store.get('vehicle'));
        // Only a visible dashboard opts in. Widgets, commands and push reads stay cache-only.
        // Return immediately, share concurrent reads and remember failures across DO eviction.
        if (body?.foreground && state.session === 'ok' && now() - (state.polledAt || 0) >= 90 &&
            !car.polling && !car.busy.size && !car.changing && !state.accessReport) {
          const last = await car.store.get('foregroundCheckAt');
          const stamp = now();
          if ((!last || stamp - last >= 90) && !car.polling && !car.busy.size && !car.changing) {
            await car.store.put('foregroundCheckAt', stamp);
            car.defer(car.poll().catch(() => {}));
          }
        }
        return {...state,localScope};
      }
      case 'GET history': return car.getHistory(400);
      case 'GET settings': return car.getSettings();
      case 'GET events': return car.getEvents(20);
      case 'PUT settings': return car.putSettings(body);
      case 'POST devices':
        if (body.environment !== 'production' || !tokenOK(body.token) ||
            (body.liveActivityStartToken != null && !tokenOK(body.liveActivityStartToken))) return {error:'bad_token'};
        await claimPush(car,body.token);
        if (body.liveActivityStartToken) await claimPush(car,body.liveActivityStartToken);
        return car.registerDevice(body);
      case 'POST live-activity':
        if (!tokenOK(body.token)) return {error:'bad_token'};
        await claimPush(car,body.token);
        return car.setLiveActivity({token:body.token,environment:'production'});
      case 'POST command': {
        if (!hostedCommands.has(body.type) || body.experimental === true) return {ok:false,error:'unsupported'};
        if ((await car.meta()).session !== 'ok') return {ok:false,error:'not_signed_in'};
        const response = await car.command(body);
        // Successful refresh messages are fixed text from the Worker. Keep
        // vendor failures and all other command details out of hosted replies.
        if (response.message && body.type !== 'climateTimer' && !(body.type === 'refresh' && response.ok)) {
          response.message = response.ok ? null : 'Check your vehicle or the official app.';
        }
        return response;
      }
      default: return null;
    }
  })());
}

// A reinstalled app can get the same APNs token under a different account.
// Keep only a short-lived digest in a separate object, never the token or vehicle.
async function pushSlot(car,token) {
  return select(car.env,'push',await hash(token.toLowerCase()));
}

async function claimPush(car,token) {
  const grant = await car.store.get('grant');
  await (await pushSlot(car,token)).linkPush(await hash(grant.digest),grant.expires);
}

export async function canPush(car,token) {
  const grant = await car.store.get('grant');
  return !!grant && grant.expires>now() &&
    (await pushSlot(car,token)).ownsPush(await hash(grant.digest));
}

export async function accountAlarm(car) {
  if (car.changing) { await car.store.setAlarm(Date.now()+60000); return; }
  return car.track((async () => {
    const push = await car.store.get('push');
    if (push) {
      if (push.expires<=now()) await car.store.delete('push');
      else await car.store.setAlarm(push.expires*1000);
      return;
    }
    const pending = await car.store.get('code');
    if (pending) {
      if (car.busy.has('code') || pending.sent+600>now()) await car.store.setAlarm(Math.max(Date.now()+30000,(pending.sent+600)*1000));
      else await car.store.delete('code');
      return;
    }
    const grant = await car.store.get('grant');
    if (!grant) return expireSignInFailure(car.store);
    if (grant.expires<=now()) {
      if (car.tasks.size>1) await car.store.setAlarm(Date.now()+60000);
      else await erase(car);
      return;
    }
    if ((await car.meta()).session==='ok') await car.pollAlarm();
    const next = await car.store.getAlarm();
    if (!next || next>grant.expires*1000) await car.store.setAlarm(grant.expires*1000);
  })());
}

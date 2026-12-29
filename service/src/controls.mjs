// Community only. No general command body, vendor token, or car ID crosses
// this boundary. The current grant supplies the wrapping key on each request.
import { verify } from 'node:crypto';
import { Buffer } from 'node:buffer';
import { DeepalRateLimitError, DeepalAPIError } from './deepal/errors.js';
import { recordControl } from './support-report.mjs';

const actions = new Map([
  ['lock',{type:'lock', locked:true}], ['unlock',{type:'lock', locked:false}],
  ['openWindows',{type:'windows', open:true}], ['closeWindows',{type:'windows', open:false}],
  ['openTrunk',{type:'trunk', open:true}], ['closeTrunk',{type:'trunk', open:false}],
  ['setup',null],
]);
const now = () => Math.floor(Date.now()/1000);
const fail = error => ({ok:false,error});
const bytes = s => new TextEncoder().encode(s);
const spki = '3059301306072a8648ce3d020106082a8648ce3d03010703420004';
function decode(value, min, max=min) {
  if (typeof value !== 'string' || value.length > 4*Math.ceil(max/3)) return null;
  const buf = Buffer.from(value,'base64');
  return buf.length >= min && buf.length <= max && buf.toString('base64') === value ? buf : null;
}
function supported(caps, action) {
  const cmd = actions.get(action);
  return !!caps && (cmd ? caps[cmd.type] === true : action === 'setup' && (caps.lock || caps.windows || caps.trunk));
}
async function wrapKey(secret) {
  return crypto.subtle.importKey('raw',Buffer.from(secret,'hex'),'AES-GCM',false,['encrypt','decrypt']);
}
function cipher(binding, iv) {
  return {name:'AES-GCM',iv,additionalData:bytes(JSON.stringify(binding))};
}

// Exactly one live challenge per grant. Sign the precise action displayed in
// native UI. Signatures use P-256 / SHA256 with DER encoding on both platforms.
export async function control(car,digest,secret,route,body) {
  if (car.env.HOSTED_CONTROLS !== 'on' || !car.hosted || !secret) return fail('unsupported');
  if (car.busy.has('control')) {
    const command = route === 'POST control/challenge' && actions.get(body.action);
    if (command) await recordControl(car.store,command.type,'preparing','busy',now(),command);
    return fail('busy');
  }
  car.busy.add('control');
  let background;
  try {
    const vehicle = await car.store.get('vehicle');
    const grant = await car.store.get('grant');
    const current = () => !car.changing && grant?.digest === digest && grant.expires > now();
    if (!current() || !vehicle?.carId || (await car.meta()).session !== 'ok') return fail('not_signed_in');
    const caps = await car.capabilities();
    const saved = await car.store.get('controlKey');
    const issue = async (action, publicKey, needsPin) => {
      const challenge = Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString('hex');
      // Only the correlation ID can appear in a report. Never expose a challenge in state.
      const requestId = crypto.randomUUID();
      await car.store.put('controlRequest',{digest,vehicle:vehicle.carId,action,publicKey,needsPin,challenge,requestId,until:now()+120});
      return {challenge,needsPin,requestId};
    };
    if (route === 'POST control/challenge') {
      const {action,publicKey} = body;
      if (!supported(caps,action) || !decode(publicKey,91)?.toString('hex').startsWith(spki)) return fail('unsupported');
      const needsPin = action === 'setup' || saved?.publicKey !== publicKey ||
        saved.vehicle !== vehicle.carId || saved.expires <= now();
      return {ok:true,...await issue(action,publicKey,needsPin)};
    }
    const ticket = await car.store.get('controlRequest');
    if (!ticket || ticket.challenge !== body.challenge || ticket.digest !== digest ||
        ticket.vehicle !== vehicle.carId || ticket.until <= now()) return fail('expired');
    // Consume before verification or any external I/O, including failed attempts.
    await car.store.delete('controlRequest');
    const {action,challenge,publicKey,needsPin} = ticket;
    const safeCode = body.safeCode ?? '';
    if (!supported(caps,action) || (needsPin ? !decode(safeCode,256) : safeCode !== '')) return fail('invalid_request');
    const signature = decode(body.signature,8,72);
    const input = ['mydeepal/control/v1',challenge,action,publicKey,safeCode].join('\n');
    if (!signature || !verify('sha256',bytes(input),{key:decode(publicKey,91),format:'der',type:'spki'},signature)) {
      return fail('invalid_request');
    }

    const key = await wrapKey(secret);
    const binding = [digest,vehicle.carId,publicKey];
    const record = outcome => recordControl(car.store,actions.get(action)?.type ?? 'setup','preparing',outcome,now(),actions.get(action));
    // A fresh challenge is only an invitation to approve the original action again.
    // Old clients still see pin_required. Never replay a command or reuse a signature.
    const renew = async () => {
      if (!current()) return fail('not_signed_in');
      await car.store.delete('controlKey');
      return {ok:false,error:'pin_required',renewal:await issue(action,publicKey,true)};
    };
    let rcToken;
    if (needsPin) {
      const tries = (await car.store.get('controlTries') || []).filter(t => t > now()-900);
      if (tries.length >= 3) {
        await record('rateLimited');
        return fail('rate_limited');
      }
      await car.store.put('controlTries',[...tries,now()]);
      const client = await car.client();
      if (!client || !current()) return fail('not_signed_in');
      try {
        rcToken = await client.exchangeControlCode(safeCode);
      } catch (err) {
        if (err instanceof DeepalRateLimitError) {
          await record('rateLimited');
          return fail('rate_limited');
        }
        if (err instanceof DeepalAPIError && err.statusCode !== 408 && !(err.statusCode >= 500)) {
          await record('pinCheck');
          return fail('pin_required');
        }
        await record('failed');
        return fail('unavailable');
      }
      if (!rcToken || !current()) return fail('unavailable');
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const sealed = await crypto.subtle.encrypt(cipher(binding,iv),key,bytes(rcToken));
      await car.store.put({controlTries:[],controlKey:{publicKey,vehicle:vehicle.carId,iv,sealed,
        expires:Math.min(grant.expires,now()+7*86400)}});
    } else {
      if (saved?.publicKey !== publicKey || saved.vehicle !== vehicle.carId) return fail('expired');
      if (saved.expires <= now()) {
        await record('savedExpired');
        return await renew();
      }
      rcToken = new TextDecoder().decode(await crypto.subtle.decrypt(cipher(binding,saved.iv),key,saved.sealed));
    }
    if (!current() || ticket.until <= now()) return fail('expired');
    if (action === 'setup') return {ok:true,result:'success'};
    const authorization = {rcToken, saved:!needsPin, beforeSend:async () => {
      if (!current() || ticket.until <= now()) throw new Error('Expired control');
      // Only arm observation after the signed intent and PIN have passed,
      // at the actual send boundary (after any wake or serial-number wait).
      const state = await car.store.get('state');
      const attempt = {id:ticket.requestId ?? crypto.randomUUID(),action,
        after:Math.max(now(),state?.accessReportedAt ?? 0,state?.updatedAt ?? 0)};
      await car.store.put('lastAccess',attempt);
      if (!current() || ticket.until <= now()) {
        await car.store.delete('lastAccess');
        throw new Error('Expired control');
      }
      car.observeAccess(attempt);
      return attempt;
    }};
    const result = await car.performCommand({...actions.get(action),waitSeconds:15},
      task => { background = task; },null,authorization);
    if (!needsPin && result.error === 'control_reauth') return await renew();
    if (result.error === 'control_refused') await car.store.delete('controlKey');
    // Never echo vendor error text or credentials to a client.
    return {ok:result.ok,result:result.result,error:result.error,state:result.state};
  } catch {
    return fail('failed');
  } finally {
    if (background) car.defer(background.finally(() => car.busy.delete('control')));
    else car.busy.delete('control');
  }
}

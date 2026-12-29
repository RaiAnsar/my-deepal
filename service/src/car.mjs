import { loginContact, sendLoginCode, verifyLoginCode } from './login-contact.mjs';
// One Durable Object per account: owns the Changan session, the car's last state, alert memory, devices and settings.

import { accessReport, observation } from './control-evidence.mjs';
export { accessReport };
import { timerView, schedulePoll, editTimer, cancelPending, claimTimer, pollAlarm, endTimerSession } from './climate-timer.mjs';
import * as hosted from './hosted.mjs';
import { recentChecks, sourceResult, supportReport, recordControl, recordObservation, controlOutcome } from './support-report.mjs';
import { saveSignInFailure, readSignInFailure } from './signin-support.mjs';
import { regionOf, loginRegion, checkChallenge } from './region.mjs';
import { planChange, climateSettings, climateReceipt } from './charging.mjs';
import { DurableObject } from 'cloudflare:workers';
import DeepalClient from './deepal/DeepalClient.js';
import { resolveReadings, liveBaseline, nextPollDelay, fingerprint, historyReading, driveSample, hasFreshAccess, unknownOpenings, reportAge } from './state.mjs';
import { evaluate, DEFAULT_SETTINGS } from './rules.mjs';
import { apnsConfigured, sendPush, alertPayload } from './apns.mjs';
import { activityStep, chargingContent, activityPayload } from './activity.mjs';
import { formatDuration } from './rules.mjs';
import { capabilitiesFrom, unsupported, seatPayload } from './capabilities.mjs';

const { DeepalAuthError, DeepalCommandAuthError, DeepalCommandSigningError, DeepalCommandNotReady, DeepalRateLimitError } = DeepalClient.errors;

function commandFailure(err, authorization) {
  if (err instanceof DeepalCommandAuthError && (err.statusCode === 408 || err.statusCode >= 500)) return 'connectionError';
  if (err instanceof DeepalCommandSigningError) return err.code ? 'signingRejected' : 'signingInvalid';
  if (authorization && err instanceof DeepalCommandNotReady) return 'signingMissing';
  if (authorization && err instanceof DeepalCommandAuthError) {
    if (err.code === 'HW_1_1_01_073') return authorization.saved ? 'saved073' : 'fresh073';
    if (err.code === 'HW_1_1_01_074') return authorization.saved ? 'saved074' : 'fresh074';
  }
  if (err instanceof DeepalCommandNotReady || err instanceof DeepalCommandAuthError) return 'pin';
  if (sessionGone(err)) return 'expired';
  return pollFailure(err,err instanceof DeepalClient.errors.DeepalAPIError ? 'apiError' : 'failed');
}

function pollFailure(err, fallback) {
  if (err instanceof DeepalRateLimitError) return 'rateLimited';
  if (err instanceof DeepalClient.errors.DeepalConnectionError) return 'connectionError';
  return fallback;
}

// Describe the last check, never infer whether the car is asleep or the provider is down.
function freshness(state, meta, now) {
  const age = reportAge(state?.updatedAt,now);
  let reason = 'unknown';
  if (meta.session === 'expired') reason = 'sessionExpired';
  else if (meta.session !== 'ok') reason = 'noSession';
  else if (age === 'fresh') reason = 'current';
  // The longest normal poll interval is 15 minutes. Allow five minutes of jitter.
  else if (now - (meta.checkedAt ?? state?.polledAt) > 1200) reason = 'pollOverdue';
  else if (meta.pollResult) reason = meta.pollResult;
  else if (meta.failures) reason = 'pollFailed';
  return {age,reason,seen:Date.now()};
}
const WAKE_COOLDOWN_S = 300;
const STALE_AFTER_S = 120;
const MAX_EVENTS = 100;
const MAX_HISTORY = 400;
const FUNCTIONS_TTL_S = 86400;
const FUNCTIONS_RETRY_S = 3600;

const seconds = () => Math.floor(Date.now() / 1000);
const clamp = (value, min, max) => Math.max(min, Math.min(max, value));
async function waitForReply(task, seconds) {
  let timer;
  try {
    const timeout = new Promise(resolve => {
      timer = setTimeout(() => resolve(null), clamp(Number(seconds), 0, 55) * 1000);
    });
    return await Promise.race([task, timeout]);
  } finally {
    clearTimeout(timer);
  }
}
// A command the PIN gates is an auth error of its own kind; it does not mean the session is gone.
const sessionGone = err => err instanceof DeepalAuthError && !(err instanceof DeepalCommandAuthError) && !(err instanceof DeepalCommandNotReady);

const comfortControls = new Set(['climate','seatHeat','seatVent','steeringHeat']);
const unobservable = new Set(['horn','flash','find']);

export class Car extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.deepal = null;
    this.polling = null;
    this.busy = new Set();
    this.tasks = new Set();
    this.observations = new Map();
    this.hosted = !!env.CAR && ctx.id.toString() !== env.CAR.idFromName('main').toString();
  }

  track(task) {
    this.tasks.add(task);
    const remove = () => this.tasks.delete(task);
    task.then(remove,remove);
    return task;
  }

  defer(task) { this.ctx.waitUntil(this.track(task)); }

  beginCode(...args) { return hosted.beginCode(this,...args); }
  finishCode(...args) { return hosted.finishCode(this,...args); }
  saveSignInFailure(record) { return saveSignInFailure(this.store,record); }
  readSignInFailure() { return readSignInFailure(this.store); }
  acceptOwner(...args) { return hosted.acceptOwner(this,...args); }
  access(...args) { return hosted.access(this,...args); }

  async linkPush(digest,expires) {
    await this.store.setAlarm(expires*1000);
    await this.store.put('push',{digest,expires});
  }
  async unlinkPush(digest) {
    const push = await this.store.get('push');
    if (push?.digest !== digest) return;
    await this.store.delete('push');
    await this.store.deleteAlarm();
  }
  async ownsPush(digest) {
    const push = await this.store.get('push');
    return push?.digest === digest && push.expires > seconds();
  }
  async push(target,message) {
    if (this.hosted && !await hosted.canPush(this,target.token)) return {ok:false,gone:true};
    return sendPush(this.env,target,message);
  }

  diagnostic(...args) {
    if (!this.hosted) console.log(...args);
  }

  get store() {
    return this.ctx.storage;
  }

  // --- Session ---------------------------------------------------------------

  makeClient(session = {}) {
    const client = new DeepalClient({
      ...regionOf(session, this.env),
      language: 'en_US',
      session,
      onSessionChange: next => { if (client === this.deepal) this.store.put('session', next); },
      log: (...args) => this.diagnostic('[deepal]', ...args),
    });
    return client;
  }

  async client() {
    if (this.deepal) return this.deepal;
    const session = await this.store.get('session');
    if (!session || !session.accessToken) return null;
    this.deepal = this.makeClient(session);
    if (!this.hosted) this.deepal.controlPin = (await this.store.get('pin')) || null;
    return this.deepal;
  }

  async adopt(client) {
    const saved = await this.store.get('session');
    loginRegion(client.getSession(), saved, this.env);
    const previous = await this.store.get('vehicle');
    const vehicles = await client.getVehicles();
    const vehicle = previous ? vehicles.find(v => v.carId === previous.carId) : vehicles[0];
    if (!vehicle?.carId || (saved?.userId && String(saved.userId) !== String(client.userId))) {
      throw new Error('No matching car. Link the vehicle in the official app or use a separate service for another account.');
    }
    // Do not mix a new account with a previous owner's PIN, history or devices.
    if (!previous && (vehicles.length !== 1 || await this.store.get('state'))) {
      throw new Error('Use a dedicated service and an account with one linked car.');
    }
    await this.polling;
    client.controlPin = (await this.store.get('pin')) || null;
    this.deepal = client;
    await this.store.put({ session: client.getSession(), vehicle, climateTimer: null });
    await this.store.delete(['pendingLogin', 'functions']);
    await this.patchMeta({ session: 'ok', sessionAlerted: false, failures: 0, lastError: null });
    await this.poll();
    return this.getState();
  }

  async exclusive(key, work) {
    if (this.busy.has(key)) throw new Error('An operation is already in progress. Wait for it to finish.');
    this.busy.add(key);
    try { return await work(); } finally { this.busy.delete(key); }
  }

  async importSession(session) {
    if (!session || !session.accessToken || !session.refreshToken) return { error: 'bad_session' };
    return this.exclusive('login', () => this.adopt(this.makeClient(session)));
  }

  async loginRequest(details, region) {
    return this.exclusive('login', async () => {
      const route = loginRegion(region, await this.store.get('session'), this.env);
      const client = this.makeClient(route);
      const contact = loginContact(typeof details === 'string' ? {email:details} : details, route.country);
      if (!contact) throw new Error('Check your registered email or phone number and country.');
      await sendLoginCode(client, contact);
      const challenge = region === undefined ? undefined : crypto.randomUUID();
      await this.store.put('pendingLogin', { ...contact, session: client.getSession(), challenge, expiresAt: seconds() + 600 });
      return { ok: true, challenge };
    });
  }

  async loginVerify(code, challenge) {
    return this.exclusive('login', async () => {
      const pending = await this.store.get('pendingLogin');
      if (!pending) return { error: 'no_pending_login' };
      checkChallenge(pending, challenge, seconds());
      const client = this.makeClient(pending.session);
      await verifyLoginCode(client, pending, String(code).trim());
      return this.adopt(client);
    });
  }

  async vehicle(client) {
    let vehicle = await this.store.get('vehicle');
    if (!vehicle) {
      [vehicle] = await client.getVehicles();
      if (!vehicle) throw new Error('No vehicle on this account.');
      await this.store.put('vehicle', vehicle);
    }
    return vehicle;
  }

  /**
   * The function list Changan's own app uses to decide which buttons to show for this car.
   * A cloud read; the car is not contacted. Read once a day, an hour after a failure.
   */
  async functions({ fresh = false } = {}) {
    const saved = (await this.store.get('functions')) || null;
    const now = seconds();
    if (saved && !fresh && now < (saved.nextAt || 0)) return saved;
    const client = await this.client();
    if (!client) return saved;
    const vehicle = await this.vehicle(client);
    const path = client.paths.functions;
    let failure = 'no answer';
    for (const body of [{ vehicleId: vehicle.carId }, { carId: vehicle.carId }, { vin: vehicle.vin }]) {
      try {
        const data = await client._authed(path, body);
        if (data && Array.isArray(data.confList)) {
          const next = { at: now, nextAt: now + FUNCTIONS_TTL_S, codes: data.confList.map(String) };
          await this.store.put('functions', next);
          return next;
        }
        failure = `no confList in ${JSON.stringify(data).slice(0, 200)}`;
      } catch (err) {
        if (sessionGone(err)) throw err;
        failure = err.message;
      }
    }
    this.diagnostic('[functions]', failure);
    const next = { at: saved ? saved.at : null, nextAt: now + FUNCTIONS_RETRY_S, codes: saved ? saved.codes : [], error: failure };
    await this.store.put('functions', next);
    return next;
  }

  async capabilities() {
    const saved = await this.store.get('functions');
    return capabilitiesFrom(saved ? saved.codes : null);
  }

  // --- Small stores ----------------------------------------------------------

  async meta() {
    return (await this.store.get('meta')) || { session: 'none' };
  }

  async patchMeta(patch) {
    const meta = { ...(await this.meta()), ...patch };
    if (patch.session === 'none' || patch.session === 'expired') await endTimerSession(this, meta);
    else await this.store.put('meta', meta);
    return meta;
  }

  async getSettings() {
    const saved = (await this.store.get('settings')) || {};
    return { ...DEFAULT_SETTINGS, ...saved, alerts: { ...DEFAULT_SETTINGS.alerts, ...(saved.alerts || {}) } };
  }

  async putSettings(patch) {
    const current = await this.getSettings();
    const next = { ...current };
    for (const key of Object.keys(DEFAULT_SETTINGS)) {
      if (key === 'alerts' || !(key in (patch || {}))) continue;
      const value = Number(patch[key]);
      if (Number.isFinite(value)) next[key] = value;
    }
    for (const [id, on] of Object.entries((patch && patch.alerts) || {})) {
      if (Object.hasOwn(DEFAULT_SETTINGS.alerts,id)) next.alerts[id] = Boolean(on);
    }
    await this.store.put('settings', next);
    return next;
  }

  async append(key, entry, max) {
    const list = (await this.store.get(key)) || [];
    list.push(entry);
    await this.store.put(key, list.slice(-max));
  }

  async getEvents(limit = 50) {
    return ((await this.store.get('events')) || []).slice(-clamp(Number(limit) || 50, 1, MAX_EVENTS)).reverse();
  }

  async getHistory(limit = 100) {
    return ((await this.store.get('history')) || []).slice(-clamp(Number(limit) || 100, 1, MAX_HISTORY)).reverse();
  }

  // --- Devices and pushes ----------------------------------------------------

  async registerDevice({ token, environment, liveActivityStartToken } = {}) {
    if (typeof token !== 'string' || !/^[0-9a-f]{32,}$/i.test(token)) return { error: 'bad_token' };
    const registered = (await this.store.get('devices')) || {};
    if (this.hosted && !registered[token] && Object.keys(registered).length) {
      await clearPhoneActivity(this.store, '');
    }
    const devices = this.hosted ? {} : registered;
    // Preserve each phone's activity keys when APNs retires a different phone.
    const existing = Object.values(devices);
    for (const [index, phone] of existing.entries()) phone.secondary ??= index > 0;
    devices[token] = {
      token,
      secondary: devices[token]?.secondary ?? existing.some(phone => !phone.secondary),
      environment: environment === 'development' ? 'development' : 'production',
      liveActivityStartToken: liveActivityStartToken || devices[token]?.liveActivityStartToken || null,
      seenAt: seconds(),
    };
    await this.store.put('devices', devices);
    return { ok: true, push: apnsConfigured(this.env) };
  }

  /** The push token of the charging activity running on the phone. */
  async setLiveActivity({ token, environment, deviceToken } = {}) {
    if (typeof token !== 'string' || !/^[0-9a-f]{32,}$/i.test(token)) return { error: 'bad_token' };
    const devices = Object.values((await this.store.get('devices')) || {});
    if (!this.hosted && !deviceToken && devices.length > 1) return { error: 'unknown_device' };
    const index = this.hosted || !deviceToken ? 0 : devices.findIndex(d => d.token === deviceToken);
    if (index < 0) return { error: 'unknown_device' };
    const device = devices[index];
    await this.store.put('activityToken' + activitySuffix(device, index), {
      token, environment: environment || device?.environment || 'production', at: seconds(),
    });
    return { ok: true };
  }

  /** Keep the Lock Screen charging activity in step with the car. */
  async updateActivity(state, vehicle, settings, now) {
    if (!apnsConfigured(this.env)) return;
    const devices = Object.values((await this.store.get('devices')) || {});
    // A foreground activity on one phone must not suppress starts on other phones.
    if (!devices.length) devices.push(null);
    for (const [index, device] of devices.entries()) {
      await updatePhoneActivity(this, device, activitySuffix(device, index), state, vehicle, settings, now);
    }
  }

  async notify(alert) {
    await this.append('events', { t: seconds(), ...alert }, MAX_EVENTS);
    if (!apnsConfigured(this.env)) return;
    const devices = (await this.store.get('devices')) || {};
    let changed = false;
    for (const [index, device] of Object.values(devices).entries()) {
      device.secondary ??= index > 0;
      try {
        const result = await this.push(device, { payload: alertPayload(alert), collapseId: alert.id });
        if (result.gone) {
          await clearPhoneActivity(this.store, activitySuffix(device, index));
          delete devices[device.token];
          changed = true;
        } else if (!result.ok) {
          this.diagnostic('[apns]', result.status, result.reason);
        }
      } catch (err) {
        this.diagnostic('[apns] send failed:', err.message);
      }
    }
    if (changed) await this.store.put('devices', devices);
  }

  // --- Reading the car ---------------------------------------------------------

  async alarm() {
    if (this.hosted) return hosted.accountAlarm(this);
    await this.pollAlarm();
  }

  pollAlarm() { return pollAlarm(this); }

  /** Called by the cron trigger: restarts the read loop if an alarm was ever lost. */
  async watchdog() {
    const meta = await this.meta();
    if (meta.session === 'ok' && (await this.store.getAlarm()) === null) await this.store.setAlarm(Date.now() + 1000);
  }

  /** One read. Never wakes the car. Overlapping callers share the same read. */
  poll(wakeReport = null) {
    if (this.polling) {
      // Command confirmation and timers need a passive read of their own.
      if (!wakeReport && this.savingWake) return this.polling.then(() => this.poll());
      return this.polling;
    }
    this.savingWake = Boolean(wakeReport);
    this.polling = this.readOnce(wakeReport).finally(() => {
      this.polling = null;
      this.savingWake = false;
    });
    return this.polling;
  }

  async readOnce(wakeReport = null) {
    const now = seconds();
    const client = await this.client();
    if (!client) {
      await this.patchMeta({ session: 'none' });
      return;
    }
    let state = (await this.store.get('state')) || null;
    let meta = await this.meta();
    let report;
    const sources = {at:now};
    try {
      const vehicle = await this.vehicle(client);
      if (!wakeReport) await this.functions();
      let live = null;
      let rest = null;
      let liveError = null;
      let fallback = 'noLiveReport';
      const mqttExpected = DeepalClient.isMqttVehicle(vehicle.protocolType);
      if (mqttExpected) {
        // A passive poll may already have saved an even newer report.
        if (wakeReport && wakeReport.lastUpdated <= (liveBaseline(state) || 0)) return;
        try {
          // A wake can deliver the only complete report before the car sleeps again.
          live = wakeReport || await client.getMqttCondition(vehicle.carId);
          sources.live = sourceResult(live,liveBaseline(state),seconds() + 30);
        } catch (err) {
          sources.live = pollFailure(err,'failed');
          if (sessionGone(err)) throw err;
          liveError = err.message;
          fallback = pollFailure(err,'liveReadFailed');
        }
      }
      // Save the wake reply immediately. The next passive poll can fill
      // in the REST-only settings without holding up this reading.
      if (!wakeReport) {
        try {
          rest = await client.getRestCondition(vehicle.carId);
          sources.rest = sourceResult(rest,state?.updatedAt,seconds() + (mqttExpected ? 0 : 30));
        } catch (err) {
          sources.rest = pollFailure(err,'failed');
          if (sessionGone(err) || !live) throw err;
        }
      }

      const prev = state;
      const resolved = resolveReadings({ live, rest, prev, now, receivedAt:seconds(), mqttExpected });
      live = resolved.live;
      state = resolved.state;
      let pollResult = live && !resolved.cloudLeads ? 'liveReport' : 'restReport';
      if (!live && mqttExpected && !(state?.updatedAt > (prev?.updatedAt ?? 0))) {
        if (sources.live === 'same') pollResult = 'repeatedReport';
        else if (sources.live === 'older') pollResult = 'olderPacket';
        else if (sources.live === 'invalid') pollResult = 'invalidTime';
        else pollResult = fallback;
      } else if (state?.updatedAt && state.updatedAt === prev?.updatedAt) {
        pollResult = live && live.lastUpdated > liveBaseline(prev) ? 'liveReport' : 'repeatedReport';
      }
      const check = {checkedAt:now,pollResult};
      if (this.hosted) check.recentChecks = recentChecks(meta,sources);
      if (mqttExpected && !live && (!state?.updatedAt || state.updatedAt === prev?.updatedAt)) {
        report = null;
        // A check without a new measurement is not a history or alert event.
        await this.store.put('state', state);
        meta = await this.patchMeta({ ...check, session:'ok', sessionAlerted:false, failures:0, lastError:liveError });
      } else {
        const settings = await this.getSettings();
        const { alerts, memory } = evaluate(prev, state, (await this.store.get('memory')) || {}, settings, now);
        const changed = fingerprint(prev) !== fingerprint(state);
        const sample = driveSample(live, now);
        // A cloud-only reading at this second never captured the live gauges.
        const previous = meta.lastDriveSample;
        const sameSample = resolved.cloudLeads && (sample
          ? sample.driveReportedAt === previous?.driveReportedAt && sample.fuelPercent === previous.fuelPercent &&
            sample.engineRunning === previous.engineRunning
          : live.lastUpdated === prev?.pairedLiveAt);
        const reading = sameSample ? null :
          historyReading(prev, resolved.historyState ?? state, now, Boolean(live), meta.lastHistoryAt, sample, meta.lastDriveSample);
        await this.store.put({ state, memory });
        meta = await this.patchMeta({
          session: 'ok',
          sessionAlerted: false,
          failures: 0,
          lastError: liveError,
          ...check,
          lastChangeAt: changed ? now : meta.lastChangeAt || null,
          lastHistoryAt: reading ? now : meta.lastHistoryAt || null,
          lastDriveSample: reading ? sample : meta.lastDriveSample ?? null,
        });
        if (reading) await this.append('history', reading, MAX_HISTORY);
        for (const alert of alerts) await this.notify(alert);
        await this.updateActivity(state, vehicle, settings, now);
        // A scheduled climate start requires its own passive read.
        if (!wakeReport) report = live || (mqttExpected ? null : rest);
      }
    } catch (err) {
      if (sessionGone(err)) {
        this.deepal = null;
        if (!meta.sessionAlerted && (await this.getSettings()).alerts.connection_lost) {
          await this.notify({ id: 'connection_lost', title: 'Lost the connection to the car', body: 'Changan ended the session. Sign in again in the app.', urgent: true });
        }
        meta = await this.patchMeta({ session: 'expired', sessionAlerted: true, lastError: err.message,
          ...(this.hosted ? {checkedAt:now, recentChecks:recentChecks(meta,{...sources,failure:'expired'})} : {}) });
      } else {
        meta = await this.patchMeta({ failures: (meta.failures || 0) + 1, lastError: err.message,
          ...(this.hosted ? {recentChecks:recentChecks(meta,{...sources,failure:pollFailure(err,'failed')})} : {}),
          checkedAt:now, pollResult:pollFailure(err,'pollFailed') });
      }
    }
    if (meta.session === 'ok') await this.checkObservations(state);
    // No session, no polling: it starts again after a sign-in.
    if (meta.session === 'ok') await schedulePoll(this, Date.now() + nextPollDelay(state, meta.lastChangeAt, now) * 1000);
    return report;
  }

  // Only the latest dispatch of each type can consume a later observation.
  // Keep the targets in memory only. Eviction can lose a match, never invent one.
  async checkObservations(state) {
    const now = seconds();
    for (const [type, attempt] of this.observations) {
      if (now - attempt.after > 120) {
        this.observations.delete(type);
        continue;
      }
      const result = observation(state,attempt.target,attempt.after,now);
      if (result === 'waiting' || result === attempt.observed || attempt.observed === 'matched') continue;
      attempt.observed = result;
      if (attempt.seq) await recordObservation(this.store,attempt.seq,result);
    }
  }

  // Check even if the command reply times out. These are status reads only.
  observeAccess(attempt) {
    this.defer(this.readAccess(attempt).catch(() => {}));
  }

  async readAccess(attempt, sleep = ms => new Promise(resolve => setTimeout(resolve, ms))) {
    // A window command can take 45 seconds to settle. Both initial
    // snapshots can precede movement. Read once more within the app's
    // observation period, without resending the command or waking the car.
    const windows = attempt.action === 'openWindows' || attempt.action === 'closeWindows';
    for (const delay of windows ? [4000, 12000, 30000] : [4000, 12000]) {
      await sleep(delay);
      await this.polling;
      const grant = await this.store.get('grant');
      if (!grant || grant.expires <= seconds() || (await this.meta()).session !== 'ok' ||
          (await this.store.get('lastAccess'))?.id !== attempt.id || this.changing) return;
      await this.poll();
      const state = await this.store.get('state');
      if (windows && observation(state,{type:'windows',open:attempt.action === 'openWindows'},attempt.after,seconds()) === 'matched') return;
    }
  }

  async getState(includeFreshness = false) {
    const caps = await this.capabilities();
    const [state, vehicle, meta, lastClimate, checks] = await Promise.all([
      this.store.get('state'), this.store.get('vehicle'), this.meta(), this.store.get('lastClimate'),
      this.hosted ? Promise.resolve(this.store.get('controlChecks')).catch(() => []) : undefined,
    ]);
    const now = seconds();
    const signedIn = this.hosted && meta.session === 'ok';
    const attempt = signedIn ? await this.store.get('lastAccess') : undefined;
    const accessFresh = meta.session === 'ok' && hasFreshAccess(state, now);
    const feedback = signedIn ? accessReport(state, attempt, now) : undefined;
    return {
      region: regionOf(await this.store.get('session'), this.env),
      session: meta.session,
      lastError: this.hosted ? null : meta.lastError || null,
      push: apnsConfigured(this.env),
      hasPin: Boolean(await this.store.get('pin')),
      vehicle: vehicle
        ? { name: vehicle.nickName || vehicle.seriesName, series: vehicle.seriesName, plate: vehicle.licensePlate, imageUrl: vehicle.imageUrl }
        : null,
      capabilities: this.hosted ? { ...caps,lock:false,windows:false,trunk:false } : caps,
      // Older apps must still hide these buttons. Only upgraded native clients use this field.
      secureControls: this.hosted && this.env.HOSTED_CONTROLS === 'on' && caps
        ? {lock:caps.lock, windows:caps.windows, trunk:caps.trunk} : undefined,
      ...(state || {}),
      locked: accessFresh ? state.locked ?? null : null,
      ...(!accessFresh && state?.openings ? { openings:unknownOpenings() } : {}),
      ...(includeFreshness ? { readingHealth:freshness(state,meta,now) } : {}),
      accessReport: feedback,
      climateTimer: await timerView(this),
      ...climateReceipt(state, lastClimate, now),
      supportReport: signedIn ? supportReport(state,meta,lastClimate,now,checks,attempt,feedback) : undefined,
    };
  }

  // --- Commands ----------------------------------------------------------------

  async setPin(pin) {
    if (this.hosted) return {error:'unsupported'};
    const client = await this.client();
    if (!client) return { error: 'not_signed_in' };
    if (!/^\d{6}$/.test(String(pin))) return { error: 'bad_pin' };
    try {
      await client.verifyControlPin(String(pin));
    } catch (err) {
      return { error: 'pin_rejected', message: err.message };
    }
    await this.store.put('pin', String(pin));
    return { ok: true };
  }

  /** Wake the car and wait for a fresh report, at most once per cooldown. */
  wake(client, carId, timeoutMs) {
    if (this.waking) return this.waking;
    this.waking = this.wakeOnce(client,carId,timeoutMs).finally(() => { this.waking = null; });
    return this.waking;
  }

  async wakeOnce(client, carId, timeoutMs) {
    const meta = await this.meta();
    const now = seconds();
    if (now - (meta.lastWakeAt || 0) < WAKE_COOLDOWN_S) return false;
    await this.patchMeta({ lastWakeAt: now });
    const state = await this.store.get('state');
    try {
      const report = await client.wakeAndWaitForReport(carId, liveBaseline(state) ?? null, timeoutMs);
      return { report };
    } catch (err) {
      this.diagnostic('[wake]', err.message);
      return { failed:true };
    }
  }

  async refreshReport(client, id, state) {
    const woke = await this.wake(client, id, 60000);
    const report = woke?.report;
    if (report?.source === 'mqtt' && !report.raw?.timeEstimated &&
        Number.isSafeInteger(report.lastUpdated) && report.lastUpdated <= seconds() + 30 &&
        report.lastUpdated > (liveBaseline(state) || 0)) {
      // A passive read already in flight started before this report.
      while (this.polling) await this.polling;
      await this.poll(report);
    } else {
      await this.poll();
    }
    const latest = await this.getState();
    const advanced = (latest.updatedAt || 0) > (state?.updatedAt || 0) ||
      (latest.accessReportedAt || 0) > (liveBaseline(state) || 0);
    const message = advanced ? 'New report received.' : woke
      ? 'No newer report from the car yet. Showing the last reading.'
      : 'Report unchanged. You can wake the car once every 5 minutes.';
    return { ok: true, result: woke ? 'success' : 'cooldown', message, state: latest };
  }

  async command(body = {}) {
    if (body?.type === 'climateTimer') return editTimer(this,body);
    if (body?.type === 'climate') return this.climateCommand(body);
    // Acquire before wake-up. Otherwise a later Off can overtake an On
    // that's still waking the car, leaving the heater running.
    const key = ['chargeSchedule', 'chargeLimit'].includes(body?.type) ? 'battery'
      : comfortControls.has(body?.type) ? body.type : null;
    if (!key) return this.performCommand(body);
    if (this.busy.has(key)) {
      if (this.hosted) await recordControl(this.store,body.type,'preparing','busy',seconds(),body);
      return { ok:false, error:'busy', message:'Wait for the previous command to finish.' };
    }
    this.busy.add(key);
    let background;
    try {
      return await this.performCommand(body, task => { background = task; });
    } finally {
      if (background) this.defer(background.finally(() => this.busy.delete(key)));
      else this.busy.delete(key);
    }
  }

  // Keep exactly one stop behind an outstanding start, including starts from Siri.
  // The acknowledgement is independent of the slower, read-only status poll.
  async climateCommand(body, timer = null) {
    const previous = this.climateJob;
    if (previous && (body.on !== false || !previous.on)) {
      if (this.hosted) await recordControl(this.store,'climate','preparing','busy',seconds(),body);
      return { ok: false, error: 'failed', message: 'A climate request is already in progress.' };
    }
    const job = { on: body.on, id: crypto.randomUUID(), timer };
    this.climateJob = job;
    job.done = (async () => {
      if (body.on === false) await cancelPending(this);
      if (previous) await previous.done.catch(() => {});
      // Only the request actually dispatched may be confirmed, never the wait
      // in front of it. Store one opaque local ID, never the vendor command ID.
      const result = await this.performCommand(body, undefined, job);
      if (!result.ok) {
        const failure = { id:job.id, failed:true, at:seconds(), failure:job.failure ?? 'failed' };
        await this.store.put('lastClimate', failure);
        if (result.state?.supportReport) result.state.supportReport = (await this.getState()).supportReport;
      }
      return result;
    })().finally(() => {
      if (this.climateJob === job) this.climateJob = null;
    });
    if (timer) return job.done;
    const reply = await waitForReply(job.done, body.waitSeconds ?? (this.hosted ? 12 : 45));
    if (reply) return { ...reply, climateRequestId:job.id };
    this.defer(job.done.then(async result => {
      if (!result.ok && (await this.getSettings()).alerts.command_failed) {
        await this.notify({ id: 'command_failed', title: 'Climate request failed', body: this.hosted ? 'Check climate in the car.' : result.message || 'Check climate in the car.' });
      }
    }));
    return { ok: true, result: 'pending', state: await this.getState(), climateRequestId:job.id };
  }

  async performCommand(body, onBackground = task => this.defer(task), climateJob = null, authorization = null) {
    const client = await this.client();
    if (!client) return { ok: false, error: 'not_signed_in' };
    const now = seconds();
    let stage = 'preparing';
    let wake;
    const attempt = {observed:unobservable.has(body.type) ? 'unavailable' : 'waiting'};
    const record = async (phase, outcome, code) => {
      if (!this.hosted) return;
      const observed = phase === 'reply' ? attempt.observed : undefined;
      attempt.seq = await recordControl(this.store,body.type,phase,outcome,seconds(),body,code,wake,observed);
      if (observed && observed !== attempt.observed) await recordObservation(this.store,attempt.seq,attempt.observed);
    };
    try {
      const vehicle = await this.vehicle(client);
      const id = vehicle.carId;
      const state = await this.store.get('state');
      const settings = await this.getSettings();
      let send;
      let needsPin = false;
      let remember = null;

      const refusal = unsupported(await this.capabilities(), body);
      if (refusal) {
        await record('preparing','unsupported');
        return { ok: false, error: 'unsupported', message: refusal };
      }
      if (body.type === 'seatHeat' || body.type === 'seatVent') {
        const levels = [body.driver,body.passenger].filter(v => v != null);
        if (!levels.length || !levels.every(v => Number.isInteger(v) && v >= 0 && v <= 3))
          return {ok:false,error:'invalid_request'};
      }
      if (body.type === 'steeringHeat' && typeof body.on !== 'boolean') return {ok:false,error:'invalid_request'};

      // Delay the baseline until after wake, serial-number queue and any PIN
      // approval. Never let an earlier reading or an overlapping command count.
      const beforeSend = async () => {
        const current = await this.store.get('state');
        if (climateJob?.timer) await claimTimer(this,climateJob.timer,id);
        const approved = await authorization?.beforeSend?.();
        attempt.after = Math.max(seconds(),approved?.after ?? 0,current?.updatedAt ?? 0);
        const {type,open,locked,on,driver,passenger,percent,enabled,start,end,timeZone} = body;
        attempt.target = {type,open,locked,on,driver,passenger,percent,enabled,start,end,timeZone,tempC:attempt.tempC};
        this.observations.set(type,attempt);
      };
      const access = {...authorization,beforeSend};

      switch (body.type) {
        case 'refresh': {
          const check = this.refreshReport(client, id, state);
          const reply = await waitForReply(check, 12);
          if (reply) return reply;
          onBackground(check.catch(err => this.diagnostic('[refresh]', err.message)));
          return { ok: true, result: 'pending', state: await this.getState() };
        }
        case 'climate': {
          const [on, tempC, minutes] = climateSettings(body, state, settings);
          if (on) attempt.tempC = tempC;
          const timer = climateJob?.timer;
          send = () => client.setAirConditioner(id,on,tempC,timer?.minutes ?? minutes,beforeSend);
          if (on) remember = memory => { memory.climateRemote = { startedAt: now, targetC: tempC }; };
          else remember = memory => { memory.climateRemote = null; };
          break;
        }
        case 'lock':
          needsPin = true;
          send = () => client.setLocked(id, body.locked !== false, access);
          break;
        case 'windows':
          needsPin = true;
          send = () => client.setWindows(id, Boolean(body.open), access);
          break;
        case 'trunk':
          needsPin = true;
          send = () => client.setTrunk(id, body.open !== false, access);
          break;
        case 'seatHeat':
          send = () => client.setSeatHeat(id, { driver: body.driver, passenger: body.passenger }, beforeSend);
          break;
        case 'seatVent':
          send = () => client._signedCommand(client.paths.seatsHeat.replace(/heat$/, 'wind'), id, seatPayload('seats_wind', body), { beforeSend });
          break;
        case 'chargeSchedule': {
          if (!(await this.capabilities())?.chargeSchedule) {
            return { ok: false, error: 'unsupported', message: 'This car does not advertise scheduled charging.' };
          }
          const snapshot = await client.getRestCondition(id);
          const change = planChange(snapshot?.raw?.charge, body);
          send = () => client.setChargePlan(id, change, beforeSend);
          break;
        }
        case 'chargeLimit': {
          if (!(await this.capabilities())?.chargeLimit && body.experimental !== true) {
            return { ok: false, error: 'unsupported', message: 'Charge limits are unconfirmed for this car.' };
          }
          const percent = Number.isInteger(body.percent) ? body.percent : null;
          if (!(percent >= 50 && percent <= 100)) return { ok: false, error: 'failed', message: 'The charge limit must be between 50 and 100%.' };
          send = () => client.setChargeLimit(id, percent, beforeSend);
          break;
        }
        case 'steeringHeat':
          send = () => client.setSteeringWheelHeat(id, body.on, beforeSend);
          break;
        case 'flash':
          send = () => client.flashHonk(id, DeepalClient.FLASH_HONK.FLASH);
          break;
        case 'horn':
          send = () => client.flashHonk(id, DeepalClient.FLASH_HONK.HORN);
          break;
        case 'find':
          send = () => client.flashHonk(id, DeepalClient.FLASH_HONK.FLASH_AND_HORN);
          break;
        default:
          return { ok: false, error: 'unknown_command' };
      }

      if (needsPin && (this.hosted ? !authorization?.rcToken : !client.controlPin))
        return { ok:false, error:'pin_required' };
      // An unrelated fresh battery reading can hide an old access/HVAC report.
      const seats = body.type === 'seatHeat' || body.type === 'seatVent';
      const times = seats ? ['driver','passenger'].filter(side => body[side] != null)
        .map(side => state?.comfortReportedAt?.[body.type]?.[side]) :
        [needsPin ? state?.accessReportedAt : body.type === 'climate' ? state?.climate?.reportedAt :
          state?.comfortReportedAt?.steeringHeat];
      const mqtt = DeepalClient.isMqttVehicle(vehicle.protocolType);
      const missingAccess = mqtt && needsPin && (body.type === 'windows'
        ? state?.openings?.windowsUncertain !== false || state.openings.windowsConflict
        : body.type === 'lock' ? typeof state?.locked !== 'boolean' : typeof state?.openings?.trunk !== 'boolean');
      const stale = missingAccess || times.some(at => {
        const reported = at ?? state?.updatedAt;
        return (at == null && (mqtt || state?.awake === false)) ||
          !Number.isSafeInteger(reported) || reported > now || now-reported > STALE_AFTER_S;
      });
      if (stale && (needsPin || (comfortControls.has(body.type) && !climateJob?.timer && mqtt))) {
        // Bounded preflight only. Never retry a physical command. A manual
        // refresh may already own the MQTT channel for up to a minute.
        const secondsToWait = 10;
        const waking = this.wake(client,id,secondsToWait*1000);
        const outcome = await waitForReply(waking,secondsToWait);
        if (outcome === null) {
          this.defer(waking.catch(() => {}));
          wake = 'inProgress';
        } else if (outcome === false) wake = 'cooldown';
        else if (outcome?.failed) wake = 'failed';
        else wake = ['first','newer'].includes(sourceResult(outcome?.report,liveBaseline(state),seconds())) ? 'received' : 'stale';
      }
      stage = 'sending';
      const commandId = await send();
      const after = attempt.after ?? seconds();
      // The result poll below owns the outcome, even after a short client wait.
      stage = null;
      await this.append('history', { t: now, command: body.type }, MAX_HISTORY);

      const settle = (async () => {
        let result;
        try {
          result = await client.waitForCommand(id, commandId, 45000);
        } catch (err) {
          await record('checking', commandFailure(err));
          throw err;
        }
        const outcome = controlOutcome(result);
        if (attempt.after) await this.checkObservations(await this.store.get('state'));
        await record('reply', outcome, result.raw?.resultCode);
        if (climateJob && result.status === 'failed') {
          climateJob.failure = outcome;
        }
        if ((result.status === 'success' || result.status === 'already_done') && remember) {
          const memory = (await this.store.get('memory')) || {};
          remember(memory);
          await this.store.put('memory', memory);
        }
        if (climateJob && result.status !== 'failed') {
          await this.store.put('lastClimate', { id:climateJob.id, on:climateJob.on, after, at:seconds(),
            seq:attempt.seq, tempC:attempt.tempC,
            outcome:result.status === 'pending' ? 'pending' : 'acknowledged' });
        }
        const readBack = async () => {
          await new Promise(resolve => setTimeout(resolve, 4000));
          // An older poll might predate this command.
          await this.polling;
          await this.poll();
          await this.checkObservations(await this.store.get('state'));
        };
        if (climateJob?.on === false && result.status === 'failed' && String(result.raw?.resultCode) === '-1') {
          // Deepal can return a network error just before the car reports Off.
          // Use the usual read-back once, without retrying Stop or waking the car.
          const failedAt = seconds();
          const check = readBack().then(() => this.store.get('state')).catch(() => null);
          this.defer(check);
          const report = await waitForReply(check, 15);
          // The read must follow the error, but Off can be reported while awaiting the result.
          if (report?.polledAt > failedAt && observation(report,body,after,seconds()) === 'matched') {
            // Only the observed state is confirmed. Don't invent a command acknowledgement.
            await this.store.put('lastClimate', { id:climateJob.id, on:false, after, at:seconds(), seq:attempt.seq, outcome:'pending' });
            return { status:'pending', message:'The car reported climate off. Deepal returned a network error (-1).' };
          }
          return { status:'failed', message:'Stop unconfirmed. Deepal reported a network error (-1). Check the car.' };
        }
        // A motor or heater may still be settling at the first poll. Keep the
        // second read off the response path and cancel it on session change.
        const read = async () => {
          await readBack().catch(() => {});
          if (!this.hosted || !comfortControls.has(body.type) || result.status === 'failed' ||
              this.observations.get(body.type) !== attempt || attempt.observed === 'matched') return;
          this.defer((async () => {
            await new Promise(resolve => setTimeout(resolve,12000));
            await this.polling;
            const grant = await this.store.get('grant');
            if (!grant || grant.expires <= seconds() || (await this.meta()).session !== 'ok' ||
                this.changing || this.observations.get(body.type) !== attempt ||
                attempt.observed === 'matched' || seconds()-after > 120) return;
            await this.poll();
            await this.checkObservations(await this.store.get('state'));
          })().catch(() => {}));
        };
        if (body.type === 'climate') this.defer(read());
        else if (!authorization) await read();
        if (result.status === 'failed' && body.type === 'climate') {
          const code = String(result.raw?.resultCode ?? '');
          const detail = /^-?\d{1,8}$/.test(code) ? ' (' + code + ')' : '';
          result.message = (result.message || 'The car refused the climate command') + detail;
        }
        return result;
      })();
      const first = body.type === 'climate' ? await settle : await waitForReply(settle, body.waitSeconds ?? (this.hosted ? 12 : 45));
      if (!first) {
        // The caller (Siri) could not wait; finish in the background and say so if it fails.
        const completion = settle.then(async result => {
          if (result.status === 'failed' && (await this.getSettings()).alerts.command_failed) {
            let detail = this.hosted ? body.type : result.message || body.type;
            if (authorization && body.type === 'windows') {
              // A delayed negative reply is distinct from missing telemetry.
              // Never include vendor text, credentials or vehicle identifiers.
              const code = String(result.raw?.resultCode ?? '');
              detail = (body.open ? 'Open windows' : 'Close windows') +
                ' · Changan reported a failure' + (/^-?\d{1,8}$/.test(code) ? ' (' + code + ')' : '');
            }
            await this.notify({ id: 'command_failed', title: authorization ? 'Control unconfirmed. Check the car.' : 'The car refused a command', body: detail });
          }
        }, err => this.diagnostic('[command]', err.message));
        onBackground(completion);
        return { ok: true, result: 'pending', state: await this.getState() };
      }
      const latest = await this.getState();
      // The alarm records provider acceptance internally. It never displays
      // that acceptance as a successful user command.
      if (!climateJob?.timer && first.status !== 'failed' &&
          (this.observations.get(body.type) !== attempt ||
           observation(latest,attempt.target,attempt.after,seconds()) !== 'matched')) {
        return {ok:true,result:'pending',state:latest};
      }
      return { ok:first.status !== 'failed', result:first.status, message:first.message, state:latest };
    } catch (err) {
      if (stage === 'sending' && this.observations.get(body.type) === attempt) this.observations.delete(body.type);
      const failure = commandFailure(err, authorization);
      if (stage) await record(stage,failure);
      if (climateJob) climateJob.failure = commandFailure(err);
      if (sessionGone(err)) {
        await this.patchMeta({ session: 'expired', lastError: err.message });
        return { ok: false, error: 'not_signed_in', message: err.message };
      }
      if (err instanceof DeepalCommandNotReady || err instanceof DeepalCommandAuthError) {
        if (!authorization) return { ok:false, error:'pin_required', message:err.message };
        // A failed result lookup cannot tell us whether the car acted.
        if (stage !== 'sending' || failure === 'connectionError') return {ok:false,error:'failed'};
        if (err instanceof DeepalCommandSigningError || err instanceof DeepalCommandNotReady)
          return {ok:false,error:'control_signing'};
        if (failure === 'saved073' || failure === 'saved074') return {ok:false,error:'control_reauth'};
        return {ok:false,error:'control_refused'};
      }
      if (err instanceof DeepalRateLimitError) return { ok: false, error: 'rate_limited', message: err.message };
      return { ok: false, error: 'failed', message: err.message };
    }
  }
}

// Keep the original keys for hosted accounts and the first self-hosted phone.
function activitySuffix(device, index) {
  return (device?.secondary ?? index > 0) ? ':' + device.token : '';
}

async function clearPhoneActivity(store, suffix) {
  await store.delete('activityToken' + suffix);
  await store.delete('activity' + suffix);
}

async function updatePhoneActivity(car, device, suffix, state, vehicle, settings, now) {
  const activityKey = 'activity' + suffix;
  const tokenKey = 'activityToken' + suffix;
  const target = await car.store.get(tokenKey);
  let previous = await car.store.get(activityKey);
  if (previous?.dismissed) {
    if (target) previous = null;
    else {
      if (state.battery?.charging === false && state.updatedAt >= previous.lastReportAt && state.updatedAt <= now + 120) {
        await car.store.delete(activityKey);
      }
      return;
    }
  }
  if (previous?.pendingEndAt && !target && now - previous.pendingEndAt >= 1800) {
    await car.store.delete(activityKey);
    previous = null;
  }
  // A short foreground charge can finish entirely between two Worker polls.
  if (!previous && target?.at && state.battery?.charging === false && state.updatedAt >= target.at - 120) {
    previous = { phase: 'charging', startedAt: target.at, lastReportAt: target.at - 120 };
  }
  const step = activityStep(state, previous || null, settings.fullPercent, now);
  if (!step.action) return;
  const content = chargingContent(state, step.phase);
  if (step.action === 'end' && !Number.isFinite(state.battery.percent)) {
    content.percent = Math.round(previous?.sent?.percent ?? 0);
  }
  const message = { pushType: 'liveactivity', topicSuffix: '.push-type.liveactivity', priority: step.action === 'update' && step.phase === 'charging' ? 5 : 10 };
  const send = (target, payload) => car.push(target, { ...message, payload }).catch(err => ({ ok: false, reason: err.message }));

  // A foreground start can register its update token before the next poll.
  if (target) {
    const action = step.action === 'start' ? 'update' : step.action;
    const result = await send(target, activityPayload({ action, content, dismissAt: step.dismissAt }, now));
    if (!result.ok) car.diagnostic('[activity]', action, result.status, result.reason);
    if ((await car.store.get(tokenKey))?.token !== target.token) return;
    if (result.gone) {
      await car.store.delete(tokenKey);
      if (state.battery.charging) {
        // Respect a dismissal for this charge. A new token can still resume updates.
        await car.store.put(activityKey, { dismissed: true, lastReportAt: state.updatedAt });
      } else await car.store.delete(activityKey);
      return;
    }
    if (!result.ok) return;
    if (action === 'end') await car.store.delete(tokenKey);
  } else if (step.action === 'start') {
    const eta = formatDuration(state.battery.minutesToFull);
    const alert = { title: 'Charging', body: `${content.percent}%${eta ? ` · about ${eta} to full` : ''}` };
    const payload = activityPayload({ action: 'start', content, vehicleName: vehicle.nickName || vehicle.seriesName, alert }, now);
    if (!device?.liveActivityStartToken) return;
    const result = await send({ token: device.liveActivityStartToken, environment: device.environment }, payload);
    if (!result.ok) {
      car.diagnostic('[activity] start', result.status, result.reason);
      return;
    }
  } else {
    // Keep the last delivered state until the phone registers its token.
    if (step.action === 'end' && !previous.pendingEndAt) {
      await car.store.put(activityKey, { ...previous, pendingEndAt: now, lastReportAt: state.updatedAt });
    }
    return;
  }
  if (step.activity) await car.store.put(activityKey, step.activity);
  else await car.store.delete(activityKey);
}

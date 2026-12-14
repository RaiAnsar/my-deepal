// The one Durable Object: owns the Changan session, the car's last state, alert memory, devices and settings.

import { DurableObject } from 'cloudflare:workers';
import DeepalClient from './deepal/DeepalClient.js';
import { buildState, nextPollDelay, fingerprint } from './state.mjs';
import { evaluate, DEFAULT_SETTINGS } from './rules.mjs';
import { apnsConfigured, sendPush, alertPayload } from './apns.mjs';
import { activityStep, chargingContent, activityPayload } from './activity.mjs';
import { formatDuration } from './rules.mjs';
import { capabilitiesFrom, unsupported, seatPayload } from './capabilities.mjs';

const { DeepalAuthError, DeepalCommandAuthError, DeepalCommandNotReady, DeepalRateLimitError } = DeepalClient.errors;
const WAKE_COOLDOWN_S = 300;
const STALE_AFTER_S = 120;
const MAX_EVENTS = 100;
const MAX_HISTORY = 400;
const FUNCTIONS_TTL_S = 86400;
const FUNCTIONS_RETRY_S = 3600;

const seconds = () => Math.floor(Date.now() / 1000);
const clamp = (value, min, max) => Math.max(min, Math.min(max, value));
// A command the PIN gates is an auth error of its own kind; it does not mean the session is gone.
const sessionGone = err => err instanceof DeepalAuthError && !(err instanceof DeepalCommandAuthError) && !(err instanceof DeepalCommandNotReady);

export class Car extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.deepal = null;
    this.polling = null;
  }

  get store() {
    return this.ctx.storage;
  }

  // --- Session ---------------------------------------------------------------

  makeClient(session = {}) {
    return new DeepalClient({
      country: this.env.COUNTRY,
      language: 'en_US',
      environment: this.env.ENVIRONMENT,
      session,
      onSessionChange: next => { this.store.put('session', next); },
      log: (...args) => console.log('[deepal]', ...args),
    });
  }

  async client() {
    if (this.deepal) return this.deepal;
    const session = await this.store.get('session');
    if (!session || !session.accessToken) return null;
    this.deepal = this.makeClient(session);
    this.deepal.controlPin = (await this.store.get('pin')) || null;
    return this.deepal;
  }

  async adopt(client) {
    this.deepal = client;
    client.controlPin = (await this.store.get('pin')) || null;
    await this.store.put('session', client.getSession());
    await this.store.delete(['vehicle', 'pendingLogin', 'functions']);
    await this.patchMeta({ session: 'ok', sessionAlerted: false, failures: 0, lastError: null });
    await this.poll();
    return this.getState();
  }

  /** Take over a session that was created elsewhere (the login test on the Mac). */
  async importSession(session) {
    if (!session || !session.accessToken || !session.refreshToken) return { error: 'bad_session' };
    return this.adopt(this.makeClient(session));
  }

  async loginRequest(email) {
    const client = this.makeClient();
    await client.requestEmailCode(email);
    await this.store.put('pendingLogin', { email, session: client.getSession() });
    return { ok: true };
  }

  async loginVerify(code) {
    const pending = await this.store.get('pendingLogin');
    if (!pending) return { error: 'no_pending_login' };
    const client = this.makeClient(pending.session);
    await client.loginWithEmailCode(pending.email, String(code).trim());
    return this.adopt(client);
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
    const path = `${client.env.prefix}/intl-app-user/api/vehicle/function-config`;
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
    console.log('[functions]', failure);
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
    await this.store.put('meta', meta);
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
      if (id in DEFAULT_SETTINGS.alerts) next.alerts[id] = Boolean(on);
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
    const devices = (await this.store.get('devices')) || {};
    devices[token] = {
      token,
      environment: environment === 'development' ? 'development' : 'production',
      liveActivityStartToken: liveActivityStartToken || (devices[token] && devices[token].liveActivityStartToken) || null,
      seenAt: seconds(),
    };
    await this.store.put('devices', devices);
    return { ok: true, push: apnsConfigured(this.env) };
  }

  /** The push token of the charging activity running on the phone. */
  async setLiveActivity({ token, environment } = {}) {
    if (typeof token !== 'string' || !/^[0-9a-f]{32,}$/i.test(token)) return { error: 'bad_token' };
    const devices = Object.values((await this.store.get('devices')) || {});
    await this.store.put('activityToken', { token, environment: environment || (devices[0] && devices[0].environment) || 'production', at: seconds() });
    return { ok: true };
  }

  /** Keep the Lock Screen charging activity in step with the car. */
  async updateActivity(state, vehicle, settings, now) {
    if (!apnsConfigured(this.env)) return;
    const step = activityStep(state, (await this.store.get('activity')) || null, settings.fullPercent, now);
    if (!step.action) return;
    const content = chargingContent(state, step.phase, now);
    const message = { pushType: 'liveactivity', topicSuffix: '.push-type.liveactivity', priority: step.action === 'update' && step.phase === 'charging' ? 5 : 10 };
    const send = (target, payload) => sendPush(this.env, target, { ...message, payload }).catch(err => ({ ok: false, reason: err.message }));

    if (step.action === 'start') {
      await this.store.delete('activityToken');
      const eta = formatDuration(state.battery.minutesToFull);
      const alert = { title: 'Charging', body: `${content.percent}%${eta ? ` · about ${eta} to full` : ''}` };
      const payload = activityPayload({ action: 'start', content, vehicleName: vehicle.nickName || vehicle.seriesName, alert }, now);
      for (const device of Object.values((await this.store.get('devices')) || {})) {
        if (!device.liveActivityStartToken) continue;
        const result = await send({ token: device.liveActivityStartToken, environment: device.environment }, payload);
        if (!result.ok) console.log('[activity] start', result.status, result.reason);
      }
    } else {
      const target = await this.store.get('activityToken');
      if (target) {
        const result = await send(target, activityPayload({ action: step.action, content, dismissAt: step.dismissAt }, now));
        if (!result.ok) console.log('[activity]', step.action, result.status, result.reason);
        if (result.gone || step.action === 'end') await this.store.delete('activityToken');
      }
    }
    if (step.activity) await this.store.put('activity', step.activity);
    else await this.store.delete('activity');
  }

  async notify(alert) {
    await this.append('events', { t: seconds(), ...alert }, MAX_EVENTS);
    if (!apnsConfigured(this.env)) return;
    const devices = (await this.store.get('devices')) || {};
    let changed = false;
    for (const device of Object.values(devices)) {
      try {
        const result = await sendPush(this.env, device, { payload: alertPayload(alert), collapseId: alert.id });
        if (result.gone) {
          delete devices[device.token];
          changed = true;
        } else if (!result.ok) {
          console.log('[apns]', result.status, result.reason);
        }
      } catch (err) {
        console.log('[apns] send failed:', err.message);
      }
    }
    if (changed) await this.store.put('devices', devices);
  }

  // --- Reading the car ---------------------------------------------------------

  async alarm() {
    await this.poll();
  }

  /** Called by the cron trigger: restarts the read loop if an alarm was ever lost. */
  async watchdog() {
    const meta = await this.meta();
    if (meta.session === 'ok' && (await this.store.getAlarm()) === null) await this.store.setAlarm(Date.now() + 1000);
  }

  /** One read. Never wakes the car. Overlapping callers share the same read. */
  poll() {
    if (!this.polling) this.polling = this.readOnce().finally(() => { this.polling = null; });
    return this.polling;
  }

  async readOnce() {
    const now = seconds();
    const client = await this.client();
    if (!client) {
      await this.patchMeta({ session: 'none' });
      return;
    }
    let state = (await this.store.get('state')) || null;
    let meta = await this.meta();
    try {
      const vehicle = await this.vehicle(client);
      await this.functions();
      let live = null;
      let rest = null;
      let liveError = null;
      if (DeepalClient.isMqttVehicle(vehicle.protocolType)) {
        try {
          live = await client.getMqttCondition(vehicle.carId);
        } catch (err) {
          if (sessionGone(err)) throw err;
          liveError = err.message;
        }
      }
      try {
        rest = await client.getRestCondition(vehicle.carId);
      } catch (err) {
        if (sessionGone(err) || !live) throw err;
      }

      const prev = state;
      state = buildState({ live, rest, prev, now });
      const settings = await this.getSettings();
      const { alerts, memory } = evaluate(prev, state, (await this.store.get('memory')) || {}, settings, now);
      const changed = fingerprint(prev) !== fingerprint(state);
      await this.store.put({ state, memory });
      meta = await this.patchMeta({
        session: 'ok',
        sessionAlerted: false,
        failures: 0,
        lastError: liveError,
        lastChangeAt: changed ? now : meta.lastChangeAt || null,
      });
      if (changed || !prev) {
        const b = state.battery;
        await this.append('history', {
          t: now, live: Boolean(live), awake: state.awake, charge: b.chargeState, percent: b.percent, amps: b.currentA,
          toFull: b.minutesToFull, locked: state.locked, power: state.powerOn, climate: state.climate.on,
        }, MAX_HISTORY);
      }
      for (const alert of alerts) await this.notify(alert);
      await this.updateActivity(state, vehicle, settings, now);
    } catch (err) {
      if (sessionGone(err)) {
        this.deepal = null;
        if (!meta.sessionAlerted && (await this.getSettings()).alerts.connection_lost) {
          await this.notify({ id: 'connection_lost', title: 'Lost the connection to the car', body: 'Changan ended the session. Sign in again in the app.', urgent: true });
        }
        meta = await this.patchMeta({ session: 'expired', sessionAlerted: true, lastError: err.message });
      } else {
        meta = await this.patchMeta({ failures: (meta.failures || 0) + 1, lastError: err.message });
      }
    }
    // No session, no polling: it starts again after a sign-in.
    if (meta.session === 'ok') await this.store.setAlarm(Date.now() + nextPollDelay(state, meta.lastChangeAt, now) * 1000);
  }

  async getState() {
    const [state, vehicle, meta] = await Promise.all([this.store.get('state'), this.store.get('vehicle'), this.meta()]);
    return {
      session: meta.session,
      lastError: meta.lastError || null,
      push: apnsConfigured(this.env),
      hasPin: Boolean(await this.store.get('pin')),
      vehicle: vehicle
        ? { name: vehicle.nickName || vehicle.seriesName, series: vehicle.seriesName, plate: vehicle.licensePlate, imageUrl: vehicle.imageUrl }
        : null,
      capabilities: await this.capabilities(),
      ...(state || {}),
    };
  }

  // --- Commands ----------------------------------------------------------------

  async setPin(pin) {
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
  async wake(client, carId, timeoutMs) {
    const meta = await this.meta();
    const now = seconds();
    if (now - (meta.lastWakeAt || 0) < WAKE_COOLDOWN_S) return false;
    await this.patchMeta({ lastWakeAt: now });
    const state = await this.store.get('state');
    await client.wakeAndWaitForReport(carId, state ? state.updatedAt : null, timeoutMs).catch(err => console.log('[wake]', err.message));
    return true;
  }

  async command(body = {}) {
    const client = await this.client();
    if (!client) return { ok: false, error: 'not_signed_in' };
    const now = seconds();
    try {
      const vehicle = await this.vehicle(client);
      const id = vehicle.carId;
      const state = await this.store.get('state');
      const settings = await this.getSettings();
      let send;
      let needsPin = false;
      let remember = null;

      const refusal = unsupported(await this.capabilities(), body);
      if (refusal) return { ok: false, error: 'unsupported', message: refusal };

      switch (body.type) {
        case 'refresh': {
          const woke = await this.wake(client, id, 60000);
          await this.poll();
          return { ok: true, result: woke ? 'success' : 'cooldown', state: await this.getState() };
        }
        case 'climate': {
          const on = body.on !== false;
          const fallback = (state && state.climate.targetC) || 22;
          const tempC = clamp(Number(body.tempC) || fallback, 18, 32);
          send = () => client.setAirConditioner(id, on, tempC, settings.climateMinutes);
          if (on) remember = memory => { memory.climateRemote = { startedAt: now, targetC: tempC }; };
          else remember = memory => { memory.climateRemote = null; };
          break;
        }
        case 'lock':
          needsPin = true;
          send = () => client.setLocked(id, body.locked !== false);
          break;
        case 'windows':
          needsPin = true;
          send = () => client.setWindows(id, Boolean(body.open));
          break;
        case 'trunk':
          needsPin = true;
          send = () => client.setTrunk(id, body.open !== false);
          break;
        case 'seatHeat':
          send = () => client.setSeatHeat(id, { driver: body.driver, passenger: body.passenger });
          break;
        case 'seatVent':
          send = () => client._signedCommand(client.paths.seatsHeat.replace(/heat$/, 'wind'), id, seatPayload('seats_wind', body));
          break;
        case 'chargeLimit': {
          const percent = Math.round(Number(body.percent));
          if (!(percent >= 50 && percent <= 100)) return { ok: false, error: 'failed', message: 'The charge limit must be between 50 and 100%.' };
          send = () => client.setChargeLimit(id, percent);
          break;
        }
        case 'steeringHeat':
          send = () => client.setSteeringWheelHeat(id, body.on !== false);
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

      if (needsPin) {
        if (!client.controlPin) return { ok: false, error: 'pin_required' };
        if (!state || now - (state.updatedAt || 0) > STALE_AFTER_S) await this.wake(client, id, 30000);
      }
      const commandId = await send();
      await this.append('history', { t: now, command: body.type }, MAX_HISTORY);

      const settle = (async () => {
        const result = await client.waitForCommand(id, commandId, 45000);
        if ((result.status === 'success' || result.status === 'already_done') && remember) {
          const memory = (await this.store.get('memory')) || {};
          remember(memory);
          await this.store.put('memory', memory);
        }
        await new Promise(resolve => setTimeout(resolve, 4000));
        await this.poll();
        return result;
      })();
      const waitMs = clamp(Number(body.waitSeconds ?? 45), 0, 55) * 1000;
      const first = await Promise.race([settle, new Promise(resolve => setTimeout(() => resolve(null), waitMs))]);
      if (!first) {
        // The caller (Siri) could not wait; finish in the background and say so if it fails.
        this.ctx.waitUntil(settle.then(async result => {
          if (result.status === 'failed' && (await this.getSettings()).alerts.command_failed) {
            await this.notify({ id: 'command_failed', title: 'The car refused a command', body: result.message || body.type });
          }
        }, err => console.log('[command]', err.message)));
        return { ok: true, result: 'pending', state: await this.getState() };
      }
      return { ok: first.status !== 'failed', result: first.status, message: first.message, state: await this.getState() };
    } catch (err) {
      if (sessionGone(err)) {
        await this.patchMeta({ session: 'expired', lastError: err.message });
        return { ok: false, error: 'not_signed_in', message: err.message };
      }
      if (err instanceof DeepalCommandNotReady || err instanceof DeepalCommandAuthError) return { ok: false, error: 'pin_required', message: err.message };
      if (err instanceof DeepalRateLimitError) return { ok: false, error: 'rate_limited', message: err.message };
      return { ok: false, error: 'failed', message: err.message };
    }
  }
}

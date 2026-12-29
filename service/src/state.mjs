// Turns the client's readings into the one state object the app and the alert rules use.

import { chargePlan } from './charging.mjs';

const CHARGE_STATES = { 0: 'unplugged', 1: 'plugged', 2: 'plugged', 3: 'charging_ac', 4: 'charging_dc', 5: 'plugged', 8: 'scheduled' };
const AWAKE_WINDOW_S = 180;
// Below this the car is not taking charge, whatever its status code says.
const MIN_CHARGE_A = 0.5;
// Flags from a car that has not reported for this long are no reason to read fast.
const FRESH_S = 900;

// A successful fetch can repeat an hours-old vehicle timestamp.
export function reportAge(at, now) {
  if (!Number.isSafeInteger(at) || at <= 0 || at > now) return 'unknown';
  const age = now - at;
  if (age < FRESH_S) return 'fresh';
  if (age < 3600) return '15mTo1h';
  if (age < 5 * 3600) return '1hTo5h';
  return '5hPlus';
}

// Apply at read time so a cached report ages out even when polling stops.
export function hasFreshAccess(state, now) {
  const at = state?.accessReportedAt;
  return reportAge(at,now) === 'fresh' && Number.isSafeInteger(state.updatedAt) &&
    state.updatedAt >= at && state.updatedAt <= now;
}

export function displayedLock(state, now) {
  return hasFreshAccess(state, now) ? state.locked ?? null : null;
}

export function unknownOpenings() {
  return { doors: null, hood: null, windows: null, windowsUncertain: true, windowsConflict: false, trunk: null };
}

const round = (value, digits = 0) => (value === null || value === undefined ? null : Number(value.toFixed(digits)));
const num = value => (typeof value === 'number' && Number.isFinite(value) ? value : null);
const pick = (...values) => values.find(v => v !== null && v !== undefined) ?? null;

/** The car reports absolute humidity (g/m3); the cabin temperature turns it into a percentage. */
export function relativeHumidity(absolute, tempC) {
  if (absolute === null || tempC === null) return null;
  const saturationPressure = 6.112 * Math.exp((17.62 * tempC) / (243.12 + tempC));
  const saturation = (216.7 * saturationPressure) / (273.15 + tempC);
  return Math.max(0, Math.min(100, Math.round((absolute / saturation) * 100)));
}

function chargeCode(reading) {
  if (!reading) return null;
  if (reading.chargingStatus !== null && reading.chargingStatus !== undefined) return reading.chargingStatus;
  // The REST snapshot carries the same 0-4 code under chargeConStatus.
  const code = reading.raw && reading.raw.charge ? reading.raw.charge.chargeConStatus : null;
  return Number.isInteger(code) && code >= 0 && code <= 4 ? code : null;
}

/**
 * Whether a car whose code says "charging" (3 or 4) is really taking charge. The code stays on after the
 * charge finishes: on 2026-12-13 the car reported code 3 with 100 %, 0 A and 0 minutes left, and kept
 * reporting that after it went to sleep. So the current decides. At 100 % no current means done. Below
 * 100 % one read without current can be a blip: a car that was charging stays "charging" until the next
 * read agrees.
 */
function takingCharge(percent, current, prev) {
  const full = percent !== null && percent >= 100;
  if (current === null) return !full; // the REST snapshot has no current
  if (current >= MIN_CHARGE_A) return true;
  if (full) return false;
  const before = prev ? prev.battery : null;
  return Boolean(before && before.charging && !(before.currentA !== null && before.currentA < MIN_CHARGE_A));
}

function tire(live, rest, position) {
  const source = (live && live.tires[position].pressureBar !== null ? live : rest) || live;
  const data = source ? source.tires[position] : null;
  if (!data) return { bar: null, alarm: null };
  return { bar: data.pressureBar, alarm: data.alarm === null ? null : data.alarm !== 0 };
}

function tireReadings(live, rest) {
  const readings = {
    frontLeft: tire(live, rest, 'frontLeft'),
    frontRight: tire(live, rest, 'frontRight'),
    rearLeft: tire(live, rest, 'rearLeft'),
    rearRight: tire(live, rest, 'rearRight'),
  };
  // Some reports temporarily send four zeros. Keep explicit vehicle alarms
  // but don't create or clear pressure alerts from an unavailable set.
  const wheels = Object.values(readings);
  if (wheels.every(wheel => wheel.bar === 0)) {
    for (const wheel of wheels) {
      wheel.bar = null;
      if (!wheel.alarm) wheel.alarm = null;
    }
  }
  return readings;
}

/**
 * @param {object} input
 * @param {object|null} input.live  parsed MQTT condition, or null when the car did not answer
 * @param {object|null} input.rest  parsed REST snapshot, or null
 * @param {object|null} input.prev  the previous state
 * @param {number} input.now        seconds
 */
export function buildState(input) {
  return resolveReadings(input).state;
}

// While two feeds are paired, compare subsequent packets against their own clock.
export const liveBaseline = state => state?.pairedLiveAt ?? state?.updatedAt;

// Only a real vehicle packet can establish access, drive and timer evidence on MQTT cars.
export function resolveReadings({ live, rest, prev, now, mqttExpected = false, receivedAt = now }) {
  if (mqttExpected) {
    const valid = (packet, tolerance = 0) => !packet?.raw?.timeEstimated && Number.isSafeInteger(packet?.lastUpdated) &&
      packet.lastUpdated > 0 && packet.lastUpdated <= receivedAt + tolerance;
    // A wake reply may lead our clock slightly. It cannot confirm access until coherent.
    if (!valid(live, 30) || live.lastUpdated < liveBaseline(prev)) live = null;
    if (!valid(rest)) {
      // A first, undated snapshot is useful for display only. Never advance a known time with it.
      rest = rest && !live && !prev?.updatedAt ? { ...rest, lastUpdated:null } : null;
    }
    const latest = Math.max(rest?.lastUpdated ?? 0, prev?.updatedAt ?? 0);
    if (live && latest > live.lastUpdated) {
      // Two groups from one exchange can differ by a few seconds. Keep the actual
      // drive sample intact and the access group's own time, never the cloud time.
      if (latest - live.lastUpdated <= 20 && receivedAt - live.lastUpdated < AWAKE_WINDOW_S) {
        const historyState = snapshot({live, rest, prev, now, mqttExpected, receivedAt});
        // A later lock report can arrive between the two clocks even when
        // the cloud is unavailable. Keep the newer dashboard measurements.
        const cloud = latest === prev?.updatedAt ? prev :
          snapshot({live:null, rest, prev:historyState, now, mqttExpected, receivedAt});
        const {awake, locked, openings, accessReportedAt} = historyState;
        return {live, historyState, cloudLeads:true, state:{
          ...cloud, polledAt:now, pairedLiveAt:live.lastUpdated, awake, locked, openings, accessReportedAt,
        }};
      }
      live = null;
    }
  }
  const state = snapshot({live, rest, prev, now, mqttExpected, receivedAt});
  if (mqttExpected && !live && prev?.pairedLiveAt && state?.updatedAt - prev.pairedLiveAt <= 20) {
    state.pairedLiveAt = prev.pairedLiveAt;
  }
  return {live, state};
}

function snapshot({ live, rest, prev, now, mqttExpected, receivedAt }) {
  // The S05 REST snapshot can predate the last live report by hours. A
  // successful read of that snapshot only establishes when we checked.
  if (mqttExpected && !live && prev?.updatedAt && (!rest?.lastUpdated || rest.lastUpdated <= prev.updatedAt)) {
    return {
      ...prev, polledAt: now, awake: false, accessReportedAt: null, locked: null,
      openings: unknownOpenings(),
    };
  }
  const main = live || rest;
  if (!main) return prev ? { ...prev, polledAt: now, awake: false, accessReportedAt: null } : null;

  // A sleeping S05 may still have an older REST snapshot. Never combine
  // access readings from that snapshot or the previous state with a live poll.
  const at = main.accessTime;
  // An unrelated packet may have a slightly later vehicle timestamp.
  // A large gap means a stale group, even within the same MQTT exchange.
  const coherent = Number.isSafeInteger(at) && Number.isSafeInteger(main.lastUpdated) &&
    at > 0 && at <= main.lastUpdated && main.lastUpdated - at <= 20;
  const access = (mqttExpected && !live) || (at != null && !coherent) ? null : main;
  const accessReportedAt = access && !main.raw?.timeEstimated && coherent &&
    main.lastUpdated <= receivedAt ? at : null;

  const code = chargeCode(live) ?? chargeCode(rest);
  const percent = pick(main.socPercent, prev && prev.battery.percent);
  const current = pick(main.chargeCurrentA);
  let chargeState = code === null ? (prev ? prev.battery.chargeState : null) : (CHARGE_STATES[code] ?? null);
  if ((code === 3 || code === 4) && !takingCharge(percent, current, prev)) chargeState = 'plugged';
  const charging = chargeState === null ? null : chargeState.startsWith('charging');
  const plugged = chargeState === null ? pick(main.chargerConnected) : chargeState !== 'unplugged';

  const measuredAt = (packet, field) => {
    const at = packet?.fieldTimes && field ? packet.fieldTimes[field] : packet?.lastUpdated;
    return !packet?.raw?.timeEstimated && Number.isSafeInteger(at) && at > 0 &&
      at <= packet.lastUpdated && packet.lastUpdated <= receivedAt ? at : null;
  };
  const limitSource = rest?.chargeLimitPercent != null ? rest : live?.chargeLimitPercent != null ? live : null;
  const limit = limitSource?.chargeLimitPercent ?? (!rest ? prev?.battery?.limitPercent : null);
  const limitReportedAt = limitSource ? measuredAt(limitSource) : prev?.battery?.limitReportedAt;
  const schedule = rest ? chargePlan(rest.raw?.charge) : prev?.battery?.schedule;
  if (schedule && rest) schedule.reportedAt = measuredAt(rest);
  const climateSource = typeof live?.climateOn === 'boolean' ? live : typeof rest?.climateOn === 'boolean' ? rest : null;
  // Display may carry old values forward. Only the exact source of each
  // requested field may corroborate an action, never a fallback value.
  const heatAt = side => live?.seatHeat?.[side] != null ? measuredAt(live,side+'SeatHeatStatus')
    : rest?.seatHeat?.[side] != null ? measuredAt(rest) : null;
  const ventAt = (side,key) => live?.raw?.seat?.[key]?.ventStatus != null ? measuredAt(live,side+'SeatAirStatus') : null;
  const liveRaw = (live && live.raw) || {};
  const fuelRaw = liveRaw.fuel || {};
  const seatRaw = liveRaw.seat || {};
  const batteryRange = pick(main.rangeKm, prev && prev.battery.rangeKm);
  const fuelPercent = pick(live && live.fuelPercent, prev && prev.fuel.percent);
  const fuelRange = pick(num(fuelRaw.remainingRange), prev && prev.fuel.rangeKm);
  const insideC = pick(main.insideTemperatureC, prev && prev.climate.insideC);
  const updatedAt = pick(main.lastUpdated, prev && prev.updatedAt);
  // REST truncates to whole kilometres. Preserve the live fraction within that same kilometre.
  const odometerKm = !live && Number.isInteger(main.odometerKm) && Math.floor(prev?.odometerKm) === main.odometerKm
    ? prev.odometerKm : pick(main.odometerKm, rest?.odometerKm, prev?.odometerKm);

  // The live report has no trustworthy steering wheel state and sleeping seats report nothing: REST fills those.
  const seat = side => pick(live && live.seatHeat[side], rest && rest.seatHeat[side], prev && prev.comfort.seatHeat[side]);
  const vent = (key, side) => pick(num((seatRaw[key] || {}).ventStatus), prev && prev.comfort.seatVent[side]);

  return {
    updatedAt,
    polledAt: now,
    awake: Boolean(live) && updatedAt !== null && now - updatedAt < AWAKE_WINDOW_S,
    powerOn: main.powerStatus === null ? (prev ? prev.powerOn : null) : main.powerStatus !== 0,
    odometerKm,
    battery: {
      percent,
      rangeKm: batteryRange,
      ...(Number.isInteger(limit) && limit >= 50 && limit <= 100 ? { limitPercent: limit, limitReportedAt } : {}),
      ...(schedule ? { schedule } : {}),
      chargeState,
      charging,
      plugged,
      currentA: charging ? current : null,
      minutesToFull: charging ? pick(main.remainingChargeTimeMin) : null,
    },
    fuel: { percent: fuelPercent, rangeKm: fuelRange },
    totalRangeKm: batteryRange === null ? null : batteryRange + (fuelRange || 0),
    accessReportedAt,
    locked: access?.locked ?? null,
    openings: {
      doors: access?.doorsOpen ?? null,
      windows: access?.windowsOpen ?? null,
      windowsUncertain: access?.windowsChecked !== true,
      windowsConflict: access?.windowsConflict === true,
      trunk: access?.trunkOpen ?? null,
      hood: access?.hoodOpen ?? null,
    },
    climate: {
      on: pick(climateSource?.climateOn, live ? null : prev?.climate?.on),
      reportedAt: climateSource ? measuredAt(climateSource,'airStatus') : live ? null : prev?.climate?.reportedAt ?? null,
      targetC: pick(main.targetTemperatureC, prev && prev.climate.targetC),
      targetReportedAt: main.targetTemperatureC != null ? measuredAt(main,'airConditioningSetTemperature')
        : prev?.climate?.targetReportedAt ?? null,
      insideC,
      outsideC: pick(main.outsideTemperatureC),
      humidityPercent: relativeHumidity(main.humidityPercent, insideC),
    },
    comfortReportedAt: {
      seatHeat: {driver:heatAt('driver'), passenger:heatAt('passenger')},
      seatVent: {driver:ventAt('driver','leftFront'), passenger:ventAt('passenger','rightFront')},
      steeringHeat: typeof rest?.steeringWheelHeat === 'boolean' ? measuredAt(rest) : null,
    },
    comfort: {
      seatHeat: { driver: seat('driver'), passenger: seat('passenger') },
      seatVent: { driver: vent('leftFront', 'driver'), passenger: vent('rightFront', 'passenger') },
      steeringWheelHeat: pick(rest && rest.steeringWheelHeat, prev && prev.comfort.steeringWheelHeat),
    },
    tires: tireReadings(live, rest),
    // null means the car has not said (it only reports lights while it is on).
    warnings: (live && live.warningLights) || (prev && prev.warnings) || null,
    keyBatteryLow: pick(live && live.keyBatteryLow, prev && prev.keyBatteryLow),
  };
}

/** How long until the next read, in seconds. Reads never wake the car. */
export function nextPollDelay(state, lastChangeAt, now) {
  if (!state) return 300;
  const fresh = state.updatedAt !== null && now - state.updatedAt < FRESH_S;
  if (fresh && (state.battery.charging || state.climate.on || state.powerOn)) return 120;
  if (lastChangeAt && now - lastChangeAt < 1800) return 300;
  return 900;
}

/** The parts of the state whose change counts as "something happened". */
export function fingerprint(state) {
  if (!state) return '';
  const { battery, locked, openings, climate, powerOn } = state;
  return JSON.stringify([battery.chargeState, battery.percent, locked, openings, climate.on, powerOn]);
}

export const _test = { round };

/** Use the current MQTT report only. Dashboard values can be inherited from
 * older polls and REST may truncate the odometer or omit the fuel gauge. */
export function driveSample(live, now) {
  const at = live?.lastUpdated;
  if (!Number.isSafeInteger(at) || live.raw?.timeEstimated !== false || at > now + 30 || now - at >= AWAKE_WINDOW_S) return null;
  const engine = live.raw?.vehicleStatus?.engineSts;
  const fuel = live.fuelPercent;
  const complete = live.raw.invalidDriveGauges === false && Number.isFinite(live.odometerKm) && live.odometerKm >= 0 &&
    Number.isFinite(live.socPercent) && live.socPercent >= 0 && live.socPercent <= 100 &&
    [0, 1, 2, 3].includes(live.powerStatus) &&
    Number.isInteger(live.chargingStatus) && CHARGE_STATES[live.chargingStatus] != null;
  const fuelPercent = complete && Number.isInteger(fuel) && fuel >= 0 && fuel <= 100 &&
    (engine == null || engine === 0 || engine === 1) ? fuel : null;
  const engineRunning = engine === 0 || engine === 1 ? engine === 1 : null;
  return { driveReportedAt: at, fuelPercent, engineRunning };
}

/** Keep distance in history even on short drives with no change to the battery gauge.
 * This is independent of the fingerprint used for the polling schedule. */
export function historyReading(prev, state, now, live, lastReadingAt = null, sample = null, previous = null) {
  if (!state) return null;
  // Retain fuel/engine transitions even when SOC and mileage are unchanged.
  // Keep gaps in driving coverage visible, without extra polls or wake-ups.
  const driving = state.powerOn && state.battery.chargeState === 'unplugged';
  const changed = sample?.fuelPercent != null && sample.fuelPercent !== previous?.fuelPercent;
  const coverage = driving && (sample?.fuelPercent !== previous?.fuelPercent ||
    sample?.engineRunning !== previous?.engineRunning || (sample?.fuelPercent != null && now - lastReadingAt >= 300));
  if (!changed && !coverage && prev && fingerprint(prev) === fingerprint(state)) {
    if (prev.odometerKm === state.odometerKm) return null;
    // Outside fuel coverage, keep distance-only samples at most every 15
    // minutes while powered on. Parked changes may be a missed trip.
    if (state.powerOn && lastReadingAt != null && now - lastReadingAt < 900) return null;
  }
  const b = state.battery;
  return {
    t: now, live, awake: state.awake, charge: b.chargeState, percent: b.percent, amps: b.currentA,
    toFull: b.minutesToFull, locked: state.locked, power: state.powerOn, climate: state.climate.on,
    odometerKm: state.odometerKm,
    ...sample,
  };
}

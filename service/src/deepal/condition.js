'use strict';

/**
 * Telemetry mapping ported from deepal_sdk (intl.py parse_condition and
 * mqtt.py normalize_s05_params). The S05 MQTT parameters are first normalized
 * into the REST condition shape, then both paths share parseCondition.
 */

const CHARGE_TIME_SENTINEL = 8191;
const MAX_CHARGE_CURRENT_A = 600;
// Internal metadata for a multi-packet response. Never trust a wire key
// for the timestamp of a different group of properties.
const ACCESS_TIME = Symbol('accessTime');
const FIELD_TIMES = Symbol('fieldTimes');

// S05 ChrgSts: 0 not charging, 1 AC connected, 2 DC connected, 3 AC charging, 4 DC charging, 5 stopped, 8 scheduled.
const CHARGE_STATES = [0, 1, 2, 3, 4, 5, 8];
const CHARGING_STATES = new Set([3, 4]);
const AC_GUN_STATES = new Set([1, 3, 8]);
const DC_GUN_STATES = new Set([2, 4]);

function asInt(value) {
  if (value === null || value === undefined || value === '' || typeof value === 'boolean') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? Math.trunc(parsed) : null;
}

// The dashboard accepts truncated numbers. Require whole gauge samples
// for history so that e.g. an invalid engine field cannot become "off".
function wholeGauge(value) {
  return Number.isInteger(value) || (typeof value === 'string' && /^\d+(?:\.0+)?$/.test(value.trim()));
}

function asFloat(value) {
  if (value === null || value === undefined || value === '' || typeof value === 'boolean') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

function asBool(value) {
  const number = asInt(value);
  return number === null ? null : number !== 0;
}

function first(params, ...keys) {
  for (const key of keys) {
    if (params[key] !== null && params[key] !== undefined) return params[key];
  }
  return null;
}

/** Seat levels are only trusted in 0-3; the sleep sentinel 6 means unknown. */
function seatLevel(value) {
  const level = wholeGauge(value) ? Number(value) : null;
  return level === null || level < 0 || level > 3 ? null : level;
}

function chargeState(value) {
  const parsed = asInt(value);
  return CHARGE_STATES.includes(parsed) ? parsed : null;
}

function cleanChargeCurrent(value) {
  const current = asFloat(value);
  if (current === null || current < 0 || current > MAX_CHARGE_CURRENT_A) return null;
  return current;
}

/** Resolve (ac, dc, active) currents against the charging state. */
function chargeCurrents(acValue, dcValue, stateValue) {
  const state = chargeState(stateValue);
  const acReported = asFloat(acValue) !== null;
  const dcReported = asFloat(dcValue) !== null;
  const ac = cleanChargeCurrent(acValue);
  const dc = cleanChargeCurrent(dcValue);
  if (state === 4) return [acReported ? 0 : null, dc, dc];
  if (state === 3) return [ac, dcReported ? 0 : null, ac];
  if (state !== null) {
    return [acReported ? 0 : null, dcReported ? 0 : null, acReported || dcReported ? 0 : null];
  }
  let active = ac !== null && ac !== 0 ? ac : dc;
  if (active === null && ac !== null) active = 0;
  return [ac, dc, active];
}

/** Gun codes 0 and 1 mean "not connected"; higher values mean plugged. */
function gunCodeConnected(value) {
  const code = asInt(value);
  if (code === null) return null;
  return code !== 0 && code !== 1;
}

function chargeGunFlags(stateValue, acGunValue, dcGunValue) {
  const state = chargeState(stateValue);
  if (state !== null) {
    return [state !== 0, AC_GUN_STATES.has(state), DC_GUN_STATES.has(state)];
  }
  const acGun = gunCodeConnected(acGunValue);
  const dcGun = gunCodeConnected(dcGunValue);
  let plugged = null;
  if (acGun || dcGun) plugged = true;
  else if (acGun === false || dcGun === false) plugged = false;
  return [plugged, acGun, dcGun];
}

function toMillis(value, fallback = Date.now()) {
  if (typeof value === 'number') return Math.trunc(value);
  if (typeof value === 'string' && value) {
    if (/^\d+$/.test(value)) return Number(value);
    const parsed = Date.parse(/[zZ]|[+-]\d\d:?\d\d$/.test(value) ? value : `${value}Z`);
    if (Number.isFinite(parsed)) return parsed;
  }
  return fallback;
}

/** A sleeping car reports healthy warning bits as 1; trust them only while powered. */
function warningLight(value, powerStatus) {
  return powerStatus === 0 ? null : asBool(value);
}

function times10(value) {
  const parsed = asFloat(value);
  return parsed === null ? null : parsed * 10;
}

/** Map S05 MQTT parameter names into the international REST condition shape. */
function normalizeS05Params(params) {
  const latest = first(params, 'lastUpdatedTime', 'lastUpdatedAt', 'latestDate');
  const reported = toMillis(latest, null);
  const chargeStatus = asInt(params.ChrgSts);
  const [acCurrent, dcCurrent, activeCurrent] = chargeCurrents(
    first(params, 'BattACChrgInCurr', 'battACChrgInCurr'),
    first(params, 'BattDCChrgInCurr', 'battDCChrgInCurr'),
    chargeStatus,
  );
  const [chargeConStatus, acGun, dcGun] = chargeGunFlags(
    chargeStatus,
    params.acChargeGunConnectionState,
    first(params, 'dcDhargeGunConnectionState', 'dcChargeGunConnectionState'),
  );
  const powerStatus = asInt(params.powerStatusFeedBack);
  const remainChargeTime = asInt(params.chargDeltMins);
  const tire = (pressure, temperature, alarm) => ({
    pressure: asFloat(params[pressure]),
    temperature: asFloat(params[temperature]),
    alarm: asInt(params[alarm]),
  });
  const seat = (heat, vent) => ({
    heatStatus: seatLevel(params[heat]),
    ventStatus: seatLevel(params[vent]),
  });

  return {
    lastUpdatedAt: reported ?? Date.now(),
    // Preserve the existing display timestamp but do not rely on a local
    // fallback when comparing fuel levels between vehicle reports.
    timeEstimated: reported == null,
    [FIELD_TIMES]: params[FIELD_TIMES],
    [ACCESS_TIME]: Object.hasOwn(params, ACCESS_TIME) ? toMillis(params[ACCESS_TIME], null) : reported,
    // A fractional flag must never be truncated to a parked / closed state.
    invalidTimerGauges: ![params.powerStatusFeedBack, params.airStatus, params.driverDoorLock,
      params.driverDoor, params.passengerDoor, params.leftRearDoor, params.rightRearDoor,
      params.trunk, first(params, 'hood', 'hoodStatus')].every(wholeGauge) ||
      (params.passengerDoorLock != null && !wholeGauge(params.passengerDoorLock)),
    invalidDriveGauges: !wholeGauge(params.remainingFuel) ||
      (params.engineStatus != null && !wholeGauge(params.engineStatus)) ||
      !wholeGauge(params.powerStatusFeedBack) || !wholeGauge(params.ChrgSts),
    vehicleStatus: {
      soc: asInt(first(params, 'soc', 'socDsp', 'remainPower')),
      drvMileage: asInt(first(params, 'remainedPowerMile', 'totalResidualMileage')),
      totalMileage: asFloat(params.totalOdometer),
      totalMeterYesterday: asFloat(params.totalMeterYesterday),
      igniteCumulativeMileage: asFloat(params.igniteCumulativeMileage),
      engineSts: asInt(params.engineStatus),
      connectStatus: 1,
      powerStatus,
      epbSts: asInt(params.electronichandbrakeStatus),
    },
    hvac: {
      insideTemp: times10(params.vehicleTemperature),
      insideHumidity: asFloat(params.innerHumidity),
      remoteTemp: times10(params.airConditioningSetTemperature),
      acStatus: wholeGauge(params.airStatus) ? Number(params.airStatus) : null,
      defrostStatus: asInt(params.frontDefrostStatus),
      insideAirQualityLevel: asInt(params.airPurifierStatus),
      fanLevel: asInt(params.airConditioningHairRatings),
    },
    charge: {
      chargeStatus,
      chargeConStatus,
      acChargeGunConnectStatus: acGun,
      dcChargeGunConnectStatus: dcGun,
      acChargeCurrent: acCurrent,
      dcChargeCurrent: dcCurrent,
      chargeCurrent: activeCurrent,
      remainChargeTime: remainChargeTime === CHARGE_TIME_SENTINEL ? null : remainChargeTime,
    },
    fuel: {
      leftPercent: asInt(params.remainingFuel),
      remainingRange: asInt(params.remainedOilMile),
    },
    door: {
      doors: [
        asInt(params.driverDoor),
        asInt(params.passengerDoor),
        asInt(params.leftRearDoor),
        asInt(params.rightRearDoor),
      ],
      trunk: params.trunk,
      hood: asInt(first(params, 'hood', 'hoodStatus')),
      driverLock: params.driverDoorLock,
      passengerLock: params.passengerDoorLock,
    },
    window: {
      // Keep the two gauges together, including absent or invalid values.
      windows: [params.diverWindow, params.passengerWindow, params.leftRearWindow, params.rightRearWindow],
      openDegree: [params.leftAnteriorWindowDegree, params.rightAnteriorWindowDegree,
        params.leftRearWindowDegree, params.rightRearWindowDegree],
    },
    lamp: {
      highBeam: asInt(params.highBeam),
      lowBeam: asInt(params.lowBeam),
      positionLamp: asInt(params.positionLamp),
      frontFoglamp: asInt(params.frontFoglamp),
      rearFoglamp: asInt(params.rearFoglamp),
      leftTurn: asInt(params.turnLndicatorLeft),
      rightTurn: asInt(params.turnLndicatorRight),
    },
    warningLights: {
      battery12v: warningLight(params.batt12VLightStatus, powerStatus),
      tpms: warningLight(params.tpmsLightStatus, powerStatus),
      abs: warningLight(params.absLightStatus, powerStatus),
      brakeFluid: warningLight(params.brakeFluidLightStatus, powerStatus),
      brake: warningLight(params.brakeLightStatus, powerStatus),
      eps: warningLight(params.epsLightStatus, powerStatus),
      powerLimit: warningLight(params.powerLimitLightStatus, powerStatus),
      powerSystem: warningLight(params.powerSystemLightStatus, powerStatus),
      tractionBatteryLow: warningLight(params.bcuBattSocLightStatus, powerStatus),
    },
    keyBatteryLow: asBool(params.keyLowPower),
    tire: {
      leftFront: tire('lfTyrePressure', 'leftFrontTireTemperature', 'lfPressureWarning'),
      rightFront: tire('rfTyrePressure', 'rightFrontTireTemperature', 'rfPressureWarning'),
      leftBack: tire('lrTyrePressure', 'leftRearTireTemperature', 'lrPressureWarning'),
      rightBack: tire('rrTyrePressure', 'rightRearTireTemperature', 'rrPressureWarning'),
    },
    seat: {
      leftFront: seat('driverSeatHeatStatus', 'driverSeatAirStatus'),
      rightFront: seat('passengerSeatHeatStatus', 'passengerSeatAirStatus'),
      leftBack: seat('leftBackSeatHeatStatus', 'leftBackSeatVentilateStatus'),
      rightBack: seat('rightBackSeatHeatStatus', 'rightBackSeatVentilateStatus'),
    },
  };
}

function tenths(value) {
  const parsed = asFloat(value);
  return parsed === null ? null : parsed / 10;
}

function isOpen(value) {
  return value !== null && value !== undefined && value !== 0;
}

// Unknown access telemetry must not offer "open" as the only possible action.
function accessOpen(value) {
  if (typeof value === 'boolean') return value;
  if (!wholeGauge(value)) return null;
  return Number(value) === 0 ? false : Number(value) === 1 ? true : null;
}

function windowPositions(window) {
  const flags = Array.isArray(window.windows) ? window.windows : [];
  const degrees = window.openDegree;
  const paired = Object.hasOwn(window, 'openDegree');
  let conflict = false;
  const position = i => {
    const open = accessOpen(flags[i]);
    // Older REST vehicles may only supply switches. Never use one switch
    // alone when a paired report is incomplete or contradictory.
    if (!paired) return open;
    if (flags.length !== 4 || !Array.isArray(degrees) || degrees.length !== 4) return null;
    const degree = degrees[i];
    // No percentage assumption. Only compare closed vs some opening.
    if (!wholeGauge(degree) || Number(degree) < 0 || Number(degree) > 100) return null;
    if (open === null) return null;
    if (open === (Number(degree) > 0)) return open;
    conflict = true;
    return null;
  };
  const windowsOpen = {frontLeft:position(0), frontRight:position(1), rearLeft:position(2), rearRight:position(3)};
  // S05 normalization always supplies the degree array, even if empty.
  // Only a legacy switch-only REST report can omit it altogether.
  const windowsChecked = flags.length === 4 && Object.values(windowsOpen).every(v => v !== null);
  return {windowsOpen, windowsChecked, windowsConflict:conflict};
}

function lastUpdatedSeconds(raw, status) {
  const value = raw.lastUpdatedAt != null ? raw.lastUpdatedAt : status.lastUpdatedAt;
  if (value == null) return null;
  const millis = toMillis(value, null);
  if (!Number.isSafeInteger(millis) || millis <= 0) return null;
  // Accept both seconds and milliseconds.
  return millis > 1e12 ? Math.trunc(millis / 1000) : millis;
}

/**
 * Map a REST (or normalized MQTT) condition into the flat model the device uses.
 * Tri-state fields stay null when the car did not report them.
 */
function parseCondition(raw) {
  const status = raw.vehicleStatus || {};
  const charge = raw.charge || {};
  const hvac = raw.hvac || {};
  const door = raw.door || {};
  const window = raw.window || {};
  const fuel = raw.fuel || {};
  const tire = raw.tire || {};
  const seat = raw.seat || {};
  const doors = Array.isArray(door.doors) ? door.doors : [];

  const chargingStatus = chargeState(charge.chargeStatus);
  let chargerConnected;
  if (charge.chargeStatus !== null && charge.chargeStatus !== undefined && asInt(charge.chargeStatus) !== 0) {
    chargerConnected = true;
  } else if (typeof charge.chargeConStatus === 'boolean') {
    chargerConnected = charge.chargeConStatus;
  } else {
    chargerConnected = gunCodeConnected(charge.chargeConStatus);
  }

  const locks = [door.driverLock, door.passengerLock].filter(v => v != null).map(accessOpen);
  const locked = locks.length && locks.every(v => v !== null && v === locks[0]) ? !locks[0] : null;

  let humidity = asFloat(hvac.insideHumidity);
  humidity = humidity === null || humidity < 0 || humidity > 1000 ? null : humidity / 10;

  let remainingChargeTime = asInt(charge.remainChargeTime);
  if (remainingChargeTime === CHARGE_TIME_SENTINEL) remainingChargeTime = null;

  const tireStatus = position => {
    const data = tire[position] || {};
    const pressure = asFloat(data.pressure);
    return {
      pressureBar: pressure === null ? null : Math.round(pressure) / 100,
      temperatureC: asFloat(data.temperature),
      alarm: asInt(data.alarm != null ? data.alarm : data.status),
    };
  };

  return {
    lastUpdated: lastUpdatedSeconds(raw, status),
    fieldTimes: raw[FIELD_TIMES] && Object.fromEntries(Object.entries(raw[FIELD_TIMES])
      .map(([key,value]) => [key,lastUpdatedSeconds({lastUpdatedAt:value},{})])),
    accessTime: Object.hasOwn(raw, ACCESS_TIME)
      ? lastUpdatedSeconds({lastUpdatedAt:raw[ACCESS_TIME]}, {}) : lastUpdatedSeconds(raw, status),
    socPercent: asInt(status.soc),
    rangeKm: asInt(status.drvMileage),
    odometerKm: asFloat(status.totalMileage),
    powerStatus: asInt(status.powerStatus),
    chargingStatus,
    charging: chargingStatus === null ? null : CHARGING_STATES.has(chargingStatus),
    chargerConnected,
    chargeCurrentA: cleanChargeCurrent(charge.chargeCurrent),
    remainingChargeTimeMin: remainingChargeTime,
    chargeLimitPercent: wholeGauge(charge.maxSocPercent) ? Number(charge.maxSocPercent) : null,
    climateOn: wholeGauge(hvac.acStatus) && [0,1].includes(Number(hvac.acStatus)) ? Number(hvac.acStatus) === 1 : null,
    targetTemperatureC: tenths(hvac.remoteTemp),
    insideTemperatureC: tenths(hvac.insideTemp),
    outsideTemperatureC: tenths(hvac.outsideTemp),
    humidityPercent: humidity,
    locked,
    doorsOpen: {
      driver: isOpen(doors[0]),
      passenger: isOpen(doors[1]),
      rearLeft: isOpen(doors[2]),
      rearRight: isOpen(doors[3]),
    },
    trunkOpen: accessOpen(door.trunk),
    hoodOpen: isOpen(door.hood),
    ...windowPositions(window),
    fuelPercent: asInt(fuel.leftPercent),
    // Levels 0-3; null = unknown (not reported, or the module is asleep).
    seatHeat: {
      driver: seatLevel(first(seat.leftFront || {}, 'heatStatus', 'level')),
      passenger: seatLevel(first(seat.rightFront || {}, 'heatStatus', 'level')),
    },
    // Only the REST condition carries a trustworthy value; the S05 MQTT field does not follow the switch.
    steeringWheelHeat: wholeGauge(status.steeringWheelHeater) && [0,1].includes(Number(status.steeringWheelHeater))
      ? Number(status.steeringWheelHeater) === 1 : null,
    tires: {
      frontLeft: tireStatus('leftFront'),
      frontRight: tireStatus('rightFront'),
      rearLeft: tireStatus('leftBack'),
      rearRight: tireStatus('rightBack'),
    },
    // Dashboard lights and key fob battery are only reported over S05 MQTT; null = not reported.
    warningLights: raw.warningLights || null,
    keyBatteryLow: raw.keyBatteryLow === undefined ? null : raw.keyBatteryLow,
    raw,
  };
}

module.exports = {
  ACCESS_TIME, FIELD_TIMES,
  CHARGE_TIME_SENTINEL,
  normalizeS05Params,
  parseCondition,
  chargeCurrents,
  chargeGunFlags,
};

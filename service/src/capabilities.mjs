// What this car can do, read from the function list Changan's own app uses to decide which buttons to show.
// Codes come in two spellings ("#driverSeatHeat" on some gateways, "DriverSeatHeaterSW" on others) and with
// or without the leading "#", so they are compared as upper-case letters and digits only.

const norm = code => String(code).replace(/[^a-z0-9]/gi, '').toUpperCase();

/** @returns the feature flags, or null when the list is unknown (the app then offers everything). */
export function capabilitiesFrom(codes) {
  if (!Array.isArray(codes) || !codes.length) return null;
  const list = codes.map(norm);
  const has = (...names) => names.some(name => list.includes(norm(name)));
  const starts = (...prefixes) => prefixes.some(prefix => list.some(code => code.startsWith(norm(prefix))));
  return {
    climate: has('ACSW', '#acOpen'),
    lock: has('DoorLock', '#lockControl'),
    windows: has('WindowSW', '#windowControl'),
    trunk: has('TrunkUnlock', 'TrunkAutoSW', '#trunkControl'),
    flashHorn: has('FlashHonk', '#findCar'),
    seatHeat: { driver: starts('DriverSeatHeater', '#driverSeatHeat'), passenger: starts('FronSeatHeater', '#passengerSeatHeat') },
    seatVent: { driver: starts('DriverSeatVentilator', '#driverSeatVent'), passenger: starts('FronSeatVentilation', '#passengerSeatVent') },
    // No list from a car that has it was seen, so the code name is not known: any steering entry counts.
    steeringHeat: list.some(code => code.includes('STEER')),
    chargeSchedule: has('BatteryChargingPlan', '#chargingScheduleStartTime'),
    chargeLimit: has('BatteryMaxSoc', '#chargeSet'),
    fuel: has('#oilMileage'),
  };
}

/** Why a command is refused for this car, or null when it may go. Unknown capabilities refuse nothing. */
export function unsupported(caps, body = {}) {
  if (!caps) return null;
  const given = value => value !== undefined && value !== null;
  switch (body.type) {
    case 'steeringHeat': return caps.steeringHeat ? null : 'This car has no steering wheel heating.';
    case 'seatHeat':
      if (given(body.driver) && !caps.seatHeat.driver) return 'This car has no driver seat heating.';
      if (given(body.passenger) && !caps.seatHeat.passenger) return 'This car has no passenger seat heating.';
      return null;
    case 'seatVent':
      if (given(body.driver) && !caps.seatVent.driver) return 'This car has no driver seat ventilation.';
      if (given(body.passenger) && !caps.seatVent.passenger) return 'This car has no passenger seat ventilation.';
      return null;
    default: return null;
  }
}

/** Seat levels as the car takes them: off is the switch alone, a level only goes with "on". */
export function seatPayload(command, { driver, passenger } = {}) {
  const payload = { command };
  const add = (prefix, level) => {
    if (level === undefined || level === null) return;
    const value = Math.max(0, Math.min(3, Math.round(Number(level))));
    payload[`${prefix}Switch`] = value > 0 ? 1 : 0;
    if (value > 0) payload[`${prefix}Level`] = value;
  };
  add('master', driver);
  add('copilot', passenger);
  return payload;
}

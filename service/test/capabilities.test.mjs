import test from 'node:test';
import assert from 'node:assert/strict';
import { capabilitiesFrom, unsupported, seatPayload } from '../src/capabilities.mjs';

// Sample function list returned by the cloud for a Deepal S05 range-extender.
const PK_REEV = '#remainingChargingTime #acFastWarm #battery #lockControl BatteryChargingPlan #operatingStatus WindowSlightlyDown TrunkAutoSW #innerTemp ACSW #socLeft #heat3 DriverSeatVentilatorLevel DriverSeatHeaterLevel #airStatus-test WindowSW #acClose FronSeatHeaterSW ACTemperature #chargingGunConStatus #drivingInfo #vent3 TrunkUnlock #findCar #lampStatus #windowClose #acFastCoolWarm #chargingInfo #oilMileage #bodyInfo #acModel #carStatusTips #driverLockStatus DriverSeatVentilatorSW #windowStatus #fullPrivacyMode #carConditionButton #basicControl #trunkStatus #more #charingCurrent #totalMileage #windowControl #carCondition #doorStatus FronSeatVentilationLevel DoorLock #chargingScheduleEndTimeOptional FronSeatVentilationSW #chargingScheduleStartTime #trunkControl #innerCondition #chargingScheduleEndTime DriverSeatHeaterSW #Mileage #seatControl BatteryChargerSW #evMileage #acFastCool #acOpen #charingCurrentType #acTempSetting #chargingStatus FronSeatHeaterLevel FlashHonk BTView'.split(' ');

test('Deepal S05 REEV: seats heat and ventilate, no steering wheel heat, no charge limit, has fuel', () => {
  assert.deepEqual(capabilitiesFrom(PK_REEV), {
    climate: true, lock: true, windows: true, trunk: true, flashHorn: true,
    seatHeat: { driver: true, passenger: true },
    seatVent: { driver: true, passenger: true },
    steeringHeat: false, chargeLimit: false, chargeSchedule: true, fuel: true,
  });
});

test('the other spelling of the codes, and a car with steering wheel heat and a charge limit', () => {
  const caps = capabilitiesFrom(['#driverSeatHeat', '#passengerSeatHeat', 'SteeringWheelHeatSW', 'batterymaxsoc', '#acOpen']);
  assert.deepEqual(caps.seatHeat, { driver: true, passenger: true });
  assert.deepEqual(caps.seatVent, { driver: false, passenger: false });
  assert.equal(caps.steeringHeat, true);
  assert.equal(caps.chargeLimit, true);
  assert.equal(caps.fuel, false);
  assert.equal(caps.lock, false);
});

test('an unknown list hides nothing and refuses nothing', () => {
  assert.equal(capabilitiesFrom(null), null);
  assert.equal(capabilitiesFrom([]), null);
  assert.equal(unsupported(null, { type: 'steeringHeat', on: true }), null);
});

test('commands for something the car lacks are refused with the reason', () => {
  const caps = capabilitiesFrom(PK_REEV);
  assert.equal(unsupported(caps, { type: 'steeringHeat', on: true }), 'This car has no steering wheel heating.');
  assert.equal(unsupported(caps, { type: 'seatHeat', driver: 2 }), null);
  assert.equal(unsupported(caps, { type: 'seatVent', passenger: 1 }), null);
  assert.equal(unsupported(caps, { type: 'climate', on: true }), null);
  const bare = capabilitiesFrom(['#acOpen']);
  assert.equal(unsupported(bare, { type: 'seatVent', driver: 1 }), 'This car has no driver seat ventilation.');
  assert.equal(unsupported(bare, { type: 'seatHeat', passenger: 0 }), 'This car has no passenger seat heating.');
});

test('seat payload: off is the switch alone, a level goes only with on, missing seats are left out', () => {
  assert.deepEqual(seatPayload('seats_wind', { driver: 2 }), { command: 'seats_wind', masterSwitch: 1, masterLevel: 2 });
  assert.deepEqual(seatPayload('seats_wind', { passenger: 0 }), { command: 'seats_wind', copilotSwitch: 0 });
  assert.deepEqual(seatPayload('seats_wind', { driver: 9, passenger: 1 }), { command: 'seats_wind', masterSwitch: 1, masterLevel: 3, copilotSwitch: 1, copilotLevel: 1 });
});

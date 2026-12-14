// Readings in the shape the vendored client returns, taken from the real car on 2026-12-13 (ids removed).
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { parseCondition } = require('../src/deepal/condition.js');

export const restRaw = {
  lastUpdatedAt: '1797112321000',
  vehicleStatus: { lastUpdatedAt: 1797112321000, powerStatus: 0, soc: 66, drvMileage: 111, totalMileage: 1055, steeringWheelHeater: 0 },
  door: { driverLock: 0, passengerLock: 0, doors: [0, 0, 0, 0] },
  window: { windows: [0, 0, 0, 0], openDegree: [0, 0, 0, 0] },
  tire: { leftFront: { status: 0, pressure: 277 }, rightFront: { status: 0, pressure: 278 }, leftBack: { status: 0, pressure: 286 }, rightBack: { status: 0, pressure: 271 } },
  seat: { leftFront: { mode: 0, heatStatus: 0, ventStatus: -1 }, rightFront: { mode: 0, heatStatus: 0, ventStatus: -1 } },
  charge: { soc: 66, drvMileage: 111, chargeConStatus: 3, remainChargeTime: 229 },
  hvac: { insideTemp: 170, insideHumidity: 69, remoteTemp: 280 },
};

export const liveRaw = {
  lastUpdatedAt: 1797112323000,
  vehicleStatus: { soc: 66, drvMileage: 111, totalMileage: 1055.9, engineSts: 0, connectStatus: 1, powerStatus: 0, epbSts: 0 },
  hvac: { insideTemp: 170, insideHumidity: 69.5, remoteTemp: 280, acStatus: 0, defrostStatus: 0, fanLevel: 0 },
  charge: { chargeStatus: 3, chargeConStatus: true, acChargeGunConnectStatus: true, dcChargeGunConnectStatus: false, acChargeCurrent: 12.3, dcChargeCurrent: 0, chargeCurrent: 12.3, remainChargeTime: 229 },
  fuel: { leftPercent: 67, remainingRange: 598 },
  door: { doors: [0, 0, 0, 0], trunk: 0, hood: 0, driverLock: 0, passengerLock: 0 },
  window: { windows: [0, 0, 0, 0] },
  warningLights: { battery12v: null, tpms: null, abs: null, brakeFluid: null, brake: null, eps: null, powerLimit: null, powerSystem: null, tractionBatteryLow: null },
  keyBatteryLow: false,
  tire: { leftFront: { pressure: 277.346, temperature: null, alarm: 0 }, rightFront: { pressure: 278.719, temperature: null, alarm: 0 }, leftBack: { pressure: 286.957, temperature: null, alarm: 0 }, rightBack: { pressure: 271.854, temperature: null, alarm: 0 } },
  seat: { leftFront: { heatStatus: null, ventStatus: 0 }, rightFront: { heatStatus: null, ventStatus: 0 } },
};

export const rest = () => ({ ...parseCondition(structuredClone(restRaw)), source: 'rest' });
export const live = () => ({ ...parseCondition(structuredClone(liveRaw)), source: 'mqtt' });
export const NOW = 1797112330;

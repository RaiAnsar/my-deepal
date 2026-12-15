// Alert rules. Pure: (previous state, new state, memory, settings, now) in, alerts and new memory out.

export const DEFAULT_SETTINGS = {
  alerts: {
    charge_complete: true,
    charge_interrupted: true,
    charge_started: true,
    left_unlocked: true,
    left_open: true,
    tire_pressure: true,
    warning_light: true,
    low_battery: true,
    low_fuel: true,
    key_battery: true,
    cabin_ready: true,
    connection_lost: true,
    command_failed: true,
  },
  fullPercent: 99,
  parkedGraceMin: 10,
  tireMinBar: 2.2,
  lowBatteryPercent: 20,
  lowFuelPercent: 15,
  heatC: 26,
  coolC: 20,
  climateMinutes: 30,
};

const WARNING_NAMES = {
  battery12v: '12 V battery',
  tpms: 'Tire pressure system',
  abs: 'ABS',
  airbag: 'Airbag',
  brakeFluid: 'Brake fluid',
  brake: 'Brakes',
  eps: 'Power steering',
  powerLimit: 'Power limit',
  powerSystem: 'Power system',
  tractionBatteryLow: 'Traction battery low',
  coolantTemperature: 'Coolant temperature',
};
const TIRE_NAMES = { frontLeft: 'Front left', frontRight: 'Front right', rearLeft: 'Rear left', rearRight: 'Rear right' };
const DOOR_NAMES = { driver: 'Driver door', passenger: 'Passenger door', rearLeft: 'Rear left door', rearRight: 'Rear right door' };
const WINDOW_NAMES = { frontLeft: 'Driver window', frontRight: 'Passenger window', rearLeft: 'Rear left window', rearRight: 'Rear right window' };

/** The app displays tire pressure in PSI. The car and the settings carry bar; what is compared and shown is whole PSI. */
export const psi = bar => Math.round(bar * 14.5038);

export function formatDuration(minutes) {
  if (minutes === null || minutes === undefined) return null;
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  if (h && m) return `${h} h ${m} min`;
  return h ? `${h} h` : `${m} min`;
}

export function rangeLine(state) {
  const parts = [];
  if (state.battery.rangeKm !== null) parts.push(`${state.battery.rangeKm} km electric`);
  if (state.fuel.rangeKm !== null) parts.push(`${state.fuel.rangeKm} km fuel`);
  return parts.join(' + ');
}

export function openThings(state) {
  const open = [];
  const { doors, windows, trunk, hood } = state.openings;
  for (const [key, name] of Object.entries(DOOR_NAMES)) if (doors && doors[key]) open.push(name);
  for (const [key, name] of Object.entries(WINDOW_NAMES)) if (windows && windows[key]) open.push(name);
  if (trunk) open.push('Trunk');
  if (hood) open.push('Hood');
  return open;
}

/**
 * @returns {{alerts: Array<{id: string, title: string, body: string, urgent?: boolean}>, memory: object}}
 */
export function evaluate(prev, next, memory = {}, settings = DEFAULT_SETTINGS, now = Math.floor(Date.now() / 1000)) {
  const mem = structuredClone(memory);
  const alerts = [];
  const add = (id, title, body, urgent = false) => alerts.push({ id, title, body, urgent });
  if (!next) return { alerts, memory: mem };
  const cfg = { ...DEFAULT_SETTINGS, ...settings };
  const battery = next.battery;
  const parked = next.powerOn === false;
  const graceS = cfg.parkedGraceMin * 60;

  // Charging. Needs a previous state: the first read after a restart must not announce anything.
  if (prev && prev.battery.charging !== null && battery.charging !== null) {
    const was = prev.battery.charging;
    if (!was && battery.charging) {
      const resumed = mem.interruptedAt && now - mem.interruptedAt < 6 * 3600;
      const eta = formatDuration(battery.minutesToFull);
      add('charge_started', resumed ? 'Charging resumed' : 'Charging started', `${battery.percent}%${eta ? ` · about ${eta} to full` : ''}`);
      mem.interruptedAt = null;
    } else if (was && !battery.charging) {
      if (battery.plugged && battery.percent !== null && battery.percent >= cfg.fullPercent) {
        add('charge_complete', 'Fully charged', `${battery.percent}% · ${rangeLine(next)}`, true);
        mem.interruptedAt = null;
      } else if (battery.plugged && battery.limitPercent && battery.percent >= battery.limitPercent) {
        add('charge_complete', 'Charge limit reached', `${battery.percent}% · ${rangeLine(next)}`, true);
        mem.interruptedAt = null;
      } else if (battery.chargeState === 'scheduled') {
        mem.interruptedAt = null;
      } else if (battery.plugged) {
        add('charge_interrupted', `Charging stopped at ${battery.percent}%`, 'Still plugged in. The power may have cut out.', true);
        mem.interruptedAt = now;
      } else {
        mem.interruptedAt = null;
      }
    }
  }

  // Left unlocked.
  if (parked && next.locked === false) {
    mem.unlockedSince = mem.unlockedSince || now;
    if (!mem.unlockedAlerted && now - mem.unlockedSince >= graceS) {
      add('left_unlocked', 'Car is unlocked', `Parked and unlocked for ${cfg.parkedGraceMin} minutes.`, true);
      mem.unlockedAlerted = true;
    }
  } else if (next.locked !== null || !parked) {
    mem.unlockedSince = null;
    mem.unlockedAlerted = false;
  }

  // Left open.
  const open = openThings(next);
  if (parked && open.length) {
    mem.openSince = mem.openSince || now;
    if (!mem.openAlerted && now - mem.openSince >= graceS) {
      add('left_open', open.length === 1 ? `${open[0]} is open` : `${open.length} things are open`, `${open.join(', ')}. Parked for ${cfg.parkedGraceMin} minutes.`, true);
      mem.openAlerted = true;
    }
  } else {
    mem.openSince = null;
    mem.openAlerted = false;
  }

  // Tires.
  mem.tires = mem.tires || {};
  for (const [key, name] of Object.entries(TIRE_NAMES)) {
    const t = next.tires[key];
    if (!t || (t.bar === null && t.alarm === null)) continue;
    const bad = t.alarm === true || (t.bar !== null && psi(t.bar) < psi(cfg.tireMinBar));
    if (bad && !mem.tires[key]) add('tire_pressure', `${name} tire pressure`, t.bar === null ? 'The car reports a tire alarm.' : `${psi(t.bar)} psi.`, true);
    mem.tires[key] = bad;
  }

  // Warning lights: only while the car is on, and only after two reads in a row (the self-test flickers).
  mem.warnings = mem.warnings || {};
  if (next.powerOn && next.warnings) {
    for (const [key, value] of Object.entries(next.warnings)) {
      if (value === null || value === undefined) continue;
      const seen = value ? (mem.warnings[key] || 0) + 1 : 0;
      if (seen === 2) add('warning_light', `${WARNING_NAMES[key] || key} warning`, 'The dashboard light is on.', true);
      mem.warnings[key] = Math.min(seen, 3);
    }
  }

  // Low battery, low fuel, key fob.
  if (battery.percent !== null) {
    if (battery.percent <= cfg.lowBatteryPercent && !battery.plugged) {
      if (!mem.lowBattery) add('low_battery', `Battery at ${battery.percent}%`, `${rangeLine(next)} left. Not plugged in.`);
      mem.lowBattery = true;
    } else if (battery.percent >= cfg.lowBatteryPercent + 5 || battery.plugged) {
      mem.lowBattery = false;
    }
  }
  if (next.fuel.percent !== null) {
    if (next.fuel.percent <= cfg.lowFuelPercent) {
      if (!mem.lowFuel) add('low_fuel', `Fuel at ${next.fuel.percent}%`, next.fuel.rangeKm === null ? 'Time to refuel.' : `${next.fuel.rangeKm} km of fuel left.`);
      mem.lowFuel = true;
    } else if (next.fuel.percent >= cfg.lowFuelPercent + 5) {
      mem.lowFuel = false;
    }
  }
  if (next.keyBatteryLow !== null) {
    if (next.keyBatteryLow && !mem.keyBattery) add('key_battery', 'Key fob battery is low', 'Replace the key battery soon.');
    mem.keyBattery = next.keyBatteryLow;
  }

  // Cabin ready, after a remote start.
  if (mem.climateRemote) {
    const { targetC } = mem.climateRemote;
    const { on, insideC } = next.climate;
    if (on === false || now - mem.climateRemote.startedAt > 3600) {
      mem.climateRemote = null;
    } else if (insideC !== null && Math.abs(insideC - targetC) <= 1) {
      add('cabin_ready', 'Cabin is ready', `${insideC}°C inside.`);
      mem.climateRemote = null;
    }
  }

  return { alerts: alerts.filter(a => cfg.alerts[a.id] !== false), memory: mem };
}

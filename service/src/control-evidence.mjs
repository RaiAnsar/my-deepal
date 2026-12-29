// Only measurements made and fetched after dispatch count. A match describes
// the state the vehicle reported, never what caused it to change.
export function laterReading(at, after, now) {
  return Number.isSafeInteger(after) && after > 0 && Number.isSafeInteger(at) &&
    at > after && at <= now && now - after <= 120;
}

export function accessReport(state, attempt, now) {
  const at = state?.accessReportedAt;
  if (!attempt?.id || !laterReading(at,attempt.after,now) ||
      !laterReading(state.polledAt,attempt.after,now) ||
      !Number.isSafeInteger(state.updatedAt) || at > state.updatedAt || state.updatedAt > now) return;
  return {id:attempt.id, action:attempt.action, at};
}

const windowKeys = ['frontLeft','frontRight','rearLeft','rearRight'];
const sides = ['driver','passenger'];
const match = ok => ok ? 'matched' : 'different';

export function observation(state, body, after, now) {
  const later = at => laterReading(at,after,now);
  if (!later(state?.polledAt) || !Number.isSafeInteger(state.updatedAt) || state.updatedAt > now) return 'waiting';
  const seen = at => later(at) && at <= state.updatedAt;
  switch (body.type) {
    case 'windows': {
      const o = state.openings;
      if (!seen(state.accessReportedAt) || o?.windowsUncertain !== false || o.windowsConflict ||
          !windowKeys.every(k => typeof o.windows?.[k] === 'boolean')) return 'waiting';
      return match(windowKeys.every(k => o.windows[k] === body.open));
    }
    case 'lock':
      return seen(state.accessReportedAt) && typeof state.locked === 'boolean'
        ? match(state.locked === body.locked) : 'waiting';
    case 'trunk':
      return seen(state.accessReportedAt) && typeof state.openings?.trunk === 'boolean'
        ? match(state.openings.trunk === body.open) : 'waiting';
    case 'climate':
      if (!seen(state.climate?.reportedAt) || typeof state.climate.on !== 'boolean') return 'waiting';
      if (state.climate.on !== body.on) return 'different';
      if (!body.on) return 'matched';
      if (!Number.isFinite(body.tempC) || !seen(state.climate.targetReportedAt) ||
          !Number.isFinite(state.climate.targetC)) return 'waiting';
      return match(state.climate.targetC === body.tempC);
    case 'steeringHeat':
      return seen(state.comfortReportedAt?.steeringHeat) && typeof state.comfort?.steeringWheelHeat === 'boolean'
        ? match(state.comfort.steeringWheelHeat === body.on) : 'waiting';
    case 'seatHeat':
    case 'seatVent': {
      const requested = sides.filter(side => body[side] != null);
      const levels = state.comfort?.[body.type];
      if (!requested.length || !requested.every(side => seen(state.comfortReportedAt?.[body.type]?.[side]) &&
          Number.isInteger(levels?.[side]) && levels[side] >= 0 && levels[side] <= 3)) return 'waiting';
      return match(requested.every(side => levels[side] === body[side]));
    }
    case 'chargeLimit':
      return seen(state.battery?.limitReportedAt) && Number.isInteger(state.battery.limitPercent)
        ? match(state.battery.limitPercent === body.percent) : 'waiting';
    case 'chargeSchedule': {
      const plan = state.battery?.schedule;
      if (!seen(plan?.reportedAt) || !plan.editable) return 'waiting';
      return match(plan.enabled === body.enabled && (!body.enabled ||
        (plan.start === body.start && plan.end === (body.end ?? null) && plan.timeZone === body.timeZone)));
    }
    default: return 'waiting';
  }
}

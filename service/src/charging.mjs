// Use only plans from the car. A repeated plan ID, including the common "1"
// placeholder, is not enough to identify a schedule to remove.
import { observation } from './control-evidence.mjs';
import { createHash } from 'node:crypto';

const clock = value => typeof value === 'string' && /^([01]\d|2[0-3])[0-5]\d$/.test(value);
const zone = value => typeof value === 'string' && /^GMT[+-](?:(?:0\d|1[0-3]):(?:00|15|30|45)|14:00)$/.test(value);

export function chargePlan(charge) {
  const list = charge?.chargePlanList;
  if (!Array.isArray(list)) return null;
  const invalid = { editable: false };
  const active = [];
  for (const plan of list) {
    if (!plan || typeof plan !== 'object') return invalid;
    if (plan.isValid == null && !(String(plan.startSwitch) === '1' && String(plan.endSwitch) === '1')) return invalid;
    const flag = String(plan.isValid ?? plan.startSwitch);
    if (flag === '1') active.push(plan);
    else if (flag !== '0') return invalid;
  }
  if (active.length > 1 || (active.length && list[0] !== active[0])) return invalid;
  const revision = createHash('sha256').update(JSON.stringify(list)).digest('hex').slice(0, 24);
  if (!active.length) return { editable: true, enabled: false, revision };
  const [plan] = active;
  const start = plan.startTime;
  const end = String(plan.endSwitch) === '0' ? null : plan.endTime ?? null;
  if (!clock(start) || (end !== null && !clock(end)) || (String(plan.endSwitch) === '1' && !end)) return invalid;
  const editable = (typeof plan.planId === 'string' || Number.isSafeInteger(plan.planId)) &&
    !!String(plan.planId).trim() && list.filter(p => String(p.planId) === String(plan.planId)).length === 1;
  return { revision, enabled: true, start, end, timeZone: zone(plan.timeZone) ? plan.timeZone : null, editable };
}

export function planChange(charge, body) {
  const current = chargePlan(charge);
  if (!current?.editable || current.revision !== body.revision) {
    throw new Error('The schedule changed or is ambiguous. Refresh and check it in the car.');
  }
  if (body.enabled === false && current.enabled) {
    return { path: 'delete-plan', payload: { command: 'delete_charge_plan', planId: String(charge.chargePlanList[0].planId) } };
  }
  if (body.enabled !== true || current.enabled || !clock(body.start) || !zone(body.timeZone) ||
      (body.end != null && (!clock(body.end) || body.start === body.end))) {
    throw new Error('Check the charging window and time zone. Remove an existing plan before adding another.');
  }
  return { path: 'add-plan', payload: {
    command: 'add_charge_plan', startTime: body.start, endSwitch: body.end ? 1 : 0,
    ...(body.end ? { endTime: body.end } : {}), planType: 1, timeFormat: 1, timeZone: body.timeZone,
  } };
}

export function climateSettings(body, state, settings) {
  if (typeof body.on !== 'boolean') throw new Error('Choose climate on or off.');
  // The gateway validates the temperature and duration even with enabled=false.
  // Don't copy fractional or sentinel temperature readings into a stop command.
  const temp = body.on ? body.tempC ?? state?.climate?.targetC : null;
  const tempC = Number.isFinite(temp) ? Math.max(18, Math.min(32, Math.round(temp))) : 22;
  const minutes = body.on && Number.isInteger(settings.climateMinutes)
    ? Math.max(5, Math.min(60, settings.climateMinutes)) : 30;
  return [body.on, tempC, minutes];
}

// A matching acknowledgement or an unrelated fresh telemetry field is insufficient.
export function climateReceipt(state, request, now) {
  const climate = state?.climate;
  if (!climate || !request?.id) return {};
  if (request.failed) return { climate: { ...climate, failedRequestId:request.id } };
  if (observation(state,{type:'climate',on:request.on,tempC:request.tempC},request.after,now) === 'matched') {
    return { climate: { ...climate, confirmedRequestId:request.id } };
  }
  return {};
}

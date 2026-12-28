// A user can share this text verbatim. Project only known outcomes, elapsed
// minutes and UTC times. Never interpolate a provider message or identifier.
const labels = new Map(Object.entries({
  first:'first report', newer:'newer', same:'same timestamp', older:'older',
  invalid:'invalid time', empty:'no report',
  rateLimited:'rate limited', connectionError:'connection error', failed:'failed',
  expired:'session expired', refused:'failure reply', network:'network error (-1)',
  apiError:'API error', already:'already done', timedOut:'timed out · unconfirmed',
  pin:'authorization required', pending:'unconfirmed',
  savedExpired:'saved authorization expired', pinCheck:'PIN verification declined',
  saved073:'saved authorization declined (073)', saved074:'saved authorization declined (074)',
  fresh073:'new authorization declined (073)', fresh074:'new authorization declined (074)',
  signingMissing:'signing key missing', signingRejected:'command signing rejected',
  signingInvalid:'command signing failed',
  acknowledged:'acknowledged', confirmed:'later report matched',
}));
const label = value => labels.get(value) ?? 'unknown';
const validTime = t => Number.isSafeInteger(t) && t > 0 && t < 8640000000000;
const utc = t => new Date(t * 1000).toISOString().slice(0,16).replace('T',' ') + ' UTC';

export function sourceResult(packet, previous, now) {
  if (!packet) return 'empty';
  const t = packet.lastUpdated;
  if (packet.raw?.timeEstimated || !validTime(t) || t > now) return 'invalid';
  if (!validTime(previous)) return 'first';
  if (t === previous) return 'same';
  return t < previous ? 'older' : 'newer';
}

export function recentChecks(meta, check) {
  return [check, ...(meta.recentChecks ?? []).slice(0,2)];
}

const controls = new Map(Object.entries({
  setup:'Control PIN',
  lock:'Doors', windows:'Windows', trunk:'Boot', climate:'Climate', flash:'Flash', horn:'Horn',
  find:'Find car', seatHeat:'Seat heat', seatVent:'Seat ventilation', steeringHeat:'Steering heat',
  chargeSchedule:'Charge schedule', chargeLimit:'Charge limit',
}));
const stages = new Map(Object.entries({
  preparing:'Preparation', sending:'Request', checking:'Result check', reply:'Provider reply',
}));

export function controlOutcome(result) {
  switch (result.status) {
    case 'success': return 'acknowledged';
    case 'already_done': return 'already';
    case 'failed': return String(result.raw?.resultCode) === '-1' ? 'network' : 'refused';
    case 'pending': return 'timedOut';
    default: return 'failed';
  }
}

// Store only the requested direction. Never save command parameters, provider
// text, identifiers, PINs or signatures in the support history.
const directions = new Map([
  ['lock', ['Lock','Unlock']], ['windows', ['Open','Close']], ['trunk', ['Open','Close']],
  ['climate', ['Start','Stop']], ['chargeSchedule', ['Enable','Disable']],
  ['steeringHeat', ['On','Off']], ['seatHeat', ['On','Off']], ['seatVent', ['On','Off']],
]);
function direction(type, body) {
  if (!body) return;
  const pair = directions.get(type);
  if (!pair) return;
  let positive;
  switch (type) {
    case 'lock': positive = body.locked !== false; break;
    case 'windows': positive = Boolean(body.open); break;
    case 'trunk': positive = body.open !== false; break;
    case 'steeringHeat': positive = body.on !== false; break;
    case 'climate': positive = body.on; break;
    case 'chargeSchedule': positive = body.enabled; break;
    default: {
      const levels = [body.driver,body.passenger].filter(Number.isInteger);
      if (!levels.length || levels.some(level => !level) && levels.some(level => level > 0)) return;
      positive = levels[0] > 0;
    }
  }
  if (typeof positive === 'boolean') return pair[positive ? 0 : 1];
}

function failureCode(stage, outcome, value) {
  if (stage !== 'reply' || outcome !== 'refused') return;
  if (typeof value !== 'string' && !Number.isSafeInteger(value)) return;
  if (/^-?\d{1,4}$/.test(String(value))) return String(value);
}

// Keep the most recent replies even when the phone stopped waiting. A successful
// reply describes the provider acknowledgement, never the physical car state.
export async function recordControl(store, type, stage, outcome, at, body, resultCode) {
  if (!controls.has(type) || !stages.has(stage) || !labels.has(outcome) || !validTime(at)) return;
  try {
    const entry = {type,stage,outcome,at};
    const action = direction(type, body);
    const code = failureCode(stage, outcome, resultCode);
    if (action) entry.direction = action;
    if (code) entry.code = code;
    await store.transaction(async tx => {
      const recent = await tx.get('controlChecks') ?? [];
      await tx.put('controlChecks', [entry, ...recent.slice(0,3)]);
    });
  } catch {
    // Losing optional diagnostics must not change the outcome or trigger a retry.
  }
}

export function supportReport(state, meta, climate, now, checks = [], attempt, feedback) {
  const age = t => validTime(t) && t <= now ? Math.floor((now-t)/60) + ' min ago' : 'unknown';
  const lines = [
    'My Deepal · ' + utc(now),
    'Vehicle report · ' + age(state?.updatedAt),
    'Last check · ' + age(meta.checkedAt ?? state?.polledAt),
  ];
  if (now - (meta.checkedAt ?? state?.polledAt) > 1200) lines.push('Check overdue');
  for (const check of meta.recentChecks ?? []) {
    if (!validTime(check.at)) continue;
    const parts = [utc(check.at).slice(5)];
    if (check.live) parts.push('Live ' + label(check.live));
    if (check.rest) parts.push('Cloud ' + label(check.rest));
    if (check.failure) parts.push('Check ' + label(check.failure));
    lines.push(parts.join(' · '));
  }
  if (climate?.failed || validTime(climate?.at)) {
    let outcome = climate.failed ? climate.failure ?? 'failed' : climate.outcome;
    if (!climate.failed && typeof climate.on === 'boolean' && validTime(state?.climate?.reportedAt) &&
        state.climate.reportedAt > climate.after &&
        state.climate.reportedAt <= now && state.climate.on === climate.on) outcome = 'confirmed';
    lines.push('Last climate request · ' + label(outcome) +
      (validTime(climate.at) ? ' · ' + age(climate.at) : ''));
  }
  if (validTime(attempt?.after) && attempt.after <= now && now-attempt.after <= 120) {
    lines.push('Latest access request · ' + (feedback ? 'newer reading received' : 'waiting for newer reading'));
  }
  for (const check of checks.slice(0,4)) {
    const {type,stage,outcome,at} = check ?? {};
    if (!controls.has(type) || !stages.has(stage) || !validTime(at) || at > now || now-at >= 86400) continue;
    const code = failureCode(stage, outcome, check.code);
    const parts = [utc(at).slice(5), controls.get(type), stages.get(stage), label(outcome) + (code ? ' (' + code + ')' : '')];
    if (directions.get(type)?.includes(check.direction)) parts.push(check.direction);
    lines.push(parts.join(' · '));
  }
  return lines.join('\n');
}

import { climateReceipt } from './charging.mjs';

// A user can share this text verbatim. Project only known outcomes, elapsed
// minutes and UTC times. Never interpolate a provider message or identifier.
const labels = new Map(Object.entries({
  first:'first report', newer:'newer', same:'same timestamp', older:'older',
  invalid:'invalid time', empty:'no report',
  rateLimited:'rate limited', connectionError:'connection error', failed:'failed',
  expired:'session expired', refused:'failure reply', network:'network error (-1)',
  apiError:'API error', already:'already done', timedOut:'timed out · unconfirmed',
  busy:'another request in progress', unsupported:'unsupported',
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

const wakes = new Map(Object.entries({
  received:'wake returned a newer report', stale:'no newer wake report',
  cooldown:'wake cooldown', failed:'wake failed', inProgress:'wake in progress',
}));
const evidence = new Map(Object.entries({
  waiting:'unconfirmed', different:'newer report differs', matched:'newer report matched',
  unavailable:'no state feedback',
}));

// Keep four per control. Preserve the most recent opposite direction even
// when someone keeps trying the other button. Old four-entry lists still work.
function bounded(checks, now) {
  const kept = [], counts = new Map();
  for (const check of checks) {
    const {type,stage,at} = check ?? {};
    if (!controls.has(type) || !stages.has(stage) || !validTime(at) || at > now || now-at >= 86400) continue;
    const count = counts.get(type) ?? 0;
    if (count >= 4) continue;
    const pair = directions.get(type);
    if (count === 3 && pair && !kept.some(c => c.type === type && c.direction !== check.direction) &&
        checks.some(c => c?.type === type && pair.includes(c.direction) && c.direction !== check.direction &&
          validTime(c.at) && c.at <= now && now-c.at < 86400 && stages.has(c.stage))) continue;
    counts.set(type,count+1);
    kept.push(check);
  }
  return kept;
}

// Sequence numbers are local to this short history. No provider identifiers,
// parameters, user input, raw messages or tokens are needed for late updates.
export async function recordControl(store, type, stage, outcome, at, body, resultCode, wake, observed) {
  if (!controls.has(type) || !stages.has(stage) || !labels.has(outcome) || !validTime(at)) return;
  try {
    const entry = {type,stage,outcome,at};
    const action = direction(type, body);
    const code = failureCode(stage, outcome, resultCode);
    if (action) entry.direction = action;
    if (code) entry.code = code;
    if (wakes.has(wake)) entry.wake = wake;
    if (evidence.has(observed)) entry.observed = observed;
    return await store.transaction(async tx => {
      const recent = await tx.get('controlChecks') ?? [];
      entry.seq = 1 + (recent[0]?.seq ?? 0);
      // Repeated taps during a single request must not crowd out the reply.
      const past = outcome === 'busy' ? recent.filter(c => c.type !== type ||
        c.outcome !== 'busy' || c.direction !== entry.direction) : recent;
      await tx.put('controlChecks', bounded([entry,...past],at));
      return entry.seq;
    });
  } catch {
    // Losing optional diagnostics must not change the outcome or trigger a retry.
  }
}

export async function recordObservation(store, seq, observed) {
  if (!seq || !evidence.has(observed)) return;
  try {
    await store.transaction(async tx => {
      const recent = await tx.get('controlChecks') ?? [];
      const entry = recent.find(c => c.seq === seq);
      if (!entry || entry.observed === 'matched' || entry.observed === observed) return;
      entry.observed = observed;
      await tx.put('controlChecks',recent);
    });
  } catch { /* An optional read-back must never cause a resend. */ }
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
  const history = bounded(checks,now);
  if (validTime(climate?.at) && climate.at <= now && now - climate.at < 86400) {
    let outcome = climate.failed ? climate.failure ?? 'failed' : climate.outcome;
    const previouslyMatched = climate.seq && history.some(c => c.type === 'climate' &&
      c.seq === climate.seq && c.observed === 'matched');
    if (!climate.failed && (previouslyMatched ||
        climateReceipt(state,climate,now).climate?.confirmedRequestId)) outcome = 'confirmed';
    lines.push('Last climate request · ' + label(outcome) +
      (validTime(climate.at) ? ' · ' + age(climate.at) : ''));
  }
  if (validTime(attempt?.after) && attempt.after <= now && now-attempt.after <= 120) {
    lines.push('Latest access request · ' + (feedback ? 'newer reading received' : 'waiting for newer reading'));
  }
  for (const check of history) {
    const {type,stage,outcome,at} = check ?? {};
    const code = failureCode(stage, outcome, check.code);
    const parts = [utc(at).slice(5), controls.get(type), stages.get(stage), label(outcome) + (code ? ' (' + code + ')' : '')];
    if (directions.get(type)?.includes(check.direction)) parts.push(check.direction);
    if (wakes.has(check.wake)) parts.push(wakes.get(check.wake));
    if (evidence.has(check.observed)) parts.push(evidence.get(check.observed));
    lines.push(parts.join(' · '));
  }
  return lines.join('\n');
}

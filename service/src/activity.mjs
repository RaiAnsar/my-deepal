// The charging Live Activity on the phone: what to show and when to start, update or end it. Pure.

const INTERRUPTED_LIMIT_S = 6 * 3600;
const COMPLETE_LINGER_S = 3600;

/** The content-state the app's ChargingAttributes.ContentState decodes. */
export function chargingContent(state, phase, now) {
  const { percent, minutesToFull, currentA, rangeKm } = state.battery;
  const charging = phase === 'charging';
  return {
    percent: percent ?? 0,
    phase,
    minutesToFull: charging ? minutesToFull ?? null : null,
    endsAt: charging && minutesToFull !== null && minutesToFull !== undefined ? now + minutesToFull * 60 : null,
    currentA: charging ? currentA ?? null : null,
    rangeKm: rangeKm ?? null,
    updatedAt: now,
  };
}

/**
 * @param {object|null} activity what we remember: {phase, startedAt, interruptedAt, sent: {percent, minutesToFull, phase}}
 * @returns {{action: 'start'|'update'|'end'|null, phase?: string, dismissAt?: number, activity: object|null}}
 */
export function activityStep(state, activity, fullPercent, now) {
  if (!state || state.battery.charging === null) return { action: null, activity };
  const { charging, plugged, percent, minutesToFull } = state.battery;

  if (charging) {
    if (!activity) {
      return { action: 'start', phase: 'charging', activity: { phase: 'charging', startedAt: now, interruptedAt: null, sent: { percent, minutesToFull, phase: 'charging' } } };
    }
    const sent = activity.sent || {};
    if (sent.phase === 'charging' && sent.percent === percent && sent.minutesToFull === minutesToFull) return { action: null, activity };
    return { action: 'update', phase: 'charging', activity: { ...activity, phase: 'charging', interruptedAt: null, sent: { percent, minutesToFull, phase: 'charging' } } };
  }

  if (!activity) return { action: null, activity: null };
  if (!plugged) return { action: 'end', phase: activity.phase === 'complete' ? 'complete' : 'interrupted', dismissAt: now, activity: null };
  if (percent !== null && percent >= fullPercent) {
    return { action: 'end', phase: 'complete', dismissAt: now + COMPLETE_LINGER_S, activity: null };
  }
  if (state.battery.limitPercent && percent >= state.battery.limitPercent) {
    return { action: 'end', phase: 'limit', dismissAt: now + COMPLETE_LINGER_S, activity: null };
  }
  if (state.battery.chargeState === 'scheduled') {
    return { action: 'end', phase: 'scheduled', dismissAt: now, activity: null };
  }
  if (activity.phase !== 'interrupted') {
    return { action: 'update', phase: 'interrupted', activity: { ...activity, phase: 'interrupted', interruptedAt: now, sent: { percent, minutesToFull: null, phase: 'interrupted' } } };
  }
  if (now - (activity.interruptedAt || now) > INTERRUPTED_LIMIT_S) return { action: 'end', phase: 'interrupted', dismissAt: now, activity: null };
  return { action: null, activity };
}

export function activityPayload({ action, content, vehicleName, dismissAt, alert }, now) {
  const aps = { timestamp: now, event: action, 'content-state': content };
  if (action === 'start') {
    aps['attributes-type'] = 'ChargingAttributes';
    aps.attributes = { vehicleName };
  }
  if (action === 'end' && dismissAt) aps['dismissal-date'] = dismissAt;
  if (alert) aps.alert = alert;
  return { aps };
}

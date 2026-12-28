// The charging Live Activity on the phone: what to show and when to start, update or end it. Pure.

const INTERRUPTED_LIMIT_S = 6 * 3600;
const COMPLETE_LINGER_S = 3600;

/** The content-state the app's ChargingAttributes.ContentState decodes. */
export function chargingContent(state, phase) {
  const { percent, minutesToFull, currentA, rangeKm } = state.battery;
  const charging = phase === 'charging';
  const updatedAt = state.updatedAt ?? 0;
  const minutes = charging && minutesToFull != null ? Math.round(minutesToFull) : null;
  return {
    percent: Math.round(percent ?? 0),
    phase,
    minutesToFull: minutes,
    endsAt: minutes == null ? null : updatedAt + minutes * 60,
    currentA: charging ? currentA ?? null : null,
    rangeKm: rangeKm == null ? null : Math.round(rangeKm),
    updatedAt,
  };
}

/**
 * @param {object|null} activity what we remember: {phase, startedAt, interruptedAt, sent: {percent, minutesToFull, phase}}
 * @returns {{action: 'start'|'update'|'end'|null, phase?: string, dismissAt?: number, activity: object|null}}
 */
export function activityStep(state, activity, fullPercent, now) {
  if (!state?.battery || state.battery.charging == null) return { action: null, activity };
  const { charging, plugged, percent, minutesToFull } = state.battery;

  const reportAt = state.updatedAt;
  if (!Number.isFinite(reportAt) || reportAt > now + 120 || reportAt < (activity?.lastReportAt ?? 0)) {
    return { action: null, activity };
  }
  if (!Number.isFinite(percent) || percent < 0 || percent > 100) {
    if (charging === false && activity) return { action: 'end', phase: 'interrupted', dismissAt: now, activity: null };
    return { action: null, activity };
  }
  if (charging) {
    if (now - reportAt >= 30 * 60) return { action: null, activity };
    // The previous charge ended before the phone supplied its update token.
    if (!activity || activity.pendingEndAt) {
      return { action: 'start', phase: 'charging', activity: { phase: 'charging', startedAt: now, lastReportAt: reportAt, interruptedAt: null, sent: { percent, minutesToFull, phase: 'charging' } } };
    }
    const sent = activity.sent || {};
    // Renew the stale date only when the vehicle supplied a newer report.
    const heartbeat = reportAt - (activity.lastReportAt ?? activity.startedAt) >= 15 * 60;
    if (!heartbeat && sent.phase === 'charging' && sent.percent === percent && sent.minutesToFull === minutesToFull) return { action: null, activity };
    return { action: 'update', phase: 'charging', activity: { ...activity, lastReportAt: reportAt, phase: 'charging', interruptedAt: null, sent: { percent, minutesToFull, phase: 'charging' } } };
  }

  if (!activity) return { action: null, activity: null };
  if (!plugged) return { action: 'end', phase: activity.phase === 'complete' ? 'complete' : 'interrupted', dismissAt: now, activity: null };
  if (percent >= fullPercent) {
    return { action: 'end', phase: 'complete', dismissAt: now + COMPLETE_LINGER_S, activity: null };
  }
  if (state.battery.limitPercent && percent >= state.battery.limitPercent) {
    return { action: 'end', phase: 'limit', dismissAt: now + COMPLETE_LINGER_S, activity: null };
  }
  if (state.battery.chargeState === 'scheduled') {
    return { action: 'end', phase: 'scheduled', dismissAt: now, activity: null };
  }
  if (activity.phase !== 'interrupted') {
    return { action: 'update', phase: 'interrupted', activity: { ...activity, lastReportAt: reportAt, phase: 'interrupted', interruptedAt: now, sent: { percent, minutesToFull: null, phase: 'interrupted' } } };
  }
  if (now - (activity.interruptedAt || now) > INTERRUPTED_LIMIT_S) return { action: 'end', phase: 'interrupted', dismissAt: now, activity: null };
  return { action: null, activity };
}

export function activityPayload({ action, content, vehicleName, dismissAt, alert }, now) {
  const aps = { timestamp: now, event: action, 'content-state': content };
  if (action === 'start') {
    aps['attributes-type'] = 'ChargingAttributes';
    aps.attributes = { vehicleName: vehicleName || 'My Deepal' };
    aps['input-push-token'] = 1;
  }
  if (action !== 'end' && content.phase === 'charging') aps['stale-date'] = content.updatedAt + 30 * 60;
  if (action === 'end' && dismissAt) aps['dismissal-date'] = dismissAt;
  if (alert) aps.alert = alert;
  return { aps };
}

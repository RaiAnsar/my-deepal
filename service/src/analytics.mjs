import { createHmac } from 'node:crypto';

export const analyticsDays = new Set([1,7,30,90]);

export function clientPlatform(request, client) {
  if (client === 'ios' || client === 'android') return client;
  const agent = request.headers.get('user-agent') || '';
  return /\bMyDeepalAndroid\/\d/.test(agent) || /^Dalvik\/.*\bAndroid\b/.test(agent)
    ? 'android' : 'web';
}

export const analyticsEnabled = env => env.LOGIN_ANALYTICS === 'on';

export function analyticsStore(env) {
  return env.ANALYTICS_STORE.get(env.ANALYTICS_STORE.idFromName('community-analytics'));
}

// The input is an existing internal address/account digest, never a credential.
// Domain separation keeps the two kinds of identity independent.
function pseudonym(env, kind, value) {
  if (!value) return '';
  if (!/^[a-f0-9]{64}$/.test(value)) throw new Error('Invalid analytics identity');
  return createHmac('sha256',env.ANALYTICS_KEY).update(kind+':'+value).digest('hex');
}

export async function recordAnalytics(env, metric) {
  if (!analyticsEnabled(env) || !metric.platform || (!metric.stage && !metric.account)) return;
  try {
    if (typeof env.ANALYTICS_KEY !== 'string' || env.ANALYTICS_KEY.length < 32) throw new Error('Missing analytics key');
    const {platform,stage,reason,country,environment,detail,changanCode,httpStatus} = metric;
    await analyticsStore(env).record({
      platform,stage,reason,country,environment,detail,changanCode,httpStatus,
      identity:pseudonym(env,'email',metric.identity),
      account:pseudonym(env,'account',metric.account),
    });
  } catch {
    // Analytics failures must never change sign-in or vehicle access.
    console.warn('community_analytics_write_failed');
  }
}

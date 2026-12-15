// Apple Push Notification service, with a team key (.p8). Nothing is sent until the four APNS_* values are set.

const HOSTS = {
  production: 'https://api.push.apple.com',
  development: 'https://api.sandbox.push.apple.com',
};
const TOKEN_LIFETIME_S = 50 * 60;
const cache = new Map();

const encoder = new TextEncoder();
const base64url = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
const pemBody = pem => Uint8Array.from(atob(pem.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '')), c => c.charCodeAt(0));

export const apnsConfigured = env => Boolean(env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID && env.APNS_TOPIC);

export function pushConfig(env, environment) {
  if (environment !== 'development' || !env.APNS_SANDBOX_KEY) return env;
  return { ...env, APNS_KEY:env.APNS_SANDBOX_KEY, APNS_KEY_ID:env.APNS_SANDBOX_KEY_ID };
}

async function providerToken(env) {
  const cached = cache.get(env.APNS_KEY_ID);
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.keyId === env.APNS_KEY_ID && now - cached.issuedAt < TOKEN_LIFETIME_S) return cached.token;
  const key = await crypto.subtle.importKey('pkcs8', pemBody(env.APNS_KEY), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const part = value => base64url(encoder.encode(JSON.stringify(value)));
  const unsigned = `${part({ alg: 'ES256', kid: env.APNS_KEY_ID })}.${part({ iss: env.APNS_TEAM_ID, iat: now })}`;
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, encoder.encode(unsigned));
  const token = `${unsigned}.${base64url(signature)}`;
  cache.set(env.APNS_KEY_ID,{keyId:env.APNS_KEY_ID,issuedAt:now,token});
  return token;
}

/**
 * @param {object} device {token, environment}
 * @param {object} message {payload, pushType?, topicSuffix?, priority?, collapseId?}
 * @returns {Promise<{ok: boolean, status: number, reason: string|null, gone: boolean}>}
 */
export async function sendPush(env, device, { payload, pushType = 'alert', topicSuffix = '', priority = 10, collapseId = null }) {
  env = pushConfig(env,device.environment);
  const headers = {
    authorization: `bearer ${await providerToken(env)}`,
    'apns-topic': env.APNS_TOPIC + topicSuffix,
    'apns-push-type': pushType,
    'apns-priority': String(priority),
    'content-type': 'application/json',
  };
  if (collapseId) headers['apns-collapse-id'] = collapseId;
  const host = HOSTS[device.environment] || HOSTS.production;
  const response = await fetch(`${host}/3/device/${device.token}`, { method: 'POST', headers, body: JSON.stringify(payload) });
  if (response.ok) return { ok: true, status: response.status, reason: null, gone: false };
  const reason = await response.json().then(body => body.reason, () => null);
  const gone = response.status === 410 || reason === 'BadDeviceToken' || reason === 'Unregistered';
  return { ok: false, status: response.status, reason, gone };
}

export function alertPayload(alert) {
  return {
    aps: {
      alert: { title: alert.title, body: alert.body },
      sound: 'default',
      'interruption-level': alert.urgent ? 'time-sensitive' : 'active',
      'thread-id': alert.id,
    },
    alert: alert.id,
  };
}

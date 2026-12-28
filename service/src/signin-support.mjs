import { loginRegion } from './region.mjs';

// A reference is independent of the email, challenge, car and one-time code.
const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const referenceFormat = /^MD(?:-[A-HJ-NP-Z2-9]{4}){3}$/;
const slot = (env, ref) => env.CAR.get(env.CAR.idFromName('community:signin-support:' + ref));
const lifetime = 48 * 3600;

function reference() {
  const bytes = crypto.getRandomValues(new Uint8Array(12));
  return 'MD-' + Array.from(bytes, b => alphabet[b & 31]).join('').match(/.{4}/g).join('-');
}

// Never save a provider message, arbitrary code, or request/response body.
// In particular, some errors echo the submitted digits. Only accept the
// segmented Changan error format or a known numeric session error.
function vendorCode(value, otp) {
  if (value === 46000 || value === '46000') {
    // A numeric echo may have lost leading zeroes in JSON.
    if (otp && (Number(otp) === 46000 || otp.includes('46000') || '46000'.includes(otp))) return null;
    return '46000';
  }
  if (typeof value !== 'string' || !/^[A-Z]{2,10}_\d_\d_\d{2}_\d{3}$/.test(value)) return null;
  return otp && value.replace(/\D/g,'').includes(otp) ? null : value;
}

// Map recognizable text to a fixed vocabulary in memory. Never return text
// from the provider, even to the operator.
function detail(error, stage) {
  const text = typeof error?.message === 'string' ? error.message.slice(0,512) : '';
  if (/^Invalid JSON response|^Unexpected Deepal response/.test(text)) return 'malformed_response';
  if (stage === 'request') {
    if (/\b(?:captcha|human verification)\b/i.test(text)) return 'captcha_mentioned';
    if (/\b(?:too many requests|too frequent(?:ly)?|rate limit(?:ed)?)\b/i.test(text)) return 'limit_mentioned';
    if (/\b(?:invalid (?:phone|mobile) number|(?:phone|mobile) number is invalid)\b/i.test(text)) return 'phone_format_mentioned';
  }
  if (/\b(?:otp|verification code|auth(?:entication)? code)\b/i.test(text)) {
    if (/\bexpired\b/i.test(text)) return 'expired_code';
    if (/\b(invalid|wrong|incorrect)\b/i.test(text)) return 'invalid_code';
  }
  if (/\b(sales country|country|region)\b/i.test(text)) return 'region_mentioned';
  return null;
}

// Called inside the DO handling the failed step. Only the projection below
// crosses into the temporary support object. Never fail a login on telemetry.
export async function signInFailure(env, stage, region, reason, error, otp) {
  const result = {error:reason};
  if (env.LOGIN_DIAGNOSTICS !== 'on' && env.LOGIN_ANALYTICS !== 'on') return result;
  try {
    const {country,environment} = loginRegion(region,null,env);
    const status = error?.statusCode;
    const record = {
      stage, country, environment, reason, detail:detail(error,stage),
      httpStatus:Number.isInteger(status) && status >= 100 && status <= 599 ? status : null,
      changanCode:vendorCode(error?.code,otp),
    };
    if (env.LOGIN_ANALYTICS === 'on') result.analytics = record;
    if (env.LOGIN_DIAGNOSTICS === 'on') {
      const ref = reference();
      const minuteUTC = new Date().toISOString().slice(0,16) + 'Z';
      if (await slot(env,ref).saveSignInFailure({...record,minuteUTC})) result.reference = ref;
    }
  } catch { /* No record, no reference. Never log the exception or retry sign-in. */ }
  return result;
}

export async function saveSignInFailure(store, record) {
  const expires = Math.floor(Date.now()/1000) + lifetime;
  return store.transaction(async tx => {
    if (await tx.get('failure')) return false;
    await tx.setAlarm(expires*1000);
    await tx.put('failure',{record,expires});
    return true;
  });
}

export async function readSignInFailure(store) {
  const failure = await store.get('failure');
  if (!failure) return null;
  if (failure.expires*1000 > Date.now()) return failure.record;
  await store.delete('failure');
  return null;
}

export async function expireSignInFailure(store) {
  const failure = await store.get('failure');
  if (!failure) return;
  if (failure.expires*1000 > Date.now()) await store.setAlarm(failure.expires*1000);
  else await store.delete('failure');
}

// Private operator API only. No list operation or lookup by account.
export async function lookupSignInFailure(env, ref) {
  if (typeof ref !== 'string' || !referenceFormat.test(ref)) return null;
  return slot(env,ref).readSignInFailure();
}

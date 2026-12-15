// Only the compiled-in Changan clusters are valid destinations. The sales country
// belongs to the account and is independent of a phone's location or time zone.
const gateways = new Set(['release_ase', 'release_ase_connect', 'release_eu', 'release_znm']);

export function regionOf(session, env) {
  // Older deployments used DeepalClient defaults and some have lowercase ISO codes.
  const country = String(session?.country ?? env.COUNTRY ?? 'GB').trim().toUpperCase();
  const environment = session?.environment ?? env.ENVIRONMENT ?? 'release_eu';
  if (typeof country !== 'string' || !/^[A-Z]{2}$/.test(country) || !gateways.has(environment)) {
    throw new Error('Choose a supported gateway and a two-letter sales country.');
  }
  return { country, environment };
}

export function loginRegion(region, saved, env) {
  const current = regionOf(saved, env);
  if (region === undefined) return current; // existing clients
  if (!region || typeof region.country !== 'string' || !/^[A-Z]{2}$/.test(region.country) ||
      !gateways.has(region.environment)) throw new Error('Choose a supported gateway and a two-letter sales country.');
  const next = regionOf(region, {});
  if (saved?.accessToken && (next.country !== current.country || next.environment !== current.environment)) {
    throw new Error('This service is paired. Use its original region or a separate service for another car.');
  }
  return next;
}

export function checkChallenge(pending, challenge, now) {
  if (!pending || pending.challenge !== challenge || now >= pending.expiresAt || !pending.expiresAt) {
    throw new Error('This code has expired or was replaced. Request a new one.');
  }
}

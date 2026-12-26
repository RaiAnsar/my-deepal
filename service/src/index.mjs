// Separate hosted and private API routes. Only the private API uses the original app token.

import { community } from './hosted.mjs';
import { lookupSignInFailure } from './signin-support.mjs';
import { Car } from './car.mjs';
import { Analytics } from './analytics-store.mjs';
import { analyticsDays, analyticsEnabled, analyticsStore } from './analytics.mjs';

export { Car, Analytics };

const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' } });

async function authorized(request, env) {
  const header = request.headers.get('authorization') || '';
  if (!env.APP_TOKEN || !header.startsWith('Bearer ')) return false;
  const digest = value => crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  const [given, expected] = await Promise.all([digest(header.slice(7)), digest(env.APP_TOKEN)]);
  return crypto.subtle.timingSafeEqual(given, expected);
}

const carOf = env => env.CAR.get(env.CAR.idFromName('main'), env.LOCATION_HINT ? { locationHint: env.LOCATION_HINT } : undefined);

export default {
  async scheduled(controller, env, ctx) {
    ctx.waitUntil(carOf(env).watchdog());
    if (env.ANALYTICS_STORE) {
      ctx.waitUntil(analyticsStore(env).prune().catch(() => console.warn('community_analytics_prune_failed')));
    }
  },

  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const route = `${request.method} ${url.pathname}`;
    if (route === 'GET /v1/health') return json({ ok: true });
    if (url.pathname.startsWith('/community/v1/')) {
      if (env.HOSTED_BETA !== 'on') return json({error:'unavailable'},503);
      try { return await community(request,env,ctx); }
      catch { return json({error:'unavailable'},503); }
    }
    if (!env.APP_TOKEN) return json({ error: 'not_configured' }, 503);
    if (!(await authorized(request, env))) return json({ error: 'unauthorized' }, 401);

    if (route === 'GET /v1/analytics') {
      if (env.HOSTED_BETA !== 'on' || !analyticsEnabled(env) || request.headers.has('origin')) {
        return json({error:'not_found'},404);
      }
      const days = Number(url.searchParams.get('days') ?? 7);
      if (!analyticsDays.has(days)) return json({error:'invalid_request'},400);
      try { return json(await analyticsStore(env).report(days)); }
      catch { return json({error:'unavailable'},503); }
    }

    if (route === 'POST /v1/support/sign-in') {
      if (env.HOSTED_BETA !== 'on' || env.LOGIN_DIAGNOSTICS !== 'on' || request.headers.has('origin')) {
        return json({error:'not_found'},404);
      }
      if (!request.headers.get('content-type')?.startsWith('application/json') ||
          !/^\d{1,3}$/.test(request.headers.get('content-length') || '')) return json({error:'invalid_request'},400);
      const body = await request.json().catch(() => null);
      try {
        const record = await lookupSignInFailure(env,body?.reference);
        return record ? json(record) : json({error:'not_found'},404);
      } catch {
        return json({error:'unavailable'},503);
      }
    }

    const car = carOf(env);
    const body = request.method === 'GET' ? {} : await request.json().catch(() => ({}));
    try {
      switch (route) {
        case 'GET /v1/state': return json(await car.getState());
        case 'POST /v1/poll': await car.poll(); return json(await car.getState());
        case 'POST /v1/command': return json(await car.command(body));
        case 'POST /v1/devices': return json(await car.registerDevice(body));
        case 'POST /v1/live-activity': return json(await car.setLiveActivity(body));
        case 'GET /v1/events': return json(await car.getEvents(url.searchParams.get('limit')));
        case 'GET /v1/functions': return json(await car.functions({ fresh: url.searchParams.has('fresh') }));
        case 'GET /v1/history': return json(await car.getHistory(url.searchParams.get('limit')));
        case 'GET /v1/settings': return json(await car.getSettings());
        case 'PUT /v1/settings': return json(await car.putSettings(body));
        case 'PUT /v1/pin': return json(await car.setPin(body.pin));
        case 'PUT /v1/session': return json(await car.importSession(body));
        case 'POST /v1/login/request': return json(await car.loginRequest({email:body.email, phone:body.phone}, body.region));
        case 'POST /v1/login/verify': return json(await car.loginVerify(body.code, body.challenge));
        default: return json({ error: 'not_found' }, 404);
      }
    } catch (err) {
      return json({ error: 'failed', message: err.message }, 502);
    }
  },
};

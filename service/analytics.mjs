// Operator only. Keep the token out of command arguments and redirects.
import { readFileSync } from 'node:fs';
import { analyticsDays } from './src/analytics.mjs';

async function report() {
  const days = Number(process.argv[2] ?? 7);
  if (!analyticsDays.has(days)) throw new Error('Usage: node service/analytics.mjs [1|7|30|90]');
  const token = readFileSync(new URL('./.prod-token',import.meta.url),'utf8').trim();
  if (!token) throw new Error('Missing operator credentials.');
  const origin = new URL(readFileSync(new URL('./.prod-url',import.meta.url),'utf8').trim());
  if (origin.protocol !== 'https:' || origin.username || origin.password ||
      origin.pathname !== '/' || origin.search || origin.hash) throw new Error('Invalid HTTPS Worker origin in .prod-url.');
  const response = await fetch(origin.origin+'/v1/analytics?days='+days,{
    redirect:'error',signal:AbortSignal.timeout(10000),
    headers:{authorization:'Bearer '+token},
  });
  if (!response.ok) throw new Error('Analytics unavailable (HTTP '+response.status+').');
  console.log(JSON.stringify(await response.json(),null,2));
}

report().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});

// Operator only. Never pass the bearer token in arguments or follow redirects.
import { readFileSync } from 'node:fs';

async function lookup(reference) {
  if (!/^MD(?:-[A-HJ-NP-Z2-9]{4}){3}$/.test(reference || '')) {
    throw new Error('Usage: node service/lookup-signin.mjs MD-XXXX-XXXX-XXXX');
  }
  const token = readFileSync(new URL('./.prod-token',import.meta.url),'utf8').trim();
  if (!token) throw new Error('Missing operator credentials.');
  const response = await fetch('https://deepal.raiansar.workers.dev/v1/support/sign-in',{
    method:'POST', redirect:'error', signal:AbortSignal.timeout(10000),
    headers:{'content-type':'application/json',authorization:'Bearer '+token},
    body:JSON.stringify({reference}),
  });
  if (!response.ok) throw new Error(response.status === 404
    ? 'Reference missing, expired or disabled.' : 'Lookup failed (HTTP '+response.status+').');
  const {stage,country,environment,minuteUTC,reason,detail,httpStatus,changanCode} = await response.json();
  console.log(JSON.stringify({stage,country,environment,minuteUTC,reason,detail,httpStatus,changanCode},null,2));
}

lookup(process.argv[2]?.trim().toUpperCase()).catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});

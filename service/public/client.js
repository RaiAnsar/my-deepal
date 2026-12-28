'use strict';
const byId = id => document.getElementById(id);
const text = (id, value) => { byId(id).textContent = value; };
const show = (id, visible) => { byId(id).hidden = !visible; };
const valid = Number.isFinite;
const metric = (v, suffix) => valid(v) ? v.toLocaleString() + suffix : '—';
const display = time => time ? time.slice(0, 2) + ':' + time.slice(2) : 'full';
const states = { scheduled: 'Waiting for schedule', plugged:'Plugged in', unplugged:'Unplugged', charging_ac:'Charging · AC', charging_dc:'Charging · DC' };
let token, challenge, sample, current, climateRequest, busy = false;
const hosted = location.hostname === 'deepal.raiansar.workers.dev' ||
  (['localhost','127.0.0.1'].includes(location.hostname) && location.search === '?hosted');
let binding;
const latin = new Set(['BR','CL','CO','CR','EC','MX','PE']);
const country = byId('country'), gateway = byId('gateway');
const names = typeof Intl.DisplayNames === 'function' ? new Intl.DisplayNames(undefined,{type:'region',fallback:'none'}) : null;
const countries = [];
for (let i = 0; i < 26*26; i++) {
  const iso = String.fromCharCode(65 + Math.floor(i/26),65 + i%26);
  const name = names?.of(iso);
  if (!names || (name && iso !== 'ZZ')) countries.push([iso,name ? name+' ('+iso+')' : iso]);
}
country.add(new Option('Select country',''));
countries.sort((a,b) => a[1].localeCompare(b[1]));
const search = byId('countrySearch');
function filterCountries() {
  const selected = country.value;
  const query = search.value.trim().toLowerCase();
  country.length = 1;
  for (const [iso,name] of countries) {
    if (iso === selected || name.toLowerCase().includes(query) || iso.toLowerCase() === query) {
      country.add(new Option(name,iso));
    }
  }
  country.value = selected;
}
search.oninput = () => {
  country.value = '';
  filterCountries();
  if (country.options.length === 2) {
    country.selectedIndex = 1;
    country.onchange();
  }
};
filterCountries();
country.onchange = () => {
  if (latin.has(country.value)) gateway.value = 'release_znm';
  else if (['PK','AU'].includes(country.value)) gateway.value = 'release_ase';
  else if (gateway.value === 'release_znm') gateway.value = 'release_eu';
};
let lastSend = 0;
const sampleHost = location.hostname === 'sample.invalid';
const accountZone = () => {
  const offset = -new Date().getTimezoneOffset();
  const pad = n => String(Math.abs(n)).padStart(2, '0');
  return 'GMT' + (offset >= 0 ? '+' : '-') + pad(Math.trunc(offset / 60)) + ':' + pad(offset % 60);
};
function message(value = '', error = false) {
  text('status', value);
  byId('status').classList.toggle('error', error);
  show('status', !!value);
}
function screen(name) {
  for (const id of ['pair', 'account', 'car']) show(id, name === id);
  show('exit', name !== 'pair' && !sampleHost && (!hosted || !!token || sample));
  if (hosted) {
    text('exit', sample ? 'Exit preview' : 'Sign out');
    show('sample', !token && !challenge);
  }
}
async function request(route, body) {
  try {
    return await fetchJSON(route, body);
  } catch (error) {
    if (route === 'state') dashboard.pauseFlow();
    throw error;
  }
}
async function fetchJSON(route, body) {
  // Android 10 can ship a WebView without AbortSignal.timeout.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 70000);
  let response;
  try {
    response = await fetch((hosted ? '/community/v1/' : '/v1/') + route + (hosted && route === 'state' && !document.hidden ? '?foreground=1' : ''), {
      method: body ? 'POST' : 'GET', redirect:'error', cache:'no-store', credentials:hosted ? 'same-origin' : 'omit',
      headers: hosted ? { 'X-My-Deepal-Client':'web', 'Content-Type':'application/json',
        ...(binding && !route.startsWith('login/') ? {'X-My-Deepal-View':binding} : {}) } : { Authorization:'Bearer ' + token, 'Content-Type':'application/json' },
      body: body && JSON.stringify(body), signal: controller.signal,
    });
    if (hosted && response.status === 401) {
      const active = !!token;
      if (active && route !== 'state') { location.reload(); throw new Error('Sign-in changed.'); }
      // A view mismatch can mean another owner signed in in a different tab.
      // Only an unbound 401 proves there is no live cookie to protect.
      signIn();
      if (!active) dashboard.showLocal();
      if (!active && route === 'state') return null;
      throw new Error('Your sign-in changed. Please sign in again.');
    }
    if (response.status === 401) throw new Error('Check your private service token.');
    if (!response.headers.get('content-type')?.includes('application/json')) throw new Error(hosted ? 'The sign-in service is unavailable. Try again later.' : 'Check the Worker address and version.');
    const data = await response.json();
    if (!response.ok || data.error || data.ok === false) throw new Error(data.message || 'The service declined the request.');
    return data;
  } catch (error) {
    if (controller.signal.aborted) throw new Error('Request timed out. Check the car before retrying.');
    throw error;
  } finally {
    clearTimeout(timer);
  }
}
async function work(action) {
  if (busy) return;
  busy = true;
  message('Connecting…');
  const controls = [...document.querySelectorAll('button')];
  controls.forEach(el => { el.disabled = true; });
  const fields=[...document.querySelectorAll('#login input:enabled, #login select:enabled, #verify input:enabled, #theme')];
  fields.forEach(el=>{ el.disabled=true; });
  try { await action(); }
  catch (err) { message(err.message || 'Could not connect. Check the car before retrying.', true); }
  finally {
    busy = false;
    fields.forEach(el=>{ el.disabled=false; });
    if (current && current.session !== 'none' && current.session !== 'ok') {
      country.disabled = byId('gateway').disabled = true;
    }
    controls.forEach(el => { el.disabled = false; });
    climateButtons();
  }
}
function form(id, action) {
  byId(id).onsubmit = event => {
    event.preventDefault();
    if (!busy) work(action);
  };
}
const localMinute = date => new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,16);
const timerText = t => new Date(t.startAt*1000).toLocaleString(undefined,{
  weekday:'short', month:'short',day:'numeric', hour:'numeric',minute:'2-digit',timeZoneName:'short'
}) + ' · ' + t.tempC + '°C · ' + t.minutes + ' min';
let timerCheck;
function showTimer(timer) {
  clearTimeout(timerCheck);
  show('timer', !!timer);
  if (!timer) return;
  const pending = timer.status === 'scheduled';
  text('timerTitle',({scheduled:'Scheduled start',accepted:'Start requested',skipped:'Timer skipped · Check car',
    unconfirmed:'Start unconfirmed · Check car'})[timer.status] || 'Climate timer');
  text('timerSummary',timer.startAt ? timerText(timer) : '');
  text('timerAction',pending ? 'Cancel timer' : 'Set timer');
  show('timerEditor',false);
  byId('timerAction').setAttribute('aria-expanded','false');
  if (!pending || sample) return;
  // Refresh the stored report only. Never send a refresh or wake command.
  const expected = current;
  async function check() {
    if (expected !== current || !token) return;
    if (!busy && !document.hidden) {
      try {
        const state = await request('state');
        if (current !== expected || !token) return;
        if (!busy && state?.session === 'ok' && (state.climateTimer?.status !== 'scheduled' || state.climateTimer.id !== timer.id)) {
          current.climateTimer = state.climateTimer;
          showTimer(state.climateTimer);
          climateReport(state);
          return;
        }
      } catch { /* Keep the last confirmed plan visible. */ }
    }
    if (Date.now() < (timer.startAt+240)*1000) timerCheck = setTimeout(check,15000);
    else text('timerTitle','Timer unconfirmed · Check car');
  }
  timerCheck = setTimeout(check,Math.max(0,(timer.startAt+5)*1000-Date.now()));
}
// Check on open and resume, then pick up the passive result once. Never reset
// a draft or a confirmation while the driver is using the dashboard.
let nextDashboardCheck;
function checkDashboard(delay, followUp = false) {
  clearTimeout(nextDashboardCheck);
  if (document.hidden || !hosted || !token || sample || current?.session !== 'ok') return;
  const expected = current;
  const idle = () => current === expected && token && !sample && !busy && !document.hidden &&
    !climateRequest && !document.querySelector('dialog[open]') && !editingDashboard();
  nextDashboardCheck = setTimeout(async () => {
    if (!idle()) return;
    try {
      const state = await request('state');
      if (idle() && (state?.session !== 'ok' || state?.polledAt !== expected.polledAt)) render(state);
      else if (idle() && !followUp) checkDashboard(7000,true);
    } catch { /* Keep the saved report. A manual refresh is still available. */ }
  },delay);
}
// Pricing and timer forms close on save. Keep unsent control edits until a refresh.
function editingDashboard() {
  return controlDraft || !document.getElementById('pricing').hidden ||
    !document.getElementById('timerEditor').hidden;
}
let controlDraft = false;
document.addEventListener('input', event => {
  if (['limit','temp'].includes(event.target.id)) controlDraft = true;
});
document.addEventListener('visibilitychange', () => {
  checkDashboard(500);
  if (!document.hidden && token && current?.climateTimer?.status === 'scheduled') showTimer(current.climateTimer);
});
const timerStart = byId('timerStart');
for (let t=18;t<=32;t++) byId('timerTemp').add(new Option(t+'°C'+(t===28?' · Heat':t===20?' · Cool':''),t));
for (let m=5;m<=60;m+=5) byId('timerLength').add(new Option(m+' min',m));
byId('timerShortcuts').onclick = event => {
  if (event.target.tagName==='BUTTON') timerStart.value = localMinute(new Date(Date.now()+Number(event.target.value)*60000));
};
byId('timerAction').onclick = () => {
  const timer = current.climateTimer;
  if (timer.status === 'scheduled') {
    ask('Cancel this start?',{type:'climateTimer',enabled:false,id:timer.id});
    return;
  }
  const open = byId('timerEditor').hidden;
  show('timerEditor',open);
  byId('timerAction').setAttribute('aria-expanded',String(open));
  text('timerAction',open?'Close':'Set timer');
  if (!open) return;
  timerStart.value = localMinute(new Date(Date.now()+15*60000));
  byId('timerTemp').value = byId('temp').value;
  byId('timerLength').value = 15;
};
form('timerEditor',() => {
  const start = new Date(timerStart.value);
  const delay = start.getTime()-Date.now();
  if (!valid(delay) || delay < 60000 || delay > 86400000 || localMinute(start) !== timerStart.value) {
    throw new Error('Choose a valid start between one minute and 24 hours from now.');
  }
  ask('Schedule climate?',{type:'climateTimer',enabled:true,confirmed:true,startAt:start.getTime()/1000,
    tempC:Number(byId('timerTemp').value),minutes:Number(byId('timerLength').value)});
});

function climateButtons() {
  byId('on').disabled = busy || !!climateRequest;
  byId('off').disabled = busy || climateRequest?.on === false;
}
function climateReport(state) {
  const c = state.climate || {};
  const when = c.reportedAt ? new Date(c.reportedAt * 1000).toLocaleString() : 'Time unknown';
  text('cabin', (c.on == null ? 'Unknown' : c.on ? 'Last on' : 'Last off') + ' · ' + metric(c.insideC, '° inside'));
  text('on', c.on && (sample || c.reportedAt) ? 'Apply' : 'Start');
  if (climateRequest && c.failedRequestId === climateRequest.id) {
    climateRequest = null;
    message('Climate request failed. Check the car.', true);
  }
  if (climateRequest && c.confirmedRequestId === climateRequest.id && c.on === climateRequest.on) climateRequest = null;
  text('climateReport', sample ? 'Sample reading' : climateRequest ?
    (climateRequest.on ? 'Start' : 'Stop') + ' sent. Waiting for a new report…' :
    when + (state.powerOn == null ? '' : state.powerOn ? ' · Power on' : ' · Power off'));
  climateButtons();
}
async function checkClimate(pending) {
  for (const delay of [5, 6, 10, 15, 25]) {
    await new Promise(resolve => setTimeout(resolve, delay * 1000));
    if (climateRequest !== pending || !token) return;
    if (busy) continue;
    try {
      const state = await request('state');
      if (climateRequest !== pending || !token) return;
      if (state.session !== 'ok') { render(state); return; }
      if (!busy) climateReport(state);
    } catch { /* Keep the last report until the next read. */ }
  }
  if (climateRequest === pending) {
    climateRequest = null;
    text('climateReport', (pending.on ? 'Start' : 'Stop') + ' unconfirmed. Check the car.');
    climateButtons();
  }
}
byId('copyReport').onclick = async () => {
  const report = byId('supportText').textContent;
  if (!report) return;
  let status = 'Press and hold the report text to copy it.';
  try {
    await navigator.clipboard.writeText(report);
    status = 'Copied';
  } catch { /* Older WebViews can still select the text. */ }
  if (byId('supportText').textContent === report) text('copyStatus',status);
};

function render(state) {
  if (!state) return;
  text('copyStatus','');
  const report = hosted && !sample && state.session === 'ok' && state.supportReport;
  const build = navigator.userAgent.match(/\bMyDeepalAndroid\/(\d{1,8})\b/)?.[1];
  text('supportText', report ? report + (build ? '\nAndroid · Build ' + build : '\nWeb') : '');
  if (!report) byId('supportDetails').open = false;
  show('supportCard', Boolean(report));
  if (hosted && !sample && state.binding) { binding = state.binding; token = true; }
  current = state;
  controlDraft = false;
  if (Date.now()/1000 - (state.polledAt || 0) >= 90) checkDashboard(7000,true);
  message();
  if (!state.region) throw new Error('Update your Worker to enable regional sign-in.');
  if (state.session !== 'ok') {
    climateRequest = null;
    screen('account');
    byId('gateway').value = state.region.environment;
    search.value = '';
    filterCountries();
    country.value = state.region.country;
    show('searchRow',state.session === 'none');
    byId('country').disabled = byId('gateway').disabled = state.session !== 'none';
    show('login', true);
    show('verify', false);
    return;
  }
  screen('car');
  const b = state.battery || {};
  const c = state.climate || {};
  const plan = b.schedule;
  const caps = state.capabilities;
  text('name', state.vehicle?.name || 'My car');
  text('updated', sample ? 'Preview · Sample data only' : state.updatedAt ?
    'Last report · ' + new Date(state.updatedAt * 1000).toLocaleString() : 'Waiting for the first report');
  text('electric',metric(b.rangeKm,' km'));
  text('percent', metric(b.percent, '%'));
  const gauge = byId('batteryBar');
  gauge.hidden = !valid(b.percent);
  gauge.value = b.percent || 0;
  text('charging', states[b.chargeState] || 'Charge state unknown');
  text('odo', 'ODO · ' + metric(state.odometerKm, ' km'));
  text('fuel', metric(state.fuel?.rangeKm, ' km'));
  text('lock', state.locked == null ? '—' : state.locked ? 'Locked' : 'Unlocked');
  show('climate', (caps?.climate === true && !!state.updatedAt) || state.climateTimer?.status === 'scheduled');
  showTimer(state.climateTimer);
  climateReport(state);
  byId('temp').value = Math.min(32, Math.max(18, Math.round(c.targetC || 22)));
  dashboard.update(state);
  text('reported', valid(b.limitPercent) ? 'Limit ' + b.limitPercent + '%' : 'Limit unreported');
  show('limitTime', !!b.limitReportedAt && b.limitReportedAt !== state.updatedAt);
  if (b.limitReportedAt) text('limitTime', 'Limit reported ' + new Date(b.limitReportedAt * 1000).toLocaleString());
  show('limitForm', caps?.chargeLimit === true);
  byId('limit').value = b.limitPercent || 80;
  byId('limit').oninput();
  const editable = caps?.chargeSchedule && plan?.editable && plan.revision;
  text('plan', plan?.enabled ? 'Scheduled · ' + display(plan.start) + ' – ' + display(plan.end) + ' ' + (plan.timeZone || '') :
    editable ? 'No active schedule' : 'Schedule unavailable. Check the charging screen in your car.');
  show('planTime', !!plan?.reportedAt);
  if (plan?.reportedAt) text('planTime', 'Plan reported ' + new Date(plan.reportedAt * 1000).toLocaleString());
  show('schedule', !!editable);
  show('window', !plan?.enabled);
  for (const id of ['start','end']) byId(id).disabled = !!plan?.enabled;
  text('scheduleAction', plan?.enabled ? 'Remove schedule' : 'Set schedule');
  text('zone', 'Phone time · ' + accountZone() + '. Check the car’s time zone. Clear End to charge until full.');
  text('region', state.region.country + ' · ' + [...byId('gateway').options].find(o => o.value === state.region.environment)?.text);
}
function preview() {
  token = undefined;
  byId('token').value = '';
  sample = true;
  if (sampleHost) show('exit', false);
  render({ session: 'ok', climateTimer:{status:'idle'}, vehicle: { name:'Deepal S05' }, updatedAt:Math.floor(Date.now()/1000), region:{environment:'release_ase',country:'PK'},
    capabilities:{climate:true,flashHorn:true,seatHeat:{driver:true,passenger:true},seatVent:{driver:true,passenger:true},chargeSchedule:true,chargeLimit:true}, climate:{on:true,targetC:22,insideC:24},
    battery:{percent:71,rangeKm:119,chargeState:'charging_ac',limitPercent:90,schedule:{enabled:false,editable:true,revision:'demo'}},
    odometerKm:4444, fuel:{rangeKm:433,percent:51}, locked:true,
    tires:{frontLeft:{bar:2.5},frontRight:{bar:2.5},rearLeft:{bar:2.4},rearRight:{bar:2.4}} });
}
function signIn() {
  dashboard.reset();
  token = binding = climateRequest = challenge = undefined;
  byId('code').value = byId('phone').value = byId('email').value = '';
  byId('consent').checked = false;
  render({session:'none',region:{environment:'release_ase',country:''}});
}
byId('exit').onclick = () => {
  if (hosted && !sample) {
    text('prompt', 'Sign out and delete data?');
    text('send', 'Sign out');
    text('warning', 'This removes your hosted session, vehicle history, alerts and settings. Your Changan account stays active.');
    byId('confirm').showModal();
    byId('send').onclick = () => {
      byId('confirm').close();
      work(async () => { await request('logout', {}); dashboard.forget(); location.reload(); });
    };
    return;
  }
  token = challenge = current = undefined;
  location.reload();
};
byId('demo').onclick = preview;
byId('refresh').onclick = () => work(async () => render(sample ? current : await request('state')));
form('tokenForm', async () => {
  token = byId('token').value.trim();
  byId('token').value = '';
  render(await request('state'));
});
let usePhone = false;
function selectContact(sms) {
  if (busy || challenge) return;
  usePhone = sms;
  for (const id of ['email','phone']) {
    const active = id === (sms ? 'phone' : 'email');
    byId(id + 'Mode').setAttribute('aria-pressed', String(active));
    show(id+'Row',active);
    byId(id).required = active;
    byId(id).disabled = !active;
  }
  text('sendCode',sms ? 'Send SMS code' : 'Send email code');
  message();
  byId(sms ? 'phone' : 'email').focus();
}
byId('phoneMode').onclick = () => selectContact(true);
byId('emailMode').onclick = () => selectContact(false);
async function sendCode() {
  const region = { country:byId('country').value.toUpperCase(), environment:byId('gateway').value };
  if (latin.has(region.country) && region.environment !== 'release_znm') throw new Error('Select Latin America for this country.');
  const field = usePhone ? 'phone' : 'email';
  const address = byId(field).value.trim();
  const response = await request('login/request', { [field]:address, region });
  if (!response.challenge) throw new Error('Update the Worker before continuing.');
  challenge = response.challenge;
  lastSend = Date.now();
  country.value = region.country;
  gateway.value = response.region?.environment || region.environment;
  byId(field).value = address;
  byId('code').value = '';
  text('destination', address + ' · ' + country.value + ' · ' + gateway.selectedOptions[0].text + '. Use only the newest code.');
  show('sample', false);
  show('login', false);
  show('verify', true);
  message(usePhone ? 'Check your texts for a one-time code.' : 'Check your email for a one-time code.');
  // work() restores disabled form fields after this action returns.
  requestAnimationFrame(() => byId('code').focus());
}
form('login', sendCode);
byId('resend').onclick = () => {
  const wait = Math.ceil((lastSend + 60000 - Date.now()) / 1000);
  if (wait > 0) return message('You can request a new code in '+wait+' seconds.');
  work(sendCode);
};
byId('change').onclick = () => {
  challenge = null;
  show('sample',hosted && !token);
  byId('code').value = '';
  show('login',true);
  show('verify',false);
  message();
};
form('verify', async () => {
  const code = byId('code').value.replace(/[\s-]/g,'');
  if (!/^\d{4,8}$/.test(code)) throw new Error('Enter the digits from your verification code.');
  byId('code').value = '';
  const result = await request('login/verify', {code, challenge});
  byId('phone').value = byId('email').value = '';
  challenge = null;
  text('destination','');
  render(hosted ? result.state : result);
});
function ask(prompt, body) {
  const timer = body.type === 'climateTimer';
  if (sample && !timer) { message('Preview only. No command was sent.'); return; }
  text('send', 'Send to car');
  text('prompt', prompt);
  text('warning', body.type === 'chargeSchedule' && !body.enabled ?
    'Deleting the plan may start charging immediately.' : 'Send this request to ' + (current.vehicle?.name || 'your car') + '?');
  if (timer) {
    text('send',sample ? 'Preview only' : body.enabled ? 'Schedule once' : 'Cancel timer');
    text('warning',(current.vehicle?.name || 'Your car') + ' · ' + timerText(body.enabled?body:current.climateTimer) +
      (body.enabled ? '. Only schedule for an empty car parked outdoors, locked and powered off. Climate can start without another prompt.' :
        '. Cancelling a timer does not stop climate already running.'));
  } else if (body.type==='climate' && !body.on && current.climateTimer?.status==='scheduled') {
    text('warning','This also cancels the scheduled start.');
  }
  message();
  byId('confirm').showModal();
  byId('send').onclick = () => {
    byId('confirm').close();
    if (sample) { message('Preview only. No command was sent.'); return; }
    work(async () => {
      if (timer) {
        try {
          const reply = await request('command', body);
          render(reply.state);
          message(body.enabled ? 'Climate timer set.' : 'Climate timer cancelled.');
        } catch (err) {
          try { if (token) render(await request('state')); } catch { /* Report the original error. */ }
          throw err;
        }
        return;
      }
      message('Waiting for the car…');
      const climate = body.type === 'climate' ? { on:body.on } : null;
      const reply = await request('command', climate ? { ...body, waitSeconds:6 } : body);
      if (climate) {
        if (!reply.climateRequestId) {
          climateRequest = null;
          if (reply.state?.region) render(reply.state);
          message('Request sent. Update the Worker to verify climate changes.', true);
          return;
        }
        climate.id = reply.climateRequestId;
        climateRequest = climate;
      }
      if (reply.state) render(reply.state);
      if (climate) {
        if (climateRequest === climate) checkClimate(climate);
        return;
      }
      if (body.type === 'refresh' && reply.message) return message(reply.message);
      message(reply.result === 'pending' ? 'Sent. Refresh to check the result.' : 'Request accepted. Refresh to check the next report.');
    });
  };
}
byId('cancel').onclick = () => byId('confirm').close();
for (let t=18; t<=32; t++) byId('temp').add(new Option(t+'°', t));
byId('off').onclick = () => ask('Turn climate off?', {type:'climate', on:false});
byId('on').onclick = () => ask('Set climate to ' + byId('temp').value + '°?', {type:'climate', on:true, tempC:Number(byId('temp').value)});
byId('limit').oninput = () => text('amount', byId('limit').value + '%');
form('limitForm', () => ask('Set a ' + byId('limit').value + '% limit?', {type:'chargeLimit', percent:Number(byId('limit').value)}));
form('schedule', () => {
  const plan = current.battery.schedule;
  const start = byId('start').value.replace(':','');
  const end = byId('end').value.replace(':','') || null;
  if (!plan.enabled && start === end) throw new Error('Choose different start and end times.');
  const timeZone = accountZone();
  ask(plan.enabled ? 'Remove this schedule?' : 'Schedule ' + display(start) + ' – ' + display(end) + ' ' + timeZone + '?',
    {type:'chargeSchedule', enabled:!plan.enabled, revision:plan.revision, start, end, timeZone});
});
dashboard.init();
text('host', location.hostname);
if (sampleHost) preview();
else if (hosted) {
  show('welcome', true);
  show('pairTitle', false);
  show('privacy', true);
  byId('consent').required = true;
  byId('sample').onclick = preview;
  byId('clearLocal').onclick = () => {
    if (token || sample || busy) return;
    text('prompt','Delete earlier energy data?');
    text('warning','This removes the saved log, EV labels and tariff from this device.');
    text('send','Delete');
    byId('confirm').showModal();
    byId('send').onclick=()=>{
      byId('confirm').close();
      if (!token && !sample) dashboard.clearLocal();
    };
  };
  signIn();
  work(async () => {
    try { render(await request('state')); }
    catch { message('Couldn’t check your sign-in. You can still explore the sample car.', true); }
  });
} else screen('pair');

// One absolute start per vehicle. Timers share the account's existing Durable
// Object alarm with passive polling. No phone background task or extra PIN.
const now = () => Math.floor(Date.now()/1000);
const key = 'climateTimer';
const scheduled = timer => timer?.status === 'scheduled';
const late = timer => now() - timer.startAt > 120;
const enabled = car => car.env.CLIMATE_TIMERS !== 'off';
const rejected = message => ({ok:false,error:'failed',message});

export async function timerView(car) {
  const timer = await car.store.get(key);
  if (timer && now() < timer.startAt + 3600) {
    const {id,startAt,tempC,minutes,status} = timer;
    // A lost alarm must not leave an expired start blocking the next one.
    return {id,startAt,tempC,minutes,status:scheduled(timer) && late(timer) ? 'skipped' : status};
  }
  return enabled(car) && (await car.capabilities())?.climate === true ? {status:'idle'} : null;
}

export async function schedulePoll(car, at) {
  await car.store.transaction(async tx => {
    const timer = await tx.get(key);
    // During a due read, keep a short recovery alarm until the timer is claimed.
    const due = scheduled(timer) ? (timer.startAt <= now() ? Date.now()+15000 : timer.startAt*1000) : Infinity;
    const grant = car.hosted ? await tx.get('grant') : null;
    await tx.setAlarm(Math.min(at,due,grant ? grant.expires*1000 : Infinity));
  });
}

export async function editTimer(car, body) {
  const {startAt,tempC,minutes} = body;
  if (body.enabled === true) {
    if (!enabled(car) || (await car.capabilities())?.climate !== true) return rejected('Climate timers are unavailable for this car.');
    if (body.confirmed !== true || !Number.isSafeInteger(startAt) ||
        !Number.isInteger(tempC) || tempC < 18 || tempC > 32 ||
        !Number.isInteger(minutes) || minutes < 5 || minutes > 60 || minutes % 5 !== 0) {
      return rejected('Check the time, target temperature and duration.');
    }
  } else if (body.enabled !== false || typeof body.id !== 'string') return rejected('Choose a timer to cancel.');
  const id = crypto.randomUUID();
  const error = await car.store.transaction(async tx => {
    const current = await tx.get(key);
    if (!body.enabled) {
      if (!scheduled(current) || current.id !== body.id) return 'Timer changed or already sent. Check the car and use Stop if needed.';
      await tx.delete(key);
      return;
    }
    if (car.climateJob) return 'Wait for the current climate request to finish.';
    if (scheduled(current) && !late(current)) return 'A timer already exists. Cancel it before setting another.';
    const vehicle = await tx.get('vehicle');
    const grant = car.hosted ? await tx.get('grant') : null;
    if (startAt < now()+60 || startAt > now()+86400) return 'Choose a start between one minute and 24 hours from now.';
    if (!vehicle?.carId || (await tx.get('meta'))?.session !== 'ok' || car.changing || car.busy.has('login') ||
        (car.hosted && (!grant || startAt >= grant.expires))) return 'Sign in again before scheduling climate.';
    const alarm = await tx.getAlarm();
    if (!alarm || alarm > startAt*1000) await tx.setAlarm(startAt*1000);
    await tx.put(key,{id,status:'scheduled',startAt,tempC,minutes,carId:vehicle.carId});
  });
  if (error) return rejected(error);
  return {ok:true,result:'success',state:await car.getState()};
}

// Persist session loss together with disarming the timer. An expired session
// stops the alarm loop, so there may be no later poll to mark the start skipped.
export async function endTimerSession(car, meta) {
  await car.store.transaction(async tx => {
    await tx.put('meta',meta);
    const timer = await tx.get(key);
    if (scheduled(timer)) await tx.put(key,{...timer,status:'skipped'});
  });
}

// Stop also disarms an unsent start, including one waiting for a serial number.
export async function cancelPending(car) {
  const pending = await car.store.get(key);
  if (!scheduled(pending)) return;
  await car.store.transaction(async tx => {
    const current = await tx.get(key);
    if (scheduled(current) && current.id === pending.id) await tx.delete(key);
  });
}

// Called inside the signed command queue immediately before the one allowed
// transmission. Persist the claim first so an alarm retry cannot replay it.
export async function claimTimer(car, timer, carId) {
  const allowed = await car.store.transaction(async tx => {
    const current = await tx.get(key);
    const state = await tx.get('state');
    if (state?.powerOn || state?.climate?.on || state?.locked === false ||
        state?.openings?.hood || state?.openings?.trunk || Object.values(state?.openings?.doors || {}).some(Boolean)) return false;
    if (!scheduled(current) || current.id !== timer.id || current.carId !== carId ||
        (await tx.get('vehicle'))?.carId !== carId || (await tx.get('meta'))?.session !== 'ok' ||
        (car.hosted && !((await tx.get('grant'))?.expires > now())) ||
        !enabled(car) || car.changing || car.busy.has('login') || now() < current.startAt || late(current)) return false;
    await tx.put(key,{...current,status:'unconfirmed'});
    return true;
  });
  if (!allowed || late(timer) || car.changing || car.busy.has('login')) throw new Error('Timer no longer active.');
}

function parked(report) {
  // Use the latest unmerged cloud report. A parked car can sleep overnight.
  const door = report?.raw?.door;
  const closed = value => value === 0 || value === '0';
  return !report?.raw?.invalidTimerGauges && !report?.raw?.timeEstimated && report?.powerStatus === 0 && report.locked === true && report.climateOn === false &&
    Number.isSafeInteger(report.lastUpdated) && report.lastUpdated <= now() && now()-report.lastUpdated <= 86400 &&
    closed(report.raw?.vehicleStatus?.powerStatus) && closed(report.raw?.hvac?.acStatus) &&
    Array.isArray(door?.doors) && door.doors.length === 4 && door.doors.every(closed) &&
    closed(door.hood) && closed(door.trunk) && closed(door.driverLock) &&
    (door.passengerLock == null || closed(door.passengerLock));
}

export async function pollAlarm(car) {
  const timer = await car.store.get(key);
  if (!scheduled(timer) || timer.startAt > now()) return car.poll();
  // Only a read begun at or after the requested time can qualify this start.
  if (car.polling) await car.polling;
  const report = await car.poll();
  let accepted = false;
  if (enabled(car) && !late(timer) && parked(report) && (await car.capabilities())?.climate === true &&
      !car.climateJob && (await car.store.get(key))?.id === timer.id) {
    const result = await car.climateCommand({type:'climate',on:true,tempC:timer.tempC},timer);
    accepted = result.ok && ['success','already_done'].includes(result.result);
  }
  await car.store.transaction(async tx => {
    const current = await tx.get(key);
    if (current?.id !== timer.id) return;
    if (scheduled(current)) await tx.put(key,{...current,status:'skipped'});
    else if (accepted) await tx.put(key,{...current,status:'accepted'});
  });
}

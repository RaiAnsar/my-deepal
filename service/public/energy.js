'use strict';
// Same boundaries as DeepalKit.EnergyLog. Times are epoch seconds. Keep the
// raw evidence separate from the owner's decisions and current tariff.
const energyLog = (() => {
  const number = Number.isFinite;
  const km = r => number(r?.odometerKm) && r.odometerKm >= 0 ? r.odometerKm : null;
  const charging = r => ['charging_ac','charging_dc'].includes(r.charge);
  const connected = r => charging(r) || ['plugged','scheduled'].includes(r.charge);
  const fuel = r => Number.isInteger(r.fuelPercent) && r.fuelPercent>=0 && r.fuelPercent<=100 &&
    r.driveReportedAt > r.t-180 && r.driveReportedAt <= r.t+30 ? r.fuelPercent : null;
  function merge(old, fresh, now) {
    const samples = new Map();
    for (const row of [...old,...fresh]) {
      if (!Number.isInteger(row.t) || row.t < now-180*86400 || row.t>now+30) continue;
      const {t,percent,power,charge,odometerKm,driveReportedAt,fuelPercent,engineRunning} = row;
      samples.set(t,{t,percent,power,charge,odometerKm,driveReportedAt,fuelPercent,engineRunning});
    }
    return Array.from(samples.values()).sort((a,b)=>a.t-b.t);
  }
  function refuels(rows) {
    let last, rise;
    const stops = [];
    for (const row of rows) {
      const value = fuel(row), time = row.driveReportedAt;
      if (value == null || (last && time<=last.time)) continue;
      if (last && value>=last.value) {
        if (km(row)==null || km(row)!==last.km || time-rise?.start>600) rise = null;
        if (value>last.value) {
          rise ||= {start:time,before:last.value};
          if (value-rise.before>=5) {
            if (!rise.stop) {
              rise.stop = {t:row.t,before:rise.before};
              stops.push(rise.stop);
            }
            rise.stop.after = value;
          }
        }
      } else rise = null;
      last = {time,value,km:km(row)};
    }
    return stops;
  }
  // Use only distinct vehicle reports. Missing endpoints are unknown, even
  // when a partial trip contains a refill or an engine-on report.
  function gaugeUse(rows,start,recovered=false) {
    const first=fuel(rows[0]), last=fuel(rows[rows.length-1]);
    const samples=[], steps=[];
    for (const row of rows) {
      const level=fuel(row), previous=samples[samples.length-1];
      if (level==null || (previous && row.driveReportedAt<=previous.driveReportedAt)) continue;
      if (previous && level<fuel(previous)) {
        steps.push({from:Math.max(start,previous.t),to:Math.max(start,row.t),delta:fuel(previous)-level});
      }
      samples.push(row);
    }
    if (first==null || last==null || samples.length<2 || samples[samples.length-1]!==rows[rows.length-1]
        || (recovered && (rows.some(connected) || first<last))) return null;
    const added=refuels(rows).reduce((sum,r)=>sum+r.after-r.before,0);
    const points=first-last+added;
    if (points<0 || (!points && rows.some(r=>r.engineRunning===true))) return null;
    return {points,steps};
  }

  function evidence(rows, complete) {
    if (refuels(rows).length) return 'Possible refuel';
    if (rows.some(r=>r.engineRunning===true)) return 'Engine reported on';
    const levels = rows.map(fuel).filter(number);
    if (new Set(levels).size>1) return 'Fuel changed';
    if (complete && rows.length>1 && levels.length===rows.length && rows.every((r,i)=>{
      if (r.charge!=='unplugged' || km(r)==null) return false;
      if (!i) return true;
      const a = rows[i-1], dt = r.driveReportedAt-a.driveReportedAt;
      return dt>0 && dt<=600 && r.t-a.t<=600 && km(r)>=km(a) &&
        (km(r)>km(a) || r.percent<=a.percent);
    })) return 'Likely EV';
    return 'Fuel uncertain';
  }
  function visits(rows, modes={}) {
    const all = [];
    let prev, active, high = 0;
    function record(v) {
      v.points = Math.max(0,(v.initial-v.final)*(v.kind==='drive'?1:-1));
      v.mode = modes[v.id] || 'auto';
      v.ev = v.kind==='drive' && (v.mode==='ev' || (v.mode==='auto' && v.fuel==='Likely EV'));
      all.push(v);
    }
    function finish(partial) {
      if (!active) return;
      const {kind,group,parked,stationary} = active;
      active = null;
      const first = group[0], last = group[group.length-1], drive = kind==='drive';
      const moved = km(parked)!=null && km(first)>km(parked);
      const start = km(parked) ?? km(first);
      const distance = drive && (moved || group.length>1) && start!=null && km(last)!=null && km(last)>=start ? km(last)-start : null;
      const initial = parked && (drive ? moved && first.percent<parked.percent : charging(first) && first.percent>parked.percent) ? parked.percent : first.percent;
      const final = last.percent;
      if (!drive && !group.some(charging) && final<=initial) return;
      const steps = [];
      for (const [i,r] of group.entries()) {
        const before = group[i-1];
        const delta = ((before?.percent ?? initial)-r.percent)*(drive?1:-1);
        if (delta>0) steps.push({from:before?.t ?? first.t,to:r.t,delta});
      }
      const samples = parked && (moved || first.t-parked.t<=600) ? [parked,...group] : group;
      record({kind,id:'s'+first.t,from:first.t,to:last.t,initial,final,distance,steps,
        measured:group.length>1 || initial!==first.percent,partial:partial || (!parked && !stationary),
        gauge:drive ? gaugeUse(samples,first.t) : null,
        fuel:drive ? evidence(samples,!partial && (moved||stationary) && distance>0 && initial>final) : null});
    }
    for (const r of rows) {
      const a = prev, priorHigh = high;
      high = Math.max(high,km(r)??0);
      if (!number(r.percent) || r.percent<0 || r.percent>100 ||
        !(connected(r) || (r.charge==='unplugged' && typeof r.power==='boolean'))) {
        finish(true); prev = null; continue;
      }
      if (a) {
        const elapsed = r.t-a.t;
        const covered = !connected(a) && !connected(r) &&
          ((a.power && elapsed<=3600) || (!a.power && r.power && elapsed<=1200));
        const gap = !covered && km(a)===priorHigh && km(r)>km(a) && !charging(a) && !charging(r);
        if (gap || (active && elapsed>3600)) {
          finish(true);
          prev = null;
          if (gap) record({kind:'drive',id:['g',a.t,r.t,km(a),km(r)].join('/'),gap:true,from:a.t,to:r.t,
            distance:km(r)-km(a),initial:a.percent,final:r.percent,measured:a.percent>r.percent,
            gauge:gaugeUse([a,r],a.t,true),
            fuel:evidence([a,r],a.percent>r.percent && !connected(a) && !connected(r))});
        }
      }
      const kind = connected(r) ? 'charge' : r.power ? 'drive' : null;
      if (active && active.kind!==kind) {
        if (!kind) active.group.push(r);
        finish(!!kind);
      }
      if (kind) {
        const idle = prev && !prev.power && !connected(prev);
        active ||= {kind,group:[],parked:idle && r.t-prev.t<=1200 ? prev:null,
          stationary:kind==='drive' && idle && km(prev)!=null && km(prev)===km(r)};
        active.group.push(r);
      }
      prev = r;
    }
    finish(true);
    return all.reverse();
  }
  // A gap belongs to its arrival day. Split ordinary visits across midnight
  // by time spent in each measured change, preserving the net energy.
  function period(v,start,end,capacity,petrol=false) {
    if (v.gap || v.from===v.to) {
      if (v.to<start || v.to>=end) return undefined;
    } else if (v.to<=start || v.from>=end) return undefined;
    if (petrol) {
      if (v.kind!=='drive') return null;
      if (v.mode==='ev') return 0;
      if (!v.gauge || (v.mode==='fuel' && !v.gauge.points)) return null;
    } else if (!v.measured) return null;
    const {points,steps}=petrol?v.gauge:v;
    let fraction = 1;
    if (!v.gap && points>0 && (v.from<start || v.to>end)) {
      let part=0,total=0;
      for (const {from,to,delta} of steps) {
        total += delta;
        part += delta*(from===to ? Number(from>=start && from<end) :
          Math.max(0,Math.min(to,end)-Math.max(from,start))/(to-from));
      }
      fraction = total ? part/total : 0;
    }
    return points*capacity*fraction/100;
  }
  function recentEvents(events) {
    const unique = new Map();
    for (const event of events) {
      const {t,id,title,body,urgent}=event;
      unique.set(JSON.stringify([t,id,title,body,!!urgent]),event);
    }
    return [...unique.values()].sort((a,b)=>b.t-a.t);
  }

  function batteryOnly(state, log) {
    if (log.powertrain==='batteryOnly') return true;
    if (log.powertrain==='rangeExtender') return false;
    return state?.capabilities?.fuel===false && !!state.battery &&
      state.fuel?.percent==null && state.fuel?.rangeKm==null &&
      !log.rows.some(row=>row.fuelPercent!=null || row.engineRunning===true);
  }

  function showsChargeFlow(state, now) {
    const b=state?.battery;
    if (state?.session!=='ok' || !b || !number(b.percent) || b.percent<=0 || b.percent>=100 || b.plugged===false ||
        !number(state.updatedAt) || state.updatedAt>now || now-state.updatedAt>1800) return false;
    if (['scheduled','unplugged','plugged'].includes(b.chargeState)) return false;
    return b.charging ?? ['charging_ac','charging_dc'].includes(b.chargeState);
  }

  return {batteryOnly,showsChargeFlow,recentEvents,merge,visits,refuels,period};
})();
if (typeof module !== 'undefined') module.exports = energyLog;

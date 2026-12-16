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
      const first = group[0], last = group.at(-1), drive = kind==='drive';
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
  function period(v,start,end,capacity) {
    if (v.gap || v.from===v.to) {
      if (v.to<start || v.to>=end) return undefined;
    } else if (v.to<=start || v.from>=end) return undefined;
    if (!v.measured) return null;
    let fraction = 1;
    if (!v.gap && v.points>0 && (v.from<start || v.to>end)) {
      let part=0,total=0;
      for (const {from,to,delta} of v.steps) {
        total += delta;
        part += delta*(from===to ? Number(from>=start && from<end) :
          Math.max(0,Math.min(to,end)-Math.max(from,start))/(to-from));
      }
      fraction = total ? part/total : 0;
    }
    return v.points*capacity*fraction/100;
  }
  return {merge,visits,refuels,period};
})();
if (typeof module !== 'undefined') module.exports = energyLog;

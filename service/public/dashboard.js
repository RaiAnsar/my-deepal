'use strict';
const dashboard = (() => {
  let tab='Car',filter='drives',week=false,offset=0,epoch=0,scope,log,scopeError;
  const key = 'mydeepal.energy.v1';
  const make = (tag,label) => {
    const el = document.createElement(tag);
    if (label!=null) el.textContent = label;
    return el;
  };
  const time = t=>new Date(t*1000).toLocaleString(undefined,{weekday:'short',hour:'numeric',minute:'2-digit'});
  const round = v=>v.toLocaleString(undefined,{maximumFractionDigits:2});
  let batteryOnly=false, flowExpiry, lastReport;
  function pauseFlow() {
    lastReport=undefined;
    chargeFlow();
  }
  function chargeFlow() {
    clearTimeout(flowExpiry);
    const now=Date.now()/1000;
    const active=!document.hidden && tab==='Car' && energyLog.showsChargeFlow(lastReport,now);
    byId('batteryBar').classList.toggle('flowing',active);
    if (active) flowExpiry=setTimeout(chargeFlow,Math.ceil((lastReport.updatedAt+1801-now)*1000));
  }

  function packCapacity() {
    if (batteryOnly && !log.capacityConfirmed && log.capacity===28 && log.price==null) return null;
    return log.capacity;
  }

  function vehicleDisplay(state) {
    batteryOnly=energyLog.batteryOnly(state,log);
    byId('powertrain').value=log.powertrain || 'automatic';
    if (batteryOnly && filter==='ev') filter='drives';
    const f=state.fuel||{},b=state.battery||{};
    const hasFuel=!batteryOnly && (valid(f.percent)||valid(f.rangeKm));
    const total=hasFuel && valid(f.rangeKm) && valid(b.rangeKm);
    text('rangeLabel',total?'Total range':'Electric range');
    text('range',metric(total?b.rangeKm+f.rangeKm:b.rangeKm,''));
    show('fuelTank',hasFuel);
    byId('gauges').classList.toggle('single',!hasFuel);
    for (const id of ['ev','evHelp','petrolHelp','fuelRates']) show(id,!batteryOnly);
    for (const id of ['tankSize','petrolRate']) byId(id).disabled=batteryOnly;
  }

  function reset() {
    pauseFlow();
    batteryOnly=false;
    epoch++;
    historyStarted=0;
    scope=undefined; log=null; scopeError=false;
    tab='Car'; controlPage='vehicle'; filter='drives'; week=false; offset=0;
    show('pricing',false); show('pressure',false);
    byId('visits').replaceChildren(); byId('events').replaceChildren();
    byId('pricing').reset();
  }
  let previousView;
  function showLocal() {
    previousView=null;
    try { previousView=JSON.parse(localStorage.getItem(key))?.grantView; } catch {}
    show('clearLocal',hosted && !token && !!previousView);
  }
  function clearLocal() {
    try {
      if (!previousView || JSON.parse(localStorage.getItem(key))?.grantView!==previousView) {
        message('Sign-in changed. Reload to continue.',true);
        return;
      }
      localStorage.removeItem(key);
      showLocal();
      message('Local energy data deleted.');
    }
    catch { message('Could not delete local data. Check device storage permissions.',true); }
  }
  function forget() {
    try { if (JSON.parse(localStorage.getItem(key))?.grantView===binding) localStorage.removeItem(key); }
    catch { /* Storage may be unavailable. */ }
    reset();
  }
  function save() {
    if (!binding || !hosted || sample || scope!==binding) return;
    try {
      const old=JSON.parse(localStorage.getItem(key));
      if (old?.grantView!==binding) throw Error();
      localStorage.setItem(key,JSON.stringify({...old,log}));
    } catch { scopeError=true; }
    if (scopeError) text('historyStatus','Device storage unavailable. Changes may only last until you close the app.');
  }
  function open(state) {
    const id=sample?'sample':binding || 'private';
    if (scope===id) return;
    reset(); scope=id;
    const region=state.region.country;
    log={rows:[],modes:{},capacity:28,price:sample?50:null,currency:region==='CO'?'COP':region==='PK'?'PKR':''};
    if (sample || !binding || !hosted) return;
    try {
      const old=JSON.parse(localStorage.getItem(key));
      // Only a server-verified owner + vehicle hash can restore after rotation.
      // A grant view is a write guard for stale tabs, never an account identity.
      const car=state.localScope;
      if (typeof car!=='string' || !/^[a-f0-9]{64}$/.test(car)) throw Error();
      if (old?.car===car || (old && old.car===undefined && old.scope===binding)) {
        if (!Array.isArray(old.log?.rows) || !old.log.modes) throw Error();
        log=old.log;
      }
      if (old?.car!==car || old?.grantView!==binding)
        localStorage.setItem(key,JSON.stringify({car,grantView:binding,log}));
    } catch { scopeError=true; }
  }
  let controlPage='vehicle';
  function chooseTheme(value) {
    const theme=['milky','studio'].includes(value)?value:'compact';
    document.documentElement.dataset.theme=theme;
    byId('theme').value=theme;
    if (theme==='studio') byId('raiseTarget').after(byId('heat'));
    else byId('temp').parentElement.before(byId('heat'));
    show('tabControls',theme==='studio');
    text('tabDiagnostics',theme==='studio'?'Health':'Diagnostics');
    text('tabCar',theme==='studio'?'Home':'Car');
    if (current && !byId('car').hidden) {
      seats(current.capabilities || {});
      changeTab(tab);
    }
  }
  function changeTab(next) {
    const studio=byId('theme').value==='studio';
    tab=next==='Controls' && !studio?'Car':next;
    chargeFlow();
    const controls=tab==='Controls';
    text('studioModel',current.vehicle?.name || 'My car');
    show('studioModel',studio && tab!=='Car');
    show('healthPressure',studio && !!current.tires);
    for (const name of ['Car','Controls','Energy','Diagnostics']) {
      byId('tab'+name).setAttribute('aria-pressed',String(name===tab));
    }
    show('overview',tab==='Car' || controls);
    show('energy',tab==='Energy');
    show('diagnostics',tab==='Diagnostics');
    show('controlPages',controls);
    show('controlArea',!studio || controls);
    document.querySelector('#overview .hero').hidden=controls;
    show('alerts',!controls);
    const pages=['vehicle','climate','seats'];
    const available=page=>page==='vehicle' || !byId(page).hidden;
    if (!available(controlPage)) controlPage='vehicle';
    for (const page of pages) {
      show(page+'Page',available(page));
      byId(page+'Page').setAttribute('aria-pressed',String(page===controlPage));
    }
    byId('controlArea').dataset.page=controls?controlPage:'all';
    text('name',tab==='Car'?current.vehicle?.name || 'My car':byId('tab'+tab).textContent);
    if (tab==='Energy' && log) draw();
  }
  function init() {
    document.addEventListener('visibilitychange',chargeFlow);
    document.addEventListener('visibilitychange',refreshHistory);
    // Discard the open view when another tab signs out or changes grant.
    window.addEventListener('storage',event=>{
      if (sample || !hosted || (event.key!==key && event.key!==null)) return;
      if (!binding) {
        previousView=null;
        show('clearLocal',false);
        return;
      }
      try { if (JSON.parse(event.newValue)?.grantView===binding) return; } catch {}
      location.reload();
    });
    document.documentElement.classList.toggle("android",navigator.userAgent.includes("MyDeepalAndroid/"));
    const build=/MyDeepalAndroid\/(\d+)\b/.exec(navigator.userAgent);
    show('appUpdateLink',!!build && Number(build[1])>=5);
    if (build) byId('appUpdateLink').prepend(make('small','Android beta '+build[1]+' · '));
    show('appIconLink', navigator.userAgent.includes('MyDeepalIcons/1'));
    for (const part of ['windowsRB0','RB0','windowsRF0','RF0','trunk0','car1','hood0','windowsLB0','LB0','windowsLF0','LF0']) {
      for (const vehicle of document.querySelectorAll('.vehicle')) {
        const img=make('img'); img.src='/s05/'+part+'.png'; img.alt='';
        vehicle.append(img);
      }
    }
    let savedTheme;
    try { savedTheme=localStorage.getItem('mydeepal.theme'); } catch {}
    chooseTheme(savedTheme);
    byId('theme').onchange=event=>{
      chooseTheme(event.target.value);
      try { localStorage.setItem('mydeepal.theme',event.target.value); } catch {}
    };
    for (const page of ['vehicle','climate','seats']) byId(page+'Page').onclick=()=>{
      controlPage=page;
      changeTab('Controls');
    };
    for (const name of ['Car','Controls','Energy','Diagnostics']) byId('tab'+name).onclick=()=>{
      changeTab(name);
      if (name==='Energy') refreshHistory();
      message(); window.scrollTo(0,0);
    };
    for (const id of ['drives','ev','charges']) byId(id).onclick=()=>{ filter=id; draw(); };
    for (const id of ['day','week']) byId(id).onclick=()=>{week=id==='week'; offset=0; draw();};
    byId('previous').onclick=()=>{offset--;draw();};
    byId('next').onclick=()=>{offset=Math.min(0,offset+1);draw();};
    byId('powertrain').onchange=event=>{
      if (!log || !current) return;
      log.powertrain=event.target.value;
      vehicleDisplay(current);
      show('pricing',false);
      save();
      draw();
    };
    byId('editRate').onclick=()=>{
      byId('price').value=log.price??'';
      byId('capacity').value=packCapacity()??'';
      byId('tankSize').value=log.tankSize??'';
      byId('petrolRate').value=log.petrolRate??'';
      byId('currency').value=log.currency;
      show('pricing',byId('pricing').hidden);
    };
    byId('pricing').onsubmit=event=>{
      event.preventDefault();
      const number=id=>{
        const value=byId(id).value.trim().replace(',','.');
        return /^\d{1,9}(\.\d{1,6})?$/.test(value)?Number(value):NaN;
      };
      const price=byId('price').value.trim()?number('price'):null;
      const capacity=number('capacity'),currency=byId('currency').value.trim().toUpperCase();
      const tankSize=batteryOnly ? log.tankSize??null : byId('tankSize').value.trim()?number('tankSize'):null;
      const petrolRate=batteryOnly ? log.petrolRate??null : byId('petrolRate').value.trim()?number('petrolRate'):null;
      if (!(capacity>0 && capacity<=1000) || (tankSize!==null && !(tankSize>0 && tankSize<=1000))
          || [price,petrolRate].some(p=>p!==null && (!valid(p) || !/^[A-Z]{3}$/.test(currency))))
        return message('Check capacities, rates and three-letter currency (such as PKR).',true);
      Object.assign(log,{price,capacity,capacityConfirmed:true,currency,tankSize,petrolRate});
      message(); save(); show('pricing',false); draw();
    };
    byId('tires').onclick=()=>show('pressure',byId('pressure').hidden);
    const target=byId('temp');
    function targetChanged() {
      text('on',(current.climate?.on?'Apply ':'Start ')+target.value+'°');
      message();
    }
    target.onchange=targetChanged;
    for (const [id,step] of [['lowerTarget',-1],['raiseTarget',1]]) {
      byId(id).onclick=()=>{
        const index=target.selectedIndex+step;
        if (index<0 || index>=target.options.length) return;
        target.selectedIndex=index;
        target.dispatchEvent(new Event('input',{bubbles:true}));
        targetChanged();
      };
    }
    for (const [id,value] of [['heat',28],['cool',20]]) byId(id).onclick=()=>{
      target.value=value;
      target.dispatchEvent(new Event('input',{bubbles:true}));
      targetChanged();
    };
    for (const [type,label] of [['flash','Flash lights'],['horn','Sound horn'],['find','Flash lights and sound horn']])
      byId(type).onclick=()=>ask(label+'?',{type});
  }
  function seats(caps) {
    const container=byId('seats');
    container.replaceChildren(make('h3','Seats'));
    for (const person of ['driver','passenger']) {
      const row=make('div'); row.className='row';
      const label=person==='driver'?'Driver':'Passenger';
      row.classList.add('seat');
      row.append(make('b',label));
      for (const [type,name] of [['seatHeat','Heat'],['seatVent','Vent']]) {
        if (!caps[type]?.[person]) continue;
        const confirmLevel=level=>ask(label+' seat · '+name+' '+(level||'off')+'?',{type,[person]:level});
        if (byId('theme').value==='studio') {
          const group=make('div');
          group.setAttribute('role','group');
          group.setAttribute('aria-label',label+' '+name);
          group.append(make('small',type==='seatHeat'?'Heating':'Ventilation'));
          for (let level=0;level<=3;level++) {
            const button=make('button',level || 'Off');
            button.onclick=()=>confirmLevel(level);
            group.append(button);
          }
          row.append(group);
          continue;
        }
        const select=make('select');
        select.setAttribute('aria-label',label+' '+name);
        select.add(new Option(name,''));
        for (let i=0;i<4;i++) select.add(new Option(i?name+' '+i:'Off',i));
        select.onchange=()=>{
          if (!select.value) return;
          const level=Number(select.value);select.value='';
          confirmLevel(level);
        };
        row.append(select);
      }
      if (row.children.length>1) container.append(row);
    }
    if (caps.steeringHeat) {
      const row=make('div');row.className='row';row.append(make('b','Steering heat'));
      for (const on of [true,false]) {
        const button=make('button',on?'On':'Off');
        button.onclick=()=>ask('Turn steering heat '+(on?'on':'off')+'?',{type:'steeringHeat',on});
        row.append(button);
      }
      container.append(row);
    }
    show('seats',container.children.length>1);
  }
  function vehicleControls(state) {
    const row=byId('protected'),setup=byId('controlSetup');
    row.replaceChildren();
    setup.removeAttribute('href');
    row.hidden=setup.hidden=true;
    if (!hosted || sample || !/MyDeepalAndroid\/([4-9]|[1-9]\d+)\b/.test(navigator.userAgent) ||
        !/^[a-f0-9]{64}$/.test(binding) || !state.secureControls) return;
    const link=action=>'/controls/'+action+'#'+binding;
    function button(action,label) {
      const anchor=make('a',label);
      anchor.href=link(action);
      return anchor;
    }
    function tile(title,reported,whenTrue,whenFalse) {
      if (typeof reported==='boolean') {
        row.append(button(...(reported?whenTrue:whenFalse)));
      } else {
        const choices=make('div');
        choices.append(make('small',title+' · Unknown'),button(...whenTrue),button(...whenFalse));
        row.append(choices);
      }
    }
    const caps=state.secureControls;
    if (caps.lock) tile('Doors',state.locked,['unlock','Unlock'],['lock','Lock']);
    if (caps.windows) {
      const w=state.openings?.windows,levels=[w?.frontLeft,w?.frontRight,w?.rearLeft,w?.rearRight];
      const open=levels.includes(true)?true:levels.every(v=>v===false)?false:null;
      tile('Windows',open,['closeWindows','Close windows'],['openWindows','Open windows']);
    }
    if (caps.trunk) tile('Trunk',state.openings?.trunk,['closeTrunk','Close trunk'],['openTrunk','Open trunk']);
    row.hidden=!row.children.length;
    if (caps.lock || caps.windows || caps.trunk) {
      setup.href=link('setup');
      setup.hidden=false;
    }
  }
  function update(state) {
    open(state);
    lastReport=state;
    const seq=++epoch;
    const caps=state.capabilities||{},b=state.battery||{},f=state.fuel||{};
    vehicleDisplay(state);
    text('fuelLevel',metric(f.percent,'%'));show('fuelBar',valid(f.percent));byId('fuelBar').value=f.percent||0;
    for (const id of ['flash','horn','find']) show(id,!!caps.flashHorn);
    byId('wheels').replaceChildren();
    byId('healthWheels').replaceChildren();
    for (const [pos,label] of [['frontLeft','Front left'],['frontRight','Front right'],['rearLeft','Rear left'],['rearRight','Rear right']]) {
      const tire=state.tires?.[pos],psi=valid(tire?.bar)?Math.round(tire.bar*14.5038):'—';
      byId('wheels').append(make('span',label+' · '+psi+(tire?.alarm?' ⚠':'')));
      const reading=make('div');
      reading.append(make('small',label),make('b',psi+(tire?.alarm?' ⚠':'')));
      byId('healthWheels').append(reading);
    }
    seats(caps);
    text('pack',metric(b.percent,'%')+' · '+metric(b.rangeKm,' km electric'));
    text('packInfo',[states[b.chargeState],valid(b.currentA)?metric(b.currentA,' A'):null,
      valid(b.minutesToFull)?metric(b.minutesToFull,' min to full'):null].filter(Boolean).join(' · '));
    const hasLevel=valid(b.percent) && b.percent>=0 && b.percent<=100;
    show('studioBattery',hasLevel);
    if (hasLevel) {
      text('studioPercent',metric(b.percent,'%'));
      byId('studioGauge').value=b.percent;
      text('studioCharge',states[b.chargeState] || 'Charge state unknown');
      text('studioRange',valid(b.rangeKm)?metric(b.rangeKm,' km electric'):'');
    }
    const native=navigator.userAgent.includes('MyDeepalAndroid/');
    vehicleControls(state);
    show('scan',native && !sample);
    show("background",native && !sample);
    if (native) text('diagnosticHelp',sample?'Exit preview and sign in to connect a Bluetooth LE adapter.':
      'Park first. Check the 12 V supply, engine, fault codes and available drive battery readings with an OBD adapter.');
    changeTab(tab);
    loadHistory(state,seq);
    const now=Math.floor(Date.now()/1000);
    Promise.resolve(sample?[{t:now-60,title:'Charging started',body:'AC · 71%'}]:request('events')).then(events=>{
      if (seq!==epoch) return;
      const panel=byId('events');panel.replaceChildren();
      if (!events.length) panel.append(make('p','No recent alerts.'));
      for (const ev of energyLog.recentEvents(events)) {
        const item=make('details');
        item.append(make('summary',ev.title+' · '+time(ev.t)),make('p',ev.body));
        panel.append(item);
      }
    }).catch(()=>{if(seq===epoch)text('events','Could not load alerts.');});
  }
  // The history endpoint reads saved reports only. Never ask the car to wake
  // on a tab switch. A newer render or account change invalidates this read.
  let historyStarted=0;
  function refreshHistory() {
    if (sample || !log || !current || !token || busy || document.hidden ||
        tab!=='Energy' || Date.now()-historyStarted<30000) return;
    loadHistory(current,epoch);
  }
  function loadHistory(state,seq) {
    const started=historyStarted=Date.now();
    text('historyStatus','Updating history…');
    const now=Math.floor(Date.now()/1000);
    const demo=[{t:now-1400,percent:80,power:false,charge:'unplugged',odometerKm:4431.6},
      {t:now-1100,percent:78,power:true,charge:'unplugged',odometerKm:4434},
      {t:now-600,percent:70,power:false,charge:'unplugged',odometerKm:4444},
      {t:now-60,percent:71,power:false,charge:'charging_ac',odometerKm:4444}].map(r=>({...r,fuelPercent:51,driveReportedAt:r.t}));
    Promise.resolve(sample?demo:request('history')).then(rows=>{
      if (seq!==epoch || historyStarted!==started) return;
      log.rows=energyLog.merge(log.rows,rows,now);
      const ids=new Set(energyLog.visits(log.rows).map(v=>v.id));
      for (const id of Object.keys(log.modes)) if (!ids.has(id)) delete log.modes[id];
      text('historyStatus',sample?'Sample readings · Changes stay in this preview.':'');
      vehicleDisplay(state);
      save();draw();
    }).catch(()=>{ if(seq===epoch && started===historyStarted) text('historyStatus','History unavailable. Showing only saved readings.'); });
  }
  function draw() {
    if (!log) return;
    if (batteryOnly && filter==='ev') filter='drives';
    const start=new Date();start.setHours(0,0,0,0);
    start.setDate(start.getDate()+(week?offset*7-(start.getDay()+6)%7:offset));
    const boundary=n=>{const d=new Date(start);d.setDate(d.getDate()+n);return +d/1000;};
    const from=boundary(0),to=boundary(week?7:1),label=start.toLocaleDateString(undefined,{month:'short',day:'numeric'});
    text('dates',offset===0?(week?'This week':'Today'):(week?'From ':'')+label);
    byId('next').hidden=offset===0;
    for (const id of ['day','week','ev','drives','charges'])
      byId(id).setAttribute('aria-pressed',String(id===filter || id===(week?'week':'day')));
    const charging=filter==='charges';
    show('chargeControls',charging);
    const all=energyLog.visits(log.rows,log.modes).filter(v=>charging?v.kind==='charge':v.kind==='drive' && (filter!=='ev'||v.ev));
    const capacity=packCapacity();
    const unit=capacity==null?'%':' kWh';
    const records=all.map(v=>({v,kwh:energyLog.period(v,from,to,capacity??100),
      petrol:energyLog.period(v,from,to,100,true)})).filter(r=>r.kwh!==undefined);
    show('evSummary',filter==='ev');
    if (filter==='ev') {
      const likely=records.filter(r=>r.v.mode==='auto').length;
      text('evSummary',(records.length-likely)+' confirmed · '+likely+' likely. Totals include both.');
    }
    const cost=kwh=>capacity==null || kwh==null || log.price==null?'—':log.currency+' '+round(log.price*kwh);
    const measured=records.filter(r=>valid(r.kwh)),sum=measured.length?measured.reduce((s,r)=>s+r.kwh,0):null;
    text('measure',(charging?'Battery added':'Battery used')+(records.length!==measured.length?' · partial':''));
    text('kwh',sum==null?'—':round(sum)+unit);text('cost',cost(sum));
    text('rate',capacity==null?'Set usable battery capacity':capacity+' kWh · '+(log.price==null?'Set your tariff':cost(1)+' / kWh'));
    const litres=points=>points===0?0:points==null || !log.tankSize?null:points*log.tankSize/100;
    const volume=points=>litres(points)==null?points==null?'Unknown':round(points)+'% of tank':round(litres(points))+' L';
    const money=value=>value==null?'—':log.currency+' '+round(value);
    const petrolCost=points=>points===0?0:litres(points)==null || log.petrolRate==null?null:litres(points)*log.petrolRate;
    const known=records.filter(r=>valid(r.petrol));
    const points=known.length?known.reduce((s,r)=>s+r.petrol,0):null;
    const partial=known.length<records.length || measured.length<records.length || records.some(r=>r.v.partial);
    const petrolTotal=petrolCost(points);
    show('petrolPanel',!charging && !batteryOnly);
    show('combined',!charging && !batteryOnly);
    text('litres',volume(points));
    text('petrolCost',money(petrolTotal));
    text('totalCost',money(partial || petrolTotal==null || sum==null || log.price==null?null:sum*log.price+petrolTotal));
    const notes=[];
    if (!charging && !batteryOnly && records.length) {
      if (partial) notes.push('Partial readings. Each estimate includes only measured changes.');
      if (points>0 && (!log.tankSize || log.petrolRate==null)) notes.push('Set tank size and petrol price for fuel costs.');
      if (points===0 && !partial) notes.push('A steady gauge can miss small amounts of petrol.');
    }
    text('coverage',notes.join(' '));
    show('coverage',!!notes.length);
    show('chart',week && measured.length>0);
    if (week) {
      const chart=byId('chart');chart.replaceChildren();
      const daily=Array.from({length:7},(_,i)=>records.reduce((s,r)=>s+(energyLog.period(r.v,boundary(i),boundary(i+1),capacity??100)||0),0));
      daily.forEach((value,i)=>{
        const col=make('div'),bar=make('progress');
        bar.max=Math.max(1,...daily);bar.value=value;
        bar.setAttribute('aria-label',round(value)+unit);
        col.append(make('small',new Date(boundary(i)*1000).toLocaleDateString(undefined,{weekday:'short'})),bar,make('small',value?round(value):'—'));chart.append(col);
      });
    }
    const odo=log.rows.filter(r=>r.t>=from && r.t<to && valid(r.odometerKm) && r.odometerKm>=0);
    show('mileage',filter==='drives' && !!odo.length);
    if (odo.length) {
      const a=odo[0].odometerKm,b=odo[odo.length-1].odometerKm;
      byId('mileage').replaceChildren(make('h3','Odometer · '+(odo.length>1 && b>=a?round(b-a)+' km':'One reading')),
        make('small',odo.length===1?round(a)+' km · '+time(odo[0].t):round(a)+' → '+round(b)+' km · since '+time(odo[0].t)));
    }
    const list=byId('visits');list.replaceChildren();
    if (!records.length) {
      let reason='No sessions recorded for this period.';
      if (filter==='ev') reason='No likely or confirmed EV drives. Check Drives to mark a trip.';
      else if (!charging && odo.length===1) {
        reason='Waiting for another reading. After your next drive, check here for distance and energy estimates.';
      }
      list.append(make('p',reason));
    }
    for (const {v,kwh,petrol} of records) {
      const card=make('details'),summary=make('summary'),row=make('div'); row.className='row';
      const mode=batteryOnly||charging?null:v.mode==='ev'?'EV only':v.mode==='fuel'?'Fuel used':v.fuel;
      row.append(make('b',(v.gap?'Recovered · ':'')+time(v.gap?v.to:v.from)),make('b',kwh==null?'Unknown':round(kwh)+unit));
      const split=!v.gap && (v.from<from || v.to>to);
      summary.append(row,make('small',[split?'Spans periods':valid(v.distance)?round(v.distance)+' km':null,mode,v.partial?'Partial':null,charging||batteryOnly?cost(kwh):volume(petrol)].filter(Boolean).join(' · ')));
      card.append(summary,make('p',v.initial+'% → '+v.final+'% · '+time(v.from)+' – '+time(v.to)));
      if (!charging && !batteryOnly) card.append(make('p','Electricity · '+cost(kwh)+' / Petrol · '+money(petrolCost(petrol))));
      if (split && valid(v.distance)) card.append(make('p','Whole trip · '+round(v.distance)+' km. Energy and cost above cover this period only.'));
      if (!charging && !batteryOnly) {
        const group=make('div');group.className='seg';
        for (const [id,title] of [['auto','Auto'],['ev','EV only'],['fuel','Fuel used']]) {
          const button=make('button',title);
          button.setAttribute('aria-pressed',String(id===v.mode));
          button.onclick=()=>{log.modes[v.id]=id;save();draw();};
          group.append(button);
        }
        card.append(make('p','Evidence · '+v.fuel),group);
      }
      list.append(card);
    }
    if (!batteryOnly && filter==='drives') for (const stop of energyLog.refuels(log.rows).reverse()) {
      if (stop.t>=from && stop.t<to) list.append(make('p','Possible refuel · '+time(stop.t)+' · '+stop.before+'% → '+stop.after+'%'));
    }
  }
  return {init,update,pauseFlow,reset,forget,showLocal,clearLocal};
})();

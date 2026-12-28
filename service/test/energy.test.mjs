import test from 'node:test';
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
const log = createRequire(import.meta.url)('../public/energy.js');
const row = (t,odometerKm,percent,power=false,fuelPercent=66,charge='unplugged') =>
  ({t,odometerKm,percent,power,charge,fuelPercent,driveReportedAt:t});
test('missed 30.5 km journey is estimated once, owner can mark EV, charging is separate',()=>{
  const a=row(100,1133.7,77), b=row(60000,1164.2,50,false,66,'scheduled');
  const readings=log.merge([a,b],[row(60600,1164.2,70,false,66,'charging_ac'),b],61000);
  const [charge,v]=log.visits(readings);
  assert.equal(v.distance,30.5);
  assert.equal(v.ev,false);
  assert.equal(log.period(v,0,60000,28),undefined);
  assert.equal(log.period(v,60000,61000,28)*50,378);
  assert.equal(log.period(charge,60000,61000,28),5.6);
  assert.equal(log.visits(readings,{[v.id]:'ev'})[1].ev,true);
  assert.equal(log.visits([a,{...b,percent:81}])[0].measured,false);
  assert.equal(log.visits([a,{...b,charge:'charging_ac'}]).some(r=>r.gap),false);
});
test('only fresh and steady evidence supports likely EV, manual fuel overrides it',()=>{
  const a=row(100,30,80), b=row(200,31,78,true), c=row(300,33,74);
  const [v]=log.visits([a,b,c]);
  assert.ok(v.ev);
  assert.equal(log.visits([a,b,c],{[v.id]:'fuel'})[0].ev,false);
  for (const patch of [{fuelPercent:64},{driveReportedAt:5},{engineRunning:true},{fuelPercent:null},{driveReportedAt:100}])
    assert.equal(log.visits([a,{...b,...patch},c])[0].ev,false);
  assert.equal(log.visits([a,b,{...c,t:1600,driveReportedAt:1600}])[0].ev,false);
  assert.ok(Math.abs(log.period(v,0,250,28)+log.period(v,250,500,28)-log.period(v,0,500,28))<1e-9);
});
test('fuel rises at one stop combine, old reports and rollbacks do not create energy',()=>{
  const rows = [row(100,20,70),row(150,20,70,false,69),row(200,20,70,false,74),row(250,20,70,false,78)];
  assert.deepEqual(log.refuels(rows),[{t:200,before:66,after:78}]);
  assert.deepEqual(log.visits([...rows,row(300,18,68),row(400,20,65)]),[]);
  assert.equal(log.merge(rows,[],181*86400).length,0);
  assert.equal(log.period(log.visits([row(10,2,90,true)])[0],0,100,28),null);
});

test('mixed drives split petrol and battery separately and exclude refills from consumption',()=>{
  const rows=[row(100,10,80,false,34),row(200,21,75,true,14),row(300,21,75,true,67),row(400,40,73,false,57)];
  const [v]=log.visits(rows);
  assert.equal(log.period(v,0,500,28),1.96);
  assert.equal(log.period(v,0,500,40,true),12);
  assert.equal(log.period(v,0,300,40,true),8);
  assert.equal(log.period(v,300,500,40,true),4);
  // The refill may first be observed after the vehicle moves.
  const [moving]=log.visits(rows.map((r,i)=>i===2?{...r,odometerKm:24}:r));
  assert.equal(log.period(moving,0,500,40,true),12);
  const [rise]=log.visits([rows[0],row(200,21,75,true,36),row(300,30,73,false,36)]);
  assert.equal(log.period(rise,0,500,40,true),null);
  const [manual]=log.visits(rows,{[v.id]:'ev'});
  assert.equal(log.period(manual,0,500,40,true),0);
  const [stale]=log.visits([...rows.slice(0,3),{...rows[3],driveReportedAt:200}]);
  assert.equal(log.period(stale,0,500,40,true),null);
  const [gap]=log.visits([rows[0],row(9000,80,73,false,67)]);
  assert.equal(log.period(gap,0,9999,40,true),null);
});

test('alerts keep distinct occurrences in newest-first order',()=>{
  const a={id:'fuel',title:'Fuel at 15%',t:100,body:'136 km'};
  const b={...a,t:101}, c={...a,body:'134 km'};
  assert.deepEqual(log.recentEvents([a,b,{...a},c,b]),[b,a,c]);
});

test('electric-only display needs evidence and preserves both owner choices',()=>{
  const state={battery:{percent:55},capabilities:{fuel:false}};
  const history={rows:[]};
  assert.equal(log.batteryOnly(state,history),true);
  assert.equal(log.batteryOnly({battery:state.battery},history),false);
  assert.equal(log.batteryOnly({...state,fuel:{percent:0}},history),false);
  assert.equal(log.batteryOnly(state,{rows:[{engineRunning:true}]}),false);
  assert.equal(log.batteryOnly(state,{rows:[{fuelPercent:0}]}),false);
  assert.equal(log.batteryOnly(state,{rows:[],powertrain:'rangeExtender'}),false);
  assert.equal(log.batteryOnly(state,{rows:[{fuelPercent:50}],powertrain:'batteryOnly'}),true);
});
test('charge flow requires fresh, active charging with a usable gauge',()=>{
  const battery={chargeState:'charging_dc',percent:63};
  const state={session:'ok',updatedAt:2000,battery};
  assert.equal(log.showsChargeFlow(state,2001),true);
  assert.equal(log.showsChargeFlow(state,3801),false);
  assert.equal(log.showsChargeFlow(state,1999),false);
  assert.equal(log.showsChargeFlow({...state,session:'expired'},2001),false);
  for (const change of [{percent:100},{percent:null},{charging:false},{plugged:false},
    {chargeState:'scheduled',charging:true},{chargeState:'plugged'},{chargeState:'unplugged'}]) {
    assert.equal(log.showsChargeFlow({...state,battery:{...battery,...change}},2001),false);
  }
});

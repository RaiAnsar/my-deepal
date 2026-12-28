package com.acefina.mydeepal.community;

import java.util.*;
import org.json.*;

// Keep the observations intact. Classifications and prices can change later.
final class EnergyLog {
    static final class Reading {
        final long t, reported;
        final double km, battery, fuel;
        final boolean charging, dc, connected, driving, engine, valid;
        Reading(JSONObject row) {
            t=row.optLong("t");
            reported=row.optLong("driveReportedAt");
            km=row.optDouble("odometerKm")>=0?row.optDouble("odometerKm"):Double.NaN;
            battery=row.optDouble("percent");
            double level=row.optDouble("fuelPercent");
            fuel=level>=0 && level<=100 && level==Math.floor(level) && reported>t-180 && reported<=t+30
                    ?level:Double.NaN;
            String charge=row.optString("charge");
            dc="charging_dc".equals(charge);
            charging="charging_ac".equals(charge) || dc;
            connected=charging || "plugged".equals(charge) || "scheduled".equals(charge);
            driving=!connected && row.optBoolean("power");
            engine=row.optBoolean("engineRunning");
            valid=battery>=0 && battery<=100 &&
                    (connected || ("unplugged".equals(charge) && row.opt("power") instanceof Boolean));
        }
        boolean idle() { return !driving && !connected; }
    }
    // Older versions stripped the command name, leaving just a timestamp.
    // Retain incomplete vehicle observations as real boundaries.
    static boolean observation(JSONObject row) {
        return row!=null && row.isNull("command") && (row.has("percent") || row.has("charge") ||
                row.has("power") || row.has("odometerKm") || row.has("driveReportedAt") ||
                row.has("fuelPercent") || row.has("engineRunning"));
    }
    static List<Reading> readings(JSONArray rows) {
        List<Reading> result=new ArrayList<>();
        for (int i=0;i<rows.length();i++) {
            JSONObject row=rows.optJSONObject(i);
            if (observation(row)) result.add(new Reading(row));
        }
        return result;
    }
    static final class Refill {
        final long t;
        final double before;
        double after;
        long lastObserved;
        Refill(Reading r,double before) { t=r.t; this.before=before; }
    }
    static List<Refill> refills(List<Reading> rows) {
        List<Refill> stops=new ArrayList<>();
        Reading last=null;
        long start=0;
        double base=0;
        Refill stop=null;
        for (Reading r:rows) {
            if (Double.isNaN(r.fuel) || (last!=null && r.reported<=last.reported)) continue;
            if (last==null || r.fuel<last.fuel || r.km!=last.km || r.reported-start>600) {
                start=0;
                stop=null;
            }
            if (last!=null && r.fuel>last.fuel) {
                if (start==0) { start=r.reported; base=last.fuel; }
                if (r.fuel-base>=5) {
                    if (stop==null) { stop=new Refill(r,base); stops.add(stop); }
                    stop.after=r.fuel;
                }
            }
            if (stop!=null) stop.lastObserved=r.t;
            last=r;
        }
        return stops;
    }

    private static final class Change {
        double points=Double.NaN;
        final List<Step> steps=new ArrayList<>();
        void add(long start,long end,double delta) {
            if (delta>0) steps.add(new Step(start,end,delta));
        }
        double observed(long start,long end) {
            double part=0;
            for (Step step:steps) {
                if (step.start==step.end) {
                    if (step.start>=start && step.start<end) part+=step.delta;
                } else {
                    long seconds=Math.max(0,Math.min(end,step.end)-Math.max(start,step.start));
                    part+=step.delta*seconds/(step.end-step.start);
                }
            }
            return part;
        }
        double share(long start,long end) {
            double total=0;
            for (Step step:steps) total+=step.delta;
            return total>0?points*observed(start,end)/total:0;
        }
    }
    private static final class Step {
        final long start,end;
        final double delta;
        Step(long start,long end,double delta) { this.start=start; this.end=end; this.delta=delta; }
    }

    enum Source {
        AC("AC"), DC("DC"), FAST("Likely DC"), UNKNOWN("Type unknown"), CONFLICT("AC and DC reported");
        final String label;
        Source(String label) { this.label=label; }
        boolean dc() { return this==DC || this==FAST; }
    }
    static final class Visit {
        final String id;
        final long from,to;
        final boolean drive,gap,partial;
        final double initial,end,distance;
        final Change battery=new Change(),gain=new Change(),fuel=new Change();
        private boolean sawAC,sawDC;
        String evidence="";
        Visit(List<Reading> group,Reading parked,boolean stationary,boolean partial,boolean gap) {
            Reading first=group.get(0),last=group.get(group.size()-1);
            this.gap=gap;
            this.partial=!gap && (partial || (parked==null && !stationary));
            drive=gap || first.driving;
            from=first.t;
            to=last.t;
            id=gap?"g/"+from+"/"+to+"/"+decimal(first.km)+"/"+decimal(last.km):"s"+from;
            boolean moved=parked!=null && first.km>parked.km;
            double at=parked!=null && Double.isFinite(parked.km)?parked.km:first.km;
            distance=drive && (moved || group.size()>1) && last.km>=at?last.km-at:Double.NaN;
            boolean useParked=parked!=null && (drive?moved && first.battery<parked.battery:
                    first.charging && first.battery>parked.battery);
            initial=useParked?parked.battery:first.battery;
            end=last.battery;
            if (gap?initial>end:group.size()>1 || useParked)
                battery.points=Math.max(0,(drive?1:-1)*(initial-end));
            Reading previous=first;
            double before=initial;
            for (Reading r:group) {
                sawAC |= r.charging && !r.dc;
                sawDC |= r.dc;
                battery.add(previous.t,r.t,(drive?1:-1)*(before-r.battery));
                if (drive && !gap) gain.add(previous.t,r.t,r.battery-before);
                before=r.battery;
                previous=r;
            }
            if (drive) {
                List<Reading> reports=new ArrayList<>();
                if (parked!=null && (moved || from-parked.t<=600)) reports.add(parked);
                reports.addAll(group);
                gauge(reports,!partial && (gap || moved || stationary) && distance>0 && initial>end);
            }
        }
        Source source(double capacity) {
            if (sawAC && sawDC) return Source.CONFLICT;
            if (sawDC) return Source.DC;
            if (sawAC) return Source.AC;
            // No kW meter in history. Ignore short, rounded gauge changes.
            if (!drive && to-from>=300 && end-initial>=2 && Double.isFinite(capacity)
                    && (end-initial)*capacity*36/(to-from)>10) return Source.FAST;
            return Source.UNKNOWN;
        }
        double observed(long start,long finish,boolean gains) {
            if (!drive || !overlaps(start,finish)) return 0;
            if (gap) return gains?0:Math.max(0,initial-end);
            return (gains?gain:battery).observed(start,finish);
        }
        private static String decimal(double value) {
            return value==(long)value?Long.toString((long)value):Double.toString(value);
        }
        private void gauge(List<Reading> reports,boolean complete) {
            Reading first=reports.get(0),last=reports.get(reports.size()-1),previous=null;
            boolean engine=false,changed=false,connected=false,likely=complete;
            double level=Double.NaN,added=0;
            for (Reading r:reports) {
                engine|=r.engine;
                connected|=r.connected;
                if (r.connected || Double.isNaN(r.km) || Double.isNaN(r.fuel)) likely=false;
                if (Double.isNaN(r.fuel)) continue;
                if (Double.isFinite(level) && level!=r.fuel) changed=true;
                level=r.fuel;
                if (previous!=null) {
                    long elapsed=r.reported-previous.reported;
                    if (elapsed<=0 || elapsed>600 || r.t-previous.t>600 || r.km<previous.km ||
                            (r.km==previous.km && r.battery>previous.battery)) likely=false;
                    if (elapsed<=0) continue;
                    fuel.add(Math.max(from,previous.t),Math.max(from,r.t),previous.fuel-r.fuel);
                }
                previous=r;
            }
            for (Refill stop:refills(reports)) added+=stop.after-stop.before;
            evidence=added>0?"Possible refuel":engine?"Engine reported on":changed?"Fuel changed":
                    likely?"Likely EV":"Fuel uncertain";
            double points=first.fuel-last.fuel+added;
            if (previous==last && reports.size()>1 && !(gap && (connected || first.fuel<last.fuel))
                    && (points>0 || (points==0 && !engine))) fuel.points=points;
        }
        boolean overlaps(long start,long finish) {
            return gap || from==to?to>=start && to<finish:from<finish && to>start;
        }
        double period(long start,long finish,boolean petrol,String mode) {
            if (!overlaps(start,finish)) return Double.NaN;
            if (petrol && "ev".equals(mode)) return 0;
            Change value=petrol?fuel:battery;
            if (petrol && "fuel".equals(mode) && value.points==0) return Double.NaN;
            if (!gap && value.points>0 && (from<start || to>finish)) return value.share(start,finish);
            return value.points;
        }
    }

    private final List<Visit> visits=new ArrayList<>();
    private final List<Reading> group=new ArrayList<>();
    private Reading parked;
    private boolean stationary;
    private void finish(boolean partial) {
        if (group.isEmpty()) return;
        Visit v=new Visit(group,parked,stationary,partial,false);
        if (v.drive || v.end>v.initial || group.stream().anyMatch(r->r.charging)) visits.add(v);
        group.clear();
    }
    static List<Visit> visits(List<Reading> rows) {
        EnergyLog log=new EnergyLog();
        Reading prev=null;
        double high=0;
        for (Reading r:rows) {
            double prior=high;
            if (r.km>high) high=r.km;
            if (!r.valid) { log.finish(true); prev=null; continue; }
            if (prev!=null) {
                long seconds=r.t-prev.t;
                boolean covered=!prev.connected && !r.connected &&
                        ((prev.driving && seconds<=3600) || (prev.idle() && r.driving && seconds<=1200));
                boolean gap=!covered && prev.km==prior && r.km>prev.km && !prev.charging && !r.charging;
                if (gap || (!log.group.isEmpty() && seconds>3600)) {
                    log.finish(true);
                    if (gap) log.visits.add(new Visit(Arrays.asList(prev,r),null,false,false,true));
                    prev=null;
                }
            }
            if (!log.group.isEmpty() && log.group.get(0).connected!=r.connected ||
                    (r.idle() && !log.group.isEmpty())) {
                if (r.idle()) log.group.add(r);
                log.finish(!r.idle());
            }
            if (!r.idle()) {
                if (log.group.isEmpty()) {
                    boolean idle=prev!=null && prev.idle();
                    log.parked=idle && r.t-prev.t<=1200?prev:null;
                    log.stationary=r.driving && idle && prev.km==r.km;
                }
                log.group.add(r);
            }
            prev=r;
        }
        log.finish(true);
        Collections.reverse(log.visits);
        return log.visits;
    }
}

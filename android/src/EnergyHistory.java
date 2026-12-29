package com.acefina.mydeepal.community;

import android.content.Context;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.*;
import org.json.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

final class EnergyHistory {
    final String scope;
    private final AtomicFile file;
    private JSONObject log=json("rows",new JSONArray(),"modes",new JSONObject(),"powertrain","automatic");
    private List<EnergyLog.Visit> visits=Collections.emptyList();
    private List<EnergyLog.Refill> stops=Collections.emptyList();
    private final List<String> ids=new ArrayList<>();
    private String filter="drives";
    private boolean week,electric,loaded=true;
    private int offset;

    private static File[] files(Context c) {
        File[] entries=c.getNoBackupFilesDir().listFiles((dir,name)->name.matches("(energy|prior)-[a-f0-9]{64}\\.json"));
        return entries==null?new File[0]:entries;
    }
    static boolean exists(Context c) { return files(c).length>0; }
    static void clear(Context c) {
        for (File item:files(c)) new AtomicFile(item).delete();
    }
    private static AtomicFile store(Context c,String scope) {
        return scope.matches("[a-f0-9]{64}")?new AtomicFile(new File(c.getNoBackupFilesDir(),"energy-"+scope+".json")):null;
    }

    static void importLog(Context context,LegacyData old) throws IOException {
        if (old.log==null) return;
        AtomicFile target=old.car.isEmpty()?pending(context,old.view):store(context,old.car);
        byte[] bytes=old.log.toString().getBytes(StandardCharsets.UTF_8);
        // Only reached for a new transfer or its own interrupted write.
        // API 29 can leave a truncated base file after a process death.
        write(target,bytes);
        // AtomicFile.finishWrite can return even if a rename failed. Keep the
        // original until the entire log, including prices and modes, reads back.
        if (!Arrays.equals(bytes,target.readFully())) throw new IOException("Energy transfer incomplete");
    }

    private static AtomicFile pending(Context c,String binding) {
        return new AtomicFile(new File(c.getNoBackupFilesDir(),"prior-"+binding+".json"));
    }

    EnergyHistory(Context context,String scope) { this(context,scope,""); }
    EnergyHistory(Context context,String scope,String binding) {
        this.scope=scope;
        file=store(context,scope);
        if (file!=null && binding.matches("[a-f0-9]{64}")) {
            AtomicFile earlier=pending(context,binding);
            if (earlier.getBaseFile().exists() && !file.getBaseFile().exists() && !earlier.getBaseFile().renameTo(file.getBaseFile())) loaded=false;
        }
        if (file!=null && file.getBaseFile().exists()) {
            try {
                JSONObject saved=new JSONObject(new String(file.readFully(),StandardCharsets.UTF_8));
                saved.getJSONArray("rows");
                saved.getJSONObject("modes");
                log=saved;
                rebuild();
            } catch (Exception unreadable) { loaded=false; }
        }
    }
    void delete() { if (file!=null) file.delete(); }
    private void save() throws IOException {
        if ("sample".equals(scope)) return;
        if (!loaded || file==null) throw new IOException("History unavailable");
        write(file,log.toString().getBytes(StandardCharsets.UTF_8));
    }
    private static void write(AtomicFile file,byte[] bytes) throws IOException {
        FileOutputStream out=file.startWrite();
        try {
            out.write(bytes);
            file.finishWrite(out);
        } catch (IOException failed) {
            file.failWrite(out);
            throw failed;
        }
    }
    private void rebuild() {
        List<EnergyLog.Reading> readings=EnergyLog.readings(log.optJSONArray("rows"));
        visits=EnergyLog.visits(readings);
        stops=EnergyLog.refills(readings);
        Set<String> keep=new HashSet<>();
        for (EnergyLog.Visit v:visits) keep.add(v.id);
        JSONObject modes=obj(log,"modes");
        Iterator<String> keys=modes.keys();
        while (keys.hasNext()) if (!keep.contains(keys.next())) keys.remove();
    }
    void merge(JSONArray rows) throws IOException,JSONException {
        Map<Long,JSONObject> sorted=new TreeMap<>();
        long time=now();
        for (JSONArray batch:Arrays.asList(log.getJSONArray("rows"),rows)) {
            for (int i=0;i<batch.length();i++) {
                JSONObject r=batch.optJSONObject(i);
                if (!EnergyLog.observation(r) || !(r.opt("t") instanceof Number)) continue;
                long t=r.optLong("t");
                if (t<time-180*86400L || t>time+30 || t!=r.optDouble("t")) continue;
                JSONObject item=json("t",t);
                for (String key:Arrays.asList("percent","power","charge","odometerKm","driveReportedAt","fuelPercent","engineRunning"))
                    item.put(key,r.opt(key));
                sorted.put(t,item);
            }
        }
        log.put("rows",new JSONArray(sorted.values()));
        JSONObject prices=obj(log,"prices");
        Iterator<String> keys=prices.keys();
        while (keys.hasNext()) {
            String key=keys.next();
            if (!key.matches("[A-Z]{3}-[acdf][0-9]{1,12}") || Long.parseLong(key.substring(5))<time-180*86400L)
                keys.remove();
        }
        rebuild();
        realignPrices(prices);
        save();
    }

    // Keep saved prices attached if late readings move a purchase's start.
    private void realignPrices(JSONObject prices) throws JSONException {
        if (prices.length()==0) return;
        NavigableMap<Long,Long> charges=new TreeMap<>(),fills=new TreeMap<>();
        for (EnergyLog.Visit trip:visits) if (!trip.drive) charges.put(trip.from,trip.to);
        for (EnergyLog.Refill stop:stops) fills.put(stop.t,stop.lastObserved);
        List<String> keys=new ArrayList<>();
        for (Iterator<String> it=prices.keys();it.hasNext();) keys.add(it.next());
        keys.sort(Comparator.comparingLong(key->Long.parseLong(key.substring(5))));
        for (String key:keys) {
            long time=Long.parseLong(key.substring(5));
            Map.Entry<Long,Long> event=(key.charAt(4)=='f'?fills:charges).floorEntry(time);
            if (event==null || event.getKey()==time || time>event.getValue()) continue;
            String target=key.substring(0,5)+event.getKey();
            // The first price wins when a missing reading joins two parts.
            // Retiring the second key prevents it from resurfacing on reset.
            Object value=prices.remove(key);
            if (!prices.has(target)) prices.put(target,value);
        }
    }

    void sample() throws Exception {
        log.put("capacity",28).put("price",50).put("currency","PKR").put("tankSize",45).put("petrolRate",260);
        JSONArray records=new JSONArray();
        long time=now()-4800;
        for (int i=0;i<9;i++) {
            long t=time+600*i;
            records.put(json("t",t,"percent",new int[]{85,83,78,72,66,60,60,66,71}[i],
                    "odometerKm",4384+Math.min(i,5)*12,"power",i>0 && i<5,
                    "charge",i>5?"charging_ac":"unplugged","fuelPercent",54-Math.min(3,i),
                    "driveReportedAt",t,"engineRunning",i==2));
        }
        merge(records);
    }

    private static final String[] modes={"auto","ev","fuel"};
    private static double input(JSONObject values,String key) {
        String text=values.optString(key).trim();
        if (text.isEmpty()) return Double.NaN;
        double value=Double.parseDouble(text);
        if (!Double.isFinite(value) || value<0) throw new IllegalArgumentException();
        return value;
    }
    boolean tap(String id,JSONObject values) throws Exception {
        switch (id) {
            case "week": case "day": week=id.equals("week"); offset=0; return true;
            case "previous": offset--; return true;
            case "next": offset=Math.min(0,offset+1); return true;
            case "ev": case "drives": case "charges": filter=id; return true;
            case "mode":
                String key=ids.get(values.getInt("row"));
                log.getJSONObject("modes").put(key,modes[values.getInt("index")]);
                break;
            case "powertrain":
                String train=values.getString("powertrain");
                if (!Arrays.asList("batteryOnly","rangeExtender","automatic").contains(train)) return false;
                log.put("powertrain",train);
                break;
            case "purchase": {
                String event=values.getString("priceKey");
                if (!event.matches("[A-Z]{3}-[cf][0-9]{1,12}") || !event.startsWith(log.optString("currency")+"-"))
                    throw new IllegalArgumentException();
                long stamp=Long.parseLong(event.substring(5));
                if (event.charAt(4)=='c'?visits.stream().noneMatch(v->!v.drive && v.from==stamp):
                        stops.stream().noneMatch(stop->stop.t==stamp)) return false;
                double custom=input(values,"price");
                if (custom>1e9) throw new IllegalArgumentException();
                JSONObject prices=obj(log,"prices");
                if (event.charAt(4)=='c' && Double.isNaN(custom)) {
                    prices.remove(tariffKey(false,stamp));
                    prices.remove(tariffKey(true,stamp));
                }
                prices.put(event,Double.isNaN(custom)?null:Double.valueOf(custom));
                log.put("prices",prices);
                break;
            }
            case "pricing":
                String currency=values.optString("currency").trim().toUpperCase(Locale.ROOT);
                double capacity=input(values,"capacity"),price=input(values,"price"),dcPrice=input(values,"dcPrice");
                double tank=electric?log.optDouble("tankSize"):input(values,"tankSize");
                double petrol=electric?log.optDouble("petrolRate"):input(values,"petrolRate");
                if (!(capacity>0 && capacity<=1000) || tank<=0 || tank>1000 || price>1e9 || dcPrice>1e9 || petrol>1e9 ||
                        ((!Double.isNaN(price) || !Double.isNaN(dcPrice) || !Double.isNaN(petrol)) && !currency.matches("[A-Z]{3}")))
                    throw new IllegalArgumentException();
                if (log.optString("currency").matches("[A-Z]{3}"))
                    preserveRates(!currency.equals(log.optString("currency")),price,dcPrice,petrol);
                log.put("capacity",capacity).put("capacityConfirmed",true).put("currency",currency)
                        .put("price",Double.isNaN(price)?null:Double.valueOf(price))
                        .put("dcPrice",Double.isNaN(dcPrice)?null:Double.valueOf(dcPrice));
                if (!electric) log.put("tankSize",Double.isNaN(tank)?null:Double.valueOf(tank))
                        .put("petrolRate",Double.isNaN(petrol)?null:Double.valueOf(petrol));
                break;
            default: return false;
        }
        save();
        return true;
    }

    private boolean electricOnly(JSONObject state,JSONArray rows) {
        String train=log.optString("powertrain","automatic");
        if (!"automatic".equals(train)) return "batteryOnly".equals(train);
        JSONObject fuel=obj(state,"fuel");
        if (!Boolean.FALSE.equals(obj(state,"capabilities").opt("fuel")) || !state.has("battery")
                || !fuel.isNull("percent") || !fuel.isNull("rangeKm")) return false;
        for (int i=0;i<rows.length();i++) {
            JSONObject row=rows.optJSONObject(i);
            if (!row.isNull("fuelPercent") || row.optBoolean("engineRunning")) return false;
        }
        return true;
    }
    private static String fmt(double amount) {
        return Double.isFinite(amount)?String.format(Locale.US,"%,.2f",amount).replaceFirst("0$","").replaceFirst("0$","").replaceFirst("[.]$",""):"—";
    }
    private String money(double amount) {
        return Double.isFinite(amount)?log.optString("currency")+" "+fmt(amount):"—";
    }
    private String volume(double points) {
        if (Double.isNaN(points)) return "Unknown";
        if (points==0) return "0 L";
        return log.isNull("tankSize")?fmt(points)+"% of tank":fmt(points*log.optDouble("tankSize")/100)+" L";
    }
    private double petrolCost(double points) {
        return points==0?0:points*log.optDouble("tankSize")/100*log.optDouble("petrolRate");
    }
    private static long boundary(LocalDate date) {
        return date.atStartOfDay(ZoneId.systemDefault()).toEpochSecond();
    }
    private static String amount(double value,String unit) {
        return Double.isFinite(value)?fmt(value)+unit:"—";
    }
    private boolean hasCapacity(boolean electric) {
        return log.optDouble("capacity")>0 &&
                !(electric && !log.optBoolean("capacityConfirmed") && log.optDouble("capacity")==28 && log.isNull("price"));
    }
    void chargeRates(JSONObject v,JSONObject state) throws JSONException {
        if (hasCapacity(electricOnly(state,log.getJSONArray("rows")))) {
            boolean dc="charging_dc".equals(obj(state,"battery").optString("chargeState"));
            v.put("targetCapacity",log.opt("capacity")).put("targetPrice",log.opt(dc?"dcPrice":"price"))
                .put("targetDC",dc)
                .put("targetCurrency",log.optString("currency",""));
        }
    }
    private String tariffKey(boolean dc,long t) {
        return log.optString("currency")+(dc?"-d":"-a")+t;
    }
    private void preserveRates(boolean switching,double standard,double dc,double petrol) throws JSONException {
        JSONObject prices=obj(log,"prices");
        double oldAC=log.optDouble("price"),oldDC=log.optDouble("dcPrice");
        // Save both defaults separately from explicit prices. A later AC/DC
        // report can still change which original tariff should be used.
        if (switching || Double.compare(oldAC,standard)!=0 || Double.compare(oldDC,dc)!=0) {
            for (EnergyLog.Visit trip:visits) if (!trip.drive) {
                String acKey=tariffKey(false,trip.from),dcKey=tariffKey(true,trip.from);
                if (Double.isFinite(oldAC) && !prices.has(acKey)) prices.put(acKey,oldAC);
                if (Double.isFinite(oldDC) && !prices.has(dcKey)) prices.put(dcKey,oldDC);
            }
        }
        double before=log.optDouble("petrolRate");
        if (Double.isFinite(before) && (switching || before!=petrol)) for (EnergyLog.Refill stop:stops) {
            String key=priceKey(true,stop.t);
            if (!prices.has(key)) prices.put(key,before);
        }
        log.put("prices",prices);
    }
    private String priceKey(boolean fuel,long t) {
        return log.optString("currency")+(fuel?"-f":"-c")+t;
    }
    private double purchaseRate(boolean fuel,long t,double fallback) {
        return obj(log,"prices").optDouble(priceKey(fuel,t),fallback);
    }
    private void editable(JSONObject entry,boolean fuel,long t) throws JSONException {
        String key=priceKey(fuel,t);
        if (log.optString("currency").matches("[A-Z]{3}")) {
            entry.put("priceKey",key).put("unit",fuel?"L":"kWh")
                    .put("custom",obj(log,"prices").optString(key,""));
        } else entry.put("needsCurrency",true);
    }
    private double chargePrice(EnergyLog.Source source,long t) {
        double base=source==EnergyLog.Source.CONFLICT?Double.NaN:
                obj(log,"prices").optDouble(tariffKey(source.dc(),t),log.optDouble(source.dc()?"dcPrice":"price"));
        return purchaseRate(false,t,base);
    }
    private void averages(JSONObject v,double capacity) throws JSONException {
        double energy=0,powerCost=0,volume=0,fuelCost=0;
        for (EnergyLog.Visit trip:visits) if (!trip.drive) {
            double units=(trip.end-trip.initial)*capacity/100;
            double rate=chargePrice(trip.source(capacity),trip.from);
            if (units>0 && Double.isFinite(rate)) { energy+=units; powerCost+=units*rate; }
        }
        if (!electric) for (EnergyLog.Refill stop:stops) {
            double litres=(stop.after-stop.before)*log.optDouble("tankSize")/100;
            double price=purchaseRate(true,stop.t,log.optDouble("petrolRate"));
            if (litres>0 && Double.isFinite(price)) { volume+=litres; fuelCost+=litres*price; }
        }
        if (energy>0) v.put("chargeAverage",money(powerCost/energy)+" / kWh");
        if (volume>0) v.put("fuelAverage",money(fuelCost/volume)+" / L");
    }
    void updatePlan(JSONObject input) throws IOException,JSONException {
        String key=input.optBoolean("ev")?"serviceEV":"serviceOil";
        JSONObject old=log.optJSONObject(key);
        if (!scope.equals(input.optString("scope")) || !ServicePlan.valid(input,old))
            throw new IllegalArgumentException("Check service distances");
        JSONObject plan=json("due",input.getInt("due"),"interval",input.getInt("interval"),
                "lead",input.getInt("lead"),"completed",input.optInt("completed",-1));
        log.put(key,plan);
        try { save(); }
        catch (IOException failure) {
            log.put(key,old);
            throw failure;
        }
    }

    // Use the same car, saved rates, fuel evidence and trip modes as the Energy tab.
    void overview(JSONObject v,JSONObject state,boolean showDrive) throws JSONException {
        boolean ev=electricOnly(state,log.getJSONArray("rows"));
        v.put("electricOnly",ev);
        if (loaded && (file!=null || "sample".equals(scope))) {
            v.put("historyScope",scope);
            JSONObject plan=log.optJSONObject(ev?"serviceEV":"serviceOil");
            if (ServicePlan.valid(plan,null)) {
                v.put("servicePlan",plan);
                double km=state.optDouble("odometerKm");
                if (Double.isFinite(km) && km>=Math.max(0,plan.optInt("completed",-1))) {
                    double left=plan.getInt("due")-km;
                    v.put("serviceSoon",left<=plan.getInt("lead"))
                        .put("serviceLeft",left==0?"Due now":fmt(Math.abs(left))+(left<0?" km overdue":" km left"));
                }
            }
        }
        if (!showDrive) return;
        for (EnergyLog.Visit trip:visits) {
            if (!trip.drive || !(trip.distance>0)) continue;
            String mode=obj(log,"modes").optString(trip.id,"auto");
            double drop=trip.period(trip.from,trip.to+1,false,mode);
            double fuel=trip.period(trip.from,trip.to+1,true,mode);
            v.put("lastDrive",array(trip.gap?"Recovered distance":"Last drive",
                    when(trip.from)+(trip.partial?" · Partial":""),fmt(trip.distance)+" km",
                    hasCapacity(ev)?amount(drop*log.optDouble("capacity")/100," kWh"):amount(drop,"%"),
                    ev?"":volume(fuel)));
            break;
        }
    }

    void populate(JSONObject v,JSONObject state,String status) throws JSONException {
        v.put("historyScope",scope);
        JSONArray readings=log.getJSONArray("rows");
        electric=electricOnly(state,readings);
        if (electric && filter.equals("ev")) filter="drives";
        boolean charging=filter.equals("charges"), fuel=!charging && !electric;
        LocalDate start=LocalDate.now();
        if (week) start=start.with(DayOfWeek.MONDAY);
        start=start.plusDays(offset*(week?7L:1L));
        long from=boundary(start),to=boundary(start.plusDays(week?7:1));
        String date=offset==0?(week?"This week":"Today"):(week?"From ":"")+start.format(DateTimeFormatter.ofPattern("d MMM"));
        String currency=log.optString("currency");
        if (!log.has("currency")) {
            String country=obj(state,"region").optString("country");
            try {
                Currency local=Currency.getInstance(new Locale("",country));
                if (local!=null) currency=local.getCurrencyCode();
            } catch (IllegalArgumentException unknown) { currency=""; }
        }
        v.put("dates",date).put("next",offset<0).put("week",week).put("day",!week).put(filter,true)
                .put("electricOnly",electric).put("fuelPanel",fuel).put("fuelRates",!electric)
                .put("trains",pairs("automatic","Automatic","batteryOnly","Battery only","rangeExtender","Range extender"))
                .put("powertrain",log.optString("powertrain","automatic")).put("currency",currency)
                .put("historyStatus",!loaded || (file==null && !"sample".equals(scope))?
                        "Couldn’t open saved Energy data for this car.":status);
        for (String key:Arrays.asList("price","dcPrice","capacity","tankSize","petrolRate")) v.put(key,log.optString(key,""));
        boolean capacityKnown=hasCapacity(electric);
        if (!capacityKnown) v.put("capacity","");
        double capacity=capacityKnown?log.optDouble("capacity"):100,rate=capacityKnown?log.optDouble("price"):Double.NaN;
        double dcRate=capacityKnown?log.optDouble("dcPrice"):Double.NaN;
        averages(v,capacityKnown?capacity:Double.NaN);
        String unit=capacityKnown?" kWh":"%";
        JSONArray summaries=new JSONArray(),sessions=new JSONArray(),chart=new JSONArray();
        double total=0,points=0,draw=0,gain=0,cost=0;
        double[] daily=new double[7];
        int measured=0,known=0,likely=0;
        boolean partial=false, missingDC=false, conflict=false, inferred=false, unknown=false;
        ids.clear();
        for (EnergyLog.Visit trip:visits) {
            if (trip.drive==charging || !trip.overlaps(from,to)) continue;
            String mode=obj(log,"modes").optString(trip.id,"auto");
            if (filter.equals("ev") && !("ev".equals(mode) || ("auto".equals(mode) && "Likely EV".equals(trip.evidence)))) continue;
            if ("auto".equals(mode)) likely++;
            ids.add(trip.id);
            double kwh=trip.period(from,to,false,mode)*capacity/100;
            double used=trip.period(from,to,true,mode);
            EnergyLog.Source source=trip.source(capacityKnown?capacity:Double.NaN);
            double unitRate=rate;
            if (charging) {
                unitRate=chargePrice(source,trip.from);
                missingDC|=source.dc() && !Double.isFinite(unitRate);
                conflict|=source==EnergyLog.Source.CONFLICT && !Double.isFinite(unitRate);
                inferred|=source==EnergyLog.Source.FAST;
                unknown|=source==EnergyLog.Source.UNKNOWN && !obj(log,"prices").has(priceKey(false,trip.from));
            }
            double estimate=capacityKnown?unitRate*kwh:Double.NaN;
            if (Double.isFinite(kwh)) {
                total+=kwh; measured++;
                if (kwh>0) cost+=estimate;
                draw+=trip.observed(from,to,false)*capacity/100;
                gain+=trip.observed(from,to,true)*capacity/100;
            }
            if (Double.isFinite(used)) { points+=used; known++; }
            partial|=trip.partial;
            if (week) for (int i=0;i<7;i++) {
                double part=trip.period(boundary(start.plusDays(i)),boundary(start.plusDays(i+1)),false,mode);
                if (Double.isFinite(part)) daily[i]+=part*capacity/100;
            }
            boolean split=!trip.gap && (trip.from<from || trip.to>to);
            String title=(trip.gap?"Recovered · ":"")+when(trip.gap?trip.to:trip.from);
            String info=split?"Spans periods · ":Double.isFinite(trip.distance)?fmt(trip.distance)+" km · ":"";
            if (fuel) info+=("auto".equals(mode)?trip.evidence:"ev".equals(mode)?"EV only":"Fuel used")+" · "+volume(used);
            else info+=(charging?source.label+" · ":"")+money(estimate);
            if (trip.partial) info+=" · Partial";
            JSONArray lines=array(fmt(trip.initial)+"% → "+fmt(trip.end)+"% · "+when(trip.from)+" – "+when(trip.to));
            if (charging && Double.isFinite(unitRate)) lines.put(money(unitRate)+" / kWh");
            if (trip.drive && trip.observed(from,to,true)>0) {
                lines.put("Battery drop · "+amount(trip.observed(from,to,false)*capacity/100,unit));
                lines.put("Battery gain · "+amount(trip.observed(from,to,true)*capacity/100,unit));
            }
            if (split && Double.isFinite(trip.distance)) lines.put("Whole trip · "+fmt(trip.distance)+" km");
            JSONArray choices=new JSONArray();
            if (fuel) {
                lines.put("Electricity · "+money(rate*kwh)+"  /  Petrol · "+money(petrolCost(used)));
                lines.put("Evidence · "+trip.evidence);
                choices=array(array("Auto","auto".equals(mode)),array("EV only","ev".equals(mode)),array("Fuel used","fuel".equals(mode)));
            }
            String value=amount(kwh,unit);
            if (summaries.length()<5) summaries.put(array(title,value,info));
            JSONObject entry=json("summary",array(title,value),"info",info,"lines",lines,"modes",choices);
            if (charging) editable(entry,false,trip.from);
            sessions.put(entry);
        }
        if (ids.isEmpty()) {
            String empty=filter.equals("ev")?"No confirmed or likely EV-only drives. See Drives for battery use on all trips.":"No "+(charging?"charges":"drives")+" recorded for this period.";
            summaries.put(array(empty,"",""));
            sessions.put(json("info",empty));
        }
        if (filter.equals("drives") && fuel) for (EnergyLog.Refill stop:stops) {
            if (stop.t<from || stop.t>=to) continue;
            double delta=stop.after-stop.before;
            double price=purchaseRate(true,stop.t,log.optDouble("petrolRate"));
            String info=fmt(stop.before)+"% → "+fmt(stop.after)+"% · "+volume(delta);
            if (Double.isFinite(price)) info+=" · "+money(price)+" / L";
            String title="Possible refuel · "+when(stop.t);
            String paid=money(price*delta*log.optDouble("tankSize")/100);
            JSONObject entry=json("summary",array(title,paid),"info",info);
            editable(entry,true,stop.t);
            sessions.put(entry);
            if (summaries.length()<5) summaries.put(array(title,paid,info));
        }
        if (measured==0) total=Double.NaN;
        if (known==0) points=Double.NaN;
        partial|=measured<ids.size() || (fuel && known<ids.size());
        double petrol=petrolCost(points);
        if (measured==0 || (total==0 && !Double.isFinite(rate)) || (charging && measured<ids.size())) cost=Double.NaN;
        String coverage=partial?"Partial readings. Estimates cover measured changes only.":"";
        if (!capacityKnown && measured>0) coverage+=" Set usable capacity in Rates and capacity to see kWh.";
        if (missingDC && capacityKnown) coverage+=" Add a DC price per kWh for fast charging costs.";
        if (conflict) coverage+=" Conflicting charger types. Cost unavailable.";
        if (unknown) coverage+=" Unidentified charges use the standard rate unless edited.";
        if (inferred) coverage+=" Likely DC means a battery gain above 10 kW without a reported charger type.";
        if (fuel && points>0 && !Double.isFinite(petrol)) coverage+=" Set tank size and petrol price for fuel costs.";
        if (fuel && points==0 && !partial) coverage+=" A steady gauge can miss small amounts of petrol.";
        if (week && measured>0) {
            double max=Arrays.stream(daily).max().orElse(0);
            for (int i=0;i<7;i++) chart.put(array(start.plusDays(i).format(DateTimeFormatter.ofPattern("EEE")),
                    amount(daily[i],unit),max>0?daily[i]/max:0));
        }
        JSONObject a=null,b=null;
        for (int i=0;i<readings.length();i++) {
            JSONObject r=readings.optJSONObject(i);
            if (r.optLong("t")<from || r.optLong("t")>=to || !(r.optDouble("odometerKm")>=0)) continue;
            if (a==null) a=r;
            b=r;
        }
        if (a!=null) v.put("mileage",array("Odometer · "+fmt(b.optDouble("odometerKm")-a.optDouble("odometerKm"))+" km",
                fmt(a.optDouble("odometerKm"))+" km → "+fmt(b.optDouble("odometerKm"))+" km · Since "+when(a.optLong("t"))));
        if (gain>0) v.put("draw",amount(draw,unit)).put("gain",amount(gain,unit));
        v.put("measure",(charging?"Battery added":"Net battery use")+(partial?" · partial":""))
                .put("cost",money(cost)).put("kwh",amount(total,unit)).put("litres",volume(points))
                .put("petrolCost",money(petrol)).put("totalCost",money(partial?Double.NaN:cost+petrol))
                .put("coverage",coverage.trim()).put("chart",chart).put("visits",summaries).put("sessions",sessions)
                .put("evSummary",filter.equals("ev")?(ids.size()-likely)+" confirmed · "+likely+" likely":"")
                .put("evHelp",fuel?"Select EV only or Fuel used to correct a drive. Auto follows the vehicle readings.":"")
                .put("petrolHelp",fuel?"Fuel estimates use gauge changes. Missing readings appear as unknown.":"")
                .put("rate",!capacityKnown?"Set usable battery capacity":fmt(capacity)+" kWh · "+
                        (Double.isFinite(rate)?(charging?"AC ":"")+money(rate)+" / kWh":"Set your standard rate")+
                        (charging && Double.isFinite(dcRate)?" · DC "+money(dcRate)+" / kWh":""));
    }
}

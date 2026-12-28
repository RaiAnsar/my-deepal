package com.acefina.mydeepal.community;

import org.json.*;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.*;

final class VehicleReport {
    static long now() { return System.currentTimeMillis()/1000; }
    static JSONObject obj(JSONObject from,String key) {
        JSONObject value=from.optJSONObject(key);
        return value==null?new JSONObject():value;
    }
    static JSONObject json(Object... pairs) {
        Map<String,Object> entries=new LinkedHashMap<>();
        for (int i=0;i<pairs.length;i+=2) entries.put((String)pairs[i],pairs[i+1]);
        return new JSONObject(entries);
    }
    static JSONArray array(Object... values) { return new JSONArray(Arrays.asList(values)); }
    static JSONArray pairs(String... values) {
        JSONArray rows=new JSONArray();
        for (int i=0;i<values.length;i+=2) rows.put(array(values[i],values[i+1]));
        return rows;
    }
    static String when(long t) {
        return t<=0?"Time unknown":Instant.ofEpochSecond(t).atZone(ZoneId.systemDefault())
                .format(DateTimeFormatter.ofPattern("d MMM · h:mm a"));
    }
    static String number(double value) {
        return Double.isFinite(value)?String.format(Locale.US,"%,.0f",value):"—";
    }
    static String metric(JSONObject o,String key,String unit) {
        return o.opt(key) instanceof Number?number(o.optDouble(key))+unit:"—";
    }
    static JSONArray events(JSONArray source) {
        TreeMap<Long,LinkedHashSet<String>> byTime=new TreeMap<>(Collections.reverseOrder());
        JSONArray rows=new JSONArray();
        for (int i=0;i<source.length();i++) {
            JSONObject event=source.optJSONObject(i);
            if (event==null) continue;
            long t=event.optLong("t");
            String title=event.optString("title"), text=event.optString("body");
            if (title.isEmpty()) continue;
            byTime.computeIfAbsent(t,key->new LinkedHashSet<>()).add(array(title,when(t)+" · "+text).toString());
        }
        for (Set<String> group:byTime.values()) for (String row:group) {
            try { rows.put(new JSONArray(row)); } catch (JSONException ignored) {}
        }
        return rows;
    }
    static boolean currentAccess(JSONObject view,long now) {
        long access=view.optLong("accessAt"), report=view.optLong("updatedAt");
        return view.optBoolean("accessSession") && access>0 && access<=report &&
                report<=now && now-access<900;
    }

    static JSONObject sample() {
        return json("session","ok","updatedAt",now(),"accessReportedAt",now(),"locked",true,
                "vehicle",json("name","Deepal S05"),"odometerKm",4444,"region",json("country","PK"),
                "capabilities",json("climate",true,"flashHorn",true,"seatHeat",json("driver",true,"passenger",true),
                        "seatVent",json("driver",true,"passenger",true),"chargeSchedule",true,"chargeLimit",true),
                "battery",json("percent",71,"rangeKm",119,"chargeState","charging_ac","limitPercent",90,
                        "schedule",json("enabled",false,"editable",true,"revision","sample")),
                "fuel",json("rangeKm",433,"percent",51),"climate",json("on",true,"targetC",22,"insideC",24),
                "tires",json("frontLeft",json("bar",2.5),"frontRight",json("bar",2.5),
                        "rearLeft",json("bar",2.4),"rearRight",json("bar",2.4)));
    }

    private final List<JSONObject> actions=new ArrayList<>();
    private final JSONArray seats=new JSONArray();
    private final String[] positions={"frontLeft","frontRight","rearLeft","rearRight"};
    private void seat(String label,String type,String field,boolean toggle) {
        actions.add(json("type",type,"field",field));
        seats.put(array(label,toggle?array("On","Off"):array("Off","1","2","3")));
    }
    // A car can move between polls. Offer both explicit requests even if the
    // last reading is recent. Authorization and confirmation still apply to each.
    static JSONArray accessChoices(String key,boolean doors,boolean windows,boolean trunk) {
        if (doors && "doors".equals(key)) return array("lock","unlock");
        if (windows && "windows".equals(key)) return array("closeWindows","openWindows");
        if (trunk && "trunk".equals(key)) return array("closeTrunk","openTrunk");
        return new JSONArray();
    }

    void populate(JSONObject v,JSONObject s,JSONArray events,int target,String pending,boolean starting) throws JSONException {
        boolean sample=v.optBoolean("sample");
        String key=v.optString("detail");
        JSONObject b=obj(s,"battery"), f=obj(s,"fuel"), c=obj(s,"climate"), caps=obj(s,"capabilities");
        JSONObject sec=obj(s,"secureControls"), region=obj(s,"region");
        String owner=s.optString("binding");
        boolean bound=!sample && owner.matches("[0-9a-f]{64}") && owner.equals(ReportJob.view(ReportJob.cookie()));
        boolean doors=bound && sec.optBoolean("lock"), windows=bound && sec.optBoolean("windows"),
                trunk=bound && sec.optBoolean("trunk");
        long time=s.optLong("updatedAt"), access=s.optLong("accessReportedAt");
        JSONArray available=accessChoices(key,doors,windows,trunk);
        String report=s.optString("supportReport","");
        v.put("name",obj(s,"vehicle").optString("name","My car")).put("updatedAt",time)
            .put("region",region.optString("country")+" · "+gatewayName(region.optString("environment")))
            .put("powerOn",s.opt("powerOn")).put("accessSession","ok".equals(s.optString("session"))).put("openings",s.optJSONObject("openings"))
            .put("accessAt",access).put("isLocked",s.opt("locked")).put("lock",s.optBoolean("locked")?"Locked":"Unlocked")
            .put("protected",doors||windows||trunk).put("setup",doors||windows||trunk)
            .put("doors",doors).put("windows",windows).put("trunk",trunk).put("available",available)
            .put("owner",bound?owner:"").put("scan",bound).put("background",bound)
            .put("support",bound && !report.isEmpty()).put("supportText",report)
            .put("diagnosticHelp",sample?"Sign in to use a Bluetooth adapter.":"Park first. Read battery and fault reports with a Bluetooth LE adapter.")
            .put("events",events).put("alertMessage",events.length()==0?"No recent alerts.":"")
            .put("mileage",metric(s,"odometerKm"," km")).put("flash",caps.optBoolean("flashHorn")).put("odo","ODO  "+metric(s,"odometerKm"," km"));
        double electric=b.optDouble("rangeKm"), fuel=f.optDouble("rangeKm");
        boolean hasFuel=Double.isFinite(fuel) || !f.isNull("percent") || caps.optBoolean("fuel");
        double total=s.optDouble("totalRangeKm",electric+fuel);
        boolean combined=hasFuel && Double.isFinite(total) && (Double.isFinite(fuel) || total!=electric);
        v.put("range",number(combined?total:electric)).put("rangeLabel",combined?"Total range":"Electric range")
            .put("electric",metric(b,"rangeKm"," km")).put("fuel",metric(f,"rangeKm"," km"))
            .put("percent",metric(b,"percent","%")).put("fuelLevel",metric(f,"percent","%"))
            .put("battery",b.opt("percent")).put("petrol",f.opt("percent")).put("fuelTank",hasFuel);
        String charging;
        String chargeState=b.optString("chargeState");
        boolean activeCharge="charging_ac".equals(chargeState) || "charging_dc".equals(chargeState);
        boolean isCharging=activeCharge && b.optBoolean("plugged",true);
        switch (chargeState) {
            case "charging_ac": charging="Charging · AC"; break;
            case "charging_dc": charging="Charging · DC"; break;
            case "scheduled": charging="Waiting for schedule"; break;
            case "plugged": charging="Plugged in"; break;
            case "unplugged": charging="Unplugged"; break;
            default: charging="Charge state unknown";
        }
        if (activeCharge && !isCharging) charging="Charge state unknown";
        StringJoiner details=new StringJoiner(" · ");
        if (isCharging && !b.isNull("currentA")) details.add(metric(b,"currentA"," A"));
        if (isCharging && !b.isNull("minutesToFull")) {
            int mins=b.optInt("minutesToFull");
            if (mins>=0) details.add((mins>=60?mins/60+" h ":"")+mins%60+" min to full");
        }
        double humidity=c.optDouble("humidityPercent");
        v.put("inside",metric(c,"insideC","°C")).put("outside",metric(c,"outsideC","°C"))
            .put("humidity",humidity>=0 && humidity<=100?metric(c,"humidityPercent","%"):"")
            .put("isCharging",isCharging)
            .put("charging",charging).put("pack",metric(b,"percent","%")+" · "+metric(b,"rangeKm"," km electric"))
            .put("chargeDetail",details.toString())
            .put("packInfo",charging+(details.length()==0?"":" · "+details));
        JSONArray wheels=new JSONArray();
        String[] names={"Front left","Front right","Rear left","Rear right"};
        double minimum=Double.POSITIVE_INFINITY;
        boolean alarm=false;
        for (int i=0;i<positions.length;i++) {
            JSONObject wheel=obj(obj(s,"tires"),positions[i]);
            double bar=wheel.optDouble("bar");
            if (Double.isFinite(bar)) minimum=Math.min(minimum,bar);
            if (wheel.optBoolean("alarm")) alarm=true;
            wheels.put(array(names[i],number(wheel.optDouble("bar")*14.5038)+(wheel.optBoolean("alarm")?" ⚠":"")));
        }
        v.put("tires",wheels).put("tireAlarm",alarm).put("minimumPsi",Double.isFinite(minimum)?number(minimum*14.5038)+" psi":"—");
        boolean enabled=caps.optBoolean("climate") && (sample || "ok".equals(s.optString("session")));
        JSONObject timer=obj(s,"climateTimer");
        boolean scheduled="scheduled".equals(timer.optString("status"));
        String climateReport=pending.isEmpty()?when(c.optLong("reportedAt")):
                (starting?"Start":"Stop")+" requested · Awaiting confirmation";
        v.put("canStart",pending.isEmpty()).put("canStop",pending.isEmpty()||starting)
            .put("cabin",(c.isNull("on")?"Unknown":c.optBoolean("on")?"Last on":"Last off")+" · "+metric(c,"insideC","° inside")
                    +(c.optDouble("humidityPercent")>=0 && c.optDouble("humidityPercent")<=100?
                        " · "+metric(c,"humidityPercent","% humidity"):"")
                    +(c.isNull("outsideC")?"":" · "+metric(c,"outsideC","° outside")))
            .put("on",c.optBoolean("on") && (sample || c.optLong("reportedAt")>0)?"Apply":"Start")
            .put("temp",target).put("climateReport",climateReport)
            .put("hasClimate",enabled||scheduled).put("climate",enabled)
            .put("timer",enabled||scheduled).put("timerTitle",scheduled?"Scheduled start":"Climate timer")
            .put("timerSummary",timer.has("startAt")?timerText(timer):timer.optString("status","").replace("idle",""))
            .put("timerAction",scheduled?"Cancel timer":"Set timer");
        if ("timer".equals(key)) {
            JSONArray lengths=new JSONArray(), temps=new JSONArray();
            for (int i=5;i<=60;i+=5) lengths.put(array(""+i,i+" min"));
            for (int i=18;i<=32;i++) temps.put(array(""+i,i+"°C"));
            v.put("editing",true).put("timerTemp",""+target).put("timerLength","15")
                .put("lengths",lengths).put("temperatures",temps);
        }
        actions.clear();
        while (seats.length()>0) seats.remove(seats.length()-1);
        for (String side:new String[]{"driver","passenger"}) {
            String label="driver".equals(side)?"Driver":"Passenger";
            if (obj(caps,"seatHeat").optBoolean(side)) seat(label+" · Heat","seatHeat",side,false);
            if (obj(caps,"seatVent").optBoolean(side)) seat(label+" · Vent","seatVent",side,false);
        }
        if (caps.optBoolean("steeringHeat")) seat("Steering heat","steeringHeat","on",true);
        v.put("seats",!actions.isEmpty()).put("rows",seats);
        JSONObject plan=obj(b,"schedule");
        boolean editable=caps.optBoolean("chargeSchedule") && editablePlan(plan);
        boolean enabledPlan=plan.optBoolean("enabled");
        v.put("limitForm",caps.optBoolean("chargeLimit")).put("limit",ChargePlan.target(b.optInt("limitPercent",80)))
            .put("reportedLimit",b.opt("limitPercent"))
            .put("start","23:00").put("end","06:00")
            .put("reported","Reported limit · "+metric(b,"limitPercent","%"))
            .put("limitTime",b.has("limitReportedAt")?when(b.optLong("limitReportedAt")):"")
            .put("plan",enabledPlan?"Scheduled · "+clock(plan.optString("start"))+" – "+clock(plan.optString("end"))+" "+plan.optString("timeZone"):
                    editable?"No active schedule":"Check the charging screen in the car.")
            .put("planTime",plan.has("reportedAt")?when(plan.optLong("reportedAt")):"")
            .put("schedule",editable).put("window",!enabledPlan)
            .put("zone","Phone time · "+ChargePlan.zone(OffsetDateTime.now().getOffset())+". Check the car’s time zone. An earlier end time means the next day.")
            .put("scheduleAction",enabledPlan?"Remove schedule":"Set schedule");
    }

    private static String gatewayName(String id) {
        switch (id) {
            case "release_ase": return "Asia · Singapore";
            case "release_ase_connect": return "Asia · Changan Connect";
            case "release_eu": return "Europe";
            case "release_znm": return "Latin America";
            default: return "Unknown server";
        }
    }
    private static String timerText(JSONObject body) {
        return when(body.optLong("startAt"))+" · "+body.optInt("tempC")+"° · "+body.optInt("minutes")+" min";
    }
    private static boolean editablePlan(JSONObject plan) {
        return plan.optBoolean("editable") && plan.opt("enabled") instanceof Boolean
                && !plan.optString("revision","").isEmpty();
    }

    private static String clock(String hhmm) {
        return hhmm.matches("[0-9]{4}")?hhmm.substring(0,2)+":"+hhmm.substring(2):"full";
    }

    static final class Request {
        final JSONObject body;
        final String title, warning, send;
        Request(JSONObject body,String title,String warning,String send) {
            this.body=body; this.title=title; this.warning=warning; this.send=send;
        }
    }

    Request command(String id,JSONObject values,JSONObject state,int target) throws JSONException {
        JSONObject body=new JSONObject();
        String title="",warning="Check the surroundings and confirm the result at the car.",send="Send to car";
        JSONObject timer=obj(state,"climateTimer");
        switch (id) {
            case "on": case "off":
                boolean on=id.equals("on");
                body.put("type","climate").put("on",on).put("waitSeconds",6);
                if (on) body.put("tempC",target);
                title=on?"Start climate at "+target+"°?":"Turn climate off?";
                if (!on && "scheduled".equals(timer.optString("status"))) warning="This also cancels the scheduled start.";
                break;
            case "timer":
                if (!"scheduled".equals(timer.optString("status"))) return null;
                body.put("type","climateTimer").put("enabled",false).put("id",timer.get("id"));
                title="Cancel this scheduled start?";
                warning=timerText(timer)+". Cancelling will not stop climate already running.";
                send="Cancel timer";
                break;
            case "timerEditor":
                LocalDateTime local=LocalDateTime.parse(values.getString("timerStart"));
                ZoneId zone=ZoneId.systemDefault();
                if (zone.getRules().getValidOffsets(local).size()!=1) throw new IllegalArgumentException();
                long start=local.atZone(zone).toEpochSecond();
                int temp=values.getInt("timerTemp"),minutes=values.getInt("timerLength");
                if (start-now()<60 || start-now()>86400 || temp<18 || temp>32 || minutes<5 || minutes>60 || minutes%5!=0)
                    throw new IllegalArgumentException();
                body=json("type","climateTimer","enabled",true,"confirmed",true,"startAt",start,"tempC",temp,"minutes",minutes);
                title="Schedule climate?";
                warning=timerText(body)+". Only schedule an empty car parked outdoors, locked and powered off. Climate can start automatically.";
                send="Schedule once";
                break;
            case "seat":
                JSONObject option=actions.get(values.getInt("row"));
                int level=values.getInt("index");
                String field=option.getString("field");
                boolean wheel=field.equals("on");
                if (level<0 || level>(wheel?1:3)) throw new IllegalArgumentException();
                body.put("type",option.getString("type"));
                if (wheel) body.put(field,level==0); else body.put(field,level);
                title=wheel?"Turn steering heat "+(level==0?"on":"off")+"?":
                        field+" seat · "+(body.getString("type").equals("seatHeat")?"Heat":"Vent")+" "+(level==0?"off":level)+"?";
                break;
            case "flash": case "horn": case "find":
                body.put("type",id);
                title="flash".equals(id)?"Flash the lights?":"horn".equals(id)?"Sound the horn?":"Flash and sound the horn?";
                break;
            case "limitForm":
                if (!obj(state,"capabilities").optBoolean("chargeLimit")) return null;
                int percent=values.getInt("limit");
                if (percent<60 || percent>100 || percent%5!=0) throw new IllegalArgumentException();
                body.put("type","chargeLimit").put("percent",percent);
                title="Set charge limit to "+percent+"%?";
                warning="Check the reported limit after sending. The car may ignore this request.";
                break;
            case "schedule":
                JSONObject plan=obj(obj(state,"battery"),"schedule");
                if (!obj(state,"capabilities").optBoolean("chargeSchedule") || !editablePlan(plan)) return null;
                boolean enable=!plan.optBoolean("enabled");
                body.put("type","chargeSchedule").put("enabled",enable).put("revision",plan.get("revision"));
                String timeZone=ChargePlan.zone(OffsetDateTime.now().getOffset());
                if (enable) {
                    String from=LocalTime.parse(values.getString("start")).format(DateTimeFormatter.ofPattern("HHmm",Locale.ROOT));
                    String until=values.optString("end");
                    if (!until.isEmpty()) until=LocalTime.parse(until).format(DateTimeFormatter.ofPattern("HHmm",Locale.ROOT));
                    if (from.equals(until)) throw new IllegalArgumentException();
                    body.put("start",from).put("end",until.isEmpty()?JSONObject.NULL:until).put("timeZone",timeZone);
                    title="Schedule "+clock(from)+" – "+clock(until)+" "+timeZone+"?";
                } else {
                    title="Remove charging schedule?";
                    warning="Removing the schedule may start charging immediately.";
                    body.put("start","").put("end",JSONObject.NULL).put("timeZone",timeZone);
                }
                break;
            default: return null;
        }
        return new Request(body,title,warning,send);
    }
}

package com.acefina.mydeepal.community;

import java.time.*;
import org.json.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

public final class EnergyHistoryTest {
    private static final long BASE=LocalDate.now().minusDays(1).atTime(12,0).atZone(ZoneId.systemDefault()).toEpochSecond();
    private static JSONObject row(int offset,int level,int km,int fuel,String charge) {
        return json("t",BASE+offset,"percent",level,"charge",charge,"power",false,
                "odometerKm",km,"driveReportedAt",BASE+offset,"fuelPercent",fuel);
    }
    private static JSONObject screen(EnergyHistory history) throws Exception {
        JSONObject result=new JSONObject();
        history.populate(result,new JSONObject(),"");
        return result;
    }
    private static JSONObject price(String ac,String dc,String fuel) {
        return json("currency","PKR","capacity","50","price",ac,"dcPrice",dc,"tankSize","40","petrolRate",fuel);
    }
    private static void purchase(EnergyHistory history,String key,String rate) throws Exception {
        assert history.tap("purchase",json("priceKey",key,"price",rate));
    }
    public static void main(String[] args) throws Exception {
        EnergyHistory drive=new EnergyHistory(null,"sample");
        drive.tap("previous",null);
        JSONArray rows=new JSONArray().put(row(0,80,10,20,"unplugged"))
                .put(json("t",BASE+1,"command","lock")).put(json("t",BASE+2))
                .put(row(600,70,30,20,"unplugged"));
        drive.merge(rows);
        drive.merge(rows);
        assert screen(drive).getString("kwh").equals("10%");
        JSONObject schedule=json("due",200,"interval",1000,"lead",175,"scope","sample");
        assert ServicePlan.valid(schedule,null);
        assert !ServicePlan.valid(json("due",1,"interval",200,"lead",200),null);
        assert !ServicePlan.valid(json("due",1,"interval",200,"lead",10,"completed",1),null);
        drive.updatePlan(schedule);
        JSONObject home=new JSONObject();
        drive.overview(home,json("odometerKm",30),true);
        assert home.getBoolean("serviceSoon") && home.getString("serviceLeft").equals("170 km left");
        assert home.getJSONArray("lastDrive").getString(2).equals("20 km");
        assert home.getJSONArray("lastDrive").getString(3).equals("10%");
        assert screen(drive).getString("kwh").equals("10%");
        home=new JSONObject();
        drive.overview(home,json("odometerKm",225),false);
        assert home.getString("serviceLeft").equals("25 km overdue");
        assert !home.has("lastDrive");
        try {
            drive.updatePlan(schedule.put("scope","another"));
            throw new AssertionError("Wrong vehicle accepted");
        } catch (IllegalArgumentException expected) {}
        drive.tap("powertrain",json("powertrain","batteryOnly"));
        home=new JSONObject();
        drive.overview(home,json("odometerKm",220),true);
        assert !home.has("servicePlan") && home.getJSONArray("lastDrive").getString(4).isEmpty();
        drive.tap("powertrain",json("powertrain","automatic"));
        assert screen(drive).getJSONArray("sessions").length()==1;
        drive.tap("pricing",price("50","","300"));
        assert screen(drive).getString("kwh").equals("5 kWh");
        assert screen(drive).getString("cost").equals("PKR 250");

        EnergyHistory h=new EnergyHistory(null,"sample");
        h.tap("previous",null);
        h.tap("charges",null);
        h.merge(new JSONArray().put(row(0,20,30,10,"charging_ac"))
                .put(row(150,24,30,10,"plugged")).put(row(250,24,30,10,"charging_ac"))
                .put(row(300,27,30,10,"plugged")).put(row(400,27,30,10,"charging_ac"))
                .put(row(600,30,30,10,"unplugged")).put(row(1000,30,30,30,"charging_dc"))
                .put(row(3400,60,30,30,"unplugged")).put(row(4200,60,30,40,"unplugged")));
        h.tap("pricing",price("50","","300"));
        assert screen(h).getString("cost").equals("—");
        h.tap("pricing",price("50","110","300"));
        JSONObject view=screen(h);
        assert view.getString("kwh").equals("20 kWh");
        assert view.getString("cost").equals("PKR 1,900");
        assert view.getString("chargeAverage").equals("PKR 95 / kWh");
        String key=view.getJSONArray("sessions").getJSONObject(0).getString("priceKey");
        purchase(h,key,"0");
        assert screen(h).getString("cost").equals("PKR 250");
        purchase(h,key,"120");
        h.tap("pricing",price("80","150","400"));
        assert screen(h).getString("cost").equals("PKR 2,050");
        assert screen(h).getString("chargeAverage").equals("PKR 102.5 / kWh");
        purchase(h,key,"");
        assert screen(h).getString("cost").equals("PKR 2,500");
        h.tap("drives",null);
        purchase(h,"PKR-f"+(BASE+4200),"330");
        assert screen(h).getString("fuelAverage").equals("PKR 310 / L");
        h.tap("pricing",price("80","150","400").put("currency","USD"));
        assert screen(h).getString("fuelAverage").equals("USD 400 / L");
        assert screen(h).getString("chargeAverage").equals("USD 132.5 / kWh");
        h.tap("pricing",price("80","150","400"));
        assert screen(h).getString("fuelAverage").equals("PKR 310 / L");
        JSONObject target=new JSONObject();
        h.chargeRates(target,json("battery",json("chargeState","charging_dc")));
        assert target.getDouble("targetPrice")==150;
        EnergyHistory late=new EnergyHistory(null,"sample");
        late.tap("previous",null);
        late.tap("charges",null);
        late.merge(new JSONArray().put(row(0,20,10,10,"unplugged")).put(row(300,20,10,30,"plugged"))
                .put(row(450,21,10,30,"plugged")));
        late.tap("pricing",price("50","110","300"));
        late.tap("pricing",price("50","","300").put("currency","USD"));
        late.tap("pricing",price("80","150","400"));
        assert screen(late).getString("chargeAverage").equals("PKR 50 / kWh");
        assert screen(late).getString("fuelAverage").equals("PKR 300 / L");
        late.merge(new JSONArray().put(row(900,30,10,30,"charging_dc")));
        assert screen(late).getString("chargeAverage").equals("PKR 110 / kWh");
        late.merge(new JSONArray().put(row(1000,31,10,30,"charging_ac")));
        assert !screen(late).has("chargeAverage");
        purchase(late,"PKR-c"+(BASE+300),"0");
        purchase(late,"PKR-f"+(BASE+300),"330");
        late.merge(new JSONArray().put(row(150,18,10,30,"plugged")));
        assert screen(late).getString("chargeAverage").equals("PKR 0 / kWh");
        assert screen(late).getString("fuelAverage").equals("PKR 330 / L");
        purchase(late,"PKR-c"+(BASE+150),"");
        assert !screen(late).has("chargeAverage");
        EnergyHistory join=new EnergyHistory(null,"sample");
        join.tap("previous",null);
        join.tap("charges",null);
        join.tap("pricing",price("50","110","300"));
        join.merge(new JSONArray().put(row(0,20,10,60,"charging_ac")).put(row(300,22,10,60,"plugged"))
                .put(row(4200,40,10,60,"charging_ac")).put(row(4500,42,10,60,"unplugged")));
        purchase(join,"PKR-c"+BASE,"80");
        purchase(join,"PKR-c"+(BASE+4200),"40");
        JSONArray middle=new JSONArray().put(row(2100,30,10,60,"charging_ac"));
        join.merge(middle);
        assert screen(join).getString("chargeAverage").equals("PKR 80 / kWh");
        purchase(join,"PKR-c"+BASE,"");
        join.merge(middle);
        assert screen(join).getString("chargeAverage").equals("PKR 50 / kWh");
        System.out.println("Android Energy history and pricing passed");
    }
}

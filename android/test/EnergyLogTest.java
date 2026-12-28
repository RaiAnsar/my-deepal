package com.acefina.mydeepal.community;
import org.json.*;
import java.util.List;

public final class EnergyLogTest {
    private static JSONObject row(int time,boolean power,int km,int level,int fuel) throws JSONException {
        return new JSONObject().put("t",time).put("power",power).put("odometerKm",km)
                .put("percent",level).put("fuelPercent",fuel).put("driveReportedAt",time).put("charge","unplugged");
    }
    private static List<EnergyLog.Visit> trips(JSONObject... rows) {
        return EnergyLog.visits(EnergyLog.readings(new JSONArray(java.util.Arrays.asList(rows))));
    }
    public static void main(String[] args) throws Exception {
        JSONObject parked=row(1000,false,100,90,30);
        JSONObject moving=row(1100,true,105,85,25);
        JSONObject refilled=row(1200,true,105,85,75);
        JSONObject arrived=row(1500,false,120,70,70);
        EnergyLog.Visit drive=trips(parked,moving,refilled,arrived).get(0);
        assert drive.distance==20 && drive.period(0,2000,false,"auto")==20;
        assert drive.period(0,2000,true,"auto")==10;
        assert drive.period(0,2000,true,"ev")==0;
        for (boolean fuel:new boolean[]{true,false}) {
            double first=drive.period(0,1200,fuel,"auto"),second=drive.period(1200,2000,fuel,"auto");
            assert first+second==drive.period(0,2000,fuel,"auto");
        }
        arrived.remove("driveReportedAt");
        assert Double.isNaN(trips(parked,moving,arrived).get(0).period(0,2000,true,"auto"));
        JSONObject distant=row(9000,false,500,60,20);
        List<EnergyLog.Visit> recovered=trips(parked,distant);
        assert recovered.size()==1 && recovered.get(0).gap;
        assert recovered.get(0).period(8000,9100,false,"auto")==30;
        assert !recovered.get(0).overlaps(0,8000);
        assert Double.isNaN(trips(parked,row(9000,false,500,90,20)).get(0).period(0,10000,false,"auto"));
        JSONObject on=row(1200,true,105,85,30).put("engineRunning",true);
        assert Double.isNaN(trips(parked,on,row(1500,false,120,70,30)).get(0).period(0,2000,true,"auto"));
        JSONObject plug=row(9100,false,500,60,20).put("charge","charging_ac");
        JSONObject full=row(9600,false,500,80,20).put("charge","plugged");
        EnergyLog.Visit charge=trips(distant,plug,full).get(0);
        assert !charge.drive && charge.period(9000,10000,false,"auto")==20;
        assert charge.source(50)==EnergyLog.Source.AC;
        JSONObject fast=row(9100,false,500,60,20).put("charge","plugged");
        EnergyLog.Visit inferred=trips(fast,full).get(0);
        assert inferred.source(50)==EnergyLog.Source.FAST;
        assert inferred.source(Double.NaN)==EnergyLog.Source.UNKNOWN;
        assert trips(plug,row(9550,false,500,79,20).put("charge","charging_dc")).get(0)
                .source(50)==EnergyLog.Source.CONFLICT;
        EnergyLog.Visit mixed=trips(parked,moving,row(1500,false,120,90,20)).get(0);
        assert mixed.period(0,2000,false,"auto")==0;
        assert mixed.observed(0,2000,false)==5 && mixed.observed(0,2000,true)==5;
        assert EnergyLog.observation(new JSONObject().put("t",1).put("percent",30));
        assert !EnergyLog.observation(new JSONObject().put("t",1).put("command","lock"));
        System.out.println("Android Energy regression checks passed");
    }
}

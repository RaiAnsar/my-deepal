package com.acefina.mydeepal.community;

import org.json.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

public final class HorizonTest {
    private static JSONObject report(JSONObject s) throws Exception {
        JSONObject view=json("sample",true);
        new VehicleReport().populate(view,s,new JSONArray(),22,"",false);
        return view;
    }

    public static void main(String[] args) throws Exception {
        JSONObject car=sample().put("updatedAt",1000).put("accessReportedAt",990);
        JSONObject openings=json("doors",json("driver",true),"hood",true,"trunk",true,
            "windows",json("frontRight",true),"windowsUncertain",false);
        car.put("openings",openings);
        obj(car,"battery").put("minutesToFull",221).put("currentA",12);
        JSONObject v=report(car);
        assert currentAccess(v,1889) && !currentAccess(v,1890);
        assert !currentAccess(v,999);
        assert !currentAccess(report(car.put("session","expired")),1001);
        assert !currentAccess(report(car.put("session","ok").put("accessReportedAt",1002)),1003);
        assert !currentAccess(report(car.put("accessReportedAt",0)),1001);
        assert v.getString("range").equals("552") && v.getString("rangeLabel").equals("Total range");
        assert v.getString("chargeDetail").equals("12 A · 3 h 41 min to full");
        assert v.getString("inside").equals("24°C") && v.getBoolean("isCharging");
        JSONObject battery=obj(car,"battery");
        battery.put("chargeState","charging_dc");
        assert report(car).getString("chargeDetail").equals("12 A · 3 h 41 min to full");
        battery.put("plugged",false);
        assert report(car).getString("charging").equals("Charge state unknown");
        assert report(car).getString("chargeDetail").isEmpty();
        for (String state:new String[]{"unplugged","plugged","scheduled","unknown"}) {
            battery.put("chargeState",state).put("plugged",!"unplugged".equals(state)).put("currentA",0);
            JSONObject idle=report(car);
            assert !idle.getBoolean("isCharging") && idle.getString("chargeDetail").isEmpty();
            assert idle.getString("packInfo").equals(idle.getString("charging"));
        }
        assert !v.getBoolean("doors") && v.getJSONArray("available").length()==0;
        VehicleLayers layers=new VehicleLayers(v.optJSONObject("openings"));
        assert layers.openItems.contains("Driver door") && layers.parts.contains("LF1") && layers.parts.contains("openDoor-windowsLF0");
        assert layers.parts.contains("hood1") && layers.parts.contains("trunk1") && !layers.parts.contains("windowsRF0");
        assert layers.parts.indexOf("car1")<layers.parts.indexOf("trunk1");
        VehicleLayers partial=new VehicleLayers(openings.put("windowsConflict",true).put("windowsUncertain",true));
        assert partial.windowConflict && partial.openItems.contains("Front right window");
        assert partial.parts.contains("windowsRB0");
        openings.remove("windowsUncertain");
        assert new VehicleLayers(openings).parts.contains("windowsRF0");
        assert new VehicleLayers(null).openItems.isEmpty();
        obj(car,"fuel").remove("rangeKm");
        car.put("totalRangeKm",119);
        assert report(car).getString("rangeLabel").equals("Electric range");
        car.remove("fuel");
        car.remove("totalRangeKm");
        JSONObject bev=report(car);
        assert !bev.getBoolean("fuelTank") && bev.getString("range").equals("119");
        assert bev.getString("rangeLabel").equals("Electric range");
        obj(car,"battery").remove("rangeKm");
        assert report(car).getString("range").equals("—");
    }
}

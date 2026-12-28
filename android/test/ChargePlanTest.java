package com.acefina.mydeepal.community;

import java.time.ZoneOffset;
import java.util.TimeZone;
import org.json.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

public final class ChargePlanTest {
    public static void main(String[] args) throws Exception {
        assert ChargePlan.zone(ZoneOffset.UTC).equals("GMT+00:00");
        assert ChargePlan.zone(ZoneOffset.of("+05:45")).equals("GMT+05:45");
        assert ChargePlan.zone(ZoneOffset.of("-03:30")).equals("GMT-03:30");
        assert ChargePlan.target(83)==85 && ChargePlan.target(50)==60;
        assert ChargePlan.kWh(48,80,28)==8.96;
        assert ChargePlan.kWh(89,80,28)==0;
        assert Double.isNaN(ChargePlan.kWh(101,80,28));
        assert Double.isNaN(ChargePlan.kWh(45,80,Double.NaN));
        TimeZone original=TimeZone.getDefault();
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("Asia/Karachi"));
            VehicleReport car=new VehicleReport();
            JSONObject state=sample(), view=json("sample",true);
            obj(state,"climate").put("humidityPercent",49);
            car.populate(view,state,new JSONArray(),22,"",false);
            assert view.getString("cabin").contains("49% humidity");
            assert view.getString("zone").contains("GMT+05:00");
            JSONObject body=car.command("schedule",view,state,22).body;
            assert body.getString("timeZone").equals("GMT+05:00");
            assert body.getString("start").equals("2300");
            assert body.getString("end").equals("0600");
            assert body.getString("revision").equals("sample");
            assert car.command("schedule",view.put("end",""),state,22).body.isNull("end");
            assert car.command("limitForm",json("limit","80"),state,22).body.getInt("percent")==80;
            obj(state,"capabilities").put("chargeLimit",false);
            assert car.command("limitForm",json("limit","80"),state,22)==null;
            obj(obj(state,"battery"),"schedule").remove("enabled");
            assert car.command("schedule",view,state,22)==null;
        } finally {
            TimeZone.setDefault(original);
        }
    }
}

package com.acefina.mydeepal.community;

import org.json.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

public final class VehicleControlsTest {
    public static void main(String[] args) throws Exception {
        for (String[] pair:new String[][]{
                {"doors","lock","unlock"}, {"windows","closeWindows","openWindows"}, {"trunk","closeTrunk","openTrunk"}}) {
            String key=pair[0];
            JSONArray both=accessChoices(key,key.equals("doors"),key.equals("windows"),key.equals("trunk"));
            assert both.length()==2 && both.getString(0).equals(pair[1]) && both.getString(1).equals(pair[2]);
            assert accessChoices(key,!key.equals("doors"),!key.equals("windows"),!key.equals("trunk")).length()==0;
        }
        assert accessChoices("unknown",true,true,true).length()==0;
        VehicleReport car=new VehicleReport();
        JSONObject state=sample(), view=json("sample",true,"detail","doors");
        obj(state,"capabilities").put("steeringHeat",true);
        state.put("secureControls",json("lock",true,"windows",true,"trunk",true));
        for (long at:new long[]{0,now()-18000,now()}) {
            state.put("updatedAt",at).put("accessReportedAt",at);
            car.populate(view,state,new JSONArray(),22,"",false);
            assert view.getJSONArray("available").length()==0; // A sample can never control a car.
            assert view.getBoolean("climate") && view.getBoolean("canStart") && view.getBoolean("canStop");
            assert car.command("limitForm",json("limit",90),state,22).body.getInt("percent")==90;
            for (boolean on:new boolean[]{true,false}) {
                JSONObject climate=car.command(on?"on":"off",view,state,22).body;
                assert climate.getBoolean("on")==on;
                int last=view.getJSONArray("rows").length()-1;
                JSONObject wheel=car.command("seat",json("row",last,"index",on?0:1),state,22).body;
                assert wheel.getString("type").equals("steeringHeat") && wheel.getBoolean("on")==on;
                for (int row=0;row<last;row++) {
                    JSONObject seat=car.command("seat",json("row",row,"index",on?3:0),state,22).body;
                    assert seat.getInt(seat.has("driver")?"driver":"passenger")==(on?3:0);
                }
            }
            car.populate(view,state,new JSONArray(),22,"request",true);
            assert !view.getBoolean("canStart") && view.getBoolean("canStop");
        }
    }
}

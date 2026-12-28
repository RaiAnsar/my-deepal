package com.acefina.mydeepal.community;

import java.io.IOException;
import org.json.*;

public final class LegacyDataTest {
    private static LegacyData from(JSONObject record) throws Exception {
        return new LegacyData(new JSONArray().put(record.toString()).put("studio").toString());
    }

    public static void main(String[] args) throws Exception {
        String car="c".repeat(64), view="d".repeat(64);
        JSONObject log=new JSONObject().put("rows",new JSONArray()
                .put(new JSONObject().put("t",1700000300).put("percent",45).put("fuelPercent",20)))
                .put("modes",new JSONObject().put("s1700000300","ev"))
                .put("price",52.5).put("petrolRate",259.5).put("currency","PKR");
        JSONObject record=new JSONObject().put("log",log).put("car",car).put("grantView",view);
        LegacyData data=from(record);
        assert data.car.equals(car) && data.view.isEmpty() && data.theme.equals("studio");
        assert data.log.toString().equals(log.toString()) && !data.unreadable;

        record.remove("car");
        assert from(record).unreadable; // A write guard alone cannot identify the car.
        record.put("scope",view);
        assert from(record).view.equals(view) && from(record).car.isEmpty();
        record.put("car","../untrusted");
        assert from(record).unreadable && from(record).log==null;
        record.put("car",car);
        log.getJSONArray("rows").put(JSONObject.NULL);
        assert from(record).unreadable && from(record).log==null;
        LegacyData blank=new LegacyData("[null,null]");
        assert blank.log==null && !blank.unreadable && blank.theme.equals("compact");
        assert new LegacyData("[\"broken\",null]").unreadable;
        try {
            new LegacyData("[]");
            throw new AssertionError("Missing reader result should pause the transfer");
        } catch (IOException expected) {}
        System.out.println("Legacy Energy transfer checks passed");
    }
}

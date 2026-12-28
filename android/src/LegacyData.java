package com.acefina.mydeepal.community;

import org.json.*;
import java.io.IOException;

/** Beta 3–9 stored one vehicle log. Never attach it to whichever car signs in next. */
final class LegacyData {
    final String car, view, theme;
    final JSONObject log;
    final boolean unreadable;

    private static String scope(JSONObject saved,String key) throws IOException {
        String value=saved.optString(key);
        if (!value.matches("[a-f0-9]{64}")) throw new IOException();
        return value;
    }

    LegacyData(String result) throws JSONException,IOException {
        JSONArray items=new JSONArray(result);
        if (items.length()!=2) throw new IOException();
        String appearance=items.optString(1);
        theme="milky".equals(appearance) || "studio".equals(appearance) ? appearance : "compact";
        String vehicle="",binding="";
        JSONObject history=null;
        boolean invalid=false;
        if (!items.isNull(0)) {
            // A damaged log must not strand an otherwise usable sign-in. Keep
            // the original in the old profile for recovery; never guess its owner.
            try {
                JSONObject saved=new JSONObject(items.getString(0));
                if (saved.has("car")) vehicle=scope(saved,"car");
                else binding=scope(saved,"scope");
                JSONObject candidate=saved.getJSONObject("log");
                JSONArray rows=candidate.getJSONArray("rows");
                candidate.getJSONObject("modes");
                for (int i=0;i<rows.length();i++) rows.getJSONObject(i);
                history=candidate;
            } catch (IOException | JSONException malformed) { invalid=true; }
        }
        car=vehicle;
        view=binding;
        log=history;
        unreadable=invalid;
    }
}

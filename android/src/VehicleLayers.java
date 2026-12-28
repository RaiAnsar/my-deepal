package com.acefina.mydeepal.community;

import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;

/** The distant doors sit behind the body. Draw outlines last so open panels remain legible. */
final class VehicleLayers {
    final List<String> parts = new ArrayList<>();
    private final List<String> outlines = new ArrayList<>();
    final boolean windowConflict;
    final boolean windowUnknown;
    final List<String> openItems = new ArrayList<>();

    VehicleLayers(JSONObject openings) {
        JSONObject o = openings == null ? new JSONObject() : openings;
        JSONObject doors = VehicleReport.obj(o,"doors");
        windowConflict = o.optBoolean("windowsConflict");
        windowUnknown = o.optBoolean("windowsUncertain",true);
        // The provider clears conflicting positions individually. Keep warnings for the
        // other verified windows, but never rely on legacy reports without this marker.
        JSONObject windows = o.isNull("windowsUncertain") ? new JSONObject() : VehicleReport.obj(o,"windows");
        String[] keys = {"driver","passenger","rearLeft","rearRight","frontLeft","frontRight","rearLeft","rearRight"};
        String[] names = {"Driver door","Passenger door","Rear left door","Rear right door",
                          "Front left window","Front right window","Rear left window","Rear right window"};
        for (int i=0;i<keys.length;i++) if ((i<4 ? doors : windows).optBoolean(keys[i])) openItems.add(names[i]);
        door("RB",doors.optBoolean("rearRight"),windows.optBoolean("rearRight"));
        door("RF",doors.optBoolean("passenger"),windows.optBoolean("frontRight"));
        boolean trunk = o.optBoolean("trunk"), hood = o.optBoolean("hood");
        if (!trunk) parts.add("trunk0");
        parts.add("car1");
        if (trunk) parts.add("trunk1");
        parts.add(hood ? "hood1" : "hood0");
        if (trunk) openItems.add("Trunk");
        if (hood) openItems.add("Hood");
        door("LB",doors.optBoolean("rearLeft"),windows.optBoolean("rearLeft"));
        door("LF",doors.optBoolean("driver"),windows.optBoolean("frontLeft"));
        parts.addAll(outlines);
    }

    private void door(String side, boolean ajar, boolean window) {
        if (!window) parts.add((ajar ? "openDoor-" : "")+"windows"+side+"0");
        parts.add(side+(ajar ? "1" : "0"));
        if (ajar) outlines.add(side+"0-outline");
    }
}

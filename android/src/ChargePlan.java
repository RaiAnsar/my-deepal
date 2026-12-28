package com.acefina.mydeepal.community;

import java.time.ZoneOffset;
import java.util.Locale;

final class ChargePlan {
    private ChargePlan() {}

    // Charging schedules use a fixed UTC offset. The service rejects IANA zone IDs.
    static String zone(ZoneOffset offset) {
        int seconds=offset.getTotalSeconds();
        if (Math.abs(seconds)>14*3600 || seconds%900!=0) throw new IllegalArgumentException();
        int minutes=Math.abs(seconds)/60;
        return String.format(Locale.ROOT,"GMT%s%02d:%02d",seconds<0?"-":"+",minutes/60,minutes%60);
    }

    static int target(int reported) {
        return Math.min(100,Math.max(60,Math.round(reported/5f)*5));
    }

    static double kWh(double level,int target,double capacity) {
        if (!(level>=0 && level<=100 && target>=0 && target<=100 && capacity>0 && capacity<=1000))
            return Double.NaN;
        return Math.max(0,target-level)*capacity/100;
    }
}

package com.acefina.mydeepal.community;

import org.json.JSONObject;

/** Owner-entered odometer schedule. A reading alone never completes a service. */
final class ServicePlan {
    static boolean valid(JSONObject plan, JSONObject old) {
        if (plan==null) return false;
        int due=plan.optInt("due",-1), interval=plan.optInt("interval",-1);
        int lead=plan.optInt("lead",-1), last=plan.optInt("completed",-1);
        int previous=old==null?-1:old.optInt("completed",-1);
        return due>=1 && due<=9999999 && interval>=1 && interval<=999999 &&
                lead>=0 && lead<interval && last>=previous && last<due;
    }
}

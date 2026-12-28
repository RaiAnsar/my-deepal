package com.acefina.mydeepal.community;

/** Times from the saved report are Unix seconds. Never renew charging on an old poll. */
final class ChargingReport {
    static final long CLOCK_SKEW_SECONDS = 120;
    static final long FRESH_SECONDS = 30 * 60;

    static long remainingMillis(boolean charging, int percent, long reported, long now) {
        if (!charging || percent < 0 || percent > 100 || reported <= 0 || reported > now + CLOCK_SKEW_SECONDS) return 0;
        return Math.max(0, FRESH_SECONDS - Math.max(0, now - reported)) * 1000;
    }

    static boolean accepts(long report, long poll, long previousReport, long previousPoll) {
        return report >= previousReport && (report > previousReport || poll >= previousPoll);
    }
}

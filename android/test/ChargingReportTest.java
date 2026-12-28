package com.acefina.mydeepal.community;

public final class ChargingReportTest {
    public static void main(String[] args) {
        assert ChargingReport.remainingMillis(true, 55, 1000, 1000) == 1800000;
        assert ChargingReport.remainingMillis(true, 55, 1000, 1900) == 900000;
        assert ChargingReport.remainingMillis(true, 55, 1000, 2800) == 0;
        assert ChargingReport.remainingMillis(false, 70, 1000, 1010) == 0;
        assert ChargingReport.remainingMillis(true, -1, 1000, 1010) == 0;
        assert ChargingReport.remainingMillis(true, 55, 1010, 1000) == 1800000;
        assert ChargingReport.remainingMillis(true, 55, 1121, 1000) == 0;
        assert !ChargingReport.accepts(10, 20, 15, 16);
        assert !ChargingReport.accepts(15, 16, 15, 20);
        assert ChargingReport.accepts(15, 21, 15, 20);
    }
}

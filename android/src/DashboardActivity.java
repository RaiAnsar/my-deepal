package com.acefina.mydeepal.community;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.widget.*;
import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;

/** Packaged dashboard. Only JSON requests leave the app, to the My Deepal service. */
public final class DashboardActivity extends Activity {
    private FrameLayout root;
    private NativeDashboard dashboard;
    private VehicleControls controls;
    private AppUpdates appUpdates;
    static final String HOSTED = "https://deepal.raiansar.workers.dev";
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        root = new FrameLayout(this);
        // Android 10 only has the activity-wide opt-out. Keep sign-in and
        // vehicle details out of system content capture on every screen.
        if (android.os.Build.VERSION.SDK_INT == 29) {
            android.view.contentcapture.ContentCaptureManager capture =
                    getSystemService(android.view.contentcapture.ContentCaptureManager.class);
            if (capture != null) capture.setContentCaptureEnabled(false);
        } else {
            root.setImportantForContentCapture(android.view.View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        }
        root.setBackgroundColor(Color.rgb(11,16,21));
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        setContentView(root);
        if (android.os.Build.VERSION.SDK_INT >= 33)
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(0, this::onBackPressed);
        appUpdates = new AppUpdates(this);
    }

    private boolean started,resumed;
    private void openDashboard() {
        if (dashboard!=null) return;
        root.removeAllViews();
        if (LegacyUpgrade.pending()) {
            Button progress=new Button(this);
            progress.setAllCaps(false);
            progress.setText("Moving your sign-in and Energy history…");
            progress.setEnabled(false);
            root.addView(progress,new FrameLayout.LayoutParams(-1,-2,android.view.Gravity.CENTER));
            LegacyUpgrade.start(this).whenComplete((done,failure)->{
                if (isDestroyed() || isFinishing()) return;
                if (failure==null) openDashboard();
                else {
                    progress.setText("Transfer paused. Keep My Deepal installed. Check free space and Android System WebView, then tap to retry.");
                    progress.setEnabled(true);
                    progress.setOnClickListener(v->openDashboard());
                }
            });
            return;
        }
        // The offline transfer can finish after the user left. Defer the
        // first live read until this screen is visible again.
        if (!started) return;
        dashboard = new NativeDashboard(this,root);
        controls = new VehicleControls(this, () -> dashboard.client.refresh());
        dashboard.client.start();
        ReportJob.refreshIfEnabled(this);
        controls.onStart();
        if (resumed) dashboard.resume();
    }

    // Only native click listeners can launch a privileged screen. VehicleControls
    // rechecks the account, foreground and confirmation before any car request.
    void openTool(String action, String owner) {
        if (isFinishing() || isDestroyed() || !hasWindowFocus()) return;
        switch (action) {
            case "background": ReportJob.configure(this); break;
            case "appIcon": AppIcon.choose(this); break;
            case "appUpdate": appUpdates.check(true); break;
            case "scan": startActivity(new Intent(this,DiagnosticsActivity.class)); break;
            case "setup": case "lock": case "unlock": case "openWindows": case "closeWindows":
            case "openTrunk": case "closeTrunk":
                if (owner.matches("[0-9a-f]{64}")) controls.start(action,owner);
                break;
        }
    }

    @Override public void onBackPressed() {
        if (dashboard == null || !dashboard.back()) finish();
    }

    @Override protected void onResume() {
        resumed=true;
        super.onResume();
        if (dashboard != null) dashboard.resume();
    }

    @Override protected void onStart() {
        started=true;
        super.onStart();
        if (dashboard!=null) controls.onStart();
        else if (root.getChildCount()==0) openDashboard();
        appUpdates.start();
        handleUpdateIntent(getIntent());
    }

    @Override protected void onPause() {
        resumed=false;
        super.onPause();
    }

    @Override protected void onStop() {
        started=resumed=false;
        if (dashboard != null) dashboard.pause();
        appUpdates.stop();
        if (controls != null) controls.onStop();
        super.onStop();
    }

    private void handleUpdateIntent(Intent intent) {
        if (AppUpdates.ACTION_CHECK.equals(intent.getAction())) {
            intent.setAction(Intent.ACTION_MAIN);
            appUpdates.check(true);
        }
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (appUpdates.isVisible()) handleUpdateIntent(intent);
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(request, permissions, results);
        if (request == 14 && results.length > 0 && results[0] == android.content.pm.PackageManager.PERMISSION_GRANTED)
            ReportJob.refreshIfEnabled(this);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == AppUpdates.INSTALL_PERMISSION) appUpdates.permissionResult();
    }

    @Override public void onDestroy() {
        if (controls != null) controls.cancel();
        if (dashboard != null) dashboard.detach();
        super.onDestroy();
    }
}

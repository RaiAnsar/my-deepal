package com.acefina.mydeepal.community;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.*;
import android.widget.*;
import java.io.IOException;
import java.util.Collections;

/** Packaged dashboard. Only JSON requests leave the app, to the My Deepal service. */
public final class DashboardActivity extends Activity {
    private WebView browser;
    private FrameLayout root;
    private VehicleControls controls;
    private AppUpdates appUpdates;
    static final String HOSTED = "https://deepal.raiansar.workers.dev";
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(11,16,21));
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        setContentView(root);
        if (android.os.Build.VERSION.SDK_INT >= 33)
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(0, this::onBackPressed);
        open(HOSTED);
        appUpdates = new AppUpdates(this);
        ReportJob.refreshIfEnabled(this);
    }

    private void open(String origin) {
        root.removeAllViews();
        browser = new WebView(this);
        controls = new VehicleControls(this, () -> browser.evaluateJavascript(
                "if (!busy && token && !sample) work(async()=>render(await request('state')));",null));
        WebSettings settings = browser.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        try { settings.setUserAgentString(settings.getUserAgentString() + " MyDeepalAndroid/" + AppUpdates.installed(this) + " MyDeepalIcons/1"); }
        catch (android.content.pm.PackageManager.NameNotFoundException ignored) {}
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false);
        browser.setWebViewClient(new WebViewClient() {
            private WebResourceResponse blocked() {
                return new WebResourceResponse("text/plain","UTF-8",403,"Blocked",Collections.emptyMap(),null);
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                String link = request.getUrl().toString();
                if (request.isForMainFrame() && request.hasGesture() && !request.isRedirect() &&
                        link.startsWith(origin + "/controls/")) {
                    String target = link.substring((origin + "/controls/").length());
                    if (target.matches("(lock|unlock|openWindows|closeWindows|openTrunk|closeTrunk|setup)#[0-9a-f]{64}"))
                        controls.start(target.split("#")[0], request.getUrl().getFragment());
                    return true;
                }
                if (request.isForMainFrame() && request.hasGesture() &&
                        request.getUrl().toString().equals(origin + "/updates")) {
                    ReportJob.configure(DashboardActivity.this);
                    return true;
                }
                if (request.isForMainFrame() && request.hasGesture() && !request.isRedirect() &&
                        link.equals(origin + "/app-icon")) {
                    AppIcon.choose(DashboardActivity.this);
                    return true;
                }
                if (request.isForMainFrame() && request.hasGesture() && !request.isRedirect() &&
                        link.equals(origin + "/app-updates")) {
                    appUpdates.check(true);
                    return true;
                }
                if (request.isForMainFrame() && request.hasGesture() &&
                        request.getUrl().toString().equals(origin + "/diagnostics")) {
                    startActivity(new android.content.Intent(DashboardActivity.this, DiagnosticsActivity.class));
                    return true;
                }
                return !request.getUrl().toString().equals(origin + "/");
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (!uri.toString().startsWith(origin + "/")) return blocked();
                String path = uri.getEncodedPath();
                // Invalidate background access as soon as a session could rotate.
                if (path.equals("/community/v1/logout") || path.equals("/community/v1/login/verify"))
                    runOnUiThread(() -> { controls.cancel(); ReportJob.disable(DashboardActivity.this); });
                if (!request.isForMainFrame() &&
                        path.matches("/community/v1/(state|events|history|command|login/request|login/verify|logout)")) return null;
                String file, type;
                if (path.matches("/s05/[A-Za-z0-9]+[.]png")) {
                    file=path.substring(1); type="image/png";
                } else
                switch (path) {
                    case "/": file="index.html"; type="text/html"; break;
                    case "/style.css": file="style.css"; type="text/css"; break;
                    case "/client.js": case "/energy.js": case "/dashboard.js": file=path.substring(1); type="text/javascript"; break;
                    case "/studio-cabin.webp": case "/studio-seat.webp": file=path.substring(1); type="image/webp"; break;
                    case "/car-top.png": case "/icon.png": case "/car.png": file=path.substring(1); type="image/png"; break;
                    case "/manifest.webmanifest": file="manifest.webmanifest"; type="application/manifest+json"; break;
                    default: return blocked();
                }
                try {
                    return new WebResourceResponse(type, type.startsWith("image/") ? null : "UTF-8", getAssets().open(file));
                } catch (IOException e) { return blocked(); }
            }
        });
        root.addView(browser);
        browser.loadUrl(origin + "/");
    }

    @Override public void onBackPressed() {
        if (browser == null) { finish(); return; }
        WebView page = browser;
        page.evaluateJavascript("(() => { const d = document.querySelector('dialog[open]');" +
                "if (d) { d.close(); return true; } return typeof busy !== 'undefined' && busy; })()",
                handled -> { if (page == browser && !isDestroyed() && !"true".equals(handled)) finish(); });
    }

    @Override protected void onStart() {
        super.onStart();
        if (controls != null) controls.onStart();
        appUpdates.start();
        handleUpdateIntent(getIntent());
    }

    @Override protected void onStop() {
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
        if (browser != null) { root.removeAllViews(); browser.destroy(); }
        super.onDestroy();
    }
}

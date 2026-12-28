package com.acefina.mydeepal.community;

import android.content.*;
import android.os.*;
import android.webkit.*;
import android.widget.Toast;
import java.io.*;
import java.util.concurrent.*;

/**
 * One-shot read of the previous APK's private origin. A blank, offline document
 * is the supported way to read DOM storage without depending on Chromium's disk
 * format. No page, bridge, credential or API call runs through this reader.
 */
final class LegacyUpgrade {
    private static final String ORIGIN=DashboardActivity.HOSTED+"/";
    private static final String READ="[localStorage.getItem('mydeepal.energy.v1'),localStorage.getItem('mydeepal.theme')]";
    private static final Handler main=new Handler(Looper.getMainLooper());
    private static volatile boolean pending;
    private static CompletableFuture<Void> running;
    private final Context app;
    private final CompletableFuture<Void> result=new CompletableFuture<>();
    private WebView reader;
    private boolean saving, imported, unreadableLog;
    private final Runnable timeout=()->finish(false);

    static void initialize(Context app) {
        // The earlier releases all used the default WebView profile. A fresh
        // install has no profile and never needs an Android WebView provider.
        pending=!marker(app).exists() && new File(app.getDataDir(),"app_webview").isDirectory();
    }

    private static File marker(Context app) {
        return new File(app.getNoBackupFilesDir(),"native-transfer-v1");
    }

    static boolean pending() { return pending; }

    // All callers join one import, even across Activity recreation.
    static CompletableFuture<Void> start(Context context) {
        if (running==null) {
            LegacyUpgrade upgrade=new LegacyUpgrade(context.getApplicationContext());
            running=upgrade.result;
            main.post(upgrade::open);
        }
        return running;
    }

    private LegacyUpgrade(Context context) { app=context; }

    private void open() {
        try {
            reader=new WebView(app);
            WebSettings settings=reader.getSettings();
            settings.setBlockNetworkLoads(true);
            settings.setAllowContentAccess(false);
            settings.setAllowFileAccess(false);
            settings.setDomStorageEnabled(true);
            settings.setJavaScriptEnabled(true);
            reader.setWebViewClient(new WebViewClient() {
                @Override public boolean shouldOverrideUrlLoading(WebView page,WebResourceRequest request) {
                    return true;
                }
                @Override public boolean onRenderProcessGone(WebView page,RenderProcessGoneDetail detail) {
                    if (!saving) finish(false);
                    else destroy();
                    return true;
                }
                @Override public void onPageFinished(WebView page,String url) {
                    if (page!=reader || saving || !ORIGIN.equals(url)) return;
                    page.evaluateJavascript(READ,LegacyUpgrade.this::copy);
                }
            });
            main.postDelayed(timeout,30000);
            reader.loadDataWithBaseURL(ORIGIN,"<html><body></body></html>","text/html","UTF-8",null);
        } catch (RuntimeException unavailable) { finish(false); }
    }

    static String session(String header) throws IOException {
        if (header==null) return "";
        for (String part:header.split("; *")) {
            if (NativeSession.valid(part)) return part;
            if (part.startsWith("__Host-mydeepal=")) throw new IOException();
        }
        return "";
    }

    private void copy(String data) {
        if (saving || result.isDone()) return;
        saving=true;
        main.removeCallbacks(timeout);
        new Thread(()->{
            try {
                File started=new File(app.getNoBackupFilesDir(),"transfer-started");
                boolean resuming=started.exists();
                String current=NativeSession.read();
                // A preview may have signed out or cleared history. Leave any
                // unreadable preview grant for the normal sign-in recovery UI.
                if (resuming || ("".equals(current) && !NativeSession.hasNativeKey() && !EnergyHistory.exists(app))) {
                    if (!resuming && !started.createNewFile()) throw new IOException();
                    if (current==null) {
                        NativeSession.resetUnreadable();
                        current="";
                    }
                    String grant=session(CookieManager.getInstance().getCookie(ORIGIN));
                    LegacyData old=new LegacyData(data);
                    unreadableLog=old.unreadable;
                    EnergyHistory.importLog(app,old);
                    SharedPreferences prefs=app.getSharedPreferences("appearance",Context.MODE_PRIVATE);
                    if (!prefs.edit().putString("theme",old.theme).commit()) throw new IOException();
                    if (current.isEmpty() && !grant.isEmpty()) NativeSession.replace("",grant);
                    imported=true;
                }
                if (!marker(app).createNewFile()) throw new IOException();
                started.delete();
                main.post(this::retire);
            } catch (Exception unavailable) { main.post(()->finish(false)); }
        },"local-transfer").start();
    }

    // The marker prevents replay even if Android stops us during cleanup.
    private void retire() {
        try {
            CookieManager.getInstance().setCookie(ORIGIN,
                    "__Host-mydeepal=; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Strict");
            if (imported && !unreadableLog && reader!=null) {
                main.postDelayed(()->finish(true),3000);
                reader.evaluateJavascript("localStorage.removeItem('mydeepal.energy.v1');"+
                        "localStorage.removeItem('mydeepal.theme')",ignored->finish(true));
                return;
            }
        } catch (RuntimeException unavailable) { /* The verified native copy is ready. */ }
        if (unreadableLog) Toast.makeText(app,
                "Some saved Energy data couldn’t be read. The original is still on this phone.",Toast.LENGTH_LONG).show();
        finish(true);
    }

    private void destroy() {
        WebView old=reader;
        reader=null;
        if (old!=null) old.destroy();
    }

    private void finish(boolean success) {
        if (result.isDone()) return;
        main.removeCallbacks(timeout);
        destroy();
        pending=!success;
        running=null;
        if (success) result.complete(null);
        else result.completeExceptionally(new IOException("Transfer incomplete"));
    }
}

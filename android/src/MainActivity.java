package com.acefina.mydeepal.community;

import android.app.Activity;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.*;
import android.widget.*;
import java.io.IOException;
import java.util.Collections;

/** Packaged dashboard. Only JSON requests leave the app, to the My Deepal service. */
public final class MainActivity extends Activity {
    private WebView browser;
    private FrameLayout root;
    private static final String HOSTED = "https://deepal.raiansar.workers.dev";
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
    }

    private void open(String origin) {
        root.removeAllViews();
        browser = new WebView(this);
        WebSettings settings = browser.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptEnabled(true);
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false);
        browser.setWebViewClient(new WebViewClient() {
            private WebResourceResponse blocked() {
                return new WebResourceResponse("text/plain","UTF-8",403,"Blocked",Collections.emptyMap(),null);
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return !request.getUrl().toString().equals(origin + "/");
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (!uri.toString().startsWith(origin + "/")) return blocked();
                String path = uri.getEncodedPath();
                if (!request.isForMainFrame() &&
                        path.matches("/community/v1/(state|command|login/request|login/verify|logout)")) return null;
                String file, type;
                switch (path) {
                    case "/": file="index.html"; type="text/html"; break;
                    case "/style.css": file="style.css"; type="text/css"; break;
                    case "/client.js": file="client.js"; type="text/javascript"; break;
                    case "/icon.png": case "/car.png": file=path.substring(1); type="image/png"; break;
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

    @Override public void onDestroy() {
        if (browser != null) { root.removeAllViews(); browser.destroy(); }
        super.onDestroy();
    }
}

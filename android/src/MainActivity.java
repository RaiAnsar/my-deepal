package com.acefina.mydeepal.community;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.webkit.*;
import android.widget.*;
import java.io.IOException;
import java.net.URI;
import java.util.Locale;
import java.util.Collections;

/** Packaged dashboard. Only JSON requests leave the app, to the owner's HTTPS service. */
public final class MainActivity extends Activity {
    private WebView browser;
    private FrameLayout root;
    private static final String SAMPLE = "sample.invalid";
    private static final int TEAL = Color.rgb(91,223,207);
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }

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
        setup();
    }

    private TextView label(String text, int size, int color) {
        TextView v = new TextView(this);
        v.setText(text);
        v.setTextSize(size);
        v.setTextColor(color);
        v.setPadding(0,dp(10),0,dp(10));
        return v;
    }

    private Button button(String caption) {
        Button b = new Button(this);
        b.setText(caption);
        b.setAllCaps(false);
        b.setTextSize(17);
        b.setTypeface(Typeface.DEFAULT_BOLD);
        b.setMinHeight(dp(52));
        return b;
    }

    private void setup() {
        root.removeAllViews();
        if (browser != null) { browser.destroy(); browser = null; }
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setGravity(Gravity.CENTER_VERTICAL);
        panel.setPadding(dp(26),dp(28),dp(26),dp(28));
        ImageView icon = new ImageView(this);
        icon.setImageResource(getApplicationInfo().icon);
        panel.addView(icon,dp(62),dp(62));
        TextView title = label("My Deepal",36,Color.WHITE);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        panel.addView(title);
        panel.addView(label("Connect your own service",19,TEAL));
        panel.addView(label("Enter the HTTPS address of the Worker you control. Only use your own deployment. Its operator can access your vehicle.",16,Color.LTGRAY));
        EditText url = new EditText(this);
        url.setHint("https://my-deepal.example.workers.dev");
        url.setText(getPreferences(MODE_PRIVATE).getString("origin",""));
        url.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        url.setSingleLine();
        url.setTextSize(16);
        url.setMinHeight(dp(60));
        panel.addView(url);
        Button connect = button("Continue");
        connect.setBackgroundTintList(android.content.res.ColorStateList.valueOf(TEAL));
        connect.setTextColor(Color.BLACK);
        panel.addView(connect);
        Button demo = button("Explore a sample car");
        demo.setTextColor(TEAL);
        demo.setBackgroundColor(Color.TRANSPARENT);
        panel.addView(demo);
        connect.setOnClickListener(v -> {
            String origin = origin(url.getText().toString().trim());
            if (origin == null) { url.setError("Enter just an HTTPS host without a path, token or port."); return; }
            getPreferences(MODE_PRIVATE).edit().putString("origin", origin).apply();
            open(origin);
        });
        demo.setOnClickListener(v -> open("https://" + SAMPLE));
        scroll.addView(panel);
        root.addView(scroll);
    }

    private static String origin(String input) {
        try {
            URI uri = URI.create(input);
            String host = uri.getHost();
            if (host == null || !host.contains(".") || !"https".equalsIgnoreCase(uri.getScheme())) return null;
            String origin = "https://" + host.toLowerCase(Locale.ROOT);
            return input.equalsIgnoreCase(origin) || input.equalsIgnoreCase(origin + "/") ? origin : null;
        } catch (IllegalArgumentException ex) { return null; }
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
        CookieManager.getInstance().setAcceptCookie(false);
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
                if (!request.isForMainFrame() && !SAMPLE.equals(uri.getHost()) &&
                        path.matches("/v1/(state|command|login/request|login/verify)")) return null;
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
                handled -> { if (page == browser && !isDestroyed() && !"true".equals(handled)) setup(); });
    }

    @Override public void onDestroy() {
        if (browser != null) { root.removeAllViews(); browser.destroy(); }
        super.onDestroy();
    }
}

package com.acefina.mydeepal.community;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.*;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import android.widget.Toast;
import java.io.*;
import java.net.URI;
import java.net.URL;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

/** Checks the public release channel without sending any account or vehicle data. */
final class AppUpdates {
    static final String ACTION_CHECK = "com.acefina.mydeepal.community.CHECK_UPDATE";
    static final String CHANNEL = "app-updates";
    static final int NOTIFICATION = 2301, INSTALL_PERMISSION = 2302;
    private static final String RELEASES = "https://api.github.com/repos/RaiAnsar/my-deepal/releases?per_page=30";
    private final Activity activity;
    private boolean checking, installing, visible;
    private boolean manualCheck;
    private long lastCheck;
    private UpdateRelease awaitingPermission, downloadedRelease;
    private AlertDialog updateDialog;

    AppUpdates(Activity activity) { this.activity = activity; }

    static long installed(Context context) throws PackageManager.NameNotFoundException {
        return context.getPackageManager().getPackageInfo(context.getPackageName(), 0).getLongVersionCode();
    }

    static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("app_updates", Context.MODE_PRIVATE);
    }

    static NotificationChannel channel(Context context) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        NotificationChannel channel = new NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT);
        if (manager == null) return null;
        manager.createNotificationChannel(channel);
        return manager.getNotificationChannel(CHANNEL);
    }

    static boolean notificationsEnabled(Context context) {
        try {
            NotificationManager manager = context.getSystemService(NotificationManager.class);
            if (manager == null || !manager.areNotificationsEnabled()) return false;
            NotificationChannel updates = channel(context);
            return updates != null && updates.getImportance() != NotificationManager.IMPORTANCE_NONE;
        } catch (RuntimeException unavailable) {
            return false;
        }
    }

    private void clearNotification() {
        try {
            NotificationManager manager = activity.getSystemService(NotificationManager.class);
            if (manager != null) manager.cancel(NOTIFICATION);
        } catch (RuntimeException unavailable) {
            android.util.Log.w("MyDeepal", "Could not dismiss update notification");
        }
    }

    static UpdateRelease latest(Context context) throws Exception {
        HttpsURLConnection connection = connect(new URL(RELEASES));
        JSONArray releases;
        try {
            connection.setRequestProperty("Accept", "application/vnd.github+json");
            if (connection.getResponseCode() != 200) throw new IOException();
            try (InputStream in = connection.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192];
                int count;
                while ((count = in.read(buffer)) != -1) {
                    if (out.size() + count > 2 * 1024 * 1024) throw new IOException();
                    out.write(buffer, 0, count);
                }
                releases = new JSONArray(out.toString("UTF-8"));
            }
        } finally { connection.disconnect(); }
        long current = installed(context);
        UpdateRelease newest = null;
        for (int i = 0; i < releases.length(); i++) {
            JSONObject release = releases.getJSONObject(i);
            if (release.optBoolean("draft", true)) continue;
            JSONArray assets = release.optJSONArray("assets");
            if (assets == null) continue;
            for (int j = 0; j < assets.length(); j++) {
                JSONObject asset = assets.getJSONObject(j);
                if (!"MyDeepal.apk".equals(asset.optString("name")) || !"uploaded".equals(asset.optString("state"))) continue;
                UpdateRelease candidate = UpdateRelease.from(release.optString("tag_name"),
                        asset.optString("browser_download_url"), asset.optString("digest"), asset.optLong("size"), current);
                if (candidate != null && (newest == null || candidate.build > newest.build)) newest = candidate;
            }
        }
        return newest;
    }

    private static HttpsURLConnection connect(URL url) throws IOException {
        HttpsURLConnection connection = (HttpsURLConnection) url.openConnection();
        connection.setInstanceFollowRedirects(false);
        connection.setUseCaches(false);
        connection.setConnectTimeout(12000);
        connection.setReadTimeout(15000);
        connection.setRequestProperty("User-Agent", "MyDeepalAndroid-Updates");
        return connection;
    }

    void start() {
        visible = true;
        UpdateJob.schedule(activity);
        try {
            long current = installed(activity);
            if (prefs(activity).getLong("notified", 0) <= current)
                clearNotification();
            if (prefs(activity).getLong("pending", 0) <= current) clearPending();
        } catch (PackageManager.NameNotFoundException ignored) {}
        if (downloadedRelease != null) {
            openInstaller();
        } else if (awaitingPermission == null && (prefs(activity).getLong("pending", 0) > 0 ||
                System.currentTimeMillis() - lastCheck >= 60 * 60 * 1000L)) {
            check(false);
        }
    }

    void stop() { visible = false; }

    boolean isVisible() { return visible; }

    void check(boolean manual) {
        if (installing || awaitingPermission != null || updateDialog != null) return;
        manualCheck |= manual;
        if (checking) return;
        checking = true;
        new Thread(() -> {
            UpdateRelease release = null;
            boolean success = false;
            try { release = latest(activity); success = true; } catch (Exception ignored) {}
            final UpdateRelease result = release;
            final boolean received = success;
            activity.runOnUiThread(() -> {
                checking = false;
                boolean requested = manualCheck;
                manualCheck = false;
                if (!visible || activity.isFinishing() || activity.isDestroyed()) return;
                if (received) lastCheck = System.currentTimeMillis();
                if (result != null && (requested || result.build > prefs(activity).getLong("prompted", 0) ||
                        prefs(activity).getLong("pending", 0) > 0)) {
                    prefs(activity).edit().putLong("prompted", result.build).putLong("notified", result.build).apply();
                    clearNotification();
                    show(result);
                } else if (requested) {
                    AlertDialog.Builder dialog = new AlertDialog.Builder(activity).setTitle("App updates")
                            .setMessage(received ? "You're using the latest published version of My Deepal." :
                                    "Couldn’t check for updates. Try again when connected.")
                            .setPositiveButton("Done", null);
                    if (!notificationsEnabled(activity)) dialog.setNeutralButton("Enable alerts", (d,w) -> enableAlerts());
                    dialog.show();
                }
                if (received && result == null) clearPending();
            });
        }, "app-update-check").start();
    }

    private void enableAlerts() {
        boolean canPrompt = !prefs(activity).getBoolean("notificationPermissionRequested", false) ||
                activity.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS);
        if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && canPrompt) {
            prefs(activity).edit().putBoolean("notificationPermissionRequested", true).apply();
            activity.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 15);
        } else {
            NotificationManager manager = activity.getSystemService(NotificationManager.class);
            boolean appEnabled = manager != null && manager.areNotificationsEnabled();
            Intent settings = new Intent(appEnabled ? Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS : Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.getPackageName());
            if (appEnabled) settings.putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL);
            activity.startActivity(settings);
        }
    }

    private void show(UpdateRelease release) {
        AlertDialog.Builder dialog = new AlertDialog.Builder(activity).setTitle("My Deepal update available")
                .setMessage("Beta " + release.build + " is ready. Download it and confirm the update with Android.")
                .setNegativeButton("Later", (d,w) -> clearPending())
                .setOnCancelListener(d -> clearPending())
                .setPositiveButton("Download & install", (d,w) -> install(release));
        if (!notificationsEnabled(activity)) dialog.setNeutralButton("Enable alerts", (d,w) -> {
            clearPending();
            enableAlerts();
        });
        updateDialog = dialog.create();
        updateDialog.setOnDismissListener(d -> updateDialog = null);
        updateDialog.show();
    }

    private void install(UpdateRelease release) {
        if (installing) return;
        prefs(activity).edit().putLong("pending", release.build).apply();
        if (!activity.getPackageManager().canRequestPackageInstalls()) {
            awaitingPermission = release;
            new AlertDialog.Builder(activity).setTitle("Allow app updates")
                    .setMessage("Android needs permission for My Deepal to open its signed update. You'll still confirm each installation.")
                    .setNegativeButton("Cancel", (d,w) -> cancelPermission())
                    .setOnCancelListener(d -> cancelPermission())
                    .setPositiveButton("Open settings", (d,w) -> {
                        try {
                            activity.startActivityForResult(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:" + activity.getPackageName())), INSTALL_PERMISSION);
                        } catch (ActivityNotFoundException e) { cancelPermission(); toast("Use Android settings to allow installation."); }
                    }).show();
            return;
        }
        installing = true;
        Toast.makeText(activity, "Downloading the signed update…", Toast.LENGTH_LONG).show();
        new Thread(() -> {
            boolean ready = false;
            try { download(release); ready = true; } catch (Exception ignored) {}
            final boolean downloaded = ready;
            activity.runOnUiThread(() -> {
                installing = false;
                if (activity.isFinishing() || activity.isDestroyed()) return;
                if (!downloaded) {
                    if (visible) toast("Couldn’t download or verify the update. Check for updates again.");
                    return;
                }
                downloadedRelease = release;
                if (visible) openInstaller();
            });
        }, "app-update-download").start();
    }

    void permissionResult() {
        UpdateRelease release = awaitingPermission;
        awaitingPermission = null;
        if (release != null && activity.getPackageManager().canRequestPackageInstalls()) install(release);
        else if (release != null) clearPending();
    }

    private void cancelPermission() {
        awaitingPermission = null;
        clearPending();
    }

    private void clearPending() { prefs(activity).edit().remove("pending").apply(); }

    private void openInstaller() {
        UpdateRelease release = downloadedRelease;
        downloadedRelease = null;
        Uri uri = UpdateFileProvider.uri(activity);
        Intent install = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        install.setClipData(ClipData.newRawUri("My Deepal update", uri));
        try {
            if (!activity.getPackageManager().canRequestPackageInstalls()) {
                install(release);
                return;
            }
            activity.startActivity(install);
            clearPending();
        } catch (ActivityNotFoundException | SecurityException e) { toast("Android couldn't open the package installer."); }
    }

    private void toast(String message) { Toast.makeText(activity, message, Toast.LENGTH_LONG).show(); }

    private HttpsURLConnection openAPK(String address) throws Exception {
        URI uri = URI.create(address);
        for (int i = 0; i < 5 && UpdateRelease.allowedDownload(uri); i++) {
            HttpsURLConnection connection = connect(uri.toURL());
            boolean opened = false;
            try {
                int status = connection.getResponseCode();
                if (status == 200) {
                    opened = true;
                    return connection;
                }
                String next = connection.getHeaderField("Location");
                if (status < 300 || status >= 400 || next == null) break;
                uri = uri.resolve(next);
            } finally {
                if (!opened) connection.disconnect();
            }
        }
        throw new IOException();
    }

    private void download(UpdateRelease release) throws Exception {
        File target = UpdateFileProvider.file(activity);
        File temp = File.createTempFile("deepal-update-", ".apk", activity.getCacheDir());
        try {
            MessageDigest hash = MessageDigest.getInstance("SHA-256");
            long total = 0;
            HttpsURLConnection connection = openAPK(release.url);
            try (InputStream in = connection.getInputStream(); FileOutputStream out = new FileOutputStream(temp)) {
                byte[] buffer = new byte[8192];
                int count;
                while ((count = in.read(buffer)) != -1) {
                    total += count;
                    if (total > release.size) throw new IOException();
                    hash.update(buffer, 0, count);
                    out.write(buffer, 0, count);
                }
            } finally { connection.disconnect(); }
            StringBuilder digest = new StringBuilder();
            for (byte b : hash.digest()) digest.append(String.format(Locale.ROOT, "%02x", b & 255));
            if (total != release.size || !release.sha256.equals(digest.toString())) throw new IOException();
            PackageManager manager = activity.getPackageManager();
            int signatureFlags = PackageManager.GET_SIGNING_CERTIFICATES | PackageManager.GET_SIGNATURES;
            PackageInfo archive = manager.getPackageArchiveInfo(temp.getAbsolutePath(), signatureFlags);
            PackageInfo installed = manager.getPackageInfo(activity.getPackageName(), signatureFlags);
            if (archive == null || !installed.packageName.equals(archive.packageName) ||
                    archive.getLongVersionCode() != release.build || archive.getLongVersionCode() <= installed.getLongVersionCode() ||
                    !sameSigners(archive, installed)) throw new IOException();
            if (!temp.renameTo(target)) throw new IOException();
        } finally { temp.delete(); }
    }

    @SuppressWarnings("deprecation")
    private static boolean sameSigners(PackageInfo archive, PackageInfo installed) {
        Signature[] a = archive.signingInfo != null ? archive.signingInfo.getApkContentsSigners() : archive.signatures;
        Signature[] b = installed.signingInfo != null ? installed.signingInfo.getApkContentsSigners() : installed.signatures;
        return a != null && b != null && a.length > 0 && b.length > 0 &&
                new HashSet<>(Arrays.asList(a)).equals(new HashSet<>(Arrays.asList(b)));
    }
}

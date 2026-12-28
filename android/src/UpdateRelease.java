package com.acefina.mydeepal.community;

import java.net.URI;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The existing beta tag format uses the Android version code as its final component. */
final class UpdateRelease {
    static final String REPOSITORY = "https://github.com/RaiAnsar/my-deepal";
    static final long MAX_APK_BYTES = 100L * 1024 * 1024;
    private static final Pattern TAG = Pattern.compile("v1\\.0\\.0-beta\\.([1-9][0-9]{0,8})");
    final long build, size;
    final String url, sha256;

    private UpdateRelease(long build, long size, String url, String sha256) {
        this.build = build;
        this.size = size;
        this.url = url;
        this.sha256 = sha256;
    }

    static UpdateRelease from(String tag, String url, String digest, long size, long installed) {
        Matcher match = TAG.matcher(tag);
        if (!match.matches() || !url.equals(REPOSITORY + "/releases/download/" + tag + "/MyDeepal.apk") ||
                !digest.matches("sha256:[0-9a-f]{64}") || size <= 0 || size > MAX_APK_BYTES) return null;
        long build = Long.parseLong(match.group(1));
        return build > installed ? new UpdateRelease(build, size, url, digest.substring(7)) : null;
    }

    static boolean allowedDownload(URI uri) {
        String host = uri.getHost();
        return "https".equals(uri.getScheme()) && uri.getUserInfo() == null &&
                (uri.getPort() == -1 || uri.getPort() == 443) &&
                ("github.com".equals(host) || "release-assets.githubusercontent.com".equals(host) ||
                 "objects.githubusercontent.com".equals(host));
    }
}

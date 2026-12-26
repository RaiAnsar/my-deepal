package com.acefina.mydeepal.community;

import java.net.URI;

public final class UpdateReleaseTest {
    private static final String TAG = "v1.0.0-beta.6";
    private static final String URL = UpdateRelease.REPOSITORY + "/releases/download/" + TAG + "/MyDeepal.apk";
    private static final String DIGEST = "sha256:" + "a".repeat(64);

    public static void main(String[] args) {
        UpdateRelease newer = UpdateRelease.from(TAG, URL, DIGEST, 1000, 5);
        assert newer != null && newer.build == 6 && newer.size == 1000;
        assert newer.url.equals(URL) && newer.sha256.equals("a".repeat(64));
        assert UpdateRelease.from(TAG, URL, DIGEST, 1000, 6) == null;
        assert UpdateRelease.from(TAG, URL, DIGEST, 1000, 7) == null;
        assert UpdateRelease.from(TAG, URL, DIGEST, 0, 5) == null;
        assert UpdateRelease.from(TAG, URL, DIGEST, UpdateRelease.MAX_APK_BYTES + 1, 5) == null;
        assert UpdateRelease.from(TAG, URL, "", 1000, 5) == null;
        assert UpdateRelease.from(TAG, URL, "sha256:" + "z".repeat(64), 1000, 5) == null;
        assert UpdateRelease.from(TAG, URL.replace("github.com", "evil.example"), DIGEST, 1000, 5) == null;
        assert UpdateRelease.from(TAG, URL.replace("MyDeepal.apk", "Other.apk"), DIGEST, 1000, 5) == null;
        assert UpdateRelease.from("v1.0.0-beta.06", URL, DIGEST, 1000, 5) == null;
        assert UpdateRelease.from("v1.0.0-beta.6000000000", URL, DIGEST, 1000, 5) == null;

        for (String permitted : new String[]{URL, "https://release-assets.githubusercontent.com/path?token=abc", "https://objects.githubusercontent.com:443/path"}) {
            assert UpdateRelease.allowedDownload(URI.create(permitted));
        }
        for (String denied : new String[]{"http://github.com/path", "https://github.com.evil.example/path",
                "https://github.com@evil.example/path", "https://evil.example@github.com/path", "https://github.com:444/path", "file:///tmp/MyDeepal.apk"}) {
            assert !UpdateRelease.allowedDownload(URI.create(denied));
        }
        System.out.println("Update release validation passed");
    }
}

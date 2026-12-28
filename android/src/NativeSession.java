package com.acefina.mydeepal.community;

import android.app.Application;
import android.security.keystore.*;
import android.util.AtomicFile;
import java.io.*;
import java.security.KeyStore;
import java.nio.charset.StandardCharsets;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;

/** One process, one grant shared by the dashboard, reports and control confirmations. */
public final class NativeSession extends Application {
    private static final String ALIAS = "mydeepal.session.v1";
    private static AtomicFile file;
    private static String cached;

    @Override public void onCreate() {
        super.onCreate();
        file = new AtomicFile(new File(getNoBackupFilesDir(),"grant"));
        LegacyUpgrade.initialize(this);
    }

    private static SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        SecretKey key = (SecretKey) store.getKey(ALIAS,null);
        if (key != null || !create) return key;
        KeyGenerator generator = KeyGenerator.getInstance("AES","AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }

    // A native preview may already have been signed out. Never revive its old web cookie.
    static synchronized boolean hasNativeKey() throws Exception {
        return key(false)!=null;
    }

    static boolean valid(String value) {
        return value != null && value.matches("__Host-mydeepal=[a-f0-9]{64}[.][a-f0-9]{64}");
    }

    static synchronized String read() {
        if (cached != null) return cached;
        if (!file.getBaseFile().exists() && !new File(file.getBaseFile()+".bak").exists()) return cached = "";
        try {
            byte[] blob = file.readFully();
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE,key(false),new GCMParameterSpec(128,blob,0,12));
            String value = new String(cipher.doFinal(blob,12,blob.length-12), StandardCharsets.US_ASCII);
            if (valid(value)) return cached = value;
        } catch (Exception unavailable) {
            return null;
        }
        return null;
    }

    static synchronized void resetUnreadable() throws IOException {
        if (read()!=null) throw new IOException();
        try {
            KeyStore store=KeyStore.getInstance("AndroidKeyStore");
            store.load(null);
            store.deleteEntry(ALIAS);
        } catch (Exception unavailable) {
            throw new IOException("Couldn’t reset sign-in. Unlock your phone and try again.");
        }
        file.delete();
        if (file.getBaseFile().exists()) throw new IOException();
        cached="";
    }

    static synchronized void replace(String expected, String value) throws IOException {
        if (!expected.equals(read())) throw new IOException();
        if (value.isEmpty()) {
            file.delete();
            if (file.getBaseFile().exists()) throw new IOException();
            cached = "";
            return;
        }
        if (!valid(value)) throw new IOException();
        FileOutputStream out = null;
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE,key(true));
            byte[] encrypted = cipher.doFinal(value.getBytes(StandardCharsets.US_ASCII));
            if (cipher.getIV().length != 12) throw new IOException();
            out = file.startWrite();
            out.write(cipher.getIV());
            out.write(encrypted);
            file.finishWrite(out);
            out = null;
            cached = null;
            if (!value.equals(read())) throw new IOException();
        } catch (Exception unavailable) {
            if (out != null) file.failWrite(out);
            throw new IOException();
        }
    }
}

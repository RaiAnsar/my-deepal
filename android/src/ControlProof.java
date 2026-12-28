package com.acefina.mydeepal.community;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;

final class ControlProof {
    // Changan request encryption key, also used by service/src/deepal/crypto.js.
    private static final String REQUEST_KEY = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAkyhr43cBPTJ3jLiYsmbUwUp74cMJIOju5vqVzgtuK63Q99qV6iVT8wN5cXlyMtWI2mfOmhIao/fUN821im69MfOHsWXdqQEo5e9v654GPw+bju0pCphEPtD1I0VcyS34QkAu04urSun2U1q3Dr2OICLVWSnLa+01ioKxkaB0D209zXcls2eFQpvRAWm7xxVsoqzSwqp+neu5quOpn+eO/bW0TxcSQ8VZcDEUvadRTLSR0eOWgRuHIBiD2RGqPIPzKCm5A14q1qhxUZ8U0pmYe0Sx7eMy4RVe2iW7fnjc6pxTUMBkercSL26mevYouuCKqyie+LVQAtGa29RMl/lyiwIDAQAB";

    static String title(String action) {
        switch (action) {
            case "lock": return "Lock doors";
            case "unlock": return "Unlock doors";
            case "openWindows": return "Open all windows";
            case "closeWindows": return "Close all windows";
            case "openTrunk": return "Open trunk";
            case "closeTrunk": return "Close trunk";
            case "setup": return "Set up vehicle controls";
            default: throw new IllegalArgumentException();
        }
    }

    static byte[] input(String challenge, String action, String key, String code) {
        title(action);
        if (!challenge.matches("[a-f0-9]{64}")) throw new IllegalArgumentException();
        return String.join("\n","mydeepal/control/v1",challenge,action,key,code).getBytes(StandardCharsets.UTF_8);
    }

    static boolean canRenew(String action, boolean suppliedPin, String oldChallenge, String oldId,
                            String challenge, String requestId, boolean needsPin) {
        return !action.equals("setup") && !suppliedPin && needsPin
                && challenge.matches("[a-f0-9]{64}") && !challenge.equals(oldChallenge)
                && !requestId.isEmpty() && !requestId.equals(oldId);
    }

    static String encrypt(CharSequence pin) throws GeneralSecurityException {
        if (pin.length()!=6) throw new IllegalArgumentException();
        byte[] digits = new byte[6];
        try {
            for (int i=0; i<6; i++) {
                char c = pin.charAt(i);
                if (c<'0' || c>'9') throw new IllegalArgumentException();
                digits[i]=(byte)c;
            }
            Cipher cipher=Cipher.getInstance("RSA/ECB/PKCS1Padding");
            cipher.init(Cipher.ENCRYPT_MODE, KeyFactory.getInstance("RSA").generatePublic(
                    new X509EncodedKeySpec(Base64.getDecoder().decode(REQUEST_KEY))));
            return Base64.getEncoder().encodeToString(cipher.doFinal(digits));
        } finally { Arrays.fill(digits, (byte)0); }
    }
}

package com.acefina.mydeepal.community;

import android.app.Activity;
import android.app.AlertDialog;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyPermanentlyInvalidatedException;
import android.security.keystore.KeyProperties;
import android.text.InputFilter;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.Toast;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;
import java.util.Collections;
import javax.net.ssl.HttpsURLConnection;

/** Only a gesture in the packaged dashboard can open this native confirmation.
 * No PIN, grant, challenge, proof or signing function is exposed to JavaScript. */
final class VehicleControls {
    private final Activity activity;
    private final Runnable refresh;
    private volatile Attempt current;
    private boolean stopped;

    VehicleControls(Activity activity, Runnable refresh) {
        this.activity=activity;
        this.refresh=refresh;
    }

    void start(String action, String binding) {
        if (stopped || current!=null || !activity.hasWindowFocus() || !binding.equals(ReportJob.view(ReportJob.cookie()))) return;
        current=new Attempt(action,binding);
        current.begin();
    }

    // Leaving the app cancels PIN entry and biometric approval. Once approved,
    // keep the result for this same session and display it only in the foreground.
    void onStop() {
        stopped=true;
        if (current==null || !current.approved) cancel();
        else current.dialog.hide();
    }

    void onStart() {
        stopped=false;
        Attempt pending=current;
        if (pending==null) return;
        if (!pending.active()) { cancel(); return; }
        if (pending.outcome!=null) pending.outcome.run();
        else if (pending.approved) pending.dialog.show();
    }

    void cancel() {
        Attempt old=current;
        current=null;
        if (old!=null) {
            old.cancellation.cancel();
            if (old.dialog!=null) old.dialog.dismiss();
        }
    }

    private static final String PREFIX="MyDeepal.control.";
    private static synchronized String prepare(Signature signature, String binding) throws Exception {
        String alias=PREFIX+binding;
        KeyStore store=KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        for (String entry:Collections.list(store.aliases()))
            if (entry.startsWith(PREFIX) && !alias.equals(entry)) store.deleteEntry(entry);
        if (!store.containsAlias(alias)) {
            KeyPairGenerator generator=KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC,"AndroidKeyStore");
            KeyGenParameterSpec.Builder spec=new KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256).setUserAuthenticationRequired(true)
                    .setInvalidatedByBiometricEnrollment(true);
            if (Build.VERSION.SDK_INT>=30) spec.setUserAuthenticationParameters(0,KeyProperties.AUTH_BIOMETRIC_STRONG);
            else spec.setUserAuthenticationValidityDurationSeconds(-1);
            generator.initialize(spec.build());
            generator.generateKeyPair();
        }
        try {
            signature.initSign((PrivateKey)store.getKey(alias,null));
        } catch (KeyPermanentlyInvalidatedException e) {
            store.deleteEntry(alias);
            throw e;
        }
        return Base64.getEncoder().encodeToString(store.getCertificate(alias).getPublicKey().getEncoded());
    }

    private final class Attempt {
        final String action,binding,title;
        final CancellationSignal cancellation=new CancellationSignal();
        AlertDialog dialog;
        boolean approved;
        Runnable outcome;
        Signature signature;
        String key,challenge;

        Attempt(String action,String binding) {
            this.action=action;
            this.binding=binding;
            title=ControlProof.title(action);
        }
        boolean active() {
            return current==this && !cancellation.isCanceled() && binding.equals(ReportJob.view(ReportJob.cookie()));
        }
        void finish(String message,boolean reload) {
            activity.runOnUiThread(() -> {
                if (current!=this) return;
                if (stopped && approved) {
                    outcome=() -> finish(message,reload);
                    return;
                }
                boolean show=active();
                cancel();
                if (!show || message.isEmpty()) return;
                Toast.makeText(activity,message,Toast.LENGTH_LONG).show();
                if (reload) refresh.run();
            });
        }

        void begin() {
            Toast.makeText(activity,"Checking authorization…",Toast.LENGTH_SHORT).show();
            new Thread(() -> {
                try {
                    signature=Signature.getInstance("SHA256withECDSA");
                    key=prepare(signature,binding);
                } catch (KeyPermanentlyInvalidatedException e) {
                    finish("Biometrics changed. Reopen this control to verify your PIN again.",false);
                    return;
                } catch (Exception e) {
                    finish("Enable a strong fingerprint or face unlock in Android Settings to use vehicle controls.",false);
                    return;
                }
                try {
                    JSONObject response=post("challenge",new JSONObject().put("publicKey",key).put("action",action));
                    if (!response.optBoolean("ok")) { rejected(response,false); return; }
                    challenge=response.getString("challenge");
                    boolean needsPin=response.getBoolean("needsPin");
                    if (!challenge.matches("[a-f0-9]{64}") || (action.equals("setup") && !needsPin))
                        throw new IllegalStateException();
                    activity.runOnUiThread(() -> prompt(needsPin));
                } catch (Exception e) { finish("Couldn’t check authorization. No command sent.",false); }
            }).start();
        }

        void prompt(boolean needsPin) {
            if (!active() || activity.isFinishing() || activity.isDestroyed()) { finish("",false); return; }
            String message;
            if (action.equals("setup")) message="Verify your PIN without sending a command.";
            else if (action.contains("Windows")) message="All windows will move. Make sure they’re clear.";
            else if (action.contains("Trunk")) message="Make sure the area around the trunk is clear.";
            else message=action.equals("unlock") ? "Anyone nearby will be able to open the doors." : "Make sure everyone has left the car.";
            AlertDialog.Builder builder=new AlertDialog.Builder(activity).setTitle(title);
            EditText pin=new EditText(activity);
            if (needsPin) {
                message+="\n\nEnter the 6-digit control PIN you set in the official Changan app. This phone encrypts it for Changan. My Deepal saves an encrypted authorization for up to 7 days. Confirm every action with biometrics.";
                pin.setHint("Changan control PIN");
                pin.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_VARIATION_PASSWORD);
                pin.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
                pin.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO);
                pin.setSaveEnabled(false);
                pin.setFilters(new InputFilter[]{new InputFilter.LengthFilter(6)});
                pin.setFilterTouchesWhenObscured(true);
                builder.setView(pin);
            }
            dialog=builder.setMessage(message).setNegativeButton("Cancel",(d,i)->finish("",false))
                    .setOnCancelListener(d -> finish("",false))
                    .setPositiveButton(action.equals("setup") ? "Verify PIN" : title,null).create();
            dialog.setOnDismissListener(d -> pin.getText().clear());
            dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
            dialog.show();
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setFilterTouchesWhenObscured(true);
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
                if (!active()) { finish("",false); return; }
                String code;
                try { code=needsPin ? ControlProof.encrypt(pin.getText()) : ""; }
                catch (IllegalArgumentException e) { pin.setError("Enter 6 digits"); return; }
                catch (Exception e) { finish("Couldn’t protect your PIN. No command sent.",false); return; }
                pin.getText().clear();
                dialog.dismiss();
                try { authenticate(code); }
                catch (RuntimeException e) { finish("Couldn’t start biometric confirmation. No command sent.",false); }
            });
        }

        void authenticate(String code) {
            BiometricPrompt.Builder builder=new BiometricPrompt.Builder(activity)
                    .setTitle(title).setSubtitle("Confirm in My Deepal").setConfirmationRequired(true)
                    .setNegativeButton("Cancel",activity.getMainExecutor(),(d,i)->finish("",false));
            if (Build.VERSION.SDK_INT>=30)
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG);
            builder.build().authenticate(new BiometricPrompt.CryptoObject(signature),cancellation,
                    activity.getMainExecutor(),new BiometricPrompt.AuthenticationCallback() {
                @Override public void onAuthenticationError(int error,CharSequence description) {
                    finish("Approval cancelled. No command sent.",false);
                }
                @Override public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
                    if (!active() || result.getCryptoObject()==null || result.getCryptoObject().getSignature()!=signature) {
                        finish("Couldn’t verify approval. No command sent.",false);
                        return;
                    }
                    approved=true;
                    dialog=new AlertDialog.Builder(activity).setTitle(title)
                            .setMessage(action.equals("setup") ? "Verifying PIN…" : "Waiting for the car…")
                            .setCancelable(false).show();
                    new Thread(() -> confirm(code)).start();
                }
            });
        }

        void confirm(String code) {
            try {
                signature.update(ControlProof.input(challenge,action,key,code));
                String proof=Base64.getEncoder().encodeToString(signature.sign());
                JSONObject response=post("confirm",new JSONObject().put("challenge",challenge)
                        .put("signature",proof).put("safeCode",code));
                if (!response.optBoolean("ok")) { rejected(response,true); return; }
                switch (response.optString("result")) {
                    case "success": case "already_done":
                        finish(action.equals("setup") ? "Control PIN verified." : title+" confirmed.",!action.equals("setup"));
                        break;
                    default: uncertain();
                }
            } catch (Exception e) { uncertain(); }
        }

        void uncertain() {
            if (action.equals("setup")) finish("PIN verification unconfirmed. No vehicle command sent.",false);
            else finish("Request unconfirmed. Check your vehicle before trying again.",true);
        }

        void rejected(JSONObject response,boolean submitted) {
            switch (response.optString("error")) {
                case "pin_required": finish("Check your control PIN in the official app. Repeated guesses can lock it.",false); break;
                case "expired": finish("Approval expired. Open the control again.",false); break;
                case "rate_limited": finish("Too many attempts. Wait at least 15 minutes and check the official app.",false); break;
                case "not_signed_in": finish("Your sign-in changed. Please sign in again.",true); break;
                case "busy": finish("Wait for the current request to finish.",false); break;
                default:
                    if (submitted) uncertain();
                    else finish("Controls unavailable. No command sent.",false);
            }
        }

        JSONObject post(String route,JSONObject body) throws Exception {
            String cookie=ReportJob.cookie();
            if (!active() || !binding.equals(ReportJob.view(cookie))) throw new IllegalStateException();
            HttpsURLConnection connection=(HttpsURLConnection)new URL(DashboardActivity.HOSTED+"/community/v1/control/"+route).openConnection();
            try {
                connection.setConnectTimeout(10000);
                connection.setReadTimeout(85000);
                connection.setRequestMethod("POST");
                connection.setInstanceFollowRedirects(false);
                connection.setUseCaches(false);
                connection.setDoOutput(true);
                connection.setRequestProperty("Authorization","Bearer "+cookie.substring(cookie.indexOf('=')+1));
                connection.setRequestProperty("X-My-Deepal-Client","android");
                connection.setRequestProperty("Content-Type","application/json");
                byte[] payload=body.toString().getBytes(StandardCharsets.UTF_8);
                connection.setFixedLengthStreamingMode(payload.length);
                try (OutputStream out=connection.getOutputStream()) {
                    if (!active()) throw new IllegalStateException();
                    out.write(payload);
                }
                int status=connection.getResponseCode();
                if (status==401) return new JSONObject().put("error","not_signed_in");
                if (status==409) return new JSONObject().put("error","busy");
                if (status==429) return new JSONObject().put("error","rate_limited");
                if (status!=200) throw new IllegalStateException();
                try (InputStream in=connection.getInputStream()) {
                    ByteArrayOutputStream result=new ByteArrayOutputStream();
                    byte[] buffer=new byte[4096];
                    int n;
                    while ((n=in.read(buffer))!=-1) {
                        if (result.size()+n>65536) throw new IllegalStateException();
                        result.write(buffer,0,n);
                    }
                    return new JSONObject(result.toString("UTF-8"));
                }
            } finally { connection.disconnect(); }
        }
    }
}

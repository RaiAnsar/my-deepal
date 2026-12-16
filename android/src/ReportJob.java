package com.acefina.mydeepal.community;

import android.Manifest;
import android.app.*;
import android.app.job.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.os.*;
import android.webkit.CookieManager;
import android.widget.Toast;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.DateFormat;
import java.util.*;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

/** Opt-in reads of cached reports only. Only a hash of the current web grant
 * is stored here. A rotated or expired grant cannot update an earlier widget. */
public final class ReportJob extends JobService {
    private static final int PERIODIC=2201,ONCE=2202;
    private static final String CHANNEL="car-reports",ORIGIN=MainActivity.HOSTED;
    private final Set<JobParameters> running=new HashSet<>();
    private static SharedPreferences prefs(Context c){return c.getSharedPreferences("reports",MODE_PRIVATE);}
    private static String cookie(){
        String all=CookieManager.getInstance().getCookie(ORIGIN+"/");
        if (all!=null) for (String part:all.split("; *"))
            if (part.matches("__Host-mydeepal=[a-f0-9]{64}[.][a-f0-9]{64}")) return part;
        return "";
    }
    private static String view(String cookie) {
        if (cookie.isEmpty()) return "";
        try {
            String grant=cookie.substring(cookie.indexOf('=')+1);
            byte[] bytes=MessageDigest.getInstance("SHA-256").digest(("view:"+grant).getBytes(StandardCharsets.UTF_8));
            StringBuilder hash=new StringBuilder();
            for(byte b:bytes)hash.append(String.format(Locale.ROOT,"%02x",b&255));
            return hash.toString();
        } catch(Exception e){return "";}
    }
    private static boolean current(Context c,String binding) {
        return !binding.isEmpty() && binding.equals(prefs(c).getString("binding",null)) && binding.equals(view(cookie()));
    }
    static void configure(Activity a) {
        String binding=view(cookie());
        if(binding.isEmpty()) {Toast.makeText(a,"Sign in again to enable updates.",Toast.LENGTH_LONG).show();return;}
        new AlertDialog.Builder(a).setTitle("Widget and alerts")
            .setMessage("Read saved reports in the background and show battery and range on your home screen. Android decides when to check, typically every 15 minutes or longer. Alerts can be delayed. This never wakes the car.")
            .setNeutralButton("Cancel",null)
            .setNegativeButton("Turn off",(d,i)->disable(a))
            .setPositiveButton("Enable",(d,i)->{
                if(!binding.equals(view(cookie())))return;
                prefs(a).edit().putString("binding",binding).putLong("last",System.currentTimeMillis()/1000).apply();
                if(Build.VERSION.SDK_INT>=33 && a.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)
                    a.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},14);
                refreshIfEnabled(a);
            }).show();
    }
    static void disable(Context c) {
        prefs(c).edit().clear().apply();
        JobScheduler jobs=c.getSystemService(JobScheduler.class);
        jobs.cancel(PERIODIC);jobs.cancel(ONCE);
        c.getSystemService(NotificationManager.class).cancel(PERIODIC);
        CarWidget.show(c,"My Deepal","Open the app to enable updates");
    }
    static void refreshIfEnabled(Context c) {
        if(!current(c,view(cookie()))) {disable(c);return;}
        JobScheduler jobs=c.getSystemService(JobScheduler.class);
        ComponentName name=new ComponentName(c,ReportJob.class);
        JobInfo pending=jobs.getPendingJob(PERIODIC);
        if(pending==null || !pending.isPersisted()) jobs.schedule(new JobInfo.Builder(PERIODIC,name)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).setPeriodic(15*60*1000L).build());
        jobs.schedule(new JobInfo.Builder(ONCE,name).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).build());
    }
    private static String read(String path,String cookie,String binding) throws IOException {
        HttpsURLConnection url=(HttpsURLConnection)new URL(ORIGIN+"/community/v1/"+path).openConnection();
        try {
            url.setInstanceFollowRedirects(false);url.setUseCaches(false);url.setConnectTimeout(9000);url.setReadTimeout(9000);
            url.setRequestProperty("Cookie",cookie);url.setRequestProperty("X-My-Deepal-Client","web");
            url.setRequestProperty("X-My-Deepal-View",binding);
            if (url.getResponseCode()==401) throw new SecurityException();
            if (url.getResponseCode()!=200) throw new IOException();
            try(InputStream in=url.getInputStream();ByteArrayOutputStream bytes=new ByteArrayOutputStream()){
                byte[] buffer=new byte[4096];int n;
                while((n=in.read(buffer))!=-1){bytes.write(buffer,0,n);if(bytes.size()>262144)throw new IOException();}
                return bytes.toString("UTF-8");
            }
        } finally {url.disconnect();}
    }
    @Override public boolean onStartJob(JobParameters p) {
        String secret=cookie(),binding=view(secret);
        if(!current(this,binding)) {disable(this);return false;}
        running.add(p);
        Handler ui=new Handler(getMainLooper());
        new Thread(()->{
            try {
                JSONObject state=new JSONObject(read("state",secret,binding));
                if(!binding.equals(state.getString("binding")) || !"ok".equals(state.getString("session")))throw new SecurityException();
                JSONObject b=state.getJSONObject("battery");
                int percent=b.optInt("percent",-1),km=b.optInt("rangeKm",-1);
                String value=(percent>=0 && percent<=100?percent+"%":"—")+"  ·  "+(km>=0?km+" km electric":"—");
                long time=state.optLong("updatedAt",0);
                String when=time>0?"Last report · "+DateFormat.getDateTimeInstance(DateFormat.SHORT,DateFormat.SHORT).format(new Date(time*1000)):"No report yet";
                JSONArray alerts=new JSONArray(read("events",secret,binding));
                long newest=alerts.length()==0?0:alerts.getJSONObject(0).getLong("t");
                ui.post(()->{
                    if(!running.remove(p))return;
                    if(current(this,binding)) {
                        CarWidget.show(this,value,when);
                        NotificationManager manager=getSystemService(NotificationManager.class);
                        if(newest>prefs(this).getLong("last",Long.MAX_VALUE) && manager.areNotificationsEnabled()){
                            manager.createNotificationChannel(new NotificationChannel(CHANNEL,"Vehicle alerts",NotificationManager.IMPORTANCE_DEFAULT));
                            manager.notify(PERIODIC,new Notification.Builder(this,CHANNEL)
                                .setSmallIcon(R.drawable.icon).setContentIntent(CarWidget.open(this)).setAutoCancel(true)
                                .setContentTitle("New vehicle alert").setContentText("Open My Deepal to review recent alerts.").build());
                            prefs(this).edit().putLong("last",newest).apply();
                        }
                    }
                    jobFinished(p,false);
                });
            } catch(Exception e) {
                ui.post(()->{
                    if(!running.remove(p))return;
                    if(e instanceof SecurityException && current(this,binding)) disable(this);
                    jobFinished(p,false);
                });
            }
        },"cached-report").start();
        return true;
    }
    @Override public boolean onStopJob(JobParameters p) {running.remove(p);return false;}
}

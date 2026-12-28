package com.acefina.mydeepal.community;

import android.Manifest;
import android.app.*;
import android.app.job.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.os.*;
import android.util.Log;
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
    private static final int CHARGING=2203;
    private static final int PERIODIC=2201,ONCE=2202;
    private static final String CHANNEL="car-reports",ORIGIN=DashboardActivity.HOSTED;
    private final Set<JobParameters> running=new HashSet<>();
    private static SharedPreferences prefs(Context c){return c.getSharedPreferences("reports",MODE_PRIVATE);}
    static String cookie(){
        String value=readCookie();
        return value==null ? "" : value;
    }
    // null indicates a temporary provider failure. An empty cookie means signed out.
    private static String readCookie() {
        return LegacyUpgrade.pending() ? null : NativeSession.read();
    }
    static String view(String cookie) {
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
        return !binding.isEmpty() && binding.equals(prefs(c).getString("binding",null));
    }
    static void configure(Activity a) {
        String binding=view(cookie());
        if(binding.isEmpty()) {Toast.makeText(a,"Sign in again to enable updates.",Toast.LENGTH_LONG).show();return;}
        new AlertDialog.Builder(a).setTitle("Widget and alerts")
            .setMessage("Read saved battery reports for the widget. Allow notifications for vehicle alerts and ongoing charging progress. Android decides when to check, typically every 15 minutes or longer. Alerts can be delayed. This never wakes the car.")
            .setNeutralButton("Cancel",null)
            .setNegativeButton("Turn off",(d,i)->disable(a))
            .setPositiveButton("Enable",(d,i)->{
                if(!binding.equals(view(cookie())))return;
                if(!binding.equals(prefs(a).getString("binding",null))) {
                    disable(a);
                    prefs(a).edit().putString("binding",binding).putLong("last",System.currentTimeMillis()/1000).apply();
                }
                if(!schedule(a)) {
                    disable(a);
                    Toast.makeText(a,"Android blocked background updates. Check the app’s battery settings and try again.",Toast.LENGTH_LONG).show();
                    return;
                }
                if(Build.VERSION.SDK_INT>=33 && a.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) {
                    try {
                        a.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},14);
                    } catch (RuntimeException unavailable) {
                        Toast.makeText(a,"Allow notifications in Settings for charging progress.",Toast.LENGTH_LONG).show();
                    }
                }
            }).show();
    }
    static void disable(Context c) {
        prefs(c).edit().clear().apply();
        try {
            JobScheduler jobs=c.getSystemService(JobScheduler.class);
            jobs.cancel(PERIODIC);
            jobs.cancel(ONCE);
        } catch (RuntimeException unavailable) {
            // Revoking local access above also blocks jobs the scheduler couldn't cancel.
            Log.w("MyDeepal","Could not cancel the report schedule");
        }
        try {
            NotificationManager manager=c.getSystemService(NotificationManager.class);
            manager.cancel(PERIODIC);
            manager.cancel(CHARGING);
        } catch (RuntimeException unavailable) {
            Log.w("MyDeepal","Could not clear report notifications");
        }
        CarWidget.show(c,"My Deepal","Open the app to enable updates");
    }
    static void refreshIfEnabled(Context c) {
        String session=readCookie();
        if(session==null) return;
        if(!current(c,view(session))) {disable(c);return;}
        schedule(c);
    }
    private static boolean schedule(Context c) {
        try {
            JobScheduler jobs=c.getSystemService(JobScheduler.class);
            ComponentName name=new ComponentName(c,ReportJob.class);
            JobInfo pending=jobs.getPendingJob(PERIODIC);
            if(pending==null || !pending.isPersisted()) {
                JobInfo repeat=new JobInfo.Builder(PERIODIC,name)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).setPeriodic(15*60*1000L).build();
                if(jobs.schedule(repeat)!=JobScheduler.RESULT_SUCCESS) return false;
            }
            if(jobs.getPendingJob(ONCE)==null) {
                JobInfo once=new JobInfo.Builder(ONCE,name).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).build();
                return jobs.schedule(once)==JobScheduler.RESULT_SUCCESS;
            }
            return true;
        } catch (RuntimeException unavailable) {
            // Some Android builds reject background scheduling even with the manifest permissions.
            Log.w("MyDeepal","Report schedule unavailable");
            return false;
        }
    }
    static JSONObject savedState(String binding) throws IOException, JSONException {
        String secret=cookie();
        if (binding.isEmpty() || !binding.equals(view(secret))) throw new SecurityException();
        JSONObject state=new JSONObject(read("state",secret,binding));
        if (!binding.equals(state.optString("binding")) || !"ok".equals(state.optString("session")))
            throw new SecurityException();
        return state;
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
    private static long newestAlert(String secret,String binding) {
        try {
            JSONArray alerts=new JSONArray(read("events",secret,binding));
            return alerts.length()==0?0:alerts.getJSONObject(0).getLong("t");
        } catch(IOException | JSONException unavailable) {
            // A vehicle report is still useful if the separate events feed is down.
            return 0;
        }
    }

    private void publishReport(NotificationManager manager,long report,long poll,boolean charging,int percent,String value) {
        SharedPreferences saved=prefs(this);
        long now=System.currentTimeMillis()/1000;
        if(report>now+ChargingReport.CLOCK_SKEW_SECONDS || !ChargingReport.accepts(report,poll,saved.getLong("report",0),saved.getLong("poll",0))) return;
        saved.edit().putLong("report",report).putLong("poll",poll).apply();
        long remaining=ChargingReport.remainingMillis(charging,percent,report,now);
        String stamp=report>0?DateFormat.getDateTimeInstance(DateFormat.SHORT,DateFormat.SHORT).format(new Date(report*1000)):"";
        String when=report>0?"Last report · "+stamp:"No report yet";
        CarWidget.show(this,value,remaining>0?"Charging as of "+stamp:when);
        if(remaining==0 || !manager.areNotificationsEnabled()) {
            manager.cancel(CHARGING);
            return;
        }
        String channel="charging-progress";
        manager.createNotificationChannel(new NotificationChannel(channel,"Charging progress",NotificationManager.IMPORTANCE_LOW));
        Notification.Builder builder=new Notification.Builder(this,channel)
            .setSmallIcon(R.drawable.icon).setContentIntent(CarWidget.open(this))
            .setContentTitle("Charging · "+percent+"%").setContentText(when)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setCategory(Notification.CATEGORY_PROGRESS)
            .setWhen(report*1000).setShowWhen(true).setProgress(100,percent,false)
            .setOngoing(true).setOnlyAlertOnce(true).setTimeoutAfter(remaining);
        if(Build.VERSION.SDK_INT>=36 && manager.canPostPromotedNotifications()) {
            // Android 16 also reads this extra before the public builder setter in 36.1.
            builder.getExtras().putBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING,true);
            builder.setShortCriticalText(percent+"%");
        }
        manager.notify(CHARGING,builder.build());
    }

    @Override public boolean onStartJob(JobParameters p) {
        String secret=readCookie();
        if(secret==null) return false;
        String binding=view(secret);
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
                long poll=state.optLong("polledAt",time);
                boolean charging=b.optBoolean("charging",false) && b.optBoolean("plugged",true);
                long newest=newestAlert(secret,binding);
                ui.post(()->{
                    if(!running.remove(p))return;
                    try {
                        if(current(this,binding) && binding.equals(view(cookie()))) {
                            NotificationManager manager=getSystemService(NotificationManager.class);
                            publishReport(manager,time,poll,charging,percent,value);
                            if(newest>prefs(this).getLong("last",Long.MAX_VALUE) && manager.areNotificationsEnabled()){
                                manager.createNotificationChannel(new NotificationChannel(CHANNEL,"Vehicle alerts",NotificationManager.IMPORTANCE_DEFAULT));
                                manager.notify(PERIODIC,new Notification.Builder(this,CHANNEL)
                                    .setSmallIcon(R.drawable.icon).setContentIntent(CarWidget.open(this)).setAutoCancel(true)
                                    .setContentTitle("New vehicle alert").setContentText("Open My Deepal to review recent alerts.").build());
                                prefs(this).edit().putLong("last",newest).apply();
                            }
                        }
                    } catch (RuntimeException unavailable) {
                        Log.w("MyDeepal","Report notification unavailable");
                    } finally {
                        jobFinished(p,false);
                    }
                });
            } catch(Exception e) {
                ui.post(()->{
                    if(!running.remove(p))return;
                    if(e instanceof SecurityException && current(this,binding) && binding.equals(view(cookie()))) disable(this);
                    jobFinished(p,false);
                });
            }
        },"cached-report").start();
        return true;
    }
    @Override public boolean onStopJob(JobParameters p) {running.remove(p);return false;}
}

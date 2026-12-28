package com.acefina.mydeepal.community;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.os.Handler;

/** App release checks are independent of the car's background reporting and sign-in. */
public final class UpdateJob extends JobService {
    private static final int JOB = 2300;
    private JobParameters running;

    static void schedule(Context context) {
        // Background updates are optional. Keep manual checks available even
        // when the system refuses a persisted job or notification channel.
        try {
            AppUpdates.channel(context);
            JobScheduler jobs = context.getSystemService(JobScheduler.class);
            if (jobs != null && jobs.getPendingJob(JOB) == null) {
                jobs.schedule(new JobInfo.Builder(JOB, new ComponentName(context, UpdateJob.class))
                        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true)
                        .setPeriodic(6 * 60 * 60 * 1000L).build());
            }
        } catch (RuntimeException unavailable) {
            android.util.Log.w("MyDeepal", "Background app updates unavailable");
        }
    }

    @Override public boolean onStartJob(JobParameters p) {
        if (!AppUpdates.notificationsEnabled(this)) return false;
        running = p;
        Handler ui = new Handler(getMainLooper());
        new Thread(() -> {
            UpdateRelease update = null;
            try { update = AppUpdates.latest(this); } catch (Exception ignored) {}
            final UpdateRelease release = update;
            ui.post(() -> {
                if (running != p) return;
                running = null;
                try {
                    if (release != null && AppUpdates.notificationsEnabled(this) &&
                            release.build > AppUpdates.prefs(this).getLong("notified", 0)) {
                        Intent open = new Intent(this, DashboardActivity.class).setAction(AppUpdates.ACTION_CHECK)
                                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                        PendingIntent tap = PendingIntent.getActivity(this, AppUpdates.NOTIFICATION, open,
                                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
                        getSystemService(NotificationManager.class).notify(AppUpdates.NOTIFICATION,
                                new Notification.Builder(this, AppUpdates.CHANNEL).setSmallIcon(R.drawable.icon)
                                        .setContentTitle("My Deepal update available")
                                        .setContentText("Beta " + release.build + " · Tap to download and install")
                                        .setContentIntent(tap).setAutoCancel(true).build());
                        AppUpdates.prefs(this).edit().putLong("notified", release.build).apply();
                    }
                } catch (RuntimeException unavailable) {
                    android.util.Log.w("MyDeepal", "Could not post update notification");
                } finally {
                    jobFinished(p, false);
                }
            });
        }, "app-release-report").start();
        return true;
    }

    @Override public boolean onStopJob(JobParameters p) {
        if (running == p) running = null;
        return false;
    }
}

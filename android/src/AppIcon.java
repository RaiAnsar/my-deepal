package com.acefina.mydeepal.community;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ComponentName;
import android.content.pm.PackageManager;
import android.os.Build;
import android.widget.ArrayAdapter;
import android.widget.TextView;
import android.widget.Toast;
import android.view.View;
import android.view.ViewGroup;
import android.graphics.drawable.Drawable;
import java.util.Arrays;

final class AppIcon {
    private static final int ENABLE = PackageManager.COMPONENT_ENABLED_STATE_ENABLED;
    private static final int DISABLE = PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
    private static final int KEEP_RUNNING = PackageManager.DONT_KILL_APP;

    static void choose(Activity activity) {
        PackageManager manager = activity.getPackageManager();
        ComponentName original = new ComponentName(activity, activity.getPackageName() + ".MainActivity");
        ComponentName touring = new ComponentName(activity, activity.getPackageName() + ".TouringLauncher");
        int selected = manager.getComponentEnabledSetting(touring) == ENABLE ? 1 : 0;
        ArrayAdapter<String> choices = new ArrayAdapter<String>(activity,
                android.R.layout.select_dialog_singlechoice, new String[]{"Original", "Touring"}) {
            @Override public View getView(int position, View view, ViewGroup parent) {
                TextView label = (TextView) super.getView(position, view, parent);
                Drawable icon = activity.getDrawable(position == 0 ? R.drawable.icon : R.drawable.touring);
                int size = Math.round(activity.getResources().getDisplayMetrics().density * 40);
                icon.setBounds(0, 0, size, size);
                label.setCompoundDrawablesRelative(icon, null, null, null);
                label.setCompoundDrawablePadding(size / 3);
                return label;
            }
        };
        new AlertDialog.Builder(activity).setTitle("App icon")
            .setSingleChoiceItems(choices, selected, (dialog, index) -> {
                dialog.dismiss();
                if (index == selected) return;
                ComponentName next = index == 0 ? original : touring;
                ComponentName previous = index == 0 ? touring : original;
                try {
                    if (Build.VERSION.SDK_INT >= 33) {
                        manager.setComponentEnabledSettings(Arrays.asList(
                            new PackageManager.ComponentEnabledSetting(next, ENABLE, KEEP_RUNNING),
                            new PackageManager.ComponentEnabledSetting(previous, DISABLE, KEEP_RUNNING)));
                    } else {
                        // Always leave at least one entry available to launch the app.
                        manager.setComponentEnabledSetting(next, ENABLE, KEEP_RUNNING);
                        manager.setComponentEnabledSetting(previous, DISABLE, KEEP_RUNNING);
                    }
                    Toast.makeText(activity, "Your launcher may take a moment to refresh.", Toast.LENGTH_SHORT).show();
                } catch (IllegalArgumentException | SecurityException unavailable) {
                    Toast.makeText(activity, "Couldn’t change the app icon.", Toast.LENGTH_LONG).show();
                }
            }).setNegativeButton("Cancel", null).show();
    }
}

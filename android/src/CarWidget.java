package com.acefina.mydeepal.community;

import android.app.PendingIntent;
import android.appwidget.*;
import android.content.*;
import android.widget.RemoteViews;

public final class CarWidget extends AppWidgetProvider {
    @Override public void onUpdate(Context c,AppWidgetManager m,int[] ids) {
        ReportJob.refreshIfEnabled(c);
    }
    static PendingIntent open(Context c) {
        return PendingIntent.getActivity(c,0,new Intent(c,DashboardActivity.class)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP),PendingIntent.FLAG_IMMUTABLE);
    }
    static void show(Context c,String value,String updated) {
        RemoteViews view=new RemoteViews(c.getPackageName(),R.layout.widget);
        view.setTextViewText(android.R.id.text1,value);
        view.setTextViewText(android.R.id.text2,updated);
        view.setOnClickPendingIntent(android.R.id.text1,open(c));
        view.setOnClickPendingIntent(android.R.id.text2,open(c));
        try {
            AppWidgetManager manager=AppWidgetManager.getInstance(c);
            if (manager != null) manager.updateAppWidget(new ComponentName(c,CarWidget.class),view);
        } catch (RuntimeException unavailable) {
            android.util.Log.w("MyDeepal","The launcher could not update the widget");
        }
    }
}

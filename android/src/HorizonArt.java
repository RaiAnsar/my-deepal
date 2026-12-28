package com.acefina.mydeepal.community;

import android.content.Context;
import android.graphics.*;
import android.view.View;

/** Decorative layers only. Values, labels and actions are native accessible controls. */
final class HorizonArt {
    static final int MINT = 0xff3ddfb0;
    static final int GRAPHITE = 0xff1d2125;

    static class Scene extends View {
        private final Bitmap sky, car;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        Scene(Context context, Bitmap sky, Bitmap car) {
            super(context);
            this.sky = sky;
            this.car = car;
        }

        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            paint.reset();
            paint.setAntiAlias(true);
            paint.setFilterBitmap(true);
            if (sky != null) canvas.drawBitmap(sky,null,new RectF(0,0,w,h),paint);
            paint.setShader(new LinearGradient(0,0,0,h,
                    new int[]{0xe0080c10,0x18080c10,0x10080c10,0xff080c10},
                    new float[]{0,.4f,.67f,1},Shader.TileMode.CLAMP));
            canvas.drawRect(0,0,w,h,paint);
            paint.setShader(null);
            if (car == null) return;
            float bottom = h - getPaddingBottom();
            float y = bottom - .08f*w;
            RectF oval = new RectF(.05f*w,y-.084f*w,.95f*w,y+.084f*w);
            paint.setStyle(Paint.Style.STROKE);
            paint.setColor(MINT);
            for (int i=10;i>=1;i--) {
                paint.setStrokeWidth(w*.008f*i);
                paint.setAlpha(4+36/i);
                canvas.drawOval(oval,paint);
            }
            paint.setStrokeWidth(.004f*w);
            paint.setAlpha(220);
            canvas.drawOval(oval,paint);
            paint.setAlpha(255);
            float cy = bottom - .216f*w;
            canvas.drawBitmap(car,null,new RectF(-.025f*w,cy-.347f*w,1.015f*w,cy+.347f*w),paint);
        }
    }

    static class Rings extends View {
        private final double battery, fuel;
        private final boolean tank;
        private final Paint pen = new Paint(Paint.ANTI_ALIAS_FLAG);
        Rings(Context c, double battery, double fuel, boolean tank) {
            super(c);
            this.battery = battery;
            this.fuel = fuel;
            this.tank = tank;
            pen.setStyle(Paint.Style.STROKE);
            pen.setStrokeCap(Paint.Cap.ROUND);
        }
        private void arc(Canvas canvas,float inset,double value,int color) {
            RectF bounds = new RectF(inset,inset,getWidth()-inset,getHeight()-inset);
            pen.setColor(0xff353b40);
            canvas.drawOval(bounds,pen);
            if (value > 0 && value <= 100) {
                pen.setColor(color);
                canvas.drawArc(bounds,90,(float)value*3.6f,false,pen);
            }
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth();
            pen.setStrokeWidth(w*.064f);
            arc(canvas,w*.04f,battery,MINT);
            if (tank) arc(canvas,w*.129f,fuel,0xff31b998);
        }
    }

    static class Dial extends View {
        private final int target;
        private final Paint tick = new Paint(Paint.ANTI_ALIAS_FLAG);
        Dial(Context c,int target) {
            super(c);
            this.target = target;
            tick.setStrokeCap(Paint.Cap.ROUND);
        }
        @Override protected void onDraw(Canvas canvas) {
            float r = Math.min(getWidth(),getHeight())*.48f;
            tick.setStrokeWidth(r*.057f);
            canvas.translate(getWidth()/2f,getHeight()/2f);
            canvas.rotate(-150);
            for (int i=0;i<=50;i++) {
                float t = i/50f;
                tick.setColor(t <= (target-18)/14f ? Color.rgb(64,131+(int)(95*t),255-(int)(77*t)) : 0xff282f38);
                canvas.drawLine(0,-r,0,-r*.87f,tick);
                canvas.rotate(6);
            }
        }
    }
}

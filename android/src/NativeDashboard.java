package com.acefina.mydeepal.community;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import org.json.*;
import java.io.*;
import static android.view.Gravity.*;
import static android.view.View.*;
import static android.view.ViewGroup.LayoutParams.*;

/** Native dashboard with a shared controller for navigation, reports and controls. */
final class NativeDashboard extends NativeScreens {
    private Bitmap car, perspective, sky;
    private java.util.List<String> renderedParts;
    private boolean moreTools;
    private String controlSection="Vehicle", healthSection="Overview";
    private boolean showExterior;
    private final Runnable ageTick = () -> {
        if (data != null) draw();
    };

    NativeDashboard(Activity activity, FrameLayout root) {
        super(activity);
        surface.addOnLayoutChangeListener((view,left,top,right,bottom,oldLeft,oldTop,oldRight,oldBottom) -> {
            if (right-left != oldRight-oldLeft && data != null) surface.post(ageTick);
        });
        surface.setClickable(true);
        loading();
        root.addView(surface);
        try (InputStream file = context.getAssets().open("car-top.png")) {
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inSampleSize = 2;
            Bitmap bitmap = BitmapFactory.decodeStream(file,null,options);
            if (bitmap != null) {
                Matrix turn = new Matrix();
                turn.postRotate(90);
                car = Bitmap.createBitmap(bitmap,0,0,bitmap.getWidth(),bitmap.getHeight(),turn,true);
            }
        } catch (IOException ignored) { /* Range remains available without the illustration. */ }
    }

    @Override Bitmap exterior() { return exterior(new VehicleLayers(null)); }

    private Bitmap exterior(VehicleLayers layers) {
        if (layers.parts.equals(renderedParts)) return perspective;
        try {
            Canvas canvas = null;
            for (String part : layers.parts) {
                String name = "s05_"+part.toLowerCase(java.util.Locale.ROOT).replace('-','_');
                int extra = context.getResources().getIdentifier(name,"drawable",context.getPackageName());
                try (InputStream stream = extra == 0 ? context.getAssets().open("s05/"+part+".png")
                        : context.getResources().openRawResource(extra)) {
                    Bitmap layer = BitmapFactory.decodeStream(stream);
                    if (layer == null) throw new IOException("Missing car layer");
                    if (canvas == null) {
                        perspective = Bitmap.createBitmap(layer.getWidth(),layer.getHeight(),Bitmap.Config.ARGB_8888);
                        canvas = new Canvas(perspective);
                    }
                    canvas.drawBitmap(layer,0,0,null);
                    layer.recycle();
                }
            }
            renderedParts = layers.parts;
        } catch (IOException ignored) {
            renderedParts = null;
            perspective = null;
        }
        return perspective;
    }

    void resume() {
        client.resume();
        ageTick.run();
    }

    void pause() {
        client.pause();
        surface.removeCallbacks(ageTick);
    }

    void detach() {
        client.close();
        reset();
    }

    private void reset() {
        surface.removeCallbacks(ageTick);
        surface.removeAllViews();
        data = null;
        scroll = null;
        returnTab = "";
        clearDrafts();
        loading();
    }

    private String returnTab = "";
    private int returnOffset;

    @Override void draw() {
        surface.removeCallbacks(ageTick);
        String page = str("page");
        colors();
        if (scroll != null && scroll.getTag() instanceof String) {
            returnTab = (String)scroll.getTag();
            returnOffset = scroll.getScrollY();
        }
        boolean needsAge = ("doors".equals(str("detail")) || "chargeControls".equals(str("detail"))) && !yes("dialog");
        if (secondary(page,needsAge)) {
            if (needsAge) surface.postDelayed(ageTick,60000);
            return;
        }
        boolean separateControls = yes("controls");
        boolean scenic = "Car".equals(page) && "compact".equals(str("theme"));
        String position = page + str("dates") + yes("charges") + yes("ev");
        position+=str("theme") + ("Controls".equals(page)?controlSection:"Diagnostics".equals(page)?healthSection:"");
        int y = position.equals(returnTab) ? returnOffset : 0;
        surface.removeAllViews();
        if (signature()) {
            surface.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{hero,bg,bg}));
        } else surface.setBackgroundColor(bg);
        surface.setGravity(TOP | CENTER_HORIZONTAL);
        int width = Math.min(availableWidth(),dp(560));
        LinearLayout header = row();
        header.setPadding(dp(16),dp(6),dp(14),dp(6));
        String title = "Car".equals(page) ? str("name") : separateControls && "Diagnostics".equals(page) ? "Health" : page;
        TextView heading = type(title,scenic ? 18 : 25,ink,true);
        heading.setLetterSpacing(-.025f);
        flex(header,heading);
        space(header,6);
        LinearLayout tools = row();
        GradientDrawable pill = shape(scenic ? 0x90080c10 : tile,26);
        pill.setStroke(dp(1),edge);
        tools.setBackground(pill);
        ImageView refresh = round(R.drawable.ic_refresh,"Refresh","refresh");
        if (scenic) {
            refresh.setColorFilter(ink);
            ripple(refresh,Color.TRANSPARENT,24);
        }
        tools.addView(refresh);
        ImageView settings = round(R.drawable.ic_settings,"Appearance and account","theme");
        settings.setColorFilter(ink);
        if (scenic) ripple(settings,Color.TRANSPARENT,24);
        tools.addView(settings);
        header.addView(tools);
        if (!scenic) surface.addView(header,width,WRAP_CONTENT);
        scroll = new ScrollView(context);
        scroll.setTag(position);
        scroll.setVerticalScrollBarEnabled(false);
        FrameLayout content = new FrameLayout(context);
        content.addView(scroll,MATCH_PARENT,MATCH_PARENT);
        surface.addView(content,new LinearLayout.LayoutParams(width,0,1));
        LinearLayout body = column();
        body.setGravity(TOP);
        body.setPadding(dp(14),dp(3),dp(14),dp(100));
        LinearLayout stack = column();
        scroll.addView(stack,MATCH_PARENT,WRAP_CONTENT);
        boolean stale = reportStale();
        if (scenic) horizon(stack,header,width,stale);
        else freshness(body);
        stack.addView(body,MATCH_PARENT,WRAP_CONTENT);
        if (!str("status").isEmpty()) note(body,str("status"),warn);
        if (yes("busy")) {
            ProgressBar spinner = new ProgressBar(context,null,android.R.attr.progressBarStyleHorizontal);
            spinner.setIndeterminate(true);
            body.addView(spinner,MATCH_PARENT,dp(6));
        }
        switch (page) {
            case "Car":
                if (signature() && yes("serviceSoon")) healthSection="Overview";
                maintenance(body,true);
                if (signature()) {
                    signatureHome(body,stale,width);
                    alerts(body);
                    break;
                }
                if (scenic) {
                    shortcuts(body,width);
                    summaries(body,width,stale);
                    if (yes("hasClimate")) climate(body);
                    alerts(body);
                    break;
                }
                overview(body,stale);
                controls(body);
                alerts(body);
                break;
            case "Controls":
                if (signature()) signatureControls(body); else controls(body);
                break;
            case "Energy": energy(body); break;
            case "Diagnostics":
                if (signature()) {
                    sections(body,false,"Overview","Alerts","Diagnostics");
                    if ("Alerts".equals(healthSection)) alerts(body);
                    else if ("Diagnostics".equals(healthSection)) diagnostics(body);
                    else {
                        maintenance(body,false);
                        vehicleWarnings(body,new VehicleLayers(!stale && VehicleReport.currentAccess(data,VehicleReport.now())?
                                data.optJSONObject("openings"):null));
                        link(body,"Tire pressure","pressure");
                        alerts(body);
                    }
                } else {
                    maintenance(body,false);
                    diagnostics(body);
                }
                break;
            default: reset(); return;
        }
        LinearLayout nav = row();
        nav.setPadding(dp(4),dp(5),dp(4),dp(5));
        GradientDrawable glass = shape("compact".equals(str("theme")) ? 0xfa252930 : panel,36);
        glass.setStroke(dp(1),edge);
        nav.setBackground(glass);
        nav.setElevation(dp(6));
        nav.setClickable(true);
        tab(nav,"Car",separateControls ? "Home" : "Car",R.drawable.ic_vehicle);
        if (separateControls) tab(nav,"Controls","Controls",R.drawable.ic_settings);
        tab(nav,"Energy","Energy",R.drawable.ic_energy);
        tab(nav,"Diagnostics",separateControls ? "Health" : "Diagnostics",R.drawable.ic_health);
        int navWidth = Math.min(width-dp(24),dp(separateControls ? 394 : 316));
        FrameLayout.LayoutParams pos = new FrameLayout.LayoutParams(navWidth,WRAP_CONTENT,BOTTOM | CENTER_HORIZONTAL);
        pos.bottomMargin = dp(10);
        nav.addOnLayoutChangeListener((view,left,top,right,bottom,oldLeft,oldTop,oldRight,oldBottom) -> {
            // Keep the last controls reachable above the floating tabs at large text sizes.
            body.setPadding(dp(14),dp(3),dp(14),bottom-top+dp(28));
        });
        content.addView(nav,pos);

        ScrollView target = scroll;
        if (y > 0) target.post(() -> target.scrollTo(0,y));
        surface.postDelayed(ageTick,60000);
    }

    private void tab(LinearLayout nav,String page,String title,int asset) {
        boolean selected = str("page").equals(page);
        LinearLayout item = column();
        item.setGravity(CENTER);
        item.setMinimumHeight(dp(56));
        int color = selected ? accent : ink;
        item.addView(icon(asset,color),dp(25),dp(25));
        space(item,3);
        TextView caption = type(title,11,color,selected);
        caption.setGravity(CENTER);
        item.addView(caption);
        item.setSelected(selected);
        ripple(item,selected ? bg : Color.TRANSPARENT,30);
        bind(item,"tab"+page);
        flex(nav,item);
    }

    private boolean reportStale() {
        long timestamp = data.optLong("updatedAt"), age = VehicleReport.now()-timestamp;
        return timestamp <= 0 || age > 1800 || age < -60;
    }

    private String freshnessLabel(boolean stale) {
        long timestamp = data.optLong("updatedAt");
        long age = System.currentTimeMillis()/1000 - timestamp;

        String elapsed = age < 60 ? "Just now" : age < 3600 ? age/60+" min ago" :
                age < 86400 ? age/3600+" h ago" : age/86400+" d ago";
        String caption = timestamp <= 0 ? "Waiting for first report" :
                age < -60 ? "Check report time" : "Updated " + elapsed + (stale ? " · May be out of date" : "");
        if (yes("sample")) caption = stale ? "Sample car · " + caption : "Sample car  ·  Preview";
        return caption;
    }

    boolean freshness(LinearLayout parent) {
        boolean stale = reportStale();
        String caption = freshnessLabel(stale);
        LinearLayout status = row();
        int tint = stale ? warn : accent;
        View dot = new View(context);
        dot.setBackground(shape(tint,4));
        status.addView(dot,dp(7),dp(7));
        space(status,7);
        flex(status,type(caption,13,tint,true));
        if (!str("odo").isEmpty()) {
            space(status,6);
            TextView odo = type(str("odo"),12,muted,false);
            odo.setMaxWidth(availableWidth()/3);
            status.addView(odo);
        }
        parent.addView(status);
        return stale;
    }

    private void horizon(LinearLayout parent, LinearLayout header, int width, boolean stale) {
        boolean current = VehicleReport.currentAccess(data,VehicleReport.now());
        VehicleLayers layers = new VehicleLayers(current ? data.optJSONObject("openings") : null);
        if (sky == null) sky = BitmapFactory.decodeResource(context.getResources(),R.drawable.horizon);
        FrameLayout scene = new FrameLayout(context);
        HorizonArt.Scene art = new HorizonArt.Scene(context,sky,exterior(layers));
        scene.addView(art,MATCH_PARENT,MATCH_PARENT);
        LinearLayout content = column();
        content.addView(header,MATCH_PARENT,WRAP_CONTENT);
        LinearLayout range = row(), labels = column(), distance = row();
        range.setPadding(dp(18),0,dp(16),0);
        View stroke = new View(context);
        stroke.setBackground(shape(HorizonArt.MINT,2));
        range.addView(stroke,dp(3),MATCH_PARENT);
        space(range,10);
        TextView value = type(str("range"),47,Color.WHITE,true);
        value.setLetterSpacing(-.045f);
        value.setShadowLayer(dp(6),0,dp(1),0xa0000000);
        distance.addView(value);
        space(distance,5);
        distance.setGravity(TOP);
        TextView unit = type("km",16,ink,false);
        unit.setPadding(0,0,0,dp(5));
        distance.addView(unit);
        labels.addView(distance,WRAP_CONTENT,WRAP_CONTENT);
        TextView caption = type(str("rangeLabel"),13,Color.WHITE,true);
        caption.setShadowLayer(dp(5),0,dp(1),Color.BLACK);
        labels.addView(caption);
        flex(range,labels);
        content.addView(range);
        content.addView(new Space(context),1,Math.round(width*.345f));

        LinearLayout status = row(), description = column();
        status.setPadding(dp(16),dp(4),dp(14),dp(5));
        boolean unknown = !current || data.isNull("isLocked");
        int color = unknown ? muted : yes("isLocked") ? HorizonArt.MINT : warn;
        if (!unknown) {
            status.addView(icon(yes("isLocked") ? R.drawable.ic_doors : R.drawable.ic_unlocked,color),dp(24),dp(24));
            space(status,8);
        }
        description.addView(type(unknown ? "Lock unknown" : str("lock"),16,ink,true));
        space(description,2);
        String age = freshnessLabel(stale);
        if (!stale && !data.isNull("powerOn")) age += yes("powerOn") ? " · Power on" : " · Power off";
        description.addView(type(age,12,stale ? warn : HorizonArt.MINT,true));
        flex(status,description);
        ImageView pressure = round(R.drawable.ic_tire,"Tire pressure","pressure");
        pressure.setColorFilter(yes("tireAlarm") ? warn : ink);
        ripple(pressure,0x30ffffff,24);
        status.addView(pressure);
        content.addView(status);
        status.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> art.setPadding(0,0,0,b-t));
        scene.addView(content,MATCH_PARENT,WRAP_CONTENT);
        parent.addView(scene,MATCH_PARENT,WRAP_CONTENT);
        vehicleWarnings(parent,layers);
    }

    private void vehicleWarnings(LinearLayout parent,VehicleLayers layers) {
        if (yes("tireAlarm")) warning(parent,"Tire warning · Check pressure","pressure");
        if (!layers.openItems.isEmpty()) warning(parent,"Open · "+TextUtils.join(", ",layers.openItems),null);
        if (layers.windowConflict) warning(parent,"Window readings disagree. Check the car.",null);
        else if (yes("windows") && layers.windowUnknown) {
            TextView unknownWindow = type("Window position unavailable",13,muted,false);
            unknownWindow.setPadding(dp(18),dp(5),dp(18),dp(5));
            parent.addView(unknownWindow);
        }
    }

    // Malik Zaka’s Signature design uses the same report and command handlers as Compact.
    private void signatureHome(LinearLayout body,boolean stale,int width) {
        boolean current=!stale && VehicleReport.currentAccess(data,VehicleReport.now());
        VehicleLayers layers=new VehicleLayers(current?data.optJSONObject("openings"):null);
        LinearLayout range=row();
        TextView km=type(str("range"),46,ink,true);
        km.setLetterSpacing(-.04f);
        range.addView(km);
        space(range,6);
        range.addView(type("km",19,muted,false));
        space(range,14);
        flex(range,type(str("rangeLabel"),14,muted,false));
        body.addView(range);
        FrameLayout heroCar=new FrameLayout(context);
        ImageView carView=new ImageView(context);
        carView.setImageBitmap(exterior(layers));
        carView.setScaleType(ImageView.ScaleType.FIT_CENTER);
        carView.setScaleX(1.18f);
        carView.setScaleY(1.18f);
        heroCar.addView(carView,MATCH_PARENT,MATCH_PARENT);
        heroCar.addView(round(R.drawable.ic_tire,"Tire pressure","pressure"),
                new FrameLayout.LayoutParams(dp(48),dp(48),END|BOTTOM));
        body.addView(heroCar,MATCH_PARENT,Math.round((width-dp(28))*.56f));
        boolean unknown=!current || data.isNull("isLocked");
        LinearLayout status=row();
        if (!unknown) {
            status.addView(icon(yes("isLocked")?R.drawable.ic_doors:R.drawable.ic_unlocked,
                    yes("isLocked")?accent:warn),dp(18),dp(18));
            space(status,7);
        }
        flex(status,type(unknown?"Lock unknown":str("lock"),15,unknown?muted:yes("isLocked")?ink:warn,true));
        if (yes("hasClimate")) status.addView(type("Cabin  "+str("cabin"),14,muted,false));
        body.addView(status);
        vehicleWarnings(body,layers);
        space(body,8);
        String charge=str("charging");
        level(body,charge.isEmpty() || "Unplugged".equals(charge)?"Electric":(stale?"Last · ":"")+charge,
                "percent","electric","battery",R.drawable.ic_energy,"chargeControls");
        if (yes("fuelTank")) level(body,"Fuel","fuelLevel","fuel","petrol",R.drawable.ic_fuel,"tabEnergy");
        link(body,"Charging settings","chargeControls");
        JSONArray drive=list("lastDrive");
        if (drive.length()>0) {
            LinearLayout last=card(body);
            last.setBackground(shape(tile,20));
            pair(last,drive.optString(0),"See all  ↗",17);
            note(last,drive.optString(1),muted);
            space(last,10);
            boolean narrow=width<dp(355) || context.getResources().getConfiguration().fontScale>1.15f;
            LinearLayout stats=narrow?column():row();
            String[] names={"Distance","Battery used","Est. fuel"};
            for (int i=0;i<names.length;i++) {
                String value=drive.optString(i+2);
                if (value.isEmpty()) continue;
                if (narrow) pair(stats,names[i],value,14);
                else {
                    LinearLayout metric=column();
                    metric.addView(type(names[i],12,muted,false));
                    space(metric,4);
                    metric.addView(type(value,16,ink,true));
                    flex(stats,metric);
                }
            }
            last.addView(stats);
            bind(last,"tabEnergy");
        }
    }

    private void level(LinearLayout parent,String title,String value,String distance,String reading,int asset,String id) {
        LinearLayout line=row(), label=column(), amounts=column();
        line.setPadding(dp(2),dp(10),dp(2),dp(10));
        line.setMinimumHeight(dp(64));
        line.addView(icon(asset,accent),dp(24),dp(24));
        space(line,12);
        label.addView(type(title,16,ink,true));
        bar(label,data.optDouble(reading),accent);
        flex(line,label);
        space(line,15);
        amounts.setGravity(END);
        amounts.addView(type(str(value),19,ink,true));
        amounts.addView(type(str(distance),13,muted,false));
        line.addView(amounts);
        space(line,10);
        line.addView(icon(R.drawable.ic_forward,muted),dp(14),dp(14));
        ripple(line,Color.TRANSPARENT,15);
        bind(line,id);
        parent.addView(line,MATCH_PARENT,WRAP_CONTENT);
    }

    private void sections(LinearLayout parent,boolean controls,String... choices) {
        LinearLayout tabs=row();
        tabs.setGravity(BOTTOM);
        for (String title:choices) {
            if (title.equals("Climate") && !yes("hasClimate") || title.equals("Seats") && !yes("seats")) continue;
            boolean selected=title.equals(controls?controlSection:healthSection);
            LinearLayout tab=column();
            TextView label=type(title,15,selected?accent:muted,selected);
            label.setGravity(CENTER);
            label.setMinHeight(dp(48));
            tab.addView(label,MATCH_PARENT,WRAP_CONTENT);
            View line=new View(context);
            line.setBackground(shape(selected?accent:edge,2));
            tab.addView(line,MATCH_PARENT,dp(2));
            tab.setSelected(selected);
            action(tab,()->{
                if (controls) controlSection=title; else healthSection=title;
                draw();
            });
            flex(tabs,tab);
        }
        space(parent,8);
        parent.addView(tabs);
        space(parent,14);
    }

    private void mapControl(LinearLayout side,String title,int asset,String id) {
        LinearLayout line=row();
        shortcut(line,title,asset,id);
        side.addView(line,MATCH_PARENT,WRAP_CONTENT);
    }

    private void signatureControls(LinearLayout body) {
        if (controlSection.equals("Climate") && !yes("hasClimate") || controlSection.equals("Seats") && !yes("seats"))
            controlSection="Vehicle";
        sections(body,true,"Vehicle","Climate","Seats");
        if (!"Vehicle".equals(controlSection)) {
            boolean cabin="Climate".equals(controlSection);
            ImageView art=new ImageView(context);
            art.setImageResource(cabin?R.drawable.cabin_rhd:R.drawable.cabin_seats);
            art.setScaleType(ImageView.ScaleType.FIT_CENTER);
            art.setBackground(shape(cabin?Color.BLACK:Color.TRANSPARENT,20));
            art.setClipToOutline(true);
            body.addView(art,MATCH_PARENT,dp(cabin?184:230));
            if (cabin) climate(body);
            else seats(body);
            return;
        }
        LinearLayout map=row(),left=column(),right=column();
        if (yes("flash")) {
            mapControl(left,"Flash",R.drawable.ic_flash,"flash");
            mapControl(right,"Horn",R.drawable.ic_horn,"horn");
            space(left,56);
            space(right,88);
        }
        if (yes("windows")) mapControl(left,"Windows",R.drawable.ic_window,"windows");
        if (yes("trunk")) mapControl(right,"Trunk",R.drawable.ic_trunk,"trunk");
        flex(map,left);
        ImageView top=new ImageView(context);
        top.setImageBitmap(car);
        map.addView(top,new LinearLayout.LayoutParams(0,dp(302),1.65f));
        flex(map,right);
        body.addView(map,MATCH_PARENT,WRAP_CONTENT);
        boolean fresh=VehicleReport.currentAccess(data,VehicleReport.now());
        vehicleWarnings(body,new VehicleLayers(fresh?data.optJSONObject("openings"):null));
        if (yes("doors")) {
            space(body,12);
            String lock=!fresh || data.isNull("isLocked")?"Lock unknown":str("lock");
            body.addView(button("Doors  ·  "+lock,"doors",bg,accent),MATCH_PARENT,WRAP_CONTENT);
        }
        link(body,"Tire pressure","pressure");
        if (yes("flash")) link(body,"Find car","find");
    }

    private void warning(LinearLayout parent,String message,String action) {
        TextView text = type(message,14,warn,true);
        text.setPadding(dp(18),dp(6),dp(18),dp(6));
        if (action != null) {
            text.setMinHeight(dp(48));
            text.setGravity(CENTER_VERTICAL);
            bind(text,action);
        }
        parent.addView(text,MATCH_PARENT,WRAP_CONTENT);
    }

    private void goToClimate(View control) {
        action(control,()->{
            View panel = scroll.findViewWithTag("climatePanel");
            if (panel == null) return;
            Rect bounds = new Rect();
            panel.getDrawingRect(bounds);
            scroll.offsetDescendantRectToMyCoords(panel,bounds);
            scroll.smoothScrollTo(0,bounds.top-dp(8));
        });
    }

    private void quick(LinearLayout group,String title,int asset,String id) {
        boolean vertical = group.getOrientation()==LinearLayout.VERTICAL;
        LinearLayout item = vertical ? row() : column();
        if (!vertical) item.setGravity(CENTER);
        int size = vertical || availableWidth()<dp(350) ? 48 : 56;
        boolean active = "doors".equals(id) && yes("isLocked") && VehicleReport.currentAccess(data,VehicleReport.now());
        ImageView circle = icon(asset,active ? bg : ink);
        GradientDrawable fill = shape(active ? HorizonArt.MINT : HorizonArt.GRAPHITE,size/2);
        fill.setStroke(dp(1),active ? HorizonArt.MINT : edge);
        circle.setBackground(fill);
        int pad = dp((size-24)/2);
        circle.setPadding(pad,pad,pad,pad);
        item.addView(circle,dp(size),dp(size));
        space(item,vertical ? 12 : 5);
        TextView label = type(title,vertical ? 15 : 12,vertical ? ink : muted,true);
        label.setGravity(CENTER);
        item.addView(label);
        item.setContentDescription(title);
        ripple(item,Color.TRANSPARENT,size/2);
        if ("climatePanel".equals(id)) goToClimate(item);
        else if (yes("sample") && !yes(id) && ("doors".equals(id)||"windows".equals(id)||"trunk".equals(id))) {
            action(item,()->Toast.makeText(context,"Preview only. No command sent.",Toast.LENGTH_SHORT).show());
        } else bind(item,id);
        if (vertical) {
            space(group,6);
            group.addView(item,MATCH_PARENT,WRAP_CONTENT);
        } else flex(group,item);
    }

    private void shortcuts(LinearLayout parent,int width) {
        boolean large = width<dp(300) || context.getResources().getConfiguration().fontScale>1.25f;
        LinearLayout group = large ? column() : row();
        space(parent,8);
        if (yes("doors") || yes("sample")) quick(group,"Doors",R.drawable.ic_doors,"doors");
        if (yes("windows") || yes("sample")) quick(group,"Windows",R.drawable.ic_window,"windows");
        if (yes("trunk") || yes("sample")) quick(group,"Trunk",R.drawable.ic_trunk,"trunk");
        if (yes("hasClimate")) quick(group,"Climate",R.drawable.ic_climate,"climatePanel");
        if (yes("seats")) quick(group,"Seats",R.drawable.ic_seat,"seats");
        parent.addView(group,MATCH_PARENT,WRAP_CONTENT);
        if (!yes("flash")) return;
        if (moreTools || group.getChildCount()==0) {
            LinearLayout extra = large ? column() : row();
            space(parent,10);
            quick(extra,"Flash",R.drawable.ic_flash,"flash");
            quick(extra,"Horn",R.drawable.ic_horn,"horn");
            quick(extra,"Find car",R.drawable.ic_find,"find");
            parent.addView(extra,MATCH_PARENT,WRAP_CONTENT);
        }
        if (group.getChildCount()==0) return;
        FrameLayout toggle = new FrameLayout(context);
        View pill = new View(context);
        pill.setBackground(shape(HorizonArt.GRAPHITE,12));
        toggle.addView(pill,new FrameLayout.LayoutParams(dp(56),dp(22),CENTER));
        ImageView arrow = icon(R.drawable.ic_forward,muted);
        arrow.setRotation(moreTools ? -90 : 90);
        toggle.addView(arrow,new FrameLayout.LayoutParams(dp(18),dp(18),CENTER));
        toggle.setContentDescription(moreTools ? "Hide extra controls" : "Show flash, horn and find car");
        action(toggle,()->{ moreTools = !moreTools; draw(); });
        parent.addView(toggle,MATCH_PARENT,dp(48));
    }

    private void targetDial(LinearLayout parent) {
        LinearLayout controls = row();
        ImageView down = round(R.drawable.ic_minus,"Lower target","lowerTarget");
        ImageView up = round(R.drawable.ic_plus,"Raise target","raiseTarget");
        controls.addView(down);
        FrameLayout dial = new FrameLayout(context);
        dial.addView(new HorizonArt.Dial(context,data.optInt("temp")),MATCH_PARENT,MATCH_PARENT);
        LinearLayout text = column();
        text.setGravity(CENTER);
        text.addView(type("Target",12,muted,false));
        text.addView(type(str("temp")+"°",34,ink,true));
        dial.addView(text,new FrameLayout.LayoutParams(MATCH_PARENT,WRAP_CONTENT,CENTER));
        if (availableWidth()<dp(320) || context.getResources().getConfiguration().fontScale>1.35f)
            dial.getChildAt(0).setVisibility(GONE);
        dial.setMinimumHeight(dp(206));
        flex(controls,dial);
        controls.addView(up);
        parent.addView(controls);
    }

    private void graphite(View view) {
        GradientDrawable face = shape(HorizonArt.GRAPHITE,19);
        face.setStroke(dp(1),0xff34393e);
        view.setBackground(face);
        view.setClipToOutline(true);
    }

    private LinearLayout summaryLabel(String title) {
        LinearLayout labels = column();
        labels.setGravity(TOP);
        labels.setPadding(dp(13),dp(13),dp(8),dp(12));
        labels.addView(type(title,15,ink,true));
        space(labels,7);
        return labels;
    }

    private FrameLayout temperatureTile(boolean large) {
        FrameLayout tile = new FrameLayout(context);
        graphite(tile);
        LinearLayout labels = summaryLabel("Temperature");
        labels.addView(type("Inside",12,muted,false));
        space(labels,3);
        labels.addView(type(str("inside"),27,ink,true));
        tile.addView(labels);
        if (context.getResources().getConfiguration().fontScale>1.3f) {
            if (yes("hasClimate")) goToClimate(tile);
            return tile;
        }
        ImageView symbol = icon(R.drawable.ic_power,ink);
        int diameter = large ? 84 : 96;
        symbol.setPadding(dp(33),dp(33),dp(33),dp(33));
        symbol.setBackground(shape(0x14ffffff,diameter/2));
        FrameLayout.LayoutParams pos = new FrameLayout.LayoutParams(dp(diameter),dp(diameter),END | BOTTOM);
        pos.setMarginEnd(dp(large ? -8 : -21));
        pos.bottomMargin = dp(large ? -8 : -22);
        tile.addView(symbol,pos);
        if (yes("hasClimate")) {
            tile.setContentDescription("Inside "+str("inside")+". Show climate controls");
            goToClimate(tile);
        }
        return tile;
    }

    private void rangeLine(LinearLayout parent,int icon,int color,String value) {
        LinearLayout line = row();
        line.addView(icon(icon,color),dp(15),dp(15));
        space(line,3);
        line.addView(type(value,12,ink,false));
        parent.addView(line);
        space(parent,4);
    }

    private FrameLayout energyTile(boolean large) {
        FrameLayout tile = new FrameLayout(context);
        graphite(tile);
        LinearLayout labels = summaryLabel("Energy");
        rangeLine(labels,R.drawable.ic_energy,HorizonArt.MINT,str("electric"));
        if (yes("fuelTank")) rangeLine(labels,R.drawable.ic_fuel,0xff31b998,str("fuel"));
        tile.addView(labels);
        if (context.getResources().getConfiguration().fontScale>1.3f) {
            labels.addView(type("Battery "+str("percent"),15,ink,true));
            if (yes("fuelTank")) labels.addView(type("Fuel "+str("fuelLevel"),15,ink,true));
            bind(tile,"tabEnergy");
            return tile;
        }
        ImageView arrow = icon(R.drawable.ic_forward,HorizonArt.MINT);
        arrow.setRotation(-45);
        FrameLayout.LayoutParams pos = new FrameLayout.LayoutParams(dp(16),dp(16),TOP | END);
        pos.setMarginEnd(dp(12));
        pos.topMargin = dp(14);
        tile.addView(arrow,pos);
        FrameLayout gauge = new FrameLayout(context);
        gauge.addView(new HorizonArt.Rings(context,data.optDouble("battery"),data.optDouble("petrol"),yes("fuelTank")));
        LinearLayout values = column();
        values.setGravity(CENTER);
        values.addView(type(str("percent"),17,ink,true));
        if (yes("fuelTank")) {
            LinearLayout fuel = row();
            fuel.addView(icon(R.drawable.ic_fuel,muted),dp(13),dp(13));
            space(fuel,1);
            fuel.addView(type(str("fuelLevel"),11,muted,true));
            values.addView(fuel,WRAP_CONTENT,WRAP_CONTENT);
        }
        gauge.addView(values,new FrameLayout.LayoutParams(MATCH_PARENT,WRAP_CONTENT,CENTER));
        int size = large ? dp(126) : Math.min(dp(108),availableWidth()/4);
        pos = new FrameLayout.LayoutParams(size,size,END | BOTTOM);
        pos.setMarginEnd(dp(large ? 3 : -15));
        pos.bottomMargin = dp(large ? -5 : -19);
        tile.addView(gauge,pos);
        tile.setContentDescription("Energy history. Battery "+str("percent")+", "+str("electric")+
                (yes("fuelTank") ? ". Fuel "+str("fuelLevel")+", "+str("fuel") : ""));
        bind(tile,"tabEnergy");
        return tile;
    }

    private void stat(LinearLayout parent,String value,String name) {
        LinearLayout box = column();
        box.setGravity(CENTER);
        TextView number = type(value,13,ink,true);
        number.setGravity(CENTER);
        box.addView(number);
        space(box,2);
        box.addView(type(name,11,muted,false));
        if (parent.getOrientation()==LinearLayout.VERTICAL) {
            space(parent,5);
            parent.addView(box,MATCH_PARENT,WRAP_CONTENT);
        } else flex(parent,box);
    }

    private void summaries(LinearLayout parent,int width,boolean stale) {
        float scale = context.getResources().getConfiguration().fontScale;
        boolean stacked = width<dp(347) || scale>1.07f;
        LinearLayout tiles = stacked ? column() : row();
        FrameLayout temperature = temperatureTile(stacked), energy = energyTile(stacked);
        if (stacked) {
            tiles.addView(temperature,MATCH_PARENT,WRAP_CONTENT);
            space(tiles,10);
            tiles.addView(energy,MATCH_PARENT,WRAP_CONTENT);
        } else {
            tiles.addView(temperature,new LinearLayout.LayoutParams(0,dp(142),1));
            space(tiles,10);
            tiles.addView(energy,new LinearLayout.LayoutParams(0,dp(142),1));
        }
        parent.addView(tiles,MATCH_PARENT,WRAP_CONTENT);
        LinearLayout charge = row(), details = column();
        graphite(charge);
        charge.setMinimumHeight(dp(66));
        charge.setPadding(dp(12),dp(10),dp(12),dp(10));
        ImageView bolt = icon(R.drawable.ic_energy,HorizonArt.MINT);
        bolt.setBackground(shape(0x153ddfb0,12));
        bolt.setPadding(dp(8),dp(8),dp(8),dp(8));
        charge.addView(bolt,dp(40),dp(40));
        space(charge,12);
        String subtitle = stale ? "" : str("chargeDetail");
        details.addView(type((stale ? "Last report · " : "")+str("charging"),15,stale ? warn : ink,true));
        space(details,3);
        details.addView(type(subtitle.isEmpty() ? "Charging settings" : subtitle,12,muted,false));
        if (yes("isCharging") && !stale && data.optDouble("battery")<100) bar(details,data.optDouble("battery"),HorizonArt.MINT);
        flex(charge,details);
        space(charge,8);
        charge.addView(icon(R.drawable.ic_forward,muted),dp(17),dp(17));
        bind(charge,"chargeControls");
        space(parent,10);
        parent.addView(charge,MATCH_PARENT,WRAP_CONTENT);
        LinearLayout stats = scale>1.3f ? column() : row();
        graphite(stats);
        stats.setPadding(dp(6),dp(10),dp(6),dp(10));
        stat(stats,str("mileage"),"Odometer");
        if (!str("humidity").isEmpty()) stat(stats,str("humidity"),"Humidity");
        else if (!"—".equals(str("outside"))) stat(stats,str("outside"),"Outside");
        else stat(stats,str("minimumPsi"),"Lowest tire");
        if (!data.isNull("reportedLimit")) stat(stats,str("reportedLimit")+"%","Charge limit");
        space(parent,10);
        parent.addView(stats,MATCH_PARENT,WRAP_CONTENT);
    }

    private void overview(LinearLayout parent, boolean stale) {
        LinearLayout box = card(parent);
        box.setPadding(0,0,0,0);
        LinearLayout top = row();
        GradientDrawable tint = new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{panel,hero});
        float r = dp(18);
        tint.setCornerRadii(new float[]{r,r,r,r,0,0,0,0});
        top.setBackground(tint);
        top.setPadding(dp(14),dp(8),dp(8),dp(8));
        LinearLayout range = column();
        LinearLayout distance = row();
        distance.setBaselineAligned(true);
        distance.setGravity(BOTTOM);
        TextView total = type(str("range"),42,ink,true);
        total.setLetterSpacing(-.03f);
        total.setAutoSizeTextTypeUniformWithConfiguration(16,42,1,android.util.TypedValue.COMPLEX_UNIT_SP);
        total.setMaxLines(1);
        total.setMaxWidth(Math.round((Math.min(availableWidth(),dp(560))-dp(50))*.43f)-dp(34));
        distance.addView(total,WRAP_CONTENT,dp(52));
        space(distance,4);
        distance.addView(type("km",17,muted,false));
        range.addView(distance);
        range.addView(type(str("rangeLabel"),14,muted,false));
        space(range,13);
        // Match the Worker's shorter freshness window for door readings.
        boolean unknown = stale || data.isNull("isLocked") || !VehicleReport.currentAccess(data,VehicleReport.now());
        int color = unknown ? muted : yes("isLocked") ? accent : warn;
        LinearLayout lock = row();
        if (!unknown) {
            lock.addView(icon(yes("isLocked") ? R.drawable.ic_doors : R.drawable.ic_unlocked,color),dp(17),dp(17));
            space(lock,4);
        }
        flex(lock,type(unknown ? "Lock unknown" : str("lock"),14,color,true));
        range.addView(lock);
        TextView mode = type(showExterior ? "Tire view" : "Car view",13,accent,true);
        mode.setGravity(CENTER_VERTICAL);
        mode.setMinHeight(dp(48));
        mode.setCompoundDrawablesRelativeWithIntrinsicBounds(showExterior ? R.drawable.ic_tire : R.drawable.ic_vehicle,0,0,0);
        mode.setCompoundDrawableTintList(ColorStateList.valueOf(accent));
        mode.setCompoundDrawablePadding(dp(5));
        ripple(mode,Color.TRANSPARENT,14);
        mode.setOnClickListener(v -> {
            if (data == null || !str("detail").isEmpty() || yes("dialog")) return;
            showExterior = !showExterior;
            draw();
        });
        range.addView(mode);
        top.addView(range,new LinearLayout.LayoutParams(0,WRAP_CONTENT,.43f));
        LinearLayout pressures = row();
        JSONArray wheels = list("tires");
        if (showExterior && exterior()!=null) {
            ImageView model = new ImageView(context);
            model.setImageBitmap(perspective);
            model.setContentDescription("S05 illustration");
            pressures.addView(model,MATCH_PARENT,dp(148));
        } else for (int col=0;col<2;col++) {
            LinearLayout side = column();
            side.setGravity(CENTER);
            if (wheels.length()==4) {
                for (int i=col;i<4;i+=2) {
                    JSONArray tire = wheels.optJSONArray(i);
                    if (i>=2) space(side,52);
                    String value = tire.optString(1);
                    TextView reading = type(value,14,value.contains("⚠") ? warn : ink,true);
                    reading.setContentDescription(tire.optString(0)+" "+value+" psi");
                    side.addView(reading);
                    side.addView(type("psi",11,muted,false));
                }
            }
            flex(pressures,side);
            if (col==0 && car!=null) {
                ImageView image = new ImageView(context);
                image.setImageBitmap(car);
                image.setScaleType(ImageView.ScaleType.FIT_CENTER);
                pressures.addView(image,new LinearLayout.LayoutParams(0,dp(148),1.75f));
            }
        }
        top.addView(pressures,new LinearLayout.LayoutParams(0,WRAP_CONTENT,.57f));
        box.addView(top,MATCH_PARENT,WRAP_CONTENT);
        LinearLayout gauges = row();
        gauges.setPadding(dp(14),dp(10),dp(14),dp(13));
        flex(gauges,gauge("Electric","percent","electric","battery",accent,R.drawable.ic_energy));
        if (yes("fuelTank")) {
            space(gauges,18);
            flex(gauges,gauge("Fuel","fuelLevel","fuel","petrol",muted,R.drawable.ic_fuel));
        }
        box.addView(gauges);
        if (!str("charging").isEmpty() && !"Unplugged".equals(str("charging"))) {
            TextView charge = type((stale ? "Last report · " : "")+str("charging"),13,stale ? warn : muted,false);
            charge.setPadding(dp(15),0,dp(15),dp(12));
            box.addView(charge);
        }
        divider(box);
        LinearLayout link=row();
        link.setPadding(dp(15),dp(12),dp(15),dp(12));
        link.setMinimumHeight(dp(48));
        link.addView(icon(R.drawable.ic_energy,accent),dp(20),dp(20));
        space(link,8);
        flex(link,type("Charging",15,accent,true));
        TextView hint=type(yes("limitForm")?"Limit & schedule":"Plan a charge",13,muted,false);
        hint.setMaxWidth(availableWidth()*2/5);
        link.addView(hint);
        space(link,8);
        link.addView(icon(R.drawable.ic_forward,accent),dp(15),dp(15));
        bind(link,"chargeControls");
        box.addView(link);
    }

    private LinearLayout gauge(String title,String value,String distance,String reading,int color,int asset) {
        LinearLayout section = column(), label = row();
        label.addView(icon(asset,color),dp(16),dp(16));
        space(label,5);
        label.addView(type(title,13,muted,true));
        section.addView(label);
        space(section,6);
        LinearLayout numbers = row();
        flex(numbers,type(str(value),21,ink,true));
        numbers.addView(type(str(distance),13,muted,false));
        section.addView(numbers);
        bar(section,data.optDouble(reading),color);
        return section;
    }

    private void shortcut(LinearLayout parent,String title,int asset,String action) {
        LinearLayout box = column();
        box.setGravity(CENTER);
        ImageView circle = round(asset,title,action);
        circle.setColorFilter(ink);
        circle.setPadding(dp(11),dp(11),dp(11),dp(11));
        ripple(circle,panel,24);
        box.addView(circle);
        space(box,6);
        TextView name = type(title,12,muted,false);
        name.setGravity(CENTER);
        box.addView(name);
        flex(parent,box);
    }
    private void controls(LinearLayout parent) {
        LinearLayout quick = row();
        boolean fullRow = yes("protected") && yes("doors") && yes("windows") && yes("trunk") && yes("flash");
        if (yes("doors")) shortcut(quick,"Doors",R.drawable.ic_doors,"doors");
        if (yes("windows")) shortcut(quick,"Windows",R.drawable.ic_window,"windows");
        if (yes("trunk")) shortcut(quick,"Trunk",R.drawable.ic_trunk,"trunk");
        if (!yes("protected")) shortcut(quick,"Tires",R.drawable.ic_tire,"pressure");
        if (yes("flash")) {
            shortcut(quick,"Flash",R.drawable.ic_flash,"flash");
            shortcut(quick,"Horn",R.drawable.ic_horn,"horn");
            if (!fullRow) shortcut(quick,"Find car",R.drawable.ic_find,"find");
        }
        if (quick.getChildCount()>0) {
            space(parent,12);
            parent.addView(quick,MATCH_PARENT,WRAP_CONTENT);
        }
        if (yes("hasClimate")) climate(parent);
        if (yes("seats")) link(parent,"Seats and steering wheel","seats");
        if (yes("protected")) {
            LinearLayout extra = row();
            flex(extra,button("Tire pressure","pressure",accent,tile));
            if (fullRow) {
                space(extra,10);
                flex(extra,button("Find car","find",accent,tile));
            }
            space(parent,10);
            parent.addView(extra);
        }
    }

    private void climate(LinearLayout parent) {
        LinearLayout climate = card(parent), head = row(), summary = column(), name = row();
        climate.setTag("climatePanel");
        name.addView(icon(R.drawable.ic_climate,muted),dp(21),dp(21));
        space(name,6);
        name.addView(type("Climate",17,ink,true));
        summary.addView(name);
        space(summary,4);
        summary.addView(type(str("cabin"),13,muted,false));
        boolean wide = availableWidth() >= dp(372) && context.getResources().getConfiguration().fontScale <= 1.15f;
        flex(head,summary);
        climate.addView(head);
        if (yes("climate")) {
            if ("compact".equals(str("theme"))) {
                targetDial(climate);
            } else {
                LinearLayout target = row();
                target.setBackground(shape(tile,26));
                target.addView(round(R.drawable.ic_minus,"Lower target","lowerTarget"));
                TextView degrees = type(str("temp")+"°",20,accent,true);
                degrees.setGravity(CENTER);
                flex(target,degrees);
                target.addView(round(R.drawable.ic_plus,"Raise target","raiseTarget"));
                if (wide) head.addView(target,dp(158),WRAP_CONTENT);
                else {
                    space(climate,8);
                    climate.addView(target);
                }
            }
            LinearLayout presets = row();
            flex(presets,climateButton("Heat 28°","heat",ink,tile,R.drawable.ic_heat,warn));
            space(presets,10);
            flex(presets,climateButton("Cool 20°","cool",ink,tile,R.drawable.ic_cool,0xff56b8fa));
            space(climate,10);
            climate.addView(presets);
            LinearLayout actions = row();
            String label = str("on").contains("°") ? str("on") : str("on")+" "+str("temp")+"°";
            TextView start = climateButton(label,"on",bg,accent,R.drawable.ic_start,bg);
            start.setEnabled(start.isEnabled() && yes("canStart"));
            TextView stop = climateButton("Stop","off",red,"compact".equals(str("theme")) ? 0xff31212a : tile,R.drawable.ic_power,red);
            stop.setEnabled(stop.isEnabled() && yes("canStop"));
            if (!start.isEnabled()) start.setAlpha(.55f);
            if (!stop.isEnabled()) stop.setAlpha(.55f);
            flex(actions,start);
            space(actions,10);
            flex(actions,stop);
            space(climate,9);
            climate.addView(actions);
            if (!yes("sample")) note(climate,str("climateReport"),muted);
        }
        if (yes("timer")) {
            note(climate,str("timerSummary"),muted);
            space(climate,10);
            View divider = new View(context);
            divider.setBackgroundColor(edge);
            climate.addView(divider,MATCH_PARENT,dp(1));
            LinearLayout timer = row();
            timer.addView(icon(R.drawable.ic_clock,accent),dp(18),dp(18));
            space(timer,7);
            flex(timer,type(str("timerTitle"),14,ink,true));
            TextView action = type(str("timerAction"),14,accent,true);
            action.setMaxWidth(availableWidth()/3);
            timer.addView(action);
            timer.setMinimumHeight(dp(48));
            ripple(timer,Color.TRANSPARENT,12);
            bind(timer,"timer");
            climate.addView(timer);
            climate.setPadding(dp(13),dp(12),dp(13),dp(3));
        }
    }

    private TextView climateButton(String label,String action,int color,int fill,int asset,int tint) {
        TextView control = button(label,action,color,fill);
        if (availableWidth() >= dp(360) && context.getResources().getConfiguration().fontScale <= 1.2f) {
            Drawable glyph = context.getDrawable(asset).mutate();
            glyph.setTint(tint);
            glyph.setBounds(0,0,dp(17),dp(17));
            control.setCompoundDrawablesRelative(glyph,null,null,null);
            int inset = Math.max(dp(6),Math.min(dp(34),(Math.min(availableWidth(),dp(560))-dp(92))/4
                    - (int)control.getPaint().measureText(label)/2-dp(12)));
            control.setPadding(inset,dp(4),inset,dp(4));
            control.setCompoundDrawablePadding(dp(6));
        }
        return control;
    }

    private void alerts(LinearLayout parent) {
        LinearLayout alerts = card(parent);
        alerts.addView(type("Recent alerts",17,ink,true));
        JSONArray rows = list("events");
        note(alerts,str("alertMessage"),muted);
        for (int i=0;i<Math.min(3,rows.length());i++) {
            JSONArray entry = rows.optJSONArray(i);
            if (entry == null || entry.length()<2) continue;
            space(alerts,13);
            alerts.addView(type(entry.optString(0),14,ink,true));
            note(alerts,entry.optString(1),muted);
        }
        link(alerts,"All alerts and settings","alerts");
    }


    private void segment(LinearLayout parent,String... choices) {
        LinearLayout options = row();
        options.setBackground(shape(tile,17));
        options.setPadding(dp(3),dp(3),dp(3),dp(3));
        for (int i=0;i<choices.length;i+=2) {
            String id = choices[i];
            boolean active = yes(id);
            TextView choice = button(choices[i+1],id,active ? ink : muted,active ? panel : tile);
            choice.setSelected(active);
            flex(options,choice);
        }
        space(parent,12);
        parent.addView(options);
    }
    private void energy(LinearLayout parent) {
        if (yes("electricOnly")) segment(parent,"drives","Drives","charges","Charging");
        else segment(parent,"drives","Drives","ev","EV only","charges","Charging");
        segment(parent,"day","Day","week","Week");
        space(parent,12);
        LinearLayout period = row();
        period.addView(round(R.drawable.ic_back,"Previous period","previous"));
        TextView title = type(str("dates"),18,ink,true);
        title.setGravity(CENTER);
        flex(period,title);
        if (yes("next")) period.addView(round(R.drawable.ic_forward,"Next period","next"));
        else space(period,48);
        parent.addView(period);
        note(parent,str("evSummary"),muted);
        note(parent,str("historyStatus"),warn);
        LinearLayout totals = card(parent);
        pair(totals,str("measure"),str("cost"),15);
        space(totals,4);
        totals.addView(type(str("kwh"),26,accent,true));
        if (!str("gain").isEmpty()) {
            space(totals,10);
            pair(totals,"Observed battery drop",str("draw"),14);
            pair(totals,"Observed battery gain",str("gain"),14);
            note(totals,"Battery gains can offset use. Costs use the net drop.",muted);
        }
        if (yes("fuelPanel")) {
            space(totals,14);
            pair(totals,"Petrol",str("petrolCost"),15);
            space(totals,4);
            totals.addView(type(str("litres"),23,ink,true));
            space(totals,14);
            pair(totals,"Estimated total",str("totalCost"),17);
        }
        note(totals,str("coverage"),warn);
        JSONArray chart = list("chart");
        for (int i=0;i<chart.length();i++) {
            JSONArray day = chart.optJSONArray(i);
            space(totals,10);
            pair(totals,day.optString(0),day.optString(1),13);
            bar(totals,100*day.optDouble(2),accent);
        }
        note(totals,str("rate"),muted);
        link(totals,"Rates and capacity","editRate");
        if (data.has("chargeAverage") || data.has("fuelAverage")) {
            LinearLayout averages=card(parent);
            averages.addView(type("Average purchase prices",17,ink,true));
            if (data.has("chargeAverage")) pair(averages,"Charging",str("chargeAverage"),15);
            if (data.has("fuelAverage")) pair(averages,"Petrol",str("fuelAverage"),15);
            note(averages,"All saved purchases with a price, weighted by estimated kWh or litres. Edit prices in Review sessions.",muted);
        }
        if (yes("charges")) link(parent,"Charging settings","chargeControls");
        JSONArray miles = list("mileage");
        if (miles.length()>0) {
            LinearLayout mileage = card(parent);
            mileage.addView(type(miles.optString(0),16,ink,true));
            note(mileage,miles.optString(1),muted);
        }
        LinearLayout history = card(parent);
        history.addView(type(yes("charges") ? "Charging history" : "Drive history",18,ink,true));
        JSONArray visits = list("visits");
        for (int i=0;i<visits.length();i++) {
            JSONArray entry = visits.optJSONArray(i);
            space(history,14);
            pair(history,entry.optString(0),entry.optString(1),15);
            note(history,entry.optString(2),muted);
        }
        link(history,"Review sessions","visits");
    }

    private void diagnostics(LinearLayout parent) {
        LinearLayout battery = card(parent);
        battery.addView(type("Battery · Last report",15,muted,true));
        space(battery,8);
        battery.addView(type(str("pack"),22,ink,true));
        note(battery,str("packInfo"),muted);
        JSONArray tires = list("tires");
        if (tires.length()>0) {
            LinearLayout pressure = card(parent);
            pressure.addView(type("Tire pressure · psi",17,ink,true));
            for (int i=0;i<tires.length();i++) {
                JSONArray wheel = tires.optJSONArray(i);
                space(pressure,10);
                pair(pressure,wheel.optString(0),wheel.optString(1),15);
            }
        }
        if (yes("support")) link(parent,"Support report","supportDetails");
        LinearLayout bluetooth = card(parent);
        bluetooth.addView(type("Bluetooth diagnostics",17,ink,true));
        note(bluetooth,str("diagnosticHelp"),muted);
        if (yes("scan")) link(bluetooth,"Read-only scanner","scan");
    }
}

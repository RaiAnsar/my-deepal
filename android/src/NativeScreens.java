package com.acefina.mydeepal.community;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.text.TextUtils;
import android.view.*;
import android.app.*;
import android.text.*;
import android.view.inputmethod.*;
import java.util.*;
import java.util.function.*;
import android.widget.*;
import org.json.*;
import static android.view.Gravity.*;
import static android.view.View.*;
import static android.view.ViewGroup.LayoutParams.*;

/** Shared native components and secondary screens. Only Android owns navigation
 * gestures, input focus, pickers, accessibility, and command confirmation. */
abstract class NativeScreens {
    final Activity context;
    final LinearLayout surface;
    final DashboardClient client;
    JSONObject data;
    int version;
    ScrollView scroll;
    int bg, panel, tile, edge, ink, muted, accent, warn, red, hero;
    String str(String key) { return data.isNull(key) ? "" : data.optString(key); }
    boolean yes(String key) { return data.optBoolean(key); }
    JSONArray list(String key) {
        JSONArray rows = data.optJSONArray(key);
        return rows == null ? new JSONArray() : rows;
    }

    int availableWidth() {
        int width = surface.getWidth();
        return width > 0 ? width : context.getResources().getDisplayMetrics().widthPixels;
    }

    int dp(int value) { return Math.round(value * context.getResources().getDisplayMetrics().density); }
    LinearLayout stack(int orientation) {
        LinearLayout box = new LinearLayout(context);
        box.setOrientation(orientation);
        box.setGravity(CENTER_VERTICAL);
        return box;
    }
    LinearLayout column() { return stack(LinearLayout.VERTICAL); }
    LinearLayout row() { return stack(LinearLayout.HORIZONTAL); }
    void flex(LinearLayout parent, View child) {
        parent.addView(child,new LinearLayout.LayoutParams(0,WRAP_CONTENT,1));
    }
    void space(LinearLayout parent, int size) {
        boolean down = parent.getOrientation() == LinearLayout.VERTICAL;
        parent.addView(new Space(context),down ? 1 : dp(size),down ? dp(size) : 1);
    }
    GradientDrawable shape(int color, int radius) {
        GradientDrawable block = new GradientDrawable();
        block.setColor(color);
        block.setCornerRadius(dp(radius));
        return block;
    }
    void ripple(View button, int color, int radius) {
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33888888),
                shape(color,radius),shape(Color.WHITE,radius)));
    }
    TextView type(String value, int size, int color, boolean bold) {
        TextView label = new TextView(context);
        label.setText(value);
        label.setLayoutParams(new LinearLayout.LayoutParams(WRAP_CONTENT,WRAP_CONTENT));
        label.setTextSize(size);
        label.setTextColor(color);
        label.setIncludeFontPadding(false);
        label.setTypeface(Typeface.create(Typeface.SANS_SERIF,bold ? 650 : 400,false));
        return label;
    }
    void note(LinearLayout parent, String value, int color) {
        if (value.isEmpty()) return;
        space(parent,7);
        parent.addView(type(value,13,color,false));
    }
    ImageView icon(int asset, int color) {
        ImageView icon = new ImageView(context);
        icon.setImageResource(asset);
        icon.setColorFilter(color);
        return icon;
    }
    ImageView round(int asset, String description, String action) {
        ImageView button = icon(asset,accent);
        button.setContentDescription(description);
        button.setPadding(dp(12),dp(12),dp(12),dp(12));
        button.setLayoutParams(new LinearLayout.LayoutParams(dp(48),dp(48)));
        ripple(button,tile,24);
        bind(button,action);
        return button;
    }
    LinearLayout card(LinearLayout parent) {
        space(parent,12);
        LinearLayout card = column();
        card.setPadding(dp(13),dp(12),dp(13),dp(12));
        GradientDrawable face = shape(panel,18);
        face.setStroke(dp(1),edge);
        card.setBackground(face);
        parent.addView(card,MATCH_PARENT,WRAP_CONTENT);
        return card;
    }
    void pair(LinearLayout parent, String left, String right, int size) {
        LinearLayout line = row();
        flex(line,type(left,size,ink,true));
        space(line,6);
        TextView end = type(right,size,muted,false);
        end.setMaxWidth(availableWidth() / 2 - dp(28));
        end.setGravity(END);
        line.addView(end);
        parent.addView(line);
    }
    TextView button(String title, String action, int color, int fill) {
        TextView text = type(title,15,color,true);
        text.setGravity(CENTER);
        text.setMinHeight(dp(48));
        text.setPadding(dp(6),dp(5),dp(6),dp(5));
        ripple(text,fill,15);
        bind(text,action);
        return text;
    }
    void link(LinearLayout parent,String title,String id) {
        space(parent,10);
        TextView link = button(title+"   ›",id,accent,tile);
        parent.addView(link,MATCH_PARENT,WRAP_CONTENT);
    }
    void bar(LinearLayout parent,double percent,int color) {
        if (!Double.isFinite(percent) || percent < 0 || percent > 100) return;
        LinearLayout track = row();
        track.setBackground(shape(edge,5));
        if (percent > 0) {
            View level = new View(context);
            level.setBackground(shape(color,5));
            track.setWeightSum(100);
            track.addView(level,new LinearLayout.LayoutParams(0,MATCH_PARENT,(float)percent));
        }
        space(parent,7);
        parent.addView(track,MATCH_PARENT,dp(6));
    }
    boolean signature() { return "signature".equals(str("theme")); }
    void colors() {
        boolean light = !"compact".equals(str("theme"));
        if (signature()) {
            int mode=context.getResources().getConfiguration().uiMode;
            light=(mode & android.content.res.Configuration.UI_MODE_NIGHT_MASK)!=android.content.res.Configuration.UI_MODE_NIGHT_YES;
        }
        bg = light ? 0xffeef4f5 : 0xff080c10;
        panel = light ? Color.WHITE : 0xff141a22;
        hero = light ? 0xffd6efed : 0xff182930;
        tile = light ? 0xffe6eff1 : 0xff1e2530;
        edge = light ? 0xffd9e3e7 : 0xff282f39;
        ink = light ? 0xff0b222c : 0xfff5f8fa;
        muted = light ? 0xff4b616d : 0xff99a8bc;
        accent = light ? 0xff00766f : 0xff43dad2;
        warn = light ? 0xff995005 : 0xffffb456;
        if ("milky".equals(str("theme"))) {
            bg = 0xfff4f1fb;
            hero = 0xffe8dff9;
            tile = 0xfff0ecfa;
            edge = 0xffded9ed;
            accent = 0xff6944ab;
            ink = 0xff241c39;
            muted = 0xff625774;
        }
        if (signature()) {
            bg=light?0xfff5faf9:0xff081312;
            hero=light?0xffd2f2eb:0xff113431;
            panel=light?0xffffffff:0xff132422;
            tile=light?0xffe2f2ee:0xff1a3632;
            edge=light?0xffcfe5e0:0xff28433f;
            ink=light?0xff112d2a:0xfff4fffb;
            muted=light?0xff486962:0xffa1bcb7;
            accent=light?0xff006e66:0xff54dfc8;
        }
        red = light ? 0xffb82429 : 0xffff8780;
    }



    abstract Bitmap exterior();
    abstract boolean freshness(LinearLayout parent);
    abstract void draw();
    private final Map<String,String> drafts = new HashMap<>();
    private String lastScreen = "", ownerPage = "";
    private boolean accepted;
    private android.app.Dialog picker;

    NativeScreens(Activity activity) {
        context = activity;
        surface = column();
        client = new DashboardClient(this);
    }

    void loading() {
        surface.setBackgroundColor(0xff080c10);
        surface.setGravity(CENTER);
        ProgressBar spinner = new ProgressBar(context);
        spinner.setIndeterminateTintList(ColorStateList.valueOf(0xff43dad2));
        surface.addView(spinner,dp(32),dp(32));
        space(surface,16);
        surface.addView(type("Opening My Deepal…",15,0xff99a8bc,false));
    }

    void clearDrafts() {
        drafts.clear();
        accepted = false;
        lastScreen = ownerPage = "";
        if (picker != null) picker.dismiss();
        picker = null;
    }

    boolean back() {
        if (data == null || "loading".equals(str("page"))) return false;
        if (yes("busy")) return true;
        if (yes("dialog")) send("cancel",null);
        else if (!str("detail").isEmpty()) send("back",null);
        else if (yes("verify")) send("change",null);
        else return false;
        return true;
    }

    private void send(String id, JSONObject values) {
        if (!client.closed && data != null && !yes("busy"))
            client.tap(id, values == null ? new JSONObject() : values);
    }

    // Every action belongs to one rendering, including the affirmative button
    // of a command. Ignore delayed taps after a report, account or prompt change.
    void action(View button, Runnable click) {
        int rendered = version;
        button.setFocusable(true);
        button.setEnabled(!yes("busy"));
        if (!button.isEnabled()) button.setAlpha(.55f);
        button.setOnClickListener(v -> {
            if (!client.closed && rendered == version && data != null && !yes("busy")
                    && context.hasWindowFocus() && v.isAttachedToWindow()) click.run();
        });
    }

    void bind(View button, String id) {
        action(button,() -> {
            switch (id) {
                case "background": case "scan": case "appIcon": case "appUpdate":
                case "setup": case "lock": case "unlock": case "openWindows":
                case "closeWindows": case "openTrunk": case "closeTrunk":
                    ((DashboardActivity)context).openTool(id,str("owner"));
                    break;
                default: send(id,null);
            }
        });
    }

    private void submit(String id, String... fields) {
        Map<String,Object> values = new HashMap<>();
        for (String key : fields) values.put(key,value(key));
        if ("login".equals(id)) values.put("consent",accepted);
        if ("verify".equals(id)) drafts.remove("code");
        if ("limitForm".equals(id) || "schedule".equals(id)) lastChargeStatus="";
        send(id,new JSONObject(values));
    }

    private String value(String key) {
        return drafts.getOrDefault(key,str(key));
    }

    private void heading(LinearLayout box,String title) {
        space(box,20);
        TextView label = type(title,14,muted,true);
        label.setPadding(dp(6),0,0,0);
        box.addView(label);
    }

    void divider(LinearLayout group) {
        if (group.getChildCount()==0) return;
        View line = new View(context);
        line.setBackgroundColor(edge);
        group.addView(line,MATCH_PARENT,dp(1));
    }

    private void item(LinearLayout group,String title,String value,String id,int iconId) {
        divider(group);
        LinearLayout line = row();
        line.setMinimumHeight(dp(54));
        line.setPadding(dp(4),dp(6),dp(4),dp(6));
        if (iconId!=0) {
            line.addView(icon(iconId,accent),dp(21),dp(21));
            space(line,11);
        }
        flex(line,type(title,16,ink,false));
        if (!value.isEmpty()) {
            TextView right = type(value,14,accent,false);
            right.setMaxWidth(Math.max(dp(110),availableWidth()/2-dp(30)));
            right.setGravity(END);
            line.addView(right);
        }
        if (id!=null) {
            space(line,8);
            line.addView(icon(R.drawable.ic_forward,muted),dp(15),dp(16));
            ripple(line,Color.TRANSPARENT,12);
            bind(line,id);
        }
        group.addView(line,MATCH_PARENT,WRAP_CONTENT);
    }

    private LinearLayout group(LinearLayout body) {
        LinearLayout group = card(body);
        group.setPadding(dp(13),dp(3),dp(13),dp(3));
        return group;
    }

    private void options(LinearLayout box, String[] labels, int active, IntConsumer choose) {
        LinearLayout strip=row();
        strip.setBackground(shape(tile,15));
        strip.setPadding(dp(3),dp(3),dp(3),dp(3));
        for (int i=0;i<labels.length;i++) {
            final int index=i;
            boolean selected = active==i;
            TextView choice = button(labels[i],"",selected ? ink : muted,selected ? panel : Color.TRANSPARENT);
            choice.setSelected(selected);
            choice.setTextSize(labels.length>2 ? 14 : 15);
            choice.setMinHeight(dp(44));
            action(choice,() -> choose.accept(index));
            flex(strip,choice);
        }
        box.addView(strip,MATCH_PARENT,WRAP_CONTENT);
    }

    private void submitButton(LinearLayout box,String label,String id,String... fields) {
        boolean danger="send".equals(id);
        space(box,12);
        TextView control=button(label,id,danger ? Color.WHITE : bg,danger ? 0xffbf3137 : accent);
        action(control,()->submit(id,fields));
        control.setTextSize(17);
        control.setMinHeight(dp(54));
        box.addView(control,MATCH_PARENT,WRAP_CONTENT);
    }

    private void info(LinearLayout box) {
        if (yes("busy")) {
            space(box,10);
            ProgressBar loading = new ProgressBar(context,null,android.R.attr.progressBarStyleHorizontal);
            loading.setIndeterminateTintList(ColorStateList.valueOf(accent));
            loading.setIndeterminate(true);
            box.addView(loading,MATCH_PARENT,dp(6));
        }
        if (!str("status").isEmpty()) {
            TextView status = type(str("status"),15,yes("error") ? red : accent,false);
            status.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
            status.setPadding(dp(12),dp(12),dp(12),dp(12));
            status.setBackground(shape(tile,14));
            space(box,12);
            box.addView(status,MATCH_PARENT,WRAP_CONTENT);
        }
    }

    private EditText input(LinearLayout box,String key,String hint,int inputType) {
        EditText field = new EditText(context);
        field.setSingleLine(true);
        field.setInputType(inputType);
        field.setSaveEnabled(false);
        field.setHint(hint);
        field.setHintTextColor(muted);
        field.setTextColor(ink);
        field.setTextSize(17);
        field.setText(value(key));
        field.setSelection(field.length());
        field.setTag(key);
        field.setMinHeight(dp(51));
        field.setPadding(dp(12),dp(8),dp(12),dp(8));
        GradientDrawable boxStyle = shape(tile,13);
        boxStyle.setStroke(dp(1),edge);
        field.setBackground(boxStyle);
        field.setEnabled(!yes("busy"));
        field.addTextChangedListener(new TextWatcher() {
            public void beforeTextChanged(CharSequence s,int start,int count,int after) {}
            public void onTextChanged(CharSequence s,int start,int before,int count) {}
            public void afterTextChanged(Editable value) {
                if (field.isAttachedToWindow()) drafts.put(key,value.toString());
            }
        });
        space(box,8);
        box.addView(field,MATCH_PARENT,WRAP_CONTENT);
        return field;
    }

    private void field(LinearLayout box,String key,String name) {
        space(box,12);
        TextView label=type(name,14,muted,true);
        box.addView(label);
        EditText edit=input(box,key,"currency".equals(key)?"PKR":"capacity".equals(key)?"Required":"Optional",
                "currency".equals(key) ? InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS :
                    InputType.TYPE_CLASS_NUMBER|InputType.TYPE_NUMBER_FLAG_DECIMAL);
        edit.setId(generateViewId());
        label.setLabelFor(edit.getId());
        if ("currency".equals(key)) edit.setFilters(new InputFilter[]{new InputFilter.LengthFilter(3)});
    }

    private String optionName(String items,String key) {
        JSONArray options = list(items);
        for (int i=0;i<options.length();i++) {
            JSONArray entry=options.optJSONArray(i);
            if (entry.optString(0).equals(value(key))) return entry.optString(1);
        }
        return "Select";
    }

    private void pick(LinearLayout group,String title,String items,String key,boolean fixed) {
        String selected=optionName(items,key);
        item(group,title,selected,fixed?null:key,0);
        if (fixed) return;
        TextView valueLabel=(TextView)((LinearLayout)group.getChildAt(group.getChildCount()-1)).getChildAt(1);
        action((View)valueLabel.getParent(),()->{
            JSONArray options=list(items);
            ArrayList<String> labels = new ArrayList<>();
            for (int i=0;i<options.length();i++) labels.add(options.optJSONArray(i).optString(1));
            LinearLayout content=column();
            content.setBackgroundColor(panel);
            content.setPadding(dp(18),dp(20),dp(18),dp(8));
            content.addView(type(title,22,ink,true));
            ListView results = new ListView(context);
            ArrayList<String> matches=new ArrayList<>(labels);
            ArrayAdapter<String> rows=new ArrayAdapter<String>(context,android.R.layout.simple_list_item_1,matches) {
                @Override public View getView(int index,View old,ViewGroup parent) {
                    TextView row=(TextView)super.getView(index,old,parent);
                    row.setTextColor(getItem(index).equals(selected) ? accent : ink);
                    return row;
                }
            };
            if ("country".equals(key)) {
                EditText search = new EditText(context);
                search.setSingleLine();
                search.setHint("Search by name or country code");
                search.setHintTextColor(muted);
                search.setTextColor(ink);
                search.setBackground(shape(tile,12));
                search.setPadding(dp(12),dp(12),dp(12),dp(12));
                search.setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_NO);
                space(content,12);
                content.addView(search,MATCH_PARENT,WRAP_CONTENT);
                search.addTextChangedListener(new TextWatcher() {
                    public void beforeTextChanged(CharSequence s,int start,int count,int after) {}
                    public void onTextChanged(CharSequence s,int start,int before,int count) {}
                    public void afterTextChanged(Editable query) {
                        String word=query.toString().trim().toLowerCase(Locale.ROOT);
                        matches.clear();
                        for (String name:labels) if (name.toLowerCase(Locale.ROOT).contains(word)) matches.add(name);
                        rows.notifyDataSetChanged();
                    }
                });
            }
            space(content,8);
            content.addView(results,new LinearLayout.LayoutParams(MATCH_PARENT,0,1));
            results.setAdapter(rows);
            Dialog dialog = new Dialog(context);
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            dialog.setContentView(content);
            dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
            int seen=version;
            results.setOnItemClickListener((parent,v,index,unused)->{
                dialog.dismiss();
                if (data==null || seen!=version) return;
                String choice=options.optJSONArray(labels.indexOf(matches.get(index))).optString(0);
                if (key.startsWith("timer")) {
                    drafts.put(key,choice);
                    valueLabel.setText(matches.get(index));
                } else send(key,new JSONObject(Collections.singletonMap(key,choice)));
            });
            picker=dialog;
            dialog.show();
            int height=Math.min(surface.getHeight()*3/4,dp(550));
            if (!"country".equals(key)) height=Math.min(height,dp(72+labels.size()*52));
            dialog.getWindow().setLayout(Math.min(availableWidth()-dp(16),dp(480)),height);
        });
    }

    private void signIn(LinearLayout body) {
        boolean sms=yes("sms");
        LinearLayout brand=row();
        brand.addView(icon(R.drawable.ic_energy,accent),dp(24),dp(24));
        space(brand,6);
        flex(brand,type("My Deepal",19,ink,true));
        brand.addView(round(R.drawable.ic_settings,"Settings","theme"));
        body.addView(brand);
        space(body,14);
        if (yes("verify")) {
            body.addView(type(sms?"Check your texts":"Check your email",32,ink,true));
            note(body,"Enter the latest code for "+value(sms?"phone":"email")+".",muted);
            note(body,optionName("countries","country")+" · "+optionName("gateways","gateway"),muted);
            LinearLayout codeCard=card(body);
            codeCard.addView(type(sms?"SMS code":"Email code",15,ink,true));
            EditText code=input(codeCard,"code","One-time code",InputType.TYPE_CLASS_NUMBER);
            code.setAutofillHints("smsOTPCode");
            code.setLetterSpacing(.12f);
            code.setTextSize(22);
            code.setImeOptions(EditorInfo.IME_ACTION_DONE);
            code.setOnEditorActionListener((v,id,event)->{
                if (id!=EditorInfo.IME_ACTION_DONE) return false;
                if (v.isAttachedToWindow()) submit("verify","code");
                return true;
            });
            info(body);
            submitButton(body,"Sign in","verify","code");
            link(body,"Send a new code","resend");
            link(body,yes("correctAccount") ? (sms ? "Correct phone number" : "Correct email address") : "Change sign-in details","change");
            return;
        }
        LinearLayout intro=row();
        TextView title=type("Sign in to\nyour car",32,ink,true);
        title.setLetterSpacing(-.035f);
        flex(intro,title);
        if (availableWidth()>=dp(350) && context.getResources().getConfiguration().fontScale<1.25 && exterior()!=null) {
            ImageView model=new ImageView(context);
            model.setImageBitmap(exterior());
            model.setScaleType(ImageView.ScaleType.FIT_CENTER);
            intro.addView(model,Math.min(dp(155),availableWidth()*39/100),dp(100));
        }
        body.addView(intro);
        note(body,"Use the email or phone linked to your car in the official app.",muted);
        space(body,19);
        options(body,new String[]{"Email","Phone"},sms?1:0,i->send(i==0?"emailMode":"phoneMode",null));
        space(body,16);
        body.addView(type(sms ? "Phone number" : "Email address",15,ink,true));
        String key=sms?"phone":"email";
        EditText address=input(body,key,sms?"Mobile number":"name@example.com",sms ? InputType.TYPE_CLASS_PHONE :
                InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS);
        address.setAutofillHints(sms?AUTOFILL_HINT_PHONE:AUTOFILL_HINT_EMAIL_ADDRESS);
        address.setImeOptions(EditorInfo.IME_ACTION_DONE);
        if (sms) note(body,"Use your local number or include the country code with +.",muted);
        LinearLayout region=group(body);
        pick(region,"Country","countries","country",yes("fixed"));
        pick(region,"Server","gateways","gateway",yes("fixed"));
        note(body,"Choose the country where your Changan account was registered.",muted);
        LinearLayout agreement=card(body);
        CheckBox consent=new CheckBox(context);
        consent.setButtonTintList(ColorStateList.valueOf(accent));
        consent.setText("Allow My Deepal to connect to your car?");
        consent.setTextColor(ink);
        consent.setTextSize(15);
        consent.setTypeface(Typeface.DEFAULT_BOLD);
        consent.setMinHeight(dp(48));
        consent.setChecked(accepted);
        consent.setEnabled(!yes("busy"));
        consent.setOnCheckedChangeListener((v,checked)->accepted=checked);
        agreement.addView(consent);
        note(agreement,str("privacy"),muted);
        info(body);
        if (yes("retrySession")) link(body,"Retry connection","retrySession");
        submitButton(body,sms?"Allow & send SMS code":"Allow & send email code","login",key);
        note(body,"Signing in here can sign you out of the official app.",muted);
        if (yes("preview")) link(body,"Explore a sample car","sample");
        if (yes("clear")) link(body,"Delete earlier energy data on this device","clearLocal");
    }

    private void settings(LinearLayout body) {
        LinearLayout profile=card(body);
        LinearLayout line=row();
        line.addView(icon(R.drawable.ic_vehicle,accent),dp(34),dp(34));
        space(line,12);
        LinearLayout name=column();
        name.addView(type(str("name").isEmpty()?"My Deepal":str("name"),19,ink,true));
        note(name,yes("sample") ? "Sample car" : str("region"),muted);
        flex(line,name);
        profile.addView(line);
        if (!"login".equals(str("page"))) item(profile,"Quick tour","","guide",R.drawable.ic_vehicle);
        heading(body,"Appearance");
        LinearLayout looks=card(body);
        JSONArray themes=list("themes");
        String[] labels=new String[themes.length()];
        int selected=0;
        for (int i=0;i<labels.length;i++) {
            JSONArray entry=themes.optJSONArray(i);
            labels[i]=entry.optString(1);
            if (str("theme").equals(entry.optString(0))) selected=i;
        }
        for (int i=0;i<labels.length;i++) {
            final String key=themes.optJSONArray(i).optString(0);
            item(looks,labels[i],i==selected?"Selected":"",null,0);
            View choice=looks.getChildAt(looks.getChildCount()-1);
            choice.setSelected(i==selected);
            ripple(choice,Color.TRANSPARENT,14);
            action(choice,()->send("appearance",new JSONObject(Collections.singletonMap("theme",key))));
        }
        note(looks,signature()?"A teal dashboard that follows your phone’s appearance. Explore Vehicle, Climate and Seats in Controls." :
                "compact".equals(str("theme"))?"Dark dashboard with controls on the Car tab.":"Light dashboard with soft lavender accents.",muted);
        item(group(body),"App icon","","appIcon",R.drawable.ic_settings);
        if (yes("background") || yes("setup")) {
            heading(body,"Vehicle");
            LinearLayout tools=group(body);
            if (yes("background")) item(tools,"Widget and background alerts","","background",R.drawable.ic_clock);
            if (yes("setup")) item(tools,"Set up vehicle controls","","setup",R.drawable.ic_doors);
        }
        heading(body,"Support");
        LinearLayout tools=group(body);
        if (yes("support")) item(tools,"Support report","","supportDetails",R.drawable.ic_health);
        item(tools,"Check for updates","","appUpdate",R.drawable.ic_refresh);
        try {
            android.content.pm.PackageInfo app=context.getPackageManager().getPackageInfo(context.getPackageName(),0);
            item(tools,"My Deepal",app.versionName,null,0);
        } catch (android.content.pm.PackageManager.NameNotFoundException ignored) {}
        if (!str("exit").isEmpty()) {
            space(body,18);
            body.addView(button(str("exit"),"exit",yes("sample") ? accent : red,panel),MATCH_PARENT,WRAP_CONTENT);
        }
        space(body,12);
        TextView credit=type("Signature design and artwork by Malik Zaka ↗",13,accent,false);
        credit.setGravity(CENTER);
        credit.setMinHeight(dp(48));
        ripple(credit,Color.TRANSPARENT,12);
        action(credit,()->{
            try {
                context.startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW,
                        Uri.parse("https://github.com/malikzaka786/my-deepal/tree/ios-redesign/docs/ios-redesign")));
            } catch (android.content.ActivityNotFoundException unavailable) {
                Toast.makeText(context,"No browser available",Toast.LENGTH_SHORT).show();
            }
        });
        body.addView(credit,MATCH_PARENT,WRAP_CONTENT);
    }

    private void accessControl(LinearLayout body) {
        LinearLayout box=card(body);
        box.addView(type(str("name"),19,ink,true));
        space(box,6);
        freshness(box);
        note(box,"Check your surroundings before using a remote control. Confirm the result at the car.",muted);
        JSONArray choices=list("available");
        if (choices.length()==0) note(box,"Refresh the car to check available controls.",warn);
        for (int i=0;i<choices.length();i++) {
            String id=choices.optString(i), title;
            switch(id) {
                case "lock": title="Lock doors"; break;
                case "unlock": title="Unlock doors"; break;
                case "openWindows": title="Open windows"; break;
                case "closeWindows": title="Close windows"; break;
                case "openTrunk": title="Open trunk"; break;
                case "closeTrunk": title="Close trunk"; break;
                default: continue;
            }
            link(box,title,id);
        }
        if (yes("setup")) link(body,"Set up vehicle controls","setup");
    }

    private void choiceRow(LinearLayout parent,JSONArray labels,int active,String id,int row) {
        String[] names=new String[labels.length()];
        for (int i=0;i<names.length;i++) names[i]=labels.optString(i);
        options(parent,names,active,i->{
            Map<String,Integer> args=new HashMap<>();
            args.put("row",row);
            args.put("index",i);
            send(id,new JSONObject(args));
        });
    }

    final void seats(LinearLayout body) {
        note(body,"Select a level to review the request.",muted);
        JSONArray seats=list("rows");
        for (int i=0;i<seats.length();i++) {
            JSONArray entry=seats.optJSONArray(i);
            LinearLayout box=card(body);
            box.addView(type(entry.optString(0),17,ink,true));
            space(box,12);
            choiceRow(box,entry.optJSONArray(1),-1,"seat",i);
        }
    }

    private void support(LinearLayout body) {
        LinearLayout box=card(body);
        String platform="Android";
        try {
            platform+=" · Build "+AppUpdates.installed(context);
        } catch (android.content.pm.PackageManager.NameNotFoundException ignored) {}
        TextView report=type(str("supportText")+"\n"+platform,15,ink,false);
        report.setTextIsSelectable(true);
        report.setLineSpacing(dp(4),1);
        box.addView(report);
        note(body,"Review the report before sharing it privately with support.",muted);
        TextView copy=button("Copy report","",bg,accent);
        action(copy,()->{
            android.content.ClipboardManager clipboard=context.getSystemService(android.content.ClipboardManager.class);
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("My Deepal support report",report.getText().toString()));
            copy.setText("Copied");
        });
        space(body,14);
        body.addView(copy,MATCH_PARENT,WRAP_CONTENT);
    }

    private void presets(LinearLayout body) {
        TextView select=button("Choose a battery estimate","",accent,tile);
        action(select,()->{
            boolean petrol=yes("fuelRates");
            String[] labels=petrol?new String[]{"S05 · 27.28","S07 · 31.73","S07 · 39.05","L07 · 28.39","L07 · 35.07"}:
                    new String[]{"S05 · 56.12","S05 · 68.8","S07 · 79.97"};
            String scope=str("historyScope");
            new AlertDialog.Builder(context).setTitle("Brochure estimates (kWh)").setItems(labels,(dialog,index)->{
                if (data==null || !scope.equals(str("historyScope")) || petrol!=yes("fuelRates") ||
                        !"editRate".equals(str("detail")) || yes("busy")) return;
                EditText capacity=surface.findViewWithTag("capacity");
                if (capacity!=null) capacity.setText(labels[index].split(" · ")[1]);
            }).setNegativeButton("Cancel",null).show();
        });
        space(body,10);
        body.addView(select,MATCH_PARENT,WRAP_CONTENT);
        note(body,"Choose the correct powertrain first. Brochure estimates can exceed usable capacity. Check your trim and adjust the value.",muted);
    }

    void maintenance(LinearLayout body,boolean compact) {
        if (str("historyScope").isEmpty()) return;
        JSONObject plan=data.optJSONObject("servicePlan");
        if (compact && !yes("serviceSoon")) return;
        String title=yes("electricOnly")?"Vehicle service":"Oil change";
        LinearLayout box=card(body);
        if (compact) {
            pair(box,title,str("serviceLeft"),16);
            note(box,"Last report · "+str("odo")+" · "+(yes("controls")?"Health":"Diagnostics")+" for details",warn);
            bind(box,"tabDiagnostics");
            return;
        }
        box.addView(type("Maintenance",21,ink,true));
        if (plan==null) {
            note(box,"Set up reminders for "+title.toLowerCase(Locale.ROOT)+" using the distances in your service booklet.",muted);
        } else {
            LinearLayout banner=row(), labels=column();
            GradientDrawable tint=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xff006b6b,0xff002c33});
            tint.setCornerRadius(dp(18));
            banner.setPadding(dp(16),dp(18),dp(14),dp(18));
            banner.setBackground(tint);
            labels.addView(type("Next "+title.toLowerCase(Locale.ROOT),15,Color.WHITE,true));
            space(labels,6);
            labels.addView(type(str("serviceLeft").isEmpty()?"Mileage unavailable":str("serviceLeft"),24,Color.WHITE,true));
            space(labels,6);
            labels.addView(type("Due at "+plan.optInt("due")+" km",15,Color.WHITE,false));
            flex(banner,labels);
            banner.addView(icon(yes("electricOnly")?R.drawable.ic_vehicle:R.drawable.ic_service_drop,0xff96f5d9),dp(56),dp(86));
            space(box,12);
            box.addView(banner,MATCH_PARENT,WRAP_CONTENT);
            if (yes("serviceSoon")) note(box,"Service reminder · "+str("serviceLeft"),warn);
            space(box,12);
            pair(box,"Service interval",plan.optInt("interval")+" km",15);
            pair(box,"Following service",(plan.optInt("due")+plan.optInt("interval"))+" km",15);
            if (plan.optInt("completed",-1)>=0) pair(box,"Last service",plan.optInt("completed")+" km",15);
            note(box,"Last reported · "+str("odo"),muted);
            serviceButton(box,"Record completed service",plan,true);
        }
        serviceButton(box,plan==null?"Set up service reminder":"Edit schedule",plan,false);
    }

    private void serviceButton(LinearLayout box,String title,JSONObject plan,boolean completing) {
        TextView button=button(title,"",accent,tile);
        space(box,10);
        box.addView(button,MATCH_PARENT,WRAP_CONTENT);
        action(button,()->{
            boolean ev=yes("electricOnly");
            String scope=str("historyScope");
            AlertDialog.Builder dialog=new AlertDialog.Builder(context);
            LinearLayout fields=new LinearLayout(dialog.getContext());
            fields.setOrientation(LinearLayout.VERTICAL);
            fields.setPadding(dp(22),dp(12),dp(22),0);
            String[] names=completing?new String[]{"Service odometer (km)"}:
                    new String[]{"Next due at (km)","Then every (km)","Remind before (km)"};
            String[] keys=completing?new String[]{"completed"}:new String[]{"due","interval","lead"};
            EditText[] inputs=new EditText[keys.length];
            for (int i=0;i<keys.length;i++) {
                TextView label=new TextView(dialog.getContext());
                label.setText(names[i]);
                fields.addView(label);
                EditText input=inputs[i]=new EditText(dialog.getContext());
                input.setId(generateViewId());
                label.setLabelFor(input.getId());
                input.setInputType(InputType.TYPE_CLASS_NUMBER);
                input.setFilters(new InputFilter[]{new InputFilter.LengthFilter(7)});
                if (!completing) input.setText(plan==null?(i==2?"200":""):plan.optString(keys[i]));
                fields.addView(input);
            }
            ScrollView wrapper=new ScrollView(dialog.getContext());
            wrapper.addView(fields);
            AlertDialog edit=dialog.setTitle(title).setView(wrapper).setPositiveButton("Save",null)
                    .setNegativeButton("Cancel",null).show();
            edit.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
                if (client.closed || data==null || ev!=yes("electricOnly") || !scope.equals(str("historyScope")) ||
                        !"Diagnostics".equals(str("page")) || !str("detail").isEmpty()) { edit.dismiss(); return; }
                if (yes("busy")) { Toast.makeText(context,"Please wait for refresh",Toast.LENGTH_SHORT).show(); return; }
                Map<String,Object> values=new HashMap<>();
                values.put("scope",scope);
                values.put("ev",ev);
                values.put("completed",plan==null?-1:plan.optInt("completed",-1));
                for (int i=0;i<inputs.length;i++) {
                    try { values.put(keys[i],Integer.parseInt(inputs[i].getText().toString())); }
                    catch (NumberFormatException invalid) { inputs[i].setError("Enter whole kilometres"); return; }
                }
                if (completing) {
                    values.put("due",(int)values.get("completed")+plan.optInt("interval"));
                    values.put("interval",plan.optInt("interval"));
                    values.put("lead",plan.optInt("lead"));
                }
                JSONObject next=new JSONObject(values);
                if (!ServicePlan.valid(next,plan)) {
                    inputs[0].setError(completing?"Check your service odometer":"Check the due mileage and use a reminder shorter than the interval");
                    return;
                }
                edit.dismiss();
                send("servicePlan",next);
            });
        });
    }

    private void rates(LinearLayout body) {
        pick(group(body),"Powertrain","trains","powertrain",false);
        heading(body,"Electricity");
        LinearLayout ev=card(body);
        field(ev,"price","AC and driving rate per kWh");
        field(ev,"dcPrice","DC fast charging per kWh");
        note(ev,"Enter the station rate, for example PKR 100–150 per kWh. Changing a rate keeps previous purchase prices in this currency. Drives use the standard rates.",muted);
        drafts.putIfAbsent("currency",str("currency"));
        field(ev,"currency","Currency (3 letters)");
        field(ev,"capacity","Usable battery capacity (kWh)");
        presets(ev);
        if (yes("fuelRates")) {
            heading(body,"Fuel");
            LinearLayout fuel=card(body);
            field(fuel,"tankSize","Tank size (L)");
            field(fuel,"petrolRate","Petrol per litre");
        }
        submitButton(body,"Save rates","pricing","price","dcPrice","currency","capacity","tankSize","petrolRate");
    }

    private void editPurchase(JSONObject entry) {
        EditText field=new EditText(context);
        field.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL);
        field.setHint("Unit price");
        field.setText(entry.optString("custom"));
        field.selectAll();
        String key=entry.optString("priceKey");
        String currency=str("currency"),scope=str("historyScope");
        AlertDialog dialog=new AlertDialog.Builder(context)
                .setTitle(currency+" per "+entry.optString("unit"))
                .setMessage("Applies to this purchase only.")
                .setView(field).setPositiveButton("Save",null)
                .setNeutralButton("Use default",null).setNegativeButton("Cancel",null).show();
        Consumer<String> commit=price->{
            if (!client.closed && !yes("busy") && "visits".equals(str("detail")) &&
                    scope.equals(str("historyScope")) && currency.equals(str("currency"))) {
                send("purchase",VehicleReport.json("priceKey",key,"price",price));
                dialog.dismiss();
            } else field.setError("Open this purchase again to edit it.");
        };
        dialog.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v->commit.accept(""));
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            String price=field.getText().toString().trim().replace(',','.');
            try {
                double value=Double.parseDouble(price);
                if (!(value>=0 && value<=1e9)) throw new NumberFormatException();
                commit.accept(price);
            } catch (NumberFormatException invalid) { field.setError("Enter a valid unit price or use the default."); }
        });
    }

    private void visits(LinearLayout body) {
        note(body,str("evHelp"),muted);
        note(body,str("petrolHelp"),muted);
        JSONArray sessions=list("sessions");
        for (int i=0;i<sessions.length();i++) {
            JSONObject entry=sessions.optJSONObject(i);
            LinearLayout box=card(body);
            JSONArray summary=entry.optJSONArray("summary");
            if (summary!=null) pair(box,summary.optString(0),summary.optString(1),16);
            note(box,entry.optString("info"),muted);
            JSONArray lines=entry.optJSONArray("lines");
            if (lines!=null) for (int j=0;j<lines.length();j++) note(box,lines.optString(j),ink);
            if (entry.has("priceKey")) {
                TextView edit=button(entry.optString("custom").isEmpty()?"Edit unit price":"Edit saved price","",accent,tile);
                action(edit,()->editPurchase(entry));
                box.addView(edit,MATCH_PARENT,WRAP_CONTENT);
            } else if (entry.optBoolean("needsCurrency")) note(box,"Set a currency in Rates and capacity to edit this price.",muted);
            JSONArray modes=entry.optJSONArray("modes");
            if (modes==null || modes.length()==0) continue;
            JSONArray labels=new JSONArray();
            int selected=-1;
            for (int j=0;j<modes.length();j++) {
                JSONArray mode=modes.optJSONArray(j);
                labels.put(mode.optString(0));
                if (mode.optBoolean(1)) selected=j;
            }
            space(box,10);
            choiceRow(box,labels,selected,"mode",i);
        }
    }

    private String nextTime(java.time.LocalTime clock) {
        java.time.LocalDateTime now=java.time.LocalDateTime.now();
        java.time.LocalDateTime next=now.toLocalDate().atTime(clock);
        return (next.isAfter(now)?next:next.plusDays(1)).toString();
    }

    private void clock(LinearLayout box,String title,String key,boolean dated) {
        if (dated && value(key).isEmpty()) drafts.put(key,nextTime(java.time.LocalTime.now()
                .plusMinutes(15).withSecond(0).withNano(0)));
        TextView pickTime=button("","",accent,tile);
        Runnable update=()->{
            String text=value(key).replace('T',' ');
            pickTime.setText(title+"   "+("end".equals(key) && text.isEmpty()?"Until full":text));
        };
        update.run();
        action(pickTime,()->{
            int seen=version;
            String raw=value(key);
            java.time.LocalTime selected;
            try { selected=java.time.LocalTime.parse(raw.substring(raw.indexOf('T')+1)); }
            catch (java.time.DateTimeException empty) { selected=java.time.LocalTime.now().plusMinutes(15); }
            android.app.TimePickerDialog dialog=new android.app.TimePickerDialog(context,(view,h,m)->{
                if (data==null || version!=seen) return;
                java.time.LocalTime chosen=java.time.LocalTime.of(h,m);
                drafts.put(key,dated?nextTime(chosen):chosen.toString());
                update.run();
            },selected.getHour(),selected.getMinute(),true);
            picker=dialog;
            dialog.show();
        });
        space(box,10);
        box.addView(pickTime,MATCH_PARENT,WRAP_CONTENT);
        if ("end".equals(key)) {
            TextView clear=button("Clear end time","",accent,Color.TRANSPARENT);
            action(clear,()->{ drafts.put(key,""); update.run(); });
            box.addView(clear,MATCH_PARENT,WRAP_CONTENT);
        }
    }

    private void timer(LinearLayout body) {
        if (!yes("editing")) return;
        LinearLayout time=card(body);
        time.addView(type("Start in the next 24 hours",17,ink,true));
        clock(time,"Start","timerStart",true);
        LinearLayout config=group(body);
        pick(config,"Temperature","temperatures","timerTemp",false);
        pick(config,"Duration","lengths","timerLength",false);
        submitButton(body,"Review timer","timerEditor","timerStart","timerTemp","timerLength");
    }

    private void guide(LinearLayout body) {
        space(body,22);
        body.addView(type("Explore My Deepal",28,ink,true));
        note(body,"Choose a starting point. You can revisit this tour in Settings.",muted);
        if (exterior()!=null) {
            ImageView car=new ImageView(context);
            car.setImageBitmap(exterior());
            car.setScaleType(ImageView.ScaleType.FIT_CENTER);
            body.addView(car,MATCH_PARENT,dp(142));
        }
        LinearLayout choices=group(body);
        boolean separateControls=yes("controls");
        guideRow(choices,separateControls?"Controls":"Car","Doors, windows, climate and seat controls",
                separateControls?"tabControls":"tabCar",R.drawable.ic_vehicle);
        guideRow(choices,"Charging",(separateControls?"Home":"Car")+" → Charging for targets and schedules","chargeControls",R.drawable.ic_energy);
        guideRow(choices,"Energy","Drives, charging history and costs","tabEnergy",R.drawable.ic_clock);
        guideRow(choices,separateControls?"Health":"Diagnostics","Service reminders, battery and fault checks",
                "tabDiagnostics",R.drawable.ic_health);
        note(body,"Tap the gear for appearance, widgets and support. Set your rates in Energy.",muted);
    }

    private void guideRow(LinearLayout group,String title,String details,String id,int asset) {
        divider(group);
        LinearLayout line=row();
        line.setPadding(dp(4),dp(14),dp(4),dp(14));
        line.addView(icon(asset,accent),dp(24),dp(24));
        space(line,14);
        LinearLayout words=column();
        words.addView(type(title,17,ink,true));
        note(words,details,muted);
        flex(line,words);
        space(line,10);
        line.addView(icon(R.drawable.ic_forward,muted),dp(15),dp(16));
        ripple(line,Color.TRANSPARENT,12);
        bind(line,id);
        group.addView(line,MATCH_PARENT,WRAP_CONTENT);
    }

    private String estimate(int target) {
        double level=data.optDouble("battery");
        if (!(level>=0 && level<=100)) return "Waiting for a battery reading to estimate energy.";
        if (level>=target) return "Last reported level is already at or above this target.";
        double kWh=ChargePlan.kWh(level,target,data.optDouble("targetCapacity"));
        if (!Double.isFinite(kWh)) return "Set battery size and electricity rate in Energy for estimates.";
        double price=data.optDouble("targetPrice");
        String currency=str("targetCurrency");
        String amount=String.format(Locale.US,"%.2f kWh",kWh);
        boolean priced=Double.isFinite(price) && price>=0 && !currency.isEmpty();
        if (priced) amount+=String.format(Locale.US," · %s %,.2f",currency,kWh*price);
        return amount+"\nEstimate from "+str("percent")+" before charging losses. "+(yes("targetDC")?"DC rate.":"Standard rate.")+
                (priced?"":" Set a price in Energy for cost.");
    }

    private void immediate(LinearLayout body) {
        LinearLayout box=card(body);
        box.addView(type("Start or stop now",18,ink,true));
        note(box,"Use the car or the official app where supported. Signing in there can sign you out here.",muted);
        android.content.Intent app=context.getPackageManager().getLaunchIntentForPackage("com.changan.auto");
        TextView link=button(app==null?"DEEPAL on Google Play ↗":"Open DEEPAL ↗","",accent,Color.TRANSPARENT);
        action(link,()->{
            try {
                context.startActivity(app!=null?app:new android.content.Intent(android.content.Intent.ACTION_VIEW,
                        Uri.parse("https://play.google.com/store/apps/details?id=com.changan.auto")));
            } catch (RuntimeException unavailable) {
                Toast.makeText(context,"Couldn’t open DEEPAL. Check charging in the car.",Toast.LENGTH_LONG).show();
            }
        });
        box.addView(link,MATCH_PARENT,WRAP_CONTENT);
    }

    private void charging(LinearLayout body) {
        LinearLayout report=card(body);
        boolean stale=freshness(report);
        space(report,12);
        report.addView(type(str("pack"),21,ink,true));
        note(report,stale?"Last report · "+str("charging"):str("packInfo"),muted);
        space(report,12);
        bar(report,data.optDouble("battery"),accent);

        boolean supported=yes("limitForm");
        LinearLayout box=card(body);
        TextView title=type("",19,ink,true);
        box.addView(title);
        if (supported || !data.isNull("reportedLimit")) {
            note(box,str("reported"),muted);
            note(box,str("limitTime"),muted);
        }
        SeekBar slider=new SeekBar(context);
        slider.setMax(8);
        slider.setProgressTintList(ColorStateList.valueOf(accent));
        slider.setThumbTintList(ColorStateList.valueOf(accent));
        slider.setContentDescription(supported?"Charge limit":"Estimate to target");
        slider.setEnabled(!yes("busy"));
        box.addView(slider,MATCH_PARENT,dp(50));
        TextView estimate=type("",15,ink,false);
        box.addView(estimate);
        TextView send=button("","",bg,accent);
        if (supported) {
            space(box,12);
            action(send,()->submit("limitForm","limit"));
            box.addView(send,MATCH_PARENT,WRAP_CONTENT);
        } else {
            note(box,"Estimate only. This car hasn’t reported support for a remote limit. Moving the slider won’t stop charging.",muted);
        }
        if (str("reportedLimit").equals(drafts.get("limit"))) drafts.remove("limit");
        int limit;
        try { limit=ChargePlan.target(Integer.parseInt(value("limit"))); }
        catch (NumberFormatException invalid) { limit=80; }
        slider.setProgress((limit-60)/5);
        Runnable update=()->{
            int percent=60+5*slider.getProgress();
            title.setText((supported?"Charge limit":"Plan a charge")+"   "+percent+"%");
            estimate.setText(estimate(percent));
            if (android.os.Build.VERSION.SDK_INT>=30) slider.setStateDescription(percent+"%");
            if (supported) {
                send.setText("Set limit to "+percent+"%");
                // The car may have changed since the last reported limit.
                send.setEnabled(!yes("busy"));
                send.setAlpha(send.isEnabled()?1f:.45f);
            }
        };
        update.run();
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onProgressChanged(SeekBar bar,int step,boolean user) {
                if (user) {
                    int selected=60+5*step;
                    if (selected==data.optInt("reportedLimit",-1)) drafts.remove("limit");
                    else drafts.put("limit",String.valueOf(selected));
                }
                update.run();
            }
            public void onStartTrackingTouch(SeekBar bar) {}
            public void onStopTrackingTouch(SeekBar bar) {}
        });
        immediate(body);
        LinearLayout schedule=card(body);
        schedule.addView(type("Charging schedule",18,ink,true));
        note(schedule,str("plan"),ink);
        note(schedule,str("planTime"),muted);
        if (yes("schedule")) {
            if (yes("window")) {
                clock(schedule,"Start","start",false);
                clock(schedule,"End","end",false);
                note(schedule,str("zone"),muted);
            }
            submitButton(schedule,str("scheduleAction"),"schedule","start","end");
        }
    }

    private void events(LinearLayout body) {
        note(body,str("alertMessage"),muted);
        JSONArray events=list("events");
        for (int i=0;i<events.length();i++) {
            JSONArray entry=events.optJSONArray(i);
            if (entry==null || entry.length()<2) continue;
            LinearLayout box=card(body);
            box.addView(type(entry.optString(0),16,ink,true));
            for (int j=1;j<entry.length();j++) note(box,entry.optString(j),muted);
        }
        if (yes("background")) link(body,"Widget and background alerts","background");
    }

    private void detail(LinearLayout body,String key) {
        switch (key) {
            case "theme": settings(body); break;
            case "guide": guide(body); break;
            case "supportDetails": support(body); break;
            case "doors": case "windows": case "trunk": accessControl(body); break;
            case "seats": seats(body); break;
            case "alerts": events(body); break;
            case "editRate": rates(body); break;
            case "timer": timer(body); break;
            case "chargeControls": charging(body); break;
            case "visits": visits(body); break;
            case "pressure":
                JSONArray tires=list("tires");
                LinearLayout box=card(body);
                if (tires.length()==0) note(box,"No pressure readings yet.",muted);
                for (int i=0;i<tires.length();i++) {
                    JSONArray tire=tires.optJSONArray(i);
                    item(box,tire.optString(0),tire.optString(1)+" psi",null,0);
                }
                break;
        }
    }

    private String title(String key) {
        switch (key) {
            case "theme": return "Settings";
            case "guide": return "Quick tour";
            case "supportDetails": return "Support report";
            case "doors": return "Doors";
            case "windows": return "Windows";
            case "trunk": return "Trunk";
            case "seats": return "Seats";
            case "alerts": return "Recent alerts";
            case "editRate": return "Energy settings";
            case "timer": return "Climate timer";
            case "chargeControls": return "Charging";
            case "visits": return yes("charges")?"Charging history":"Drive history";
            case "pressure": return "Tire pressure";
            default: return "My Deepal";
        }
    }

    private int editorOffset;
    private String lastChargeStatus="";
    private int drawnVersion=-1;
    private int drawnWidth;
    boolean secondary(String page,boolean refreshAge) {
        String key=str("detail");
        boolean login="login".equals(page);
        boolean dialog=yes("dialog");
        String form=page+":"+key+":"+yes("verify")+":"+yes("sms");
        String screen=dialog?"confirm":form;
        if (!form.equals(ownerPage)) {
            editorOffset=0;
            if (!login || !ownerPage.startsWith("login:")) clearDrafts();
            else drafts.remove("code");
            ownerPage=form;
        }
        if (picker!=null && drawnVersion!=version) {
            picker.dismiss();
            picker=null;
        }
        if (!login && !dialog && key.isEmpty() && !"loading".equals(page) && !"error".equals(page)) {
            lastScreen="";
            return false;
        }
        if ((!refreshAge || (picker!=null && picker.isShowing())) && drawnVersion==version && drawnWidth==availableWidth() && screen.equals(lastScreen)) return true;
        drawnVersion=version;
        drawnWidth=availableWidth();
        if (!"confirm".equals(lastScreen)) {
            editorOffset=scroll!=null && form.equals(lastScreen) ? scroll.getScrollY() : 0;
        }
        // Charging actions can sit far below their result banner.
        String chargeStatus=!dialog && "chargeControls".equals(key)?str("status"):"";
        if (!chargeStatus.isEmpty() && !chargeStatus.equals(lastChargeStatus)) editorOffset=0;
        lastChargeStatus=chargeStatus;
        // Keep the confirmation buttons in place when a status change redraws the dialog.
        int y=dialog ? (screen.equals(lastScreen) && scroll!=null ? scroll.getScrollY() : 0) : editorOffset;
        lastScreen=screen;
        surface.removeAllViews();
        surface.setBackgroundColor(bg);
        surface.setGravity(TOP|CENTER_HORIZONTAL);
        scroll=new ScrollView(context);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setFillViewport(true);
        surface.addView(scroll,Math.min(availableWidth(),dp(560)),MATCH_PARENT);
        LinearLayout body=column();
        body.setGravity(TOP);
        body.setPadding(dp(18),dp(14),dp(18),dp(36));
        scroll.addView(body,MATCH_PARENT,WRAP_CONTENT);
        if (dialog) {
            heading(body,"Confirm request");
            space(body,12);
            body.addView(type(str("prompt"),26,ink,true));
            note(body,str("warning"),warn);
            submitButton(body,str("send"),"send");
            space(body,10);
            body.addView(button("Cancel","cancel",ink,panel),MATCH_PARENT,WRAP_CONTENT);
        } else if ("loading".equals(page)) {
            surface.removeAllViews();
            scroll=null;
            loading();
            return true;
        } else if ("error".equals(page)) {
            body.addView(type("Couldn’t load My Deepal",24,ink,true));
            TextView retry=button("Try again","",accent,tile);
            action(retry,context::recreate);
            body.addView(retry,MATCH_PARENT,WRAP_CONTENT);
            if (yes("locked")) link(body,"Reset sign-in on this phone","resetSession");
        } else if (key.isEmpty()) signIn(body);
        else {
            LinearLayout nav=row();
            TextView back=button("guide".equals(key)?"Done":"‹  Back","back",accent,tile);
            back.setMinWidth(dp(74));
            nav.addView(back);
            space(nav,14);
            flex(nav,type(title(key),23,ink,true));
            body.addView(nav);
            info(body);
            detail(body,key);
        }
        ScrollView target=scroll;
        target.post(()->target.scrollTo(0,y));
        return true;
    }
}

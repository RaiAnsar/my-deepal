package com.acefina.mydeepal.community;

import android.os.*;
import android.content.*;
import org.json.*;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.*;
import static com.acefina.mydeepal.community.DeepalApi.Route.*;
import static com.acefina.mydeepal.community.VehicleReport.*;

/** Main-thread owner of the native screens. Only the serial worker touches HTTP or files. */
final class DashboardClient {
    private final NativeScreens ui;
    private final Handler main = new Handler(Looper.getMainLooper());
    // Sign-in and sign-out are ordered with the next Activity's session read.
    private static final ExecutorService io = Executors.newSingleThreadExecutor();
    private static final ExecutorService reports = Executors.newFixedThreadPool(2);
    private static final ExecutorService commands = Executors.newCachedThreadPool();
    private final SharedPreferences settings;
    private final JSONArray countries = new JSONArray();
    private final JSONArray gateways = pairs("release_ase","Asia · Singapore (Pakistan)",
            "release_ase_connect","Asia · Changan Connect","release_eu","Europe","release_znm","Latin America");
    private static final List<String> latin = Arrays.asList("BR","CL","CO","CR","EC","MX","PE");
    private String country="",gateway="release_ase",theme,page="login",detail="",parent="";
    private String grant="",challenge="",contact="",status="",historyStatus="",climateId="";
    private long sent, lastRead, climateDeadline;
    private boolean sms,correctAccount,sample,busy,error,expectOn;
    private volatile boolean foreground;
    volatile boolean closed;
    private JSONObject state=new JSONObject();
    private JSONArray events=new JSONArray();
    private EnergyHistory energy;
    private final VehicleReport car=new VehicleReport();
    private JSONObject pending;
    private String prompt,warning;
    private int target=22;
    private boolean editedTarget, polling, readFailed, locked;
    private int historyVersion, eventVersion, requestVersion;
    private final Runnable tick=this::poll;

    DashboardClient(NativeScreens ui) {
        this.ui=ui;
        settings=ui.context.getSharedPreferences("appearance",Context.MODE_PRIVATE);
        theme=storedTheme(settings.getString("theme","compact"));
        for (String iso:Locale.getISOCountries()) {
            String name=new Locale("",iso).getDisplayCountry(Locale.ENGLISH);
            countries.put(array(iso,name+" ("+iso+")"));
        }
    }

    void start() {
        page="loading";
        // Queue behind any verification or sign-out started by the previous Activity.
        async(NativeSession::read,saved->{
            locked=saved==null;
            if (locked) {
                page="error";
                message("Couldn’t unlock this session. Unlock your phone and reopen My Deepal.",true);
                return;
            }
            grant=saved;
            if (grant.isEmpty()) { page="login"; return; }
            pull(LIVE);
        });
    }

    void resume() {
        foreground=true;
        main.removeCallbacks(tick);
        main.postDelayed(tick,500);
    }
    void pause() {
        foreground=false;
        main.removeCallbacks(tick);
        if (pending!=null) { pending=null; render(); }
    }
    void close() { closed=true; pause(); }
    private boolean active() { return !closed && foreground && !ui.context.isFinishing() && !ui.context.isDestroyed(); }
    private void poll() {
        if (!active()) return;
        long now=now();
        if (!climateId.isEmpty() && climateDeadline>0 && now>=climateDeadline) {
            // Preserve the request ID for a late confirmation after a failed read.
            message("Climate change unconfirmed. Check the car before retrying.",true);
            climateDeadline=0;
            render();
        }
        boolean waiting=(!climateId.isEmpty() && climateDeadline>0) || "scheduled".equals(obj(state,"climateTimer").optString("status"));
        if (!busy && !polling && !sample && !"login".equals(page) && pending==null
                && detail.isEmpty() && !grant.isEmpty() && !"loading".equals(page) && !"error".equals(page)
                && now-lastRead>=(waiting?6:90)) {
            // Keep navigation and local edits available during a background read.
            polling=true;
            int version=requestVersion;
            String owner=grant;
            DeepalApi api=new DeepalApi(owner);
            lastRead=now;
            io.execute(()->{
                try {
                    JSONObject report=api.get(STATE);
                    main.post(()->finishPoll(owner,version,()->accept(report)));
                } catch (Exception unavailable) {
                    main.post(()->finishPoll(owner,version,()->{
                        if (unavailable instanceof DeepalApi.Failure && ((DeepalApi.Failure)unavailable).status==401) {
                            forget(false);
                            message("Your session ended. Please sign in again.",true);
                        } else if (!error || readFailed) {
                            message("Couldn’t update the report. Showing the last readings.",true);
                            readFailed=true;
                        }
                    }));
                }
            });
        }
        main.postDelayed(tick,waiting?6000:30000);
    }
    private void finishPoll(String owner,int version,Work action) {
        polling=false;
        if (closed || version!=requestVersion || busy || pending!=null || !detail.isEmpty() || !owner.equals(grant)) return;
        work(action);
    }

    void refresh() {
        if (closed || busy || pending!=null || sample) return;
        if (grant.isEmpty()) start();
        else pull(LIVE);
        render();
    }

    private interface Work { void run() throws Exception; }
    private interface Call<T> { T run() throws Exception; }
    private interface Result<T> { void accept(T result) throws Exception; }

    private void work(Work action) {
        try { action.run(); }
        catch (Exception invalid) { message("Check the values and try again.",true); }
        render();
    }

    private <T> void async(Call<T> task,Result<T> done) {
        async(io,false,task,done);
    }

    private <T> void async(Executor executor,boolean reading,Call<T> task,Result<T> done) {
        requestVersion++;
        busy=true;
        String owner=grant;
        executor.execute(()->{
            try {
                T result=task.run();
                main.post(()->complete(owner,()->done.accept(result)));
            } catch (Exception failure) {
                main.post(()->complete(owner,()->{
                    if (failure instanceof DeepalApi.Failure) {
                        DeepalApi.Failure api=(DeepalApi.Failure)failure;
                        if (api.status==401 && !owner.isEmpty()) {
                            forget(false);
                            message("Your session ended. Please sign in again.",true);
                            return;
                        }
                        correctAccount="account_not_registered".equals(api.reason);
                        message(DeepalApi.loginError(api,sms),true);
                    } else message("Couldn’t reach My Deepal. Check your connection. Check the car before retrying a control.",true);
                    if ("loading".equals(page)) page="error";
                    readFailed=reading;
                }));
            }
        });
    }

    private void complete(String owner,Work action) {
        if (closed || !owner.equals(grant)) return;
        busy=false;
        work(action);
    }

    private void message(String text,boolean bad) { status=text; error=bad; readFailed=false; }
    private void pull(DeepalApi.Route route) {
        lastRead=now();
        DeepalApi api=new DeepalApi(grant);
        async(io,true,()->api.get(route),this::accept);
    }

    private void accept(JSONObject report) throws Exception {
        if (readFailed) message("",false);
        JSONObject region=obj(report,"region");
        country=region.optString("country",country);
        gateway=region.optString("environment",gateway);
        if (!"ok".equals(report.optString("session"))) {
            String scope=report.optString("localScope");
            if (!scope.isEmpty() && (energy==null || !energy.scope.equals(scope))) energy=new EnergyHistory(ui.context,scope,report.optString("binding"));
            state=new JSONObject();
            page="login";
            detail=parent="";
            climateId="";
            events=new JSONArray();
            ui.clearDrafts();
            message("Your Changan session ended. Sign in again to reconnect.",true);
            return;
        }
        state=report;
        if ("loading".equals(page) || "login".equals(page) || "error".equals(page)) page="Car";
        if (!sample && "Car".equals(page) && detail.isEmpty() && !report.isNull("vehicle")
                && !settings.getBoolean("guide.seen.v1",false)) detail="guide";
        JSONObject climate=obj(state,"climate");
        if (!editedTarget) target=Math.min(32,Math.max(18,climate.optInt("targetC",22)));
        if (!climateId.isEmpty()) {
            if (climateId.equals(climate.optString("failedRequestId"))) {
                climateId="";
                message("Climate request failed. Check the car.",true);
            } else if (climateId.equals(climate.optString("confirmedRequestId"))
                    && Boolean.valueOf(expectOn).equals(climate.opt("on"))) {
                climateId="";
                message("Climate change confirmed.",false);
            }
        }
        lastRead=now();
        if (!sample) {
            String scope=report.optString("localScope");
            if (energy==null || !energy.scope.equals(scope)) energy=new EnergyHistory(ui.context,scope,report.optString("binding"));
            loadExtras("Energy".equals(page));
        }
    }

    private void loadExtras(boolean history) {
        if (sample || grant.isEmpty() || energy==null) return;
        String owner=grant;
        EnergyHistory book=energy;
        DeepalApi api=new DeepalApi(owner);
        int sequence=history?++historyVersion:++eventVersion;
        if (history) historyStatus="Updating saved readings…";
        reports.execute(()->{
            try {
                JSONArray rows=api.rows(history?HISTORY:EVENTS);
                main.post(()->{
                    if (closed || !owner.equals(grant) || book!=energy ||
                            sequence!=(history?historyVersion:eventVersion)) return;
                    if (history) {
                        try {
                            book.merge(rows);
                            historyStatus="";
                        } catch (IOException | JSONException failure) {
                            historyStatus="Couldn’t save the latest readings on this phone.";
                        }
                    } else events=VehicleReport.events(rows);
                    if (detail.isEmpty() && pending==null && !busy) render();
                });
            } catch (Exception unavailable) {
                main.post(()->{
                    if (closed || !owner.equals(grant) || book!=energy ||
                            sequence!=(history?historyVersion:eventVersion)) return;
                    if (history) historyStatus="History unavailable. Showing saved readings.";
                    if (detail.isEmpty() && pending==null && !busy) render();
                });
            }
        });
    }

    private void forget(boolean delete) throws IOException {
        if (!delete && !grant.isEmpty()) {
            NativeSession.replace(grant,"");
            ReportJob.disable(ui.context);
        }
        editedTarget=false;
        historyStatus="";
        grant=challenge=contact=climateId=detail=parent="";
        sms=sample=correctAccount=false;
        energy=null;
        events=new JSONArray();
        state=new JSONObject();
        page="login";
        country="";
        gateway="release_ase";
        ui.clearDrafts();
    }

    private void requestCode(String address) throws Exception {
        if (country.isEmpty()) throw new IllegalArgumentException();
        if (latin.contains(country) && !"release_znm".equals(gateway)) {
            message("Select Latin America for this country.",true); return;
        }
        JSONObject body=json(sms?"phone":"email",address,"region",json("country",country,"environment",gateway));
        DeepalApi api=new DeepalApi("");
        async(()->api.post(REQUEST,body),reply->{
            challenge=reply.getString("challenge");
            contact=address;
            sent=SystemClock.elapsedRealtime();
            gateway=obj(reply,"region").optString("environment",gateway);
            message("Use only the newest code.",false);
        });
    }

    private void login(String id,JSONObject values) throws Exception {
        if (!challenge.isEmpty()) {
            switch (id) {
                case "change": challenge=contact=""; return;
                case "resend":
                    long wait=60000-(SystemClock.elapsedRealtime()-sent);
                    if (wait>0) message("Request another code in "+((wait+999)/1000)+" seconds.",false);
                    else requestCode(contact);
                    return;
                case "verify":
                    String code=values.optString("code").replaceAll("[\\s-]","");
                    if (!code.matches("[0-9]{4,8}")) {
                        message("Enter the 4 to 8 digits in the latest code.",true); return;
                    }
                    DeepalApi api=new DeepalApi("");
                    JSONObject body=json("challenge",challenge,"code",code);
                    async(()->{
                        JSONObject report=api.post(VERIFY,body).getJSONObject("state");
                        NativeSession.replace("",api.issued);
                        return report;
                    },report->{
                        grant=api.issued;
                        challenge=contact="";
                        ui.clearDrafts();
                        accept(report);
                    });
                    return;
            }
            return;
        }
        switch (id) {
            case "emailMode": sms=false; break;
            case "phoneMode": sms=true; break;
            case "country":
                country=values.getString("country");
                if (latin.contains(country)) gateway="release_znm";
                else if (country.equals("PK") || country.equals("AU")) gateway="release_ase";
                else if ("release_znm".equals(gateway)) gateway="release_eu";
                break;
            case "gateway": gateway=values.getString("gateway"); break;
            case "login":
                if (!values.optBoolean("consent")) { message("Allow My Deepal to connect before requesting a code.",true); break; }
                String address=values.optString(sms?"phone":"email").trim();
                if (address.isEmpty() || country.isEmpty()) {
                    message("Enter your "+(sms?"phone number":"email address")+" and select a country.",true); break;
                }
                if (!grant.isEmpty()) {
                    String selected=country, server=gateway;
                    boolean phone=sms;
                    forget(false);
                    country=selected;
                    gateway=server;
                    sms=phone;
                }
                requestCode(address);
                break;
            case "sample":
                sample=true;
                energy=new EnergyHistory(ui.context,"sample");
                energy.sample();
                events=array(array("Charging started","Sample alert · AC · 71%"));
                accept(VehicleReport.sample());
                break;
            case "retrySession": refresh(); break;
            case "clearLocal": confirm(id,null,"Delete earlier Energy data?","This removes saved readings, prices and drive labels on this device.","Delete"); break;
        }
    }

    private String pendingAction;
    private void confirm(String action,JSONObject body,String title,String hint,String label) {
        pendingAction=action;
        pending=body==null ? new JSONObject() : body;
        prompt=title;
        warning=hint;
        sendLabel=label;
    }
    private String sendLabel;
    private void submitConfirmed() throws Exception {
        JSONObject body=pending;
        pending=null;
        if ("resetSession".equals(pendingAction) && locked) {
            NativeSession.resetUnreadable();
            ReportJob.disable(ui.context);
            locked=false;
            start();
            return;
        }
        if ("clearLocal".equals(pendingAction)) {
            EnergyHistory.clear(ui.context);
            message("Saved Energy data deleted.",false);
            return;
        }
        if (sample || grant.isEmpty()) return;
        DeepalApi api=new DeepalApi(grant);
        if ("exit".equals(pendingAction)) {
            String owner=grant;
            EnergyHistory book=energy;
            Context app=ui.context.getApplicationContext();
            async(()->{
                try {
                    JSONObject reply=api.post(LOGOUT,body);
                    if (reply.has("error")) throw new IOException();
                } catch (DeepalApi.Failure failure) {
                    if (failure.status!=401) throw failure;
                }
                NativeSession.replace(owner,"");
                ReportJob.disable(app);
                if (book!=null) book.delete();
                return true;
            },ignored->forget(true));
            return;
        }
        sendCommand(body);
    }

    private void sendCommand(JSONObject body) throws Exception {
        if (sample) { message("Preview only. No command sent.",false); return; }
        if (grant.isEmpty() || !ReportJob.view(grant).equals(state.optString("binding"))) return;
        String type=body.getString("type");
        DeepalApi api=new DeepalApi(grant);
        message("Waiting for a response…",false);
        async(commands,false,()->{
            if (!foreground || closed) throw new IOException();
            return api.post(COMMAND,body);
        },reply->{
            if (reply.has("error") || !reply.optBoolean("ok",true)) {
                message(reply.optString("message","Command failed. Check the car."),true);
                return;
            }
            detail=parent="";
            if ("climate".equals(type)) {
                editedTarget=false;
                climateId=reply.optString("climateRequestId","");
                expectOn=body.getBoolean("on");
                climateDeadline=now()+65;
                message(climateId.isEmpty()?"Sent. Check the car to confirm.":"Waiting for climate confirmation…",false);
            }
            if (reply.optJSONObject("state")!=null) {
                JSONObject updated=reply.getJSONObject("state");
                updated.put("localScope",state.opt("localScope"));
                updated.put("binding",state.opt("binding"));
                accept(updated);
            }
            if ("climate".equals(type)) {
                main.removeCallbacks(tick);
                if (foreground) main.postDelayed(tick,6000);
            } else message(reply.optString("message","Request received. Check the next vehicle report."),false);
        });
    }

    void tap(String id,JSONObject values) {
        if (busy || closed || !active()) return;
        work(()->{
            message("",false);
            correctAccount=false;
            if (pending!=null) {
                if ("cancel".equals(id)) pending=null;
                else if ("send".equals(id)) submitConfirmed();
                return;
            }
            if (locked && "resetSession".equals(id)) {
                confirm(id,null,"Reset sign-in on this phone?","This removes the unreadable sign-in and turns off background reports. Your saved Energy history stays on this phone.","Reset sign-in");
                return;
            }
            if ("guide".equals(detail) && !sample) settings.edit().putBoolean("guide.seen.v1",true).apply();
            if ("back".equals(id)) { detail=parent; parent=""; return; }
            if ("theme".equals(id)) { detail=id; return; }
            if ("theme".equals(detail)) {
                if ("appearance".equals(id)) {
                    String chosen=values.getString("theme");
                    if (Arrays.asList("compact","milky","signature").contains(chosen)) {
                        theme=chosen;
                        if (!sample) settings.edit().putString("theme",theme).apply();
                        if ("Controls".equals(page) && !separateControls()) page="Car";
                    }
                } else if ("exit".equals(id)) {
                    if (sample) { forget(false); theme=storedTheme(settings.getString("theme","compact")); }
                    else if (!grant.isEmpty()) confirm(id,null,"Sign out and delete data?",
                            "This deletes your hosted session, vehicle history, settings and alerts, and the saved Energy data for this car on this phone.","Sign out");
                } else if ("supportDetails".equals(id) || "guide".equals(id)) { parent=detail; detail=id; }
                return;
            }
            if ("login".equals(page)) { login(id,values); return; }
            if (id.startsWith("tab")) {
                String tab=id.substring(3);
                if (!Arrays.asList("Car","Controls","Energy","Diagnostics").contains(tab)) return;
                page=tab; detail=parent="";
                if ("Energy".equals(tab)) loadExtras(true);
                return;
            }
            switch (id) {
                case "servicePlan":
                    if (energy!=null && "Diagnostics".equals(page) && detail.isEmpty() &&
                            energy.scope.equals(values.optString("scope"))) {
                        energy.updatePlan(values);
                    }
                    return;
                case "refresh": refresh(); return;
                case "lowerTarget": editedTarget=true; target=Math.max(18,target-1); return;
                case "raiseTarget": editedTarget=true; target=Math.min(32,target+1); return;
                case "heat": editedTarget=true; target=28; return;
                case "cool": editedTarget=true; target=20; return;
                case "timer":
                    if ("scheduled".equals(obj(state,"climateTimer").optString("status"))) break;
                    detail=id; return;
                case "supportDetails": case "alerts": case "pressure": case "doors":
                case "windows": case "trunk": case "seats": case "editRate":
                case "visits": case "chargeControls":
                    parent=detail; detail=id; return;
                default:
                    if ("Energy".equals(page) && energy!=null && energy.tap(id,values)) {
                        if ("pricing".equals(id)) { detail=""; message("Rates saved.",false); }
                        return;
                    }
            }
            VehicleReport.Request request=car.command(id,values,state,target);
            if (request!=null) {
                if (sample) { message("Preview only. No command sent.",false); return; }
                confirm(id,request.body,request.title,request.warning,request.send);
            }
        });
    }

    // Read legacy Studio preferences as Signature, including after leaving the sample car.
    static String storedTheme(String value) {
        if ("studio".equals(value) || "signature".equals(value)) return "signature";
        return "milky".equals(value) ? "milky" : "compact";
    }

    private boolean separateControls() {
        return "signature".equals(theme);
    }

    private void render() {
        if (closed) return;
        try {
            JSONObject model=json("page",page,"detail",detail,"busy",busy,"status",status,
                    "error",error,"locked",locked,"sample",sample,"theme",theme,"controls",separateControls(),
                    "themes",pairs("compact","Compact","milky","Milky","signature","Signature"),
                    "exit",sample?"Exit preview":grant.isEmpty()?"":"Sign out and delete data",
                    "dialog",pending!=null,"prompt",prompt,"warning",warning,"send",sendLabel);
            if ("login".equals(page)) {
                model.put("sms",sms).put("verify",!challenge.isEmpty()).put("correctAccount",correctAccount)
                    .put("countries",countries).put("gateways",gateways).put("country",country).put("gateway",gateway)
                    .put("preview",grant.isEmpty()).put("clear",grant.isEmpty() && EnergyHistory.exists(ui.context))
                    .put("retrySession",!grant.isEmpty()).put("fixed",!grant.isEmpty() && !country.isEmpty())
                    .put("privacy","Acefina stores your Changan session, vehicle reports, alert settings and notification tokens for up to 30 days after sign-in. Signing out deletes them. When enabled, usage and sign-in statistics use coded identifiers and may be retained for 90 days.")
                    .put(sms?"phone":"email",contact);
            } else if (!state.isNull("vehicle")) {
                car.populate(model,state,events,target,climateId,expectOn);
                if (energy!=null && ("Car".equals(page) || "Diagnostics".equals(page)))
                    energy.overview(model,state,"Car".equals(page) && "signature".equals(theme));
                if ("Energy".equals(page) && energy!=null) energy.populate(model,state,historyStatus);
                if ("chargeControls".equals(detail) && energy!=null) energy.chargeRates(model,state);
            }
            ui.data=model;
            ui.version++;
            ui.draw();
        } catch (JSONException malformed) {
            ui.data=json("page","error","status","Unable to display this report.","error",true);
            ui.version++;
            ui.draw();
        }
    }
}

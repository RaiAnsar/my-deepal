package com.acefina.mydeepal.community;

import org.json.*;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;

/** Existing hosted protocol. No URL, grant or redirect is supplied by a view. */
final class DeepalApi {
    enum Route {
        REQUEST("login/request"), VERIFY("login/verify"), STATE("state"),
        LIVE("state?foreground=1"), EVENTS("events"), HISTORY("history"),
        COMMAND("command"), LOGOUT("logout");
        final String path;
        Route(String path) { this.path=path; }
    }

    static final class Failure extends IOException {
        final int status;
        final String reason, reference;
        Failure(int status, JSONObject response) {
            super(response.optString("message","The service could not complete this request."));
            this.status=status;
            reason=response.optString("error");
            reference=response.optString("reference");
        }
    }

    static String loginError(Failure error, boolean sms) {
        if (!"account_not_registered".equals(error.reason)) return error.getMessage();
        String contact = sms ? "phone number" : "email address";
        return "Changan couldn’t find an account for this "+contact+". Check the "+contact+
                ", country and server against your official app."+
                (error.reference.isEmpty() ? "" : "\nReference "+error.reference);
    }

    private final String session;
    String issued;
    DeepalApi(String session) { this.session=session; }

    JSONObject get(Route route) throws Exception { return (JSONObject) call(route,null); }
    JSONArray rows(Route route) throws Exception { return (JSONArray) call(route,null); }
    JSONObject post(Route route,JSONObject body) throws Exception { return (JSONObject) call(route,body); }

    private Object call(Route route,JSONObject body) throws Exception {
        boolean login = route==Route.REQUEST || route==Route.VERIFY;
        if (login != session.isEmpty() || !session.equals(NativeSession.read())) throw new IOException();
        HttpsURLConnection connection = (HttpsURLConnection)new URL(
                DashboardActivity.HOSTED+"/community/v1/"+route.path).openConnection();
        try {
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(12000);
            connection.setReadTimeout(30000);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept","application/json");
            connection.setRequestProperty("User-Agent","MyDeepalAndroid/9");
            connection.setRequestProperty("X-My-Deepal-Client","web");
            if (!login) {
                connection.setRequestProperty("Cookie",session);
                connection.setRequestProperty("X-My-Deepal-View",ReportJob.view(session));
            }
            if (body!=null) {
                byte[] bytes=body.toString().getBytes(StandardCharsets.UTF_8);
                if (bytes.length>4096) throw new IOException();
                connection.setRequestMethod("POST");
                connection.setDoOutput(true);
                connection.setFixedLengthStreamingMode(bytes.length);
                connection.setRequestProperty("Origin",DashboardActivity.HOSTED);
                connection.setRequestProperty("Content-Type","application/json");
                try (OutputStream out=connection.getOutputStream()) { out.write(bytes); }
            }
            int status=connection.getResponseCode();
            boolean success=status==200;
            String text="";
            try (InputStream stream=success ? connection.getInputStream() : connection.getErrorStream();
                 ByteArrayOutputStream bytes=new ByteArrayOutputStream()) {
                if (stream!=null) {
                    byte[] buffer=new byte[8192];
                    int count;
                    while ((count=stream.read(buffer))!=-1) {
                        if (bytes.size()+count>2097152) throw new IOException();
                        bytes.write(buffer,0,count);
                    }
                    text=bytes.toString("UTF-8");
                }
            }
            if (!success) {
                JSONObject fault;
                try { fault=new JSONObject(text); }
                catch (JSONException malformed) { fault=new JSONObject(); }
                throw new Failure(status,fault);
            }
            if (route==Route.HISTORY || route==Route.EVENTS) return new JSONArray(text);
            JSONObject response=new JSONObject(text);
            if (route==Route.VERIFY) {
                String header=connection.getHeaderField("Set-Cookie");
                String grant=header==null ? "" : header.split(";",2)[0];
                if (!NativeSession.valid(grant) || !ReportJob.view(grant).equals(
                        response.getJSONObject("state").optString("binding"))) throw new IOException();
                issued=grant;
            }
            if ((route==Route.STATE || route==Route.LIVE)
                    && !ReportJob.view(session).equals(response.optString("binding"))) throw new IOException();
            return response;
        } finally { connection.disconnect(); }
    }
}

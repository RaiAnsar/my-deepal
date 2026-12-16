package com.acefina.mydeepal.community;

import java.util.*;
import java.util.regex.Pattern;

/** Read-only S05 observations, using the same profile as DeepalKit.S05Battery. */
final class Readings {
    static final String[] PACK={"2F","28","29","50","51","52","53","7D"};
    static final String[] LABEL={"Charge","Pack voltage","Pack current","Highest cell","Lowest cell","Warmest","Coldest","Health candidate · unverified"};
    static final String[] UNIT={"%"," V"," A"," mV"," mV"," °C"," °C","%"};
    private static final Pattern SPACE=Pattern.compile("\\s+");
    private static String compact(String line) {
        return SPACE.matcher(line).replaceAll("").toUpperCase(Locale.ROOT);
    }
    static boolean acknowledged(String raw, boolean echo) {
        String response=raw.trim();
        return response.equals("OK") || (echo && response.matches("ATE0[\\r\\n]+OK"));
    }
    static boolean active(double volts) {return volts>=13 && volts<17;}
    static double supply(String raw) {
        String v=compact(raw);
        if (!v.matches("[0-9]{1,2}[.][0-9]{1,2}V")) return Double.NaN;
        return Double.parseDouble(v.substring(0,v.length()-1));
    }
    // Only accept complete, single-frame positive responses with a CAN header.
    static String frame(String raw) {
        String line=compact(raw);
        if (!line.matches("7[0-9A-F]{2}0[1-7]([0-9A-F]{2}){1,7}")) return "";
        int end=5+2*Character.digit(line.charAt(4),16);
        return end<=line.length()?line.substring(5,end):"";
    }
    static boolean stopped(String raw) {
        boolean seen=false;
        for (String line:raw.split("[\\r\\n]+")) {
            if (line.trim().isEmpty()) continue;
            if (!compact(line).matches("7E[89A-F].*") || !frame(line).equals("410D00")) return false;
            seen=true;
        }
        return seen;
    }
    static String pid(String raw,String code,int width) {
        for (String line:raw.split("[\\r\\n]+")) {
            String data=frame(line);
            if (data.startsWith("41"+code) && data.length()==4+width*2) return data.substring(4);
        }
        return "";
    }
    static String codes(String raw,String service) {
        Set<String> found=new LinkedHashSet<>();
        boolean answered=false;
        for (String line:raw.split("[\\r\\n]+")) {
            if (line.trim().isEmpty()) continue;
            String payload=frame(line);
            if (!payload.startsWith(service) || payload.length()<4) return "Unavailable";
            int count=Integer.parseInt(payload.substring(2,4),16);
            if (payload.length()!=4+count*4) return "Incomplete";
            answered=true;
            for (int i=4;i<payload.length();i+=4) {
                int value=Integer.parseInt(payload.substring(i,i+4),16);
                if (value==0) return "Incomplete";
                found.add("PCBU".charAt(value>>14)+String.format(Locale.ROOT,"%04X",value&0x3fff));
            }
        }
        return !answered?"Unavailable":found.isEmpty()?"None reported":String.join(", ",found);
    }
    static Double battery(String raw,int index) {
        String reply=raw.trim();
        if (reply.indexOf('\n')>=0 || reply.indexOf('\r')>=0 || !compact(reply).startsWith("7A9")) return null;
        String data=frame(reply);
        int bytes=index==0 || index==5 || index==6?1:index==7?3:2;
        if (data.length()!=6+bytes*2 || !data.startsWith("62F2"+PACK[index])) return null;
        int v=Integer.parseInt(data.substring(6),16);
        if (v==(1<<(8*bytes))-1) return null;
        switch (index) {
            case 0: return v<=100?(double)v:null;
            case 1: return v>=1000 && v<=8000?v/10.0:null;
            case 2: return v>=1 && v<=12030?(v-6015)/10.0:null;
            case 3: case 4: return v>=1500 && v<=5000?(double)v:null;
            case 5: case 6: return v<=140?v-40.0:null;
            case 7: return v>=1 && v<=1000000?v/10000.0:null;
            default: return null;
        }
    }
}

package com.acefina.mydeepal.community;

import android.Manifest;
import android.app.Activity;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.os.*;
import android.view.View;
import android.widget.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.function.Consumer;

/** A foreground-only scan. There is no WebView bridge or free-form command input. */
@SuppressWarnings("deprecation")
public final class DiagnosticsActivity extends Activity {
    private static final UUID STANDARD=UUID.fromString("0000fff0-0000-1000-8000-00805f9b34fb");
    private static final UUID LINKER=UUID.fromString("e7810a71-73ae-499d-8c15-faa9aef0c3f2");
    private static final UUID SERIAL=UUID.fromString("bef8d6c9-9c21-4c9e-b632-bd58c1009f9f");
    private static final UUID CCC=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");
    private final Handler main=new Handler(Looper.getMainLooper());
    private BluetoothLeScanner scanner;
    private BluetoothGatt link;
    private BluetoothGattCharacteristic tx,rx;
    private boolean scanning;
    private final Set<BluetoothDevice> choices=new HashSet<>();
    private TextView status;
    private LinearLayout results;
    private Button start;
    private final StringBuilder buffer=new StringBuilder();
    private final Double[] pack=new Double[8];
    private final Runnable timeout=()->stop("No reply. Disconnect other OBD apps and try again.");
    private Consumer<String> receive;
    private long deadline;
    private int px(int size){return Math.round(size*getResources().getDisplayMetrics().density);}
    private TextView label(LinearLayout root,String value,int size,int color) {
        TextView text=new TextView(this);
        text.setText(value);text.setTextColor(color);text.setTextSize(size);
        text.setPadding(0,px(8),0,px(8));root.addView(text);return text;
    }
    private void result(String title,String value) {
        label(results,title,14,0xffa7c0cd);
        label(results,value,21,Color.WHITE);
    }
    private Button button(LinearLayout root,String title,View.OnClickListener onClick) {
        Button b=new Button(this);b.setText(title);b.setAllCaps(false);
        b.setTextColor(0xff122328);b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xff65e0d2));
        b.setOnClickListener(onClick);root.addView(b,-1,-2);return b;
    }
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        ScrollView page=new ScrollView(this);page.setBackgroundColor(0xff0b1015);
        LinearLayout col=new LinearLayout(this);col.setOrientation(LinearLayout.VERTICAL);
        page.addView(col);page.setOnApplyWindowInsetsListener((v,insets)->{
            v.setPadding(px(20),px(16)+insets.getSystemWindowInsetTop(),px(20),px(24)+insets.getSystemWindowInsetBottom());return insets;
        });
        setContentView(page);
        label(col,"Diagnostics",30,Color.WHITE);
        label(col,"Bluetooth LE  ·  Read only",16,0xff65e0d2);
        label(col,"Stay parked. Select your own OBD adapter. A scan reads available values once. Vehicle reads need an active 12 V supply. The S05 pack check also requires a stationary car.",15,0xffbdcbd2);
        start=button(col,"Find adapters",v->{if (link!=null || scanning) stop("Scan stopped."); else begin();});
        status=label(col,"Readings stay here until you leave this screen.",15,0xffa7c0cd);
        results=new LinearLayout(this);results.setOrientation(LinearLayout.VERTICAL);col.addView(results);
        button(col,"Back to dashboard",v->finish());
    }
    private void begin() {
        String[] permissions=Build.VERSION.SDK_INT>=31?
            new String[]{Manifest.permission.BLUETOOTH_SCAN,Manifest.permission.BLUETOOTH_CONNECT}:
            new String[]{Manifest.permission.ACCESS_FINE_LOCATION};
        for (String permission:permissions) if (checkSelfPermission(permission)!=PackageManager.PERMISSION_GRANTED) {
            requestPermissions(permissions,1); return;
        }
        results.removeAllViews();choices.clear();Arrays.fill(pack,null);
        try {
            BluetoothAdapter adapter=getSystemService(BluetoothManager.class).getAdapter();
            scanner=adapter==null?null:adapter.getBluetoothLeScanner();
            if (scanner==null) { stop("Turn on Bluetooth and check BLE support.");return; }
            scanning=true;start.setText("Cancel");status.setText("Looking for adapters nearby…");
            scanner.startScan(scan);
            main.postDelayed(()->{
                if (scanning) { endScan(); start.setText("Search again");status.setText(choices.isEmpty()?"No compatible adapter found.":"Select your adapter."); }
            },10000);
        } catch (RuntimeException e) {stop("Check Bluetooth access and try again.");}
    }
    @Override public void onRequestPermissionsResult(int id,String[] names,int[] grants) {
        super.onRequestPermissionsResult(id,names,grants);
        for (int grant:grants) if (grant!=PackageManager.PERMISSION_GRANTED) {stop("Allow Bluetooth scanning in Settings to continue.");return;}
        if (grants.length>0) begin();
    }
    private final ScanCallback scan=new ScanCallback(){
        @Override public void onScanFailed(int code){if(scanning)stop("Bluetooth scan unavailable. Try again later.");}
        @Override public void onScanResult(int type,ScanResult found) {
            ScanRecord record=found.getScanRecord();
            if (!scanning || record==null || record.getServiceUuids()==null) return;
            List<ParcelUuid> ids=record.getServiceUuids();
            String name=record.getDeviceName();
            if (!ids.contains(new ParcelUuid(STANDARD)) &&
                    !(ids.contains(new ParcelUuid(LINKER)) && "VLINKER MC-IOS".equalsIgnoreCase(name))) return;
            BluetoothDevice device=found.getDevice();
            if (choices.size()>=12 || !choices.add(device)) return;
            String address=device.getAddress();
            button(results,(name==null?"OBD adapter":name)+" · "+address.substring(address.length()-5),v->connect(device));
        }
    };
    private void endScan() {
        if (scanning) {scanning=false;try {scanner.stopScan(scan);} catch(RuntimeException ignored){}}
    }
    private void connect(BluetoothDevice device) {
        endScan();results.removeAllViews();start.setText("Cancel");status.setText("Connecting…");
        try {
            link=device.connectGatt(this,false,callback,BluetoothDevice.TRANSPORT_LE);
            main.postDelayed(timeout,12000);
        } catch (RuntimeException e) {stop("Unable to connect. Check Bluetooth permissions.");}
    }
    private void dispatch(BluetoothGatt g,Runnable callback) {
        main.post(()->{
            if (link!=g) return;
            try { callback.run(); } catch(RuntimeException e) {stop("Scan interrupted. Check the adapter.");}
        });
    }
    private final BluetoothGattCallback callback=new BluetoothGattCallback(){
        @Override public void onConnectionStateChange(BluetoothGatt g,int code,int state){
            dispatch(g,()->{
                if (code!=0 || state!=BluetoothProfile.STATE_CONNECTED || !g.discoverServices()) stop("Adapter disconnected.");
            });
        }
        @Override public void onServicesDiscovered(BluetoothGatt g,int code){dispatch(g,()->setup(g));}
        @Override public void onDescriptorWrite(BluetoothGatt g,BluetoothGattDescriptor d,int code){
            dispatch(g,()->{if(code!=0)stop("Cannot receive data from adapter.");else baseline(0);});
        }
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c){
            byte[] bytes=c.getValue().clone();dispatch(g,()->{if(c==rx)incoming(bytes);});
        }
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c,byte[] bytes){
            dispatch(g,()->{if(c==rx)incoming(bytes);});
        }
    };
    private void setup(BluetoothGatt g) {
        BluetoothGattService service=g.getService(STANDARD);
        if (service==null) service=g.getService(LINKER);
        if (service!=null) for (BluetoothGattCharacteristic c:service.getCharacteristics()) {
            if (service.getUuid().equals(LINKER) && !SERIAL.equals(c.getUuid())) continue;
            int props=c.getProperties();
            if (rx==null && (props&16)!=0) rx=c;
            if (tx==null && (props&12)!=0) tx=c;
        }
        BluetoothGattDescriptor d=rx==null?null:rx.getDescriptor(CCC);
        if (tx==null || d==null || !g.setCharacteristicNotification(rx,true) ||
                !d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) || !g.writeDescriptor(d))
            stop("This adapter does not expose a compatible BLE serial connection.");
    }
    private void send(String command, Consumer<String> handler) {
        if (link==null) return;
        receive=handler;buffer.setLength(0);
        main.removeCallbacks(timeout);main.postDelayed(timeout,5000);
        tx.setWriteType((tx.getProperties()&8)!=0?BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT:BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE);
        tx.setValue((command+"\r").getBytes(StandardCharsets.US_ASCII));
        if (!link.writeCharacteristic(tx)) stop("Adapter write failed. No automatic retry.");
    }
    private void incoming(byte[] bytes) {
        if (receive==null) return;
        buffer.append(new String(bytes,StandardCharsets.US_ASCII));
        if (buffer.length()>4096) {stop("Unexpected adapter response.");return;}
        int end=buffer.indexOf(">");
        if (end<0) return;
        if (!buffer.substring(end+1).trim().isEmpty()) {stop("Ambiguous adapter response.");return;}
        main.removeCallbacks(timeout);
        Consumer<String> current=receive;receive=null;
        current.accept(buffer.substring(0,end).trim());
    }
    private static final String[] BASE={"ATZ","ATE0","ATL0","ATS0","ATH1","ATSP6","ATRV","010C","0105","0104","03","07","0A","010D"};
    private boolean customHeader;
    private void baseline(int i) {
        status.setText("Reading adapter and vehicle · "+(i+1)+" / "+BASE.length);
        send(BASE[i],raw->{
            if (i>=1 && i<=5 && !Readings.acknowledged(raw,i==1)) {
                stop("Adapter setup not acknowledged.");return;
            }
            if (i>=7 && i<=9) {
                String hex=Readings.pid(raw,BASE[i].substring(2),i==7?2:1);
                if (!hex.isEmpty()) {
                    int n=Integer.parseInt(hex,16);
                    if (i==7) result("Engine speed",n/4+" rpm");
                    if (i==8) result("Coolant",(n-40)+" °C");
                    if (i==9) result("Engine load",Math.round(n*100/255.0)+"%");
                }
            }
            if (i>=10 && i<=12) result(new String[]{"Stored faults","Pending faults","Permanent faults"}[i-10],
                Readings.codes(raw,new String[]{"43","47","4A"}[i-10]));
            if (BASE[i].equals("ATRV")) {
                String date=java.text.DateFormat.getDateTimeInstance().format(new Date());
                label(results,"Adapter reply · "+date,14,0xffa7c0cd);
                double volts=Readings.supply(raw);
                result("12 V supply",Double.isNaN(volts)?"Unavailable":volts+" V");
                if (!Readings.active(volts)) {stop("Vehicle reads skipped. No active 12 V supply confirmed.");return;}
            }
            if (BASE[i].equals("010D")) {
                if (!Readings.stopped(raw)) {stop("Drive battery skipped. Could not confirm stationary speed and active supply.");return;}
                status.setText("Reading S05 drive battery…");deadline=SystemClock.elapsedRealtime()+6000;
                customHeader=true;
                send("ATSH7A1",header->{
                    if (!header.equals("OK")) {restore(false);return;}
                    send("ATCRA7A9",filter->{if(filter.equals("OK")) readPack(0);else restore(true);});
                });
            } else baseline(i+1);
        });
    }
    private void readPack(int i) {
        if (i==pack.length || SystemClock.elapsedRealtime()>=deadline) {restore(true);return;}
        send("22F2"+Readings.PACK[i],raw->{pack[i]=Readings.battery(raw,i);readPack(i+1);});
    }
    private void restore(boolean filtered) {
        send("ATSH7DF",header->{
            if (!header.equals("OK")) {stop("Adapter reset needed before another scan.");return;}
            if (filtered) send("ATCRA",filter->{
                if (!filter.equals("OK")) {stop("Filter reset failed.");return;}
                customHeader=false;
                int count=displayPack();
                stop(count==0?"Scan complete. No verified S05 pack reply.":"Scan complete · "+count+" of 8 pack readings. Cell extremes do not measure individual cell health.");
            });
            else {customHeader=false;stop("Adapter does not support the S05 profile.");}
        });
    }
    private int displayPack() {
        for (int i:new int[]{3,5}) if(pack[i]!=null && pack[i+1]!=null && pack[i]<pack[i+1]) pack[i]=pack[i+1]=null;
        int count=0;
        for (int i=0;i<pack.length;i++) if(pack[i]!=null) {
            count++;result(Readings.LABEL[i],pack[i]+Readings.UNIT[i]);
        }
        if (pack[3]!=null && pack[4]!=null) result("Cell spread",Math.round(pack[3]-pack[4])+" mV");
        if (pack[1]!=null && pack[2]!=null) result("Pack power",String.format(Locale.getDefault(),"%.2f kW",pack[1]*pack[2]/1000));
        return count;
    }
    private void stop(String message) {
        main.removeCallbacksAndMessages(null);endScan();
        BluetoothGatt old=link;link=null;receive=null;tx=null;rx=null;
        if (old!=null) try {old.disconnect();old.close();} catch(RuntimeException ignored){}
        // Never send another command over a timed-out or cancelled stream.
        if (customHeader) {
            customHeader=false;
            int partial=displayPack();
            message+=" Partial scan · "+partial+" of 8. Reset the adapter before reuse. This app resets it on each scan.";
        }
        status.setText(message);start.setText("Find adapters");
    }
    @Override protected void onStop(){if (link!=null || scanning) stop("Scan stopped.");super.onStop();}
}

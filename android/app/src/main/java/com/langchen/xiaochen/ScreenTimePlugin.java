package com.langchen.xiaochen;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.os.PowerManager;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

// 统计每天亮屏累计时长(双向共享用,不读单个app用了多久,只读总的开关屏时间)
@CapacitorPlugin(name = "ScreenTime")
public class ScreenTimePlugin extends Plugin {
    private static final String PREFS = "xiaochen_screen_time";
    private BroadcastReceiver receiver;
    private long screenOnSinceMs = 0;

    @Override
    public void load() {
        super.load();
        PowerManager pm = (PowerManager) getContext().getSystemService(Context.POWER_SERVICE);
        if (pm != null && pm.isInteractive()) screenOnSinceMs = System.currentTimeMillis();

        receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                String action = intent.getAction();
                long now = System.currentTimeMillis();
                if (Intent.ACTION_SCREEN_ON.equals(action)) {
                    screenOnSinceMs = now;
                } else if (Intent.ACTION_SCREEN_OFF.equals(action)) {
                    if (screenOnSinceMs > 0) {
                        addElapsed(now - screenOnSinceMs);
                        screenOnSinceMs = 0;
                    }
                }
                JSObject data = new JSObject();
                data.put("isScreenOn", Intent.ACTION_SCREEN_ON.equals(action));
                data.put("todayMs", getTodayMsInternal());
                notifyListeners("screenStateChanged", data);
            }
        };
        IntentFilter filter = new IntentFilter();
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        getContext().registerReceiver(receiver, filter);
    }

    private String todayKey() {
        return new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(new Date());
    }

    private SharedPreferences prefs() {
        return getContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private void addElapsed(long deltaMs) {
        if (deltaMs <= 0) return;
        SharedPreferences p = prefs();
        String key = todayKey();
        long stored = p.getString("date", "").equals(key) ? p.getLong("ms", 0) : 0;
        p.edit().putString("date", key).putLong("ms", stored + deltaMs).apply();
    }

    private long getTodayMsInternal() {
        SharedPreferences p = prefs();
        String key = todayKey();
        long stored = p.getString("date", "").equals(key) ? p.getLong("ms", 0) : 0;
        if (screenOnSinceMs > 0) stored += (System.currentTimeMillis() - screenOnSinceMs);
        return stored;
    }

    @PluginMethod
    public void getTodayMs(PluginCall call) {
        JSObject ret = new JSObject();
        ret.put("todayMs", getTodayMsInternal());
        ret.put("isScreenOn", screenOnSinceMs > 0);
        call.resolve(ret);
    }

    @Override
    protected void handleOnDestroy() {
        super.handleOnDestroy();
        if (receiver != null) {
            try { getContext().unregisterReceiver(receiver); } catch (Exception e) { /* 已经注销过就算了 */ }
        }
    }
}

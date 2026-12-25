package com.langchen.xiaochen;

import android.content.Context;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

// 触觉反馈,跟iOS那边的HapticsPlugin是同一套JS接口(jsName都叫XcHaptics),
// 发消息、解锁时光胶囊、切歌这类操作震一下
@CapacitorPlugin(name = "XcHaptics")
public class HapticsPlugin extends Plugin {

    private Vibrator vibrator() {
        Context ctx = getContext();
        if (Build.VERSION.SDK_INT >= 31) {
            VibratorManager vm = (VibratorManager) ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
            return vm.getDefaultVibrator();
        }
        return (Vibrator) ctx.getSystemService(Context.VIBRATOR_SERVICE);
    }

    private void vibrate(long ms, int amplitude) {
        Vibrator v = vibrator();
        if (v == null || !v.hasVibrator()) return;
        if (Build.VERSION.SDK_INT >= 26) {
            v.vibrate(VibrationEffect.createOneShot(ms, amplitude));
        } else {
            v.vibrate(ms);
        }
    }

    @PluginMethod
    public void impact(PluginCall call) {
        String style = call.getString("style", "medium");
        long ms;
        int amp;
        switch (style) {
            case "light": ms = 10; amp = 80; break;
            case "heavy": ms = 25; amp = 255; break;
            default: ms = 15; amp = 160; break;
        }
        vibrate(ms, amp);
        call.resolve();
    }

    @PluginMethod
    public void notification(PluginCall call) {
        String type = call.getString("type", "success");
        if ("error".equals(type)) {
            vibrate(40, 255);
        } else if ("warning".equals(type)) {
            vibrate(25, 200);
        } else {
            vibrate(15, 180);
        }
        call.resolve();
    }

    @PluginMethod
    public void selection(PluginCall call) {
        vibrate(8, 60);
        call.resolve();
    }
}

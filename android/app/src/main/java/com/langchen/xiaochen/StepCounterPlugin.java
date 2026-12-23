package com.langchen.xiaochen;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

// 读今天的步数。安卓的步数传感器给的是"开机以来的累计步数",不是"今天走了多少步",
// 所以这里自己记一个"今天0点时的累计值"当基准,今天步数 = 当前累计 - 这个基准。
@CapacitorPlugin(
    name = "StepCounter",
    permissions = { @Permission(strings = { Manifest.permission.ACTIVITY_RECOGNITION }, alias = "activity") }
)
public class StepCounterPlugin extends Plugin implements SensorEventListener {
    private static final String PREFS = "xiaochen_step_counter";
    private SensorManager sensorManager;
    private Sensor stepSensor;
    private float lastTotal = -1;

    @Override
    public void load() {
        super.load();
        sensorManager = (SensorManager) getContext().getSystemService(Context.SENSOR_SERVICE);
        stepSensor = sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER);
        if (stepSensor != null) {
            sensorManager.registerListener(this, stepSensor, SensorManager.SENSOR_DELAY_NORMAL);
        }
    }

    private String todayKey() {
        return new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(new Date());
    }

    private SharedPreferences prefs() {
        return getContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        if (event.sensor.getType() != Sensor.TYPE_STEP_COUNTER) return;
        lastTotal = event.values[0];
        SharedPreferences p = prefs();
        String key = todayKey();
        if (!p.getString("date", "").equals(key)) {
            // 新的一天(或者第一次用),把这次的累计值当今天的起点
            p.edit().putString("date", key).putFloat("baseline", lastTotal).apply();
        } else if (p.getFloat("baseline", -1) > lastTotal) {
            // 手机重启过,累计值从0重新算了,起点也归零,今天的步数会少算一截,只能这样估
            p.edit().putFloat("baseline", 0).apply();
        }
    }

    @Override
    public void onAccuracyChanged(Sensor sensor, int accuracy) {}

    @PluginMethod
    public void getTodaySteps(PluginCall call) {
        if (getPermissionState("activity") != com.getcapacitor.PermissionState.GRANTED) {
            requestPermissionForAlias("activity", call, "stepPermsCallback");
            return;
        }
        resolveSteps(call);
    }

    @PermissionCallback
    private void stepPermsCallback(PluginCall call) {
        if (getPermissionState("activity") == com.getcapacitor.PermissionState.GRANTED) {
            resolveSteps(call);
        } else {
            JSObject ret = new JSObject();
            ret.put("steps", 0);
            ret.put("available", false);
            call.resolve(ret);
        }
    }

    private void resolveSteps(PluginCall call) {
        JSObject ret = new JSObject();
        if (stepSensor == null || lastTotal < 0) {
            ret.put("steps", 0);
            ret.put("available", stepSensor != null);
            call.resolve(ret);
            return;
        }
        SharedPreferences p = prefs();
        float baseline = p.getString("date", "").equals(todayKey()) ? p.getFloat("baseline", lastTotal) : lastTotal;
        ret.put("steps", Math.max(0, (int) (lastTotal - baseline)));
        ret.put("available", true);
        call.resolve(ret);
    }

    @Override
    protected void handleOnDestroy() {
        super.handleOnDestroy();
        if (sensorManager != null) sensorManager.unregisterListener(this);
    }
}

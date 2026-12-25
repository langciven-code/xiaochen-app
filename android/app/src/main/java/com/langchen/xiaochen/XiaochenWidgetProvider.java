package com.langchen.xiaochen;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.net.Uri;
import android.widget.RemoteViews;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import org.json.JSONObject;

// 桌面小组件(安卓):在一起第几天 + 小玲在不在线/电量/锁屏状态。
// 跟iOS那个widget读的是同一个 /status 接口,数据对得上;
// 安卓AppWidgetProvider自带的updatePeriodMillis最小只能30分钟一次(系统限制,不是这边的选择),
// 没法做到iOS那边5分钟刷新那么勤,但下拉桌面小组件、或者改小组件大小,系统也会触发一次刷新。
public class XiaochenWidgetProvider extends AppWidgetProvider {
    private static final String STATUS_URL = "https://web-production-97c5f4a1.up.railway.app/status/";
    private static final String PEER_ID = "langchen"; // 在安卓这台手机上,"对方"是郎宸
    private static final String PEER_NAME = "郎宸";
    // 跟pwa.html / iOS widget同一个纪念日,改这边记得也改那两边
    private static final String ANNIVERSARY_DATE = "2026-07-31";

    @Override
    public void onUpdate(Context context, AppWidgetManager mgr, int[] appWidgetIds) {
        for (int id : appWidgetIds) {
            updateOne(context, mgr, id);
        }
    }

    private void updateOne(Context context, AppWidgetManager mgr, int widgetId) {
        new Thread(() -> {
            RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_small);
            int days = loveDays();
            views.setTextViewText(R.id.widget_days, days + " 天");
            try {
                JSONObject status = fetchStatus();
                JSONObject online = status.optJSONObject("online");
                boolean peerOnline = online != null && online.has(PEER_ID);
                views.setTextViewText(R.id.widget_peer_name, PEER_NAME + (peerOnline ? " · 在线" : " · 离线"));
                JSONObject battery = status.optJSONObject("battery");
                if (battery != null && battery.has(PEER_ID)) {
                    JSONObject b = battery.getJSONObject(PEER_ID);
                    int level = b.optInt("level", -1);
                    boolean charging = b.optBoolean("charging", false);
                    views.setTextViewText(R.id.widget_battery, level >= 0 ? (level + "%" + (charging ? "⚡" : "")) : "");
                } else {
                    views.setTextViewText(R.id.widget_battery, "");
                }
                JSONObject screen = status.optJSONObject("screen");
                if (screen != null && screen.has(PEER_ID)) {
                    boolean isOn = screen.getJSONObject(PEER_ID).optBoolean("is_on", false);
                    views.setTextViewText(R.id.widget_screen, isOn ? "📱 使用中" : "🔒 锁屏中");
                } else {
                    views.setTextViewText(R.id.widget_screen, "");
                }
            } catch (Exception e) {
                views.setTextViewText(R.id.widget_peer_name, PEER_NAME);
                views.setTextViewText(R.id.widget_battery, "");
                views.setTextViewText(R.id.widget_screen, "刷新失败");
            }
            mgr.updateAppWidget(widgetId, views);
        }).start();
    }

    private int loveDays() {
        try {
            java.text.SimpleDateFormat fmt = new java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.CHINA);
            fmt.setTimeZone(java.util.TimeZone.getTimeZone("Asia/Shanghai"));
            java.util.Date start = fmt.parse(ANNIVERSARY_DATE);
            long diffDays = (System.currentTimeMillis() - start.getTime()) / 86400000L;
            return (int) diffDays + 1;
        } catch (Exception e) {
            return 0;
        }
    }

    private JSONObject fetchStatus() throws Exception {
        String roomId = BuildConfig.ROOM_ID;
        String secret = BuildConfig.ROOM_SECRET;
        Uri uri = Uri.parse(STATUS_URL + roomId).buildUpon().appendQueryParameter("secret", secret).build();
        HttpURLConnection conn = (HttpURLConnection) new URL(uri.toString()).openConnection();
        conn.setConnectTimeout(8000);
        conn.setReadTimeout(8000);
        StringBuilder sb = new StringBuilder();
        try (BufferedReader r = new BufferedReader(new InputStreamReader(conn.getInputStream(), "UTF-8"))) {
            String line;
            while ((line = r.readLine()) != null) sb.append(line);
        } finally {
            conn.disconnect();
        }
        return new JSONObject(sb.toString());
    }
}

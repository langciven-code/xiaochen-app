package com.langchen.xiaochen;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.widget.RemoteViews;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import org.json.JSONObject;

// "一起听"只读小组件(安卓):显示这台手机自己正在放的歌,带上一首/播放暂停/下一首三个按钮。
// 按钮不走网络:发一条本机广播,NowPlayingPlugin.java(只要主App进程还活着,哪怕在后台)
// 收到后转成"command"事件回传给JS——这几个广播action名字两边必须完全一致。
public class XiaochenNowPlayingWidgetProvider extends AppWidgetProvider {
    private static final String STATUS_URL = "https://web-production-97c5f4a1.up.railway.app/status/";
    private static final String MY_ID = "xiaoling"; // 这个widget装在小玲的安卓手机上,显示的是"我自己"在放的歌

    static final String ACTION_NEXT = "com.langchen.xiaochen.NP_NEXT";
    static final String ACTION_PREVIOUS = "com.langchen.xiaochen.NP_PREVIOUS";
    static final String ACTION_TOGGLE = "com.langchen.xiaochen.NP_TOGGLE";

    @Override
    public void onReceive(Context context, Intent intent) {
        super.onReceive(context, intent);
        String action = intent.getAction();
        if (ACTION_NEXT.equals(action) || ACTION_PREVIOUS.equals(action) || ACTION_TOGGLE.equals(action)) {
            // 转发给NowPlayingPlugin(同一个进程内,注册了这几个action的本地广播接收器)
            context.sendBroadcast(new Intent(action).setPackage(context.getPackageName()));
        }
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager mgr, int[] appWidgetIds) {
        for (int id : appWidgetIds) updateOne(context, mgr, id);
    }

    private PendingIntentWrapper pi(Context ctx, String action) {
        Intent intent = new Intent(ctx, XiaochenNowPlayingWidgetProvider.class).setAction(action);
        return new PendingIntentWrapper(android.app.PendingIntent.getBroadcast(ctx, action.hashCode(), intent,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT | android.app.PendingIntent.FLAG_IMMUTABLE));
    }

    private static class PendingIntentWrapper {
        final android.app.PendingIntent value;
        PendingIntentWrapper(android.app.PendingIntent v) { value = v; }
    }

    private void updateOne(Context context, AppWidgetManager mgr, int widgetId) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_nowplaying);
        views.setOnClickPendingIntent(R.id.np_btn_prev, pi(context, ACTION_PREVIOUS).value);
        views.setOnClickPendingIntent(R.id.np_btn_toggle, pi(context, ACTION_TOGGLE).value);
        views.setOnClickPendingIntent(R.id.np_btn_next, pi(context, ACTION_NEXT).value);
        mgr.updateAppWidget(widgetId, views);

        new Thread(() -> {
            RemoteViews v2 = new RemoteViews(context.getPackageName(), R.layout.widget_nowplaying);
            v2.setOnClickPendingIntent(R.id.np_btn_prev, pi(context, ACTION_PREVIOUS).value);
            v2.setOnClickPendingIntent(R.id.np_btn_toggle, pi(context, ACTION_TOGGLE).value);
            v2.setOnClickPendingIntent(R.id.np_btn_next, pi(context, ACTION_NEXT).value);
            try {
                JSONObject status = fetchStatus();
                JSONObject np = status.optJSONObject("nowplaying");
                JSONObject mine = np != null ? np.optJSONObject(MY_ID) : null;
                String title = mine != null ? mine.optString("title", "") : "";
                if (title != null && !title.isEmpty()) {
                    v2.setTextViewText(R.id.np_title, title);
                    v2.setTextViewText(R.id.np_artist, mine.optString("artist", ""));
                    boolean playing = mine.optBoolean("playing", false);
                    v2.setImageViewResource(R.id.np_btn_toggle, playing ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play);
                } else {
                    v2.setTextViewText(R.id.np_title, "还没人在听歌~");
                    v2.setTextViewText(R.id.np_artist, "");
                }
            } catch (Exception e) {
                v2.setTextViewText(R.id.np_title, "刷新失败");
                v2.setTextViewText(R.id.np_artist, "");
            }
            mgr.updateAppWidget(widgetId, v2);
        }).start();
    }

    private JSONObject fetchStatus() throws Exception {
        Uri uri = Uri.parse(STATUS_URL + BuildConfig.ROOM_ID).buildUpon()
            .appendQueryParameter("secret", BuildConfig.ROOM_SECRET).build();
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

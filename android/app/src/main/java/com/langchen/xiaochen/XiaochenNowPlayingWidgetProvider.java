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

// "一起听"只读小组件(安卓):显示这台手机自己正在放的歌。按钮版试过了(本机广播敲App进程),
// 跟iOS那边的Darwin通知方案一样不可靠,已经放弃,改成纯显示。
public class XiaochenNowPlayingWidgetProvider extends AppWidgetProvider {
    private static final String STATUS_URL = "https://web-production-97c5f4a1.up.railway.app/status/";
    private static final String MY_ID = "xiaoling"; // 这个widget装在小玲的安卓手机上,显示的是"我自己"在放的歌

    @Override
    public void onUpdate(Context context, AppWidgetManager mgr, int[] appWidgetIds) {
        for (int id : appWidgetIds) updateOne(context, mgr, id);
    }

    private void updateOne(Context context, AppWidgetManager mgr, int widgetId) {
        new Thread(() -> {
            RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_nowplaying);
            try {
                JSONObject status = fetchStatus();
                JSONObject np = status.optJSONObject("nowplaying");
                JSONObject mine = np != null ? np.optJSONObject(MY_ID) : null;
                String title = mine != null ? mine.optString("title", "") : "";
                if (title != null && !title.isEmpty()) {
                    views.setTextViewText(R.id.np_title, title);
                    views.setTextViewText(R.id.np_artist, mine.optString("artist", ""));
                    boolean playing = mine.optBoolean("playing", false);
                    views.setImageViewResource(R.id.np_status_icon, playing ? android.R.drawable.ic_media_play : android.R.drawable.ic_media_pause);
                    views.setTextViewText(R.id.np_status_text, playing ? "正在播放" : "已暂停");
                } else {
                    views.setTextViewText(R.id.np_title, "还没人在听歌~");
                    views.setTextViewText(R.id.np_artist, "");
                    views.setTextViewText(R.id.np_status_text, "");
                }
            } catch (Exception e) {
                views.setTextViewText(R.id.np_title, "刷新失败");
                views.setTextViewText(R.id.np_artist, "");
                views.setTextViewText(R.id.np_status_text, "");
            }
            mgr.updateAppWidget(widgetId, views);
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

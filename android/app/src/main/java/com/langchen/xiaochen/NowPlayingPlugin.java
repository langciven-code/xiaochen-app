package com.langchen.xiaochen;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.session.MediaSessionCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.media.app.NotificationCompat.MediaStyle;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

// "一起听"锁屏/通知栏播放条(跟iOS那边同一个JS接口NowPlaying):用MediaSessionCompat接收
// 锁屏/耳机/通知栏发来的播放/暂停/切歌指令,转成"command"事件回传给JS;
// 用一条MediaStyle通知把当前歌曲显示在通知栏/锁屏上。
@CapacitorPlugin(name = "NowPlaying")
public class NowPlayingPlugin extends Plugin {
    private static final String CHANNEL_ID = "xiaochen_nowplaying";
    private static final int NOTIF_ID = 9002;
    private MediaSessionCompat session;
    private BroadcastReceiver widgetCmdReceiver;

    @Override
    public void load() {
        super.load();
        // 只读小组件上的切歌/播放暂停按钮,靠这个本机广播"敲门"过来(只要App进程还活着就能收到)
        widgetCmdReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context ctx, Intent intent) {
                String action = intent.getAction();
                if (XiaochenNowPlayingWidgetProvider.ACTION_NEXT.equals(action)) emit("next");
                else if (XiaochenNowPlayingWidgetProvider.ACTION_PREVIOUS.equals(action)) emit("previous");
                else if (XiaochenNowPlayingWidgetProvider.ACTION_TOGGLE.equals(action)) emit("toggle");
            }
        };
        IntentFilter filter = new IntentFilter();
        filter.addAction(XiaochenNowPlayingWidgetProvider.ACTION_NEXT);
        filter.addAction(XiaochenNowPlayingWidgetProvider.ACTION_PREVIOUS);
        filter.addAction(XiaochenNowPlayingWidgetProvider.ACTION_TOGGLE);
        if (Build.VERSION.SDK_INT >= 33) {
            getContext().registerReceiver(widgetCmdReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            getContext().registerReceiver(widgetCmdReceiver, filter);
        }

        session = new MediaSessionCompat(getContext(), "XiaochenNowPlaying");
        session.setCallback(new MediaSessionCompat.Callback() {
            @Override public void onPlay() { emit("play"); }
            @Override public void onPause() { emit("pause"); }
            @Override public void onSkipToNext() { emit("next"); }
            @Override public void onSkipToPrevious() { emit("previous"); }
            @Override public void onSeekTo(long pos) {
                JSObject d = new JSObject();
                d.put("action", "seek");
                d.put("positionMs", (int) pos);
                notifyListeners("command", d);
            }
        });
        session.setFlags(MediaSessionCompat.FLAG_HANDLES_MEDIA_BUTTONS | MediaSessionCompat.FLAG_HANDLES_TRANSPORT_CONTROLS);
        session.setActive(true);
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getContext().getSystemService(Context.NOTIFICATION_SERVICE);
            NotificationChannel ch = new NotificationChannel(CHANNEL_ID, "一起听", NotificationManager.IMPORTANCE_LOW);
            ch.setShowBadge(false);
            nm.createNotificationChannel(ch);
        }
    }

    private void emit(String action) {
        JSObject d = new JSObject();
        d.put("action", action);
        notifyListeners("command", d);
    }

    @PluginMethod
    public void update(PluginCall call) {
        String title = call.getString("title", "");
        String artist = call.getString("artist", "小宸");
        double durationSec = call.getDouble("durationSec", 0.0);
        double positionSec = call.getDouble("positionSec", 0.0);
        boolean playing = Boolean.TRUE.equals(call.getBoolean("playing", false));

        MediaMetadataCompat metadata = new MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, artist)
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, (long) (durationSec * 1000))
            .build();
        session.setMetadata(metadata);

        PlaybackStateCompat state = new PlaybackStateCompat.Builder()
            .setActions(PlaybackStateCompat.ACTION_PLAY | PlaybackStateCompat.ACTION_PAUSE
                | PlaybackStateCompat.ACTION_SKIP_TO_NEXT | PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS
                | PlaybackStateCompat.ACTION_SEEK_TO | PlaybackStateCompat.ACTION_PLAY_PAUSE)
            .setState(playing ? PlaybackStateCompat.STATE_PLAYING : PlaybackStateCompat.STATE_PAUSED,
                (long) (positionSec * 1000), playing ? 1f : 0f)
            .build();
        session.setPlaybackState(state);

        if (androidx.core.content.ContextCompat.checkSelfPermission(getContext(), android.Manifest.permission.POST_NOTIFICATIONS)
                == android.content.pm.PackageManager.PERMISSION_GRANTED || Build.VERSION.SDK_INT < 33) {
            NotificationCompat.Builder b = new NotificationCompat.Builder(getContext(), CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle(title)
                .setContentText(artist)
                .setOngoing(playing)
                .setStyle(new MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0))
                .setPriority(NotificationCompat.PRIORITY_LOW);
            NotificationManagerCompat.from(getContext()).notify(NOTIF_ID, b.build());
        }
        call.resolve();
    }

    @PluginMethod
    public void clear(PluginCall call) {
        session.setActive(false);
        NotificationManagerCompat.from(getContext()).cancel(NOTIF_ID);
        call.resolve();
    }
}

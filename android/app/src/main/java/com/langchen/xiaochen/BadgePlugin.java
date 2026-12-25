package com.langchen.xiaochen;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.os.Build;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;

// App图标角标:安卓没有iOS那种系统角标API,通用做法是发一条带setNumber()的安静通知,
// 大部分桌面(小米/华为/三星/Pixel等)的launcher会把这个数字显示成图标角标。
// 没声音没震动没横幅,纯粹用来驱动角标数字。
@CapacitorPlugin(
    name = "Badge",
    permissions = { @Permission(strings = { android.Manifest.permission.POST_NOTIFICATIONS }, alias = "notif") }
)
public class BadgePlugin extends Plugin {
    private static final String CHANNEL_ID = "xiaochen_badge";
    private static final int NOTIF_ID = 9001;

    private void ensureChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getContext().getSystemService(Context.NOTIFICATION_SERVICE);
            NotificationChannel ch = new NotificationChannel(CHANNEL_ID, "角标", NotificationManager.IMPORTANCE_MIN);
            ch.setShowBadge(true);
            ch.enableVibration(false);
            ch.setSound(null, null);
            nm.createNotificationChannel(ch);
        }
    }

    @PluginMethod
    public void set(PluginCall call) {
        int count = call.getInt("count", 0);
        if (count <= 0) { clear(call); return; }
        ensureChannel();
        // 安卓13+角标必须走POST_NOTIFICATIONS这个运行时权限,之前这里光检查不申请,
        // 没给权限就直接放弃——实测一个全新安装的app这个权限默认是没给的,从来没人真正问过用户,
        // 角标永远不会出现。现在改成真的用Capacitor的权限框架弹一次系统授权框。
        if (Build.VERSION.SDK_INT >= 33 && getPermissionState("notif") != com.getcapacitor.PermissionState.GRANTED) {
            call.setKeepAlive(true);
            requestPermissionForAlias("notif", call, "notifPermsCallback");
            return;
        }
        postBadgeNotif(count);
        call.resolve();
    }

    @PermissionCallback
    private void notifPermsCallback(PluginCall call) {
        int count = call.getInt("count", 0);
        if (getPermissionState("notif") == com.getcapacitor.PermissionState.GRANTED) {
            postBadgeNotif(count);
        } // 用户这次拒绝了也不强求,角标只是锦上添花,不影响其它功能
        call.resolve();
    }

    private void postBadgeNotif(int count) {
        NotificationCompat.Builder b = new NotificationCompat.Builder(getContext(), CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_email)
            .setContentTitle("小宸")
            .setContentText(count + " 条未读")
            .setNumber(count)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setAutoCancel(false);
        NotificationManagerCompat.from(getContext()).notify(NOTIF_ID, b.build());
    }

    @PluginMethod
    public void clear(PluginCall call) {
        NotificationManagerCompat.from(getContext()).cancel(NOTIF_ID);
        call.resolve();
    }
}

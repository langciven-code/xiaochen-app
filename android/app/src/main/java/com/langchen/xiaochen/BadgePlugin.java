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
        if (Build.VERSION.SDK_INT >= 33 &&
            androidx.core.content.ContextCompat.checkSelfPermission(getContext(), android.Manifest.permission.POST_NOTIFICATIONS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            call.resolve(); // 没给通知权限就不强求,角标只是锦上添花
            return;
        }
        NotificationCompat.Builder b = new NotificationCompat.Builder(getContext(), CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_email)
            .setContentTitle("小宸")
            .setContentText(count + " 条未读")
            .setNumber(count)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setAutoCancel(false);
        NotificationManagerCompat.from(getContext()).notify(NOTIF_ID, b.build());
        call.resolve();
    }

    @PluginMethod
    public void clear(PluginCall call) {
        NotificationManagerCompat.from(getContext()).cancel(NOTIF_ID);
        call.resolve();
    }
}

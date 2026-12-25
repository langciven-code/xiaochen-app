package com.langchen.xiaochen;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Bundle;
import android.util.Base64;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import org.json.JSONObject;

// 从系统分享菜单("分享给小宸")收图片直接发进聊天,跟iOS的ShareExtension是同一套协议:
// 开一个短命的WebSocket,发hello+image_msg,等服务器收到再断开。
// 这边没有独立的app extension概念,就是个透明的无UI Activity,分享完自己finish掉。
public class ShareActivity extends Activity {
    private static final String WS_URL = "wss://web-production-97c5f4a1.up.railway.app";
    private static final String MY_ID = "xiaoling";
    private static final String PEER_ID = "langchen";
    private TextView label;
    private WebSocket socket;
    private boolean done = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        label = new TextView(this);
        label.setPadding(48, 96, 48, 96);
        label.setTextSize(16);
        label.setText("连接小宸…");
        setContentView(label);

        Intent intent = getIntent();
        if (intent == null || !Intent.ACTION_SEND.equals(intent.getAction())) { finish(); return; }
        Uri uri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
        if (uri == null) { finish(label, "没收到图片"); return; }

        label.postDelayed(() -> finish(label, "超时了,等会儿在App里重新发一次"), 15000);

        new Thread(() -> {
            try {
                String dataUrl = encodeImage(uri);
                runOnUiThread(() -> label.setText("发送图片…"));
                sendOverWs(dataUrl);
            } catch (Exception e) {
                runOnUiThread(() -> finish(label, "发送失败: " + e.getMessage()));
            }
        }).start();
    }

    private String encodeImage(Uri uri) throws Exception {
        InputStream is = getContentResolver().openInputStream(uri);
        Bitmap bmp = BitmapFactory.decodeStream(is);
        if (is != null) is.close();
        if (bmp == null) throw new RuntimeException("无法读取图片");
        int maxSide = 1280;
        int w = bmp.getWidth(), h = bmp.getHeight();
        float scale = Math.min(1f, maxSide / (float) Math.max(w, h));
        if (scale < 1f) {
            bmp = Bitmap.createScaledBitmap(bmp, Math.round(w * scale), Math.round(h * scale), true);
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        bmp.compress(Bitmap.CompressFormat.JPEG, 78, out);
        String b64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP);
        return "data:image/jpeg;base64," + b64;
    }

    private void sendOverWs(String dataUrl) throws Exception {
        OkHttpClient client = new OkHttpClient.Builder().build();
        Request req = new Request.Builder().url(WS_URL).build();
        socket = client.newWebSocket(req, new WebSocketListener() {
            @Override
            public void onOpen(WebSocket ws, Response response) {
                JSONObject hello = new JSONObject();
                try {
                    hello.put("type", "hello");
                    hello.put("room", BuildConfig.ROOM_ID);
                    hello.put("secret", BuildConfig.ROOM_SECRET);
                    hello.put("client_id", MY_ID);
                    ws.send(hello.toString());

                    JSONObject msg = new JSONObject();
                    msg.put("type", "image_msg");
                    msg.put("to", PEER_ID);
                    msg.put("data", dataUrl);
                    msg.put("imid", System.currentTimeMillis());
                    ws.send(msg.toString());
                } catch (Exception ignored) {}
                // send()只保证数据交给了网络栈,不保证服务器已经处理完,
                // 延迟一下再断开,跟iOS那边同一个教训(ShareViewController的注释里记着)
                label.postDelayed(() -> {
                    ws.close(1000, null);
                    finish(label, "已发送 ✓");
                }, 1200);
            }

            @Override
            public void onFailure(WebSocket ws, Throwable t, Response response) {
                runOnUiThread(() -> finish(label, "连接失败: " + t.getMessage()));
            }
        });
    }

    private void finish(TextView label, String msg) {
        if (done) return;
        done = true;
        runOnUiThread(() -> {
            label.setText(msg);
            label.postDelayed(this::finish, 1300);
        });
    }
}

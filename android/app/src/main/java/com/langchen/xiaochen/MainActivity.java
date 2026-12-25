package com.langchen.xiaochen;

import android.os.Bundle;
import androidx.activity.EdgeToEdge;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        registerPlugin(ScreenTimePlugin.class);
        registerPlugin(StepCounterPlugin.class);
        registerPlugin(HapticsPlugin.class);
        registerPlugin(BadgePlugin.class);
        registerPlugin(NowPlayingPlugin.class);
        super.onCreate(savedInstanceState);
        EdgeToEdge.enable(this);
    }
}

package com.rohanmorris.anchorpoint;

import androidx.annotation.NonNull;

import com.rohanmorris.anchorpoint.radio.MeshRadioPlugin;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;

public class MainActivity extends FlutterActivity {
    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        flutterEngine.getPlugins().add(new MeshRadioPlugin());
    }
}

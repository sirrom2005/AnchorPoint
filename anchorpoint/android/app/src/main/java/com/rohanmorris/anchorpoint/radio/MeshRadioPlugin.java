package com.rohanmorris.anchorpoint.radio;

import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Flutter bridge for the native BLE and Wi-Fi Direct radios.
 */
public final class MeshRadioPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        EventChannel.StreamHandler {
    static final String METHODS = "com.rohanmorris.anchorpoint/mesh_radio";
    static final String EVENTS = "com.rohanmorris.anchorpoint/mesh_radio_events";

    private MethodChannel methods;
    private EventChannel events;
    private EventChannel.EventSink sink;
    private final Handler main = new Handler(Looper.getMainLooper());
    private BleRadio ble;
    private WifiDirectRadio wifi;
    private boolean bleEnabled;
    private boolean wifiEnabled;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPlugin.FlutterPluginBinding binding) {
        methods = new MethodChannel(binding.getBinaryMessenger(), METHODS);
        events = new EventChannel(binding.getBinaryMessenger(), EVENTS);
        methods.setMethodCallHandler(this);
        events.setStreamHandler(this);
        ble = new BleRadio(binding.getApplicationContext(), this::emit);
        wifi = new WifiDirectRadio(binding.getApplicationContext(), this::emit);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPlugin.FlutterPluginBinding binding) {
        stopAll();
        methods.setMethodCallHandler(null);
        events.setStreamHandler(null);
        methods = null;
        events = null;
        sink = null;
    }

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        sink = events;
    }

    @Override
    public void onCancel(Object arguments) {
        sink = null;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        BleRadio.Result bleResult = wrap(result);
        WifiDirectRadio.Result wifiResult = wrapWifi(result);
        String remoteId = call.argument("remoteId");
        boolean wifiPeer = remoteId != null && remoteId.startsWith("wifi:");

        switch (call.method) {
            case "start": {
                bleEnabled = Boolean.TRUE.equals(call.argument("bleEnabled"));
                wifiEnabled = Boolean.TRUE.equals(call.argument("wifiEnabled"));
                String deviceId = call.argument("deviceId");
                String displayName = call.argument("displayName");
                String identityJson = call.argument("identityJson");
                String indexJson = call.argument("broadcastIndexJson");
                Double txPower = call.argument("txPower");
                if (bleEnabled) {
                    ble.start(deviceId, displayName, identityJson, indexJson,
                            txPower == null ? 0.7 : txPower, new BleRadio.Result() {
                                @Override
                                public void success(Object value) {
                                    if (wifiEnabled) {
                                        wifi.start(identityJson, new WifiDirectRadio.Result() {
                                            @Override
                                            public void success(Object wifiState) {
                                                @SuppressWarnings("unchecked")
                                                Map<String, Object> merged = value instanceof Map
                                                        ? new HashMap<>((Map<String, Object>) value)
                                                        : new HashMap<>();
                                                merged.put("wifiOn", true);
                                                result.success(merged);
                                            }

                                            @Override
                                            public void error(String code, String message) {
                                                @SuppressWarnings("unchecked")
                                                Map<String, Object> merged = value instanceof Map
                                                        ? new HashMap<>((Map<String, Object>) value)
                                                        : new HashMap<>();
                                                merged.put("wifiOn", false);
                                                merged.put("wifiError", message);
                                                result.success(merged);
                                            }
                                        });
                                    } else {
                                        result.success(value);
                                    }
                                }

                                @Override
                                public void error(String code, String message) {
                                    if (wifiEnabled) {
                                        wifi.start(identityJson, wifiResult);
                                    } else {
                                        result.error(code, message, null);
                                    }
                                }
                            });
                } else if (wifiEnabled) {
                    wifi.start(identityJson, wifiResult);
                } else {
                    result.error("disabled", "BLE and Wi-Fi are both disabled", null);
                }
                break;
            }
            case "stop":
                stopAll();
                result.success(null);
                break;
            case "setIdentity":
                ble.setIdentity(call.argument("displayName"), call.argument("identityJson"));
                wifi.setIdentity(call.argument("identityJson"));
                result.success(null);
                break;
            case "setBroadcastIndex":
                ble.setBroadcastIndex(call.argument("json"));
                result.success(null);
                break;
            case "setAdvertising":
                ble.setAdvertisingEnabled(Boolean.TRUE.equals(call.argument("enabled")));
                result.success(null);
                break;
            case "startScan":
                if (bleEnabled) ble.startScan();
                result.success(null);
                break;
            case "stopScan":
                ble.stopScan();
                result.success(null);
                break;
            case "connect":
                if (wifiPeer) wifi.connect(remoteId, wifiResult);
                else ble.connect(remoteId, bleResult);
                break;
            case "disconnect":
                if (wifiPeer) wifi.disconnect(remoteId, wifiResult);
                else ble.disconnect(remoteId, bleResult);
                break;
            case "readIdentity":
                if (wifiPeer) wifi.readIdentity(remoteId, wifiResult);
                else ble.readIdentity(remoteId, bleResult);
                break;
            case "readBroadcastIndex":
                if (wifiPeer) wifi.readBroadcastIndex(remoteId, wifiResult);
                else ble.readBroadcastIndex(remoteId, bleResult);
                break;
            case "writePacket": {
                byte[] payload = call.argument("payload");
                if (payload == null) {
                    result.error("payload", "Missing payload", null);
                    break;
                }
                if (wifiPeer) wifi.writePacket(remoteId, payload, wifiResult);
                else ble.writePacket(remoteId, payload, bleResult);
                break;
            }
            case "getState": {
                Map<String, Object> state = ble.snapshot();
                state.put("wifiOn", wifi.isOn());
                result.success(state);
                break;
            }
            default:
                result.notImplemented();
        }
    }

    private void stopAll() {
        if (ble != null) ble.stop();
        if (wifi != null) wifi.stop();
        bleEnabled = false;
        wifiEnabled = false;
    }

    private void emit(Map<String, Object> event) {
        main.post(() -> {
            if (sink != null) sink.success(event);
        });
    }

    private static BleRadio.Result wrap(MethodChannel.Result result) {
        return new BleRadio.Result() {
            @Override
            public void success(Object value) {
                result.success(value);
            }

            @Override
            public void error(String code, String message) {
                result.error(code, message, null);
            }
        };
    }

    private static WifiDirectRadio.Result wrapWifi(MethodChannel.Result result) {
        return new WifiDirectRadio.Result() {
            @Override
            public void success(Object value) {
                result.success(value);
            }

            @Override
            public void error(String code, String message) {
                result.error(code, message, null);
            }
        };
    }
}

package com.rohanmorris.anchorpoint.radio;

import android.annotation.SuppressLint;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.NetworkInfo;
import android.net.wifi.p2p.WifiP2pConfig;
import android.net.wifi.p2p.WifiP2pDevice;
import android.net.wifi.p2p.WifiP2pDeviceList;
import android.net.wifi.p2p.WifiP2pInfo;
import android.net.wifi.p2p.WifiP2pManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Wi-Fi Direct discovery plus a length-prefixed TCP pipe for mesh frames.
 * iOS cannot join these groups; iOS uses Bonjour on a shared LAN instead.
 */
public final class WifiDirectRadio {
    private static final String TAG = "AnchorPointWifi";
    private static final int PORT = 47321;

    interface Listener {
        void emit(Map<String, Object> event);
    }

    interface Result {
        void success(Object value);

        void error(String code, String message);
    }

    private final Context context;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newCachedThreadPool();
    private final Map<String, PeerPipe> pipes = new ConcurrentHashMap<>();
    private final Map<String, Map<String, Object>> hellos = new ConcurrentHashMap<>();

    private WifiP2pManager manager;
    private WifiP2pManager.Channel channel;
    private volatile boolean running;
    private volatile boolean wifiOn;
    private String identityJson = "{}";
    private String pendingConnectAddress;
    private Result pendingConnectResult;
    private ServerSocket serverSocket;

    WifiDirectRadio(Context context, Listener listener) {
        this.context = context.getApplicationContext();
        this.listener = listener;
    }

    @SuppressLint("MissingPermission")
    void start(String identityJson, Result result) {
        this.identityJson = identityJson == null ? "{}" : identityJson;
        manager = (WifiP2pManager) context.getSystemService(Context.WIFI_P2P_SERVICE);
        if (manager == null) {
            result.error("unsupported", "Wi-Fi Direct is not available");
            return;
        }
        channel = manager.initialize(context, Looper.getMainLooper(), null);
        running = true;
        IntentFilter filter = new IntentFilter();
        filter.addAction(WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION);
        filter.addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION);
        filter.addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            context.registerReceiver(receiver, filter);
        }
        discover();
        main.postDelayed(discoverLoop, 12000);
        Map<String, Object> state = new HashMap<>();
        state.put("wifiOn", true);
        result.success(state);
        log("Wi-Fi Direct discovery started");
    }

    @SuppressLint("MissingPermission")
    void stop() {
        running = false;
        main.removeCallbacks(discoverLoop);
        try {
            context.unregisterReceiver(receiver);
        } catch (Exception ignored) {
        }
        if (manager != null && channel != null) {
            try {
                manager.cancelConnect(channel, null);
                manager.removeGroup(channel, null);
            } catch (Exception ignored) {
            }
        }
        closeServer();
        for (PeerPipe pipe : pipes.values()) {
            pipe.close();
        }
        pipes.clear();
        hellos.clear();
    }

    void setIdentity(String identityJson) {
        this.identityJson = identityJson == null ? "{}" : identityJson;
    }

    @SuppressLint("MissingPermission")
    void connect(String remoteId, Result result) {
        String address = strip(remoteId);
        PeerPipe existing = pipes.get(address);
        if (existing != null && existing.isOpen()) {
            result.success(null);
            return;
        }
        if (manager == null || channel == null) {
            result.error("off", "Wi-Fi Direct is not running");
            return;
        }
        pendingConnectAddress = address;
        pendingConnectResult = result;
        WifiP2pConfig config = new WifiP2pConfig();
        config.deviceAddress = address;
        manager.connect(channel, config, new WifiP2pManager.ActionListener() {
            @Override
            public void onSuccess() {
                log("Wi-Fi Direct connect issued to " + address);
            }

            @Override
            public void onFailure(int reason) {
                pendingConnectResult = null;
                result.error("connect", "Wi-Fi Direct connect failed reason=" + reason);
            }
        });
        main.postDelayed(() -> {
            if (pendingConnectResult == result) {
                pendingConnectResult = null;
                result.error("timeout", "Wi-Fi Direct connect timed out");
            }
        }, 20000);
    }

    void disconnect(String remoteId, Result result) {
        PeerPipe pipe = pipes.remove(strip(remoteId));
        if (pipe != null) pipe.close();
        result.success(null);
    }

    void readIdentity(String remoteId, Result result) {
        Map<String, Object> hello = hellos.get(strip(remoteId));
        result.success(hello);
    }

    void readBroadcastIndex(String remoteId, Result result) {
        result.success(new java.util.ArrayList<String>());
    }

    void writePacket(String remoteId, byte[] payload, Result result) {
        PeerPipe pipe = pipes.get(strip(remoteId));
        if (pipe == null || !pipe.isOpen()) {
            result.error("disconnected", "No Wi-Fi pipe to " + remoteId);
            return;
        }
        io.execute(() -> {
            try {
                pipe.write(payload);
                main.post(() -> result.success(null));
            } catch (IOException e) {
                main.post(() -> result.error("write", e.getMessage()));
            }
        });
    }

    boolean isOn() {
        return running && wifiOn;
    }

    @SuppressLint("MissingPermission")
    private void discover() {
        if (!running || manager == null || channel == null) return;
        manager.discoverPeers(channel, new WifiP2pManager.ActionListener() {
            @Override
            public void onSuccess() {
            }

            @Override
            public void onFailure(int reason) {
                log("Wi-Fi Direct discover failed reason=" + reason);
            }
        });
    }

    private final Runnable discoverLoop = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            discover();
            main.postDelayed(this, 12000);
        }
    };

    private final BroadcastReceiver receiver = new BroadcastReceiver() {
        @Override
        @SuppressLint("MissingPermission")
        public void onReceive(Context context, Intent intent) {
            String action = intent.getAction();
            if (WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION.equals(action)) {
                int state = intent.getIntExtra(WifiP2pManager.EXTRA_WIFI_STATE, -1);
                wifiOn = state == WifiP2pManager.WIFI_P2P_STATE_ENABLED;
                Map<String, Object> event = new HashMap<>();
                event.put("type", "adapter");
                event.put("bleOn", false);
                event.put("wifiOn", wifiOn);
                listener.emit(event);
            } else if (WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION.equals(action)) {
                if (manager == null || channel == null) return;
                manager.requestPeers(channel, this::onPeers);
            } else if (WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION.equals(action)) {
                NetworkInfo networkInfo = intent.getParcelableExtra(WifiP2pManager.EXTRA_NETWORK_INFO);
                if (networkInfo != null && networkInfo.isConnected() && manager != null && channel != null) {
                    manager.requestConnectionInfo(channel, WifiDirectRadio.this::onConnectionInfo);
                }
            }
        }

        private void onPeers(WifiP2pDeviceList peers) {
            for (WifiP2pDevice device : peers.getDeviceList()) {
                Map<String, Object> event = new HashMap<>();
                event.put("type", "peer");
                event.put("remoteId", "wifi:" + device.deviceAddress);
                event.put("name", device.deviceName == null ? "" : device.deviceName);
                event.put("rssi", -50);
                event.put("transport", "wifi");
                listener.emit(event);
            }
        }
    };

    private void onConnectionInfo(WifiP2pInfo info) {
        if (info == null || !info.groupFormed) return;
        io.execute(() -> {
            try {
                Socket socket;
                if (info.isGroupOwner) {
                    ensureServer();
                    socket = serverSocket.accept();
                } else {
                    socket = new Socket();
                    socket.connect(new InetSocketAddress(info.groupOwnerAddress, PORT), 8000);
                }
                String address = pendingConnectAddress != null
                        ? pendingConnectAddress
                        : socket.getInetAddress().getHostAddress();
                PeerPipe pipe = new PeerPipe(socket);
                pipes.put(address, pipe);
                pipe.write(identityJson.getBytes(StandardCharsets.UTF_8));
                byte[] hello = pipe.read();
                hellos.put(address, parseHello(hello));
                Result connectResult = pendingConnectResult;
                pendingConnectResult = null;
                if (connectResult != null) {
                    main.post(() -> connectResult.success(null));
                }
                listenInbound(address, pipe);
            } catch (Exception e) {
                Result connectResult = pendingConnectResult;
                pendingConnectResult = null;
                if (connectResult != null) {
                    main.post(() -> connectResult.error("socket", e.getMessage()));
                }
                log("Wi-Fi socket failed: " + e.getMessage());
            }
        });
    }

    private void listenInbound(String address, PeerPipe pipe) {
        io.execute(() -> {
            try {
                while (running && pipe.isOpen()) {
                    byte[] frame = pipe.read();
                    if (frame == null || frame.length == 0) continue;
                    Map<String, Object> event = new HashMap<>();
                    event.put("type", "inbound");
                    event.put("remoteId", "wifi:" + address);
                    event.put("payload", frame);
                    listener.emit(event);
                }
            } catch (IOException ignored) {
            }
        });
    }

    private void ensureServer() throws IOException {
        if (serverSocket != null && !serverSocket.isClosed()) return;
        serverSocket = new ServerSocket(PORT);
    }

    private void closeServer() {
        if (serverSocket == null) return;
        try {
            serverSocket.close();
        } catch (IOException ignored) {
        }
        serverSocket = null;
    }

    private static String strip(String remoteId) {
        if (remoteId != null && remoteId.startsWith("wifi:")) {
            return remoteId.substring(5);
        }
        return remoteId;
    }

    private static Map<String, Object> parseHello(byte[] body) {
        Map<String, Object> map = new HashMap<>();
        try {
            org.json.JSONObject json = new org.json.JSONObject(new String(body, StandardCharsets.UTF_8));
            map.put("id", json.optString("id", ""));
            map.put("name", json.optString("name", ""));
            if (json.has("key")) map.put("key", json.optString("key"));
        } catch (Exception ignored) {
        }
        return map;
    }

    private void log(String message) {
        Log.i(TAG, message);
        Map<String, Object> event = new HashMap<>();
        event.put("type", "log");
        event.put("message", message);
        listener.emit(event);
    }

    private static final class PeerPipe {
        private final Socket socket;
        private final DataInputStream in;
        private final DataOutputStream out;

        PeerPipe(Socket socket) throws IOException {
            this.socket = socket;
            this.in = new DataInputStream(socket.getInputStream());
            this.out = new DataOutputStream(socket.getOutputStream());
        }

        synchronized void write(byte[] payload) throws IOException {
            out.writeInt(payload.length);
            out.write(payload);
            out.flush();
        }

        byte[] read() throws IOException {
            int length = in.readInt();
            if (length < 0 || length > 65536) throw new IOException("bad frame length " + length);
            byte[] body = new byte[length];
            in.readFully(body);
            return body;
        }

        boolean isOpen() {
            return socket.isConnected() && !socket.isClosed();
        }

        void close() {
            try {
                socket.close();
            } catch (IOException ignored) {
            }
        }
    }
}

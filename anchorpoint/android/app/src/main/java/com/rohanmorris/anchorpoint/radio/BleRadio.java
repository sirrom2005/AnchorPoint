package com.rohanmorris.anchorpoint.radio;

import android.Manifest;
import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattServer;
import android.bluetooth.BluetoothGattServerCallback;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanRecord;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;
import android.util.Log;

import androidx.core.content.ContextCompat;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Dual-role BLE: GATT server + advertiser, and GATT client + scanner.
 * All callbacks stay on the Android BLE stack; Dart only sees mesh events.
 */
public final class BleRadio {
    private static final String TAG = "AnchorPointBle";

    static final UUID SERVICE = UUID.fromString("56d95393-277d-411a-85b9-9749176378e0");
    static final UUID DATA = UUID.fromString("f78ebb0e-110a-4712-9721-e0c210d7a04a");
    static final UUID IDENTITY = UUID.fromString("9c1a2f60-3d5b-4e77-9c2a-6f8b1d4e7a35");
    static final UUID CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");

    /** Framed BLE writes stay under iOS's typical 185-byte ATT MTU. */
    private static final byte FRAME_MAGIC = (byte) 0xA1;
    private static final byte FRAME_VERSION = 1;
    private static final int FRAME_HEADER = 6;
    private static final int MAX_ATT_PAYLOAD = 182;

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

    private BluetoothManager bluetoothManager;
    private BluetoothAdapter adapter;
    private BluetoothGattServer gattServer;
    private BluetoothLeAdvertiser advertiser;
    private BluetoothLeScanner scanner;

    private volatile boolean running;
    private volatile boolean advertising;
    private volatile boolean advertisingWanted = true;
    private volatile boolean scanning;
    private volatile boolean gattReady;
    private String deviceId = "";
    private double txPower = 0.7;
    private byte[] identityBytes = "{}".getBytes(StandardCharsets.UTF_8);
    private byte[] indexBytes = "[]".getBytes(StandardCharsets.UTF_8);

    private final Map<String, BluetoothGatt> clients = new ConcurrentHashMap<>();
    private final Map<String, Integer> mtus = new ConcurrentHashMap<>();
    private final Map<String, Reassembly> reassembly = new ConcurrentHashMap<>();
    private final Map<String, ByteArrayOutputStream> preparedWrites = new ConcurrentHashMap<>();
    private volatile Pending pending;
    private final Runnable timeoutRunnable = this::timeoutPending;
    private Result startResult;
    private final Runnable startTimeout = this::onStartTimeout;

    private void onStartTimeout() {
        if (startResult != null) {
            completeStart("timeout", "GATT service addition timed out");
        }
    }

    BleRadio(Context context, Listener listener) {
        this.context = context.getApplicationContext();
        this.listener = listener;
    }

    @SuppressLint("MissingPermission")
    void start(String deviceId, String displayName, String identityJson, String indexJson,
               double txPower, Result result) {
        this.deviceId = deviceId == null ? "" : deviceId;
        this.txPower = txPower;
        setIdentityBytes(identityJson);
        setIndexBytes(indexJson);
        startResult = result;

        if (!context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
            completeStart("unsupported", "This device has no Bluetooth LE radio");
            return;
        }
        bluetoothManager = (BluetoothManager) context.getSystemService(Context.BLUETOOTH_SERVICE);
        adapter = bluetoothManager != null ? bluetoothManager.getAdapter() : null;
        if (adapter == null) {
            completeStart("unavailable", "Bluetooth adapter missing");
            return;
        }
        if (!hasPermission(Manifest.permission.BLUETOOTH_CONNECT)
                && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            completeStart("permission", "Bluetooth connect permission denied");
            return;
        }
        if (!adapter.isEnabled()) {
            completeStart("off", "Bluetooth is turned off");
            return;
        }

        running = true;
        registerAdapterReceiver();
        emitAdapter(true);
        main.removeCallbacks(startTimeout);
        main.postDelayed(startTimeout, 15000);

        try {
            adapter.setName("AP-" + this.deviceId);
        } catch (SecurityException ignored) {
        }

        gattServer = bluetoothManager.openGattServer(context, serverCallback);
        if (gattServer == null) {
            completeStart("gatt", "Could not open GATT server");
            return;
        }
        gattServer.clearServices();
        if (!gattServer.addService(buildService())) {
            completeStart("gatt", "Service addition failed immediately");
        }
        // onServiceAdded continues start (advertise + scan).
    }

    @SuppressLint("MissingPermission")
    void stop() {
        running = false;
        gattReady = false;
        advertising = false;
        scanning = false;
        main.removeCallbacks(startTimeout);
        startResult = null;
        completePending("stopped", "Radio stopped");
        try {
            context.unregisterReceiver(adapterReceiver);
        } catch (Exception ignored) {
        }
        if (scanner != null) {
            try {
                scanner.stopScan(scanCallback);
            } catch (Exception ignored) {
            }
        }
        if (advertiser != null) {
            try {
                advertiser.stopAdvertising(advertiseCallback);
            } catch (Exception ignored) {
            }
        }
        for (BluetoothGatt gatt : clients.values()) {
            try {
                gatt.disconnect();
                gatt.close();
            } catch (Exception ignored) {
            }
        }
        clients.clear();
        mtus.clear();
        reassembly.clear();
        preparedWrites.clear();
        if (gattServer != null) {
            try {
                gattServer.clearServices();
                gattServer.close();
            } catch (Exception ignored) {
            }
            gattServer = null;
        }
    }

    void setIdentity(String displayName, String identityJson) {
        setIdentityBytes(identityJson);
        if (running && gattReady) {
            startAdvertising();
        }
    }

    void setBroadcastIndex(String json) {
        setIndexBytes(json);
    }

    /** Volunteer switch: scan continues while advertising can be hidden. */
    @SuppressLint("MissingPermission")
    void setAdvertisingEnabled(boolean enabled) {
        advertisingWanted = enabled;
        if (!running || !gattReady) return;
        if (enabled) {
            startAdvertising();
        } else {
            if (advertiser != null) {
                try {
                    advertiser.stopAdvertising(advertiseCallback);
                } catch (Exception ignored) {
                }
            }
            advertising = false;
        }
    }

    @SuppressLint("MissingPermission")
    void startScan() {
        if (!running || adapter == null || !adapter.isEnabled()) return;
        if (scanner == null) scanner = adapter.getBluetoothLeScanner();
        if (scanner == null) return;
        try {
            scanner.stopScan(scanCallback);
        } catch (Exception ignored) {
        }
        ScanSettings settings = new ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_BALANCED)
                .setReportDelay(0)
                .build();
        scanner.startScan(null, settings, scanCallback);
        scanning = true;
        log("BLE scan started");
    }

    @SuppressLint("MissingPermission")
    void stopScan() {
        if (scanner == null) return;
        try {
            scanner.stopScan(scanCallback);
        } catch (Exception ignored) {
        }
        scanning = false;
    }

    @SuppressLint("MissingPermission")
    void connect(String address, Result result) {
        if (adapter == null) {
            result.error("off", "Bluetooth adapter missing");
            return;
        }
        BluetoothGatt existing = clients.get(address);
        if (existing != null) {
            result.success(null);
            return;
        }
        if (pending != null) {
            result.error("busy", "Another BLE operation is in flight");
            return;
        }
        BluetoothDevice device = adapter.getRemoteDevice(address);
        pending = Pending.connect(address, result);
        main.removeCallbacks(timeoutRunnable);
        main.postDelayed(timeoutRunnable, 12000);
        stopScan();
        BluetoothGatt gatt;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            gatt = device.connectGatt(context, false, clientCallback, BluetoothDevice.TRANSPORT_LE);
        } else {
            gatt = device.connectGatt(context, false, clientCallback);
        }
        if (gatt == null) {
            pending = null;
            result.error("connect", "connectGatt returned null");
            return;
        }
        clients.put(address, gatt);
    }

    @SuppressLint("MissingPermission")
    void disconnect(String address, Result result) {
        BluetoothGatt gatt = clients.remove(address);
        if (gatt != null) {
            try {
                gatt.disconnect();
                gatt.close();
            } catch (Exception ignored) {
            }
        }
        mtus.remove(address);
        if (running) startScan();
        result.success(null);
    }

    @SuppressLint("MissingPermission")
    void readIdentity(String address, Result result) {
        readChar(address, IDENTITY, result, true);
    }

    @SuppressLint("MissingPermission")
    void readBroadcastIndex(String address, Result result) {
        readChar(address, DATA, result, false);
    }

    @SuppressLint("MissingPermission")
    void writePacket(String address, byte[] payload, Result result) {
        BluetoothGatt gatt = clients.get(address);
        if (gatt == null) {
            result.error("disconnected", "Not connected to " + address);
            return;
        }
        BluetoothGattCharacteristic characteristic = findChar(gatt, DATA);
        if (characteristic == null) {
            result.error("missing", "Peer has no mesh data characteristic");
            return;
        }
        if (pending != null) {
            result.error("busy", "Another BLE operation is in flight");
            return;
        }
        List<byte[]> frames = framePayload(payload, maxAttPayload(address));
        pending = Pending.write(address, result, frames, gatt, characteristic);
        main.removeCallbacks(timeoutRunnable);
        main.postDelayed(timeoutRunnable, 8000L + 4000L * Math.max(0, frames.size() - 1));
        log("BLE write " + payload.length + " bytes in " + frames.size()
                + " frame(s) mtu=" + mtus.getOrDefault(address, 23));
        if (!startWrite(gatt, characteristic, frames.get(0))) {
            completePending("write", "writeCharacteristic returned false");
        }
    }

    Map<String, Object> snapshot() {
        Map<String, Object> state = new HashMap<>();
        state.put("bleOn", adapter != null && adapter.isEnabled());
        state.put("advertising", advertising);
        state.put("scanning", scanning);
        state.put("gattReady", gattReady);
        return state;
    }

    private void setIdentityBytes(String json) {
        identityBytes = (json == null ? "{}" : json).getBytes(StandardCharsets.UTF_8);
    }

    private void setIndexBytes(String json) {
        indexBytes = (json == null ? "[]" : json).getBytes(StandardCharsets.UTF_8);
    }

    private BluetoothGattService buildService() {
        BluetoothGattService service =
                new BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY);
        BluetoothGattCharacteristic data = new BluetoothGattCharacteristic(
                DATA,
                BluetoothGattCharacteristic.PROPERTY_READ
                        | BluetoothGattCharacteristic.PROPERTY_WRITE
                        | BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE
                        | BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_READ
                        | BluetoothGattCharacteristic.PERMISSION_WRITE);
        data.addDescriptor(new BluetoothGattDescriptor(
                CCCD,
                BluetoothGattDescriptor.PERMISSION_READ | BluetoothGattDescriptor.PERMISSION_WRITE));
        BluetoothGattCharacteristic identity = new BluetoothGattCharacteristic(
                IDENTITY,
                BluetoothGattCharacteristic.PROPERTY_READ,
                BluetoothGattCharacteristic.PERMISSION_READ);
        service.addCharacteristic(data);
        service.addCharacteristic(identity);
        return service;
    }

    @SuppressLint("MissingPermission")
    private void startAdvertising() {
        if (!advertisingWanted) return;
        if (adapter == null) return;
        advertiser = adapter.getBluetoothLeAdvertiser();
        if (advertiser == null) {
            log("BLE advertiser unavailable (central-only hardware?)");
            completeStart(null, null);
            return;
        }
        try {
            advertiser.stopAdvertising(advertiseCallback);
        } catch (Exception ignored) {
        }
        AdvertiseSettings settings = new AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setConnectable(true)
                .setTimeout(0)
                .setTxPowerLevel(txLevel())
                .build();
        AdvertiseData data = new AdvertiseData.Builder()
                .addServiceUuid(new ParcelUuid(SERVICE))
                .setIncludeDeviceName(false)
                .build();
        AdvertiseData scanResponse = new AdvertiseData.Builder()
                .setIncludeDeviceName(true)
                .build();
        advertiser.startAdvertising(settings, data, scanResponse, advertiseCallback);
    }

    private int txLevel() {
        if (txPower < 0.34) return AdvertiseSettings.ADVERTISE_TX_POWER_ULTRA_LOW;
        if (txPower < 0.5) return AdvertiseSettings.ADVERTISE_TX_POWER_LOW;
        if (txPower < 0.75) return AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM;
        return AdvertiseSettings.ADVERTISE_TX_POWER_HIGH;
    }

    private void completeStart(String code, String message) {
        main.removeCallbacks(startTimeout);
        Result result = startResult;
        startResult = null;
        if (result == null) return;
        main.post(() -> {
            if (code != null) {
                result.error(code, message);
            } else {
                result.success(snapshot());
            }
        });
    }

    @SuppressLint("MissingPermission")
    private void readChar(String address, UUID uuid, Result result, boolean identity) {
        BluetoothGatt gatt = clients.get(address);
        if (gatt == null) {
            result.error("disconnected", "Not connected to " + address);
            return;
        }
        BluetoothGattCharacteristic characteristic = findChar(gatt, uuid);
        if (characteristic == null) {
            if (identity) {
                result.success(null);
            } else {
                result.success(java.util.Collections.emptyList());
            }
            return;
        }
        if (pending != null) {
            result.error("busy", "Another BLE operation is in flight");
            return;
        }
        pending = identity ? Pending.readIdentity(address, result) : Pending.readIndex(address, result);
        main.removeCallbacks(timeoutRunnable);
        main.postDelayed(timeoutRunnable, 8000);
        if (!gatt.readCharacteristic(characteristic)) {
            completePending("read", "readCharacteristic returned false");
        }
    }

    private BluetoothGattCharacteristic findChar(BluetoothGatt gatt, UUID uuid) {
        BluetoothGattService service = gatt.getService(SERVICE);
        if (service == null) return null;
        return service.getCharacteristic(uuid);
    }

    private int maxAttPayload(String address) {
        int mtu = mtus.containsKey(address) ? mtus.get(address) : 23;
        return Math.min(MAX_ATT_PAYLOAD, Math.max(20, mtu - 3));
    }

    @SuppressLint("MissingPermission")
    private boolean startWrite(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic,
                               byte[] payload) {
        characteristic.setWriteType(BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            int status = gatt.writeCharacteristic(characteristic, payload,
                    BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
            return status == BluetoothGatt.GATT_SUCCESS;
        }
        characteristic.setValue(payload);
        return gatt.writeCharacteristic(characteristic);
    }

    private List<byte[]> framePayload(byte[] payload, int maxAtt) {
        List<byte[]> frames = new ArrayList<>();
        if (payload.length <= maxAtt) {
            frames.add(payload);
            return frames;
        }
        int body = Math.max(8, maxAtt - FRAME_HEADER);
        for (int offset = 0; offset < payload.length; offset += body) {
            int n = Math.min(body, payload.length - offset);
            byte[] frame = new byte[FRAME_HEADER + n];
            frame[0] = FRAME_MAGIC;
            frame[1] = FRAME_VERSION;
            frame[2] = (byte) ((payload.length >> 8) & 0xff);
            frame[3] = (byte) (payload.length & 0xff);
            frame[4] = (byte) ((offset >> 8) & 0xff);
            frame[5] = (byte) (offset & 0xff);
            System.arraycopy(payload, offset, frame, FRAME_HEADER, n);
            frames.add(frame);
        }
        return frames;
    }

    private void ingestInbound(String remoteId, byte[] value) {
        byte[] complete = unwrap(remoteId, value);
        if (complete == null) return;
        Map<String, Object> event = new HashMap<>();
        event.put("type", "inbound");
        event.put("remoteId", remoteId);
        event.put("payload", complete);
        listener.emit(event);
    }

    private byte[] unwrap(String remoteId, byte[] value) {
        if (value == null || value.length == 0) return null;
        if (value.length < FRAME_HEADER || value[0] != FRAME_MAGIC || value[1] != FRAME_VERSION) {
            reassembly.remove(remoteId);
            return value;
        }
        int total = ((value[2] & 0xff) << 8) | (value[3] & 0xff);
        int offset = ((value[4] & 0xff) << 8) | (value[5] & 0xff);
        if (total <= 0 || total > 64 * 1024 || offset < 0 || offset > total) {
            reassembly.remove(remoteId);
            return null;
        }
        Reassembly slot = reassembly.get(remoteId);
        if (offset == 0 || slot == null || slot.buf.length != total) {
            slot = new Reassembly(total);
            reassembly.put(remoteId, slot);
        }
        int n = Math.min(value.length - FRAME_HEADER, total - offset);
        if (n <= 0) return null;
        System.arraycopy(value, FRAME_HEADER, slot.buf, offset, n);
        if (offset + n >= total) {
            reassembly.remove(remoteId);
            return slot.buf;
        }
        return null;
    }

    private static final class Reassembly {
        final byte[] buf;

        Reassembly(int total) {
            buf = new byte[total];
        }
    }

    private void timeoutPending() {
        Pending op = pending;
        if (op != null) {
            dropClient(op.address);
        }
        completePending("timeout", "BLE operation timed out");
        if (running) startScan();
    }

    @SuppressLint("MissingPermission")
    private void dropClient(String address) {
        BluetoothGatt gatt = clients.remove(address);
        if (gatt != null) {
            try {
                gatt.disconnect();
                gatt.close();
            } catch (Exception ignored) {
            }
        }
        mtus.remove(address);
    }

    private void completePending(String code, String message) {
        main.removeCallbacks(timeoutRunnable);
        Pending op = pending;
        pending = null;
        if (op == null) return;
        if (code == null) return;
        main.post(() -> op.result.error(code, message));
    }

    private void succeedPending(Object value) {
        main.removeCallbacks(timeoutRunnable);
        Pending op = pending;
        pending = null;
        if (op == null) return;
        main.post(() -> op.result.success(value));
    }

    private boolean isAnchorPoint(ScanResult result) {
        ScanRecord record = result.getScanRecord();
        String name = record != null ? record.getDeviceName() : null;
        if (name == null) {
            try {
                name = result.getDevice().getName();
            } catch (SecurityException ignored) {
                name = "";
            }
        }
        if (name != null) {
            String lower = name.toLowerCase();
            if (lower.startsWith("ap-") || lower.contains("anchor")) return true;
        }
        if (record != null && record.getServiceUuids() != null) {
            for (ParcelUuid uuid : record.getServiceUuids()) {
                if (SERVICE.equals(uuid.getUuid())) return true;
            }
        }
        return false;
    }

    private void emitPeer(String remoteId, String name, int rssi) {
        Map<String, Object> event = new HashMap<>();
        event.put("type", "peer");
        event.put("remoteId", remoteId);
        event.put("name", name == null ? "" : name);
        event.put("rssi", rssi);
        event.put("transport", "ble");
        listener.emit(event);
    }

    private void emitAdapter(boolean on) {
        Map<String, Object> event = new HashMap<>();
        event.put("type", "adapter");
        event.put("bleOn", on);
        event.put("wifiOn", false);
        listener.emit(event);
    }

    private void log(String message) {
        Log.i(TAG, message);
        Map<String, Object> event = new HashMap<>();
        event.put("type", "log");
        event.put("message", message);
        listener.emit(event);
    }

    private boolean hasPermission(String permission) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true;
        return ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED;
    }

    private void registerAdapterReceiver() {
        try {
            context.unregisterReceiver(adapterReceiver);
        } catch (Exception ignored) {
        }
        IntentFilter filter = new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(adapterReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            context.registerReceiver(adapterReceiver, filter);
        }
    }

    private byte[] slice(byte[] data, int offset) {
        if (data == null) return new byte[0];
        if (offset >= data.length) return new byte[0];
        if (offset <= 0) return data;
        return Arrays.copyOfRange(data, offset, data.length);
    }

    private final BroadcastReceiver adapterReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (!BluetoothAdapter.ACTION_STATE_CHANGED.equals(intent.getAction())) return;
            int state = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR);
            boolean on = state == BluetoothAdapter.STATE_ON;
            emitAdapter(on);
            if (!on) {
                gattReady = false;
                advertising = false;
            }
        }
    };

    private final BluetoothGattServerCallback serverCallback = new BluetoothGattServerCallback() {
        @Override
        public void onServiceAdded(int status, BluetoothGattService service) {
            if (status == BluetoothGatt.GATT_SUCCESS) {
                gattReady = true;
                log("GATT server ready");
                Map<String, Object> event = new HashMap<>();
                event.put("type", "status");
                event.put("gattReady", true);
                event.put("message", "GATT server ready");
                listener.emit(event);
                startAdvertising();
                startScan();
                completeStart(null, null);
            } else {
                completeStart("gatt", "Service addition failed status=" + status);
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onCharacteristicReadRequest(BluetoothDevice device, int requestId, int offset,
                                                BluetoothGattCharacteristic characteristic) {
            byte[] body = IDENTITY.equals(characteristic.getUuid()) ? identityBytes : indexBytes;
            if (gattServer != null) {
                gattServer.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, slice(body, offset));
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onCharacteristicWriteRequest(BluetoothDevice device, int requestId,
                                                 BluetoothGattCharacteristic characteristic,
                                                 boolean preparedWrite, boolean responseNeeded,
                                                 int offset, byte[] value) {
            String address = device.getAddress();
            if (preparedWrite) {
                try {
                    ByteArrayOutputStream buffer = preparedWrites.get(address);
                    if (buffer == null) {
                        buffer = new ByteArrayOutputStream();
                        preparedWrites.put(address, buffer);
                    }
                    if (value != null) buffer.write(value);
                } catch (Exception ignored) {
                }
                if (responseNeeded && gattServer != null) {
                    gattServer.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value);
                }
                return;
            }
            if (responseNeeded && gattServer != null) {
                gattServer.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value);
            }
            if (DATA.equals(characteristic.getUuid()) && value != null && value.length > 0) {
                ingestInbound(address, value);
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onExecuteWrite(BluetoothDevice device, int requestId, boolean execute) {
            String address = device.getAddress();
            ByteArrayOutputStream buffer = preparedWrites.remove(address);
            if (gattServer != null) {
                gattServer.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null);
            }
            if (execute && buffer != null && buffer.size() > 0) {
                ingestInbound(address, buffer.toByteArray());
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onDescriptorWriteRequest(BluetoothDevice device, int requestId,
                                             BluetoothGattDescriptor descriptor,
                                             boolean preparedWrite, boolean responseNeeded,
                                             int offset, byte[] value) {
            if (responseNeeded && gattServer != null) {
                gattServer.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value);
            }
            if (CCCD.equals(descriptor.getUuid()) && value != null && value.length >= 2
                    && value[0] == BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE[0]
                    && value[1] == BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE[1]) {
                Map<String, Object> event = new HashMap<>();
                event.put("type", "subscribed");
                event.put("remoteId", device.getAddress());
                listener.emit(event);
            }
        }
    };

    private final AdvertiseCallback advertiseCallback = new AdvertiseCallback() {
        @Override
        public void onStartSuccess(AdvertiseSettings settingsInEffect) {
            advertising = true;
            log("BLE advertising started");
            Map<String, Object> event = new HashMap<>();
            event.put("type", "status");
            event.put("advertising", true);
            event.put("message", "advertising=true");
            listener.emit(event);
        }

        @Override
        public void onStartFailure(int errorCode) {
            advertising = false;
            log("BLE advertising failed code=" + errorCode);
        }
    };

    private final ScanCallback scanCallback = new ScanCallback() {
        @Override
        public void onScanResult(int callbackType, ScanResult result) {
            if (!isAnchorPoint(result)) return;
            String name = "";
            ScanRecord record = result.getScanRecord();
            if (record != null && record.getDeviceName() != null) {
                name = record.getDeviceName();
            } else {
                try {
                    String deviceName = result.getDevice().getName();
                    if (deviceName != null) name = deviceName;
                } catch (SecurityException ignored) {
                }
            }
            emitPeer(result.getDevice().getAddress(), name, result.getRssi());
        }

        @Override
        public void onBatchScanResults(List<ScanResult> results) {
            for (ScanResult result : results) onScanResult(0, result);
        }

        @Override
        public void onScanFailed(int errorCode) {
            scanning = false;
            log("BLE scan failed code=" + errorCode);
        }
    };

    private final BluetoothGattCallback clientCallback = new BluetoothGattCallback() {
        @Override
        @SuppressLint("MissingPermission")
        public void onConnectionStateChange(BluetoothGatt gatt, int status, int newState) {
            String address = gatt.getDevice().getAddress();
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                // Discover immediately. Waiting on requestMtu() used to hang
                // against iOS peripherals that never deliver onMtuChanged.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    gatt.requestMtu(517);
                }
                gatt.discoverServices();
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                clients.remove(address);
                mtus.remove(address);
                gatt.close();
                if (running) startScan();
                Pending op = pending;
                if (op != null && address.equals(op.address)) {
                    completePending("disconnect", "Peer disconnected status=" + status);
                }
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onMtuChanged(BluetoothGatt gatt, int mtu, int status) {
            mtus.put(gatt.getDevice().getAddress(), mtu);
            log("BLE MTU " + gatt.getDevice().getAddress() + " -> " + mtu);
            if (gatt.getService(SERVICE) == null) {
                gatt.discoverServices();
            }
        }

        @Override
        public void onServicesDiscovered(BluetoothGatt gatt, int status) {
            Pending op = pending;
            if (op != null && "connect".equals(op.kind)
                    && gatt.getDevice().getAddress().equals(op.address)) {
                if (status == BluetoothGatt.GATT_SUCCESS) {
                    succeedPending(null);
                } else {
                    completePending("discover", "Service discovery failed status=" + status);
                }
            }
        }

        @Override
        public void onCharacteristicRead(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic, int status) {
            onCharacteristicRead(gatt, characteristic, characteristic.getValue(), status);
        }

        @Override
        public void onCharacteristicRead(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic,
                                         byte[] value, int status) {
            Pending op = pending;
            if (op == null) return;
            if (status != BluetoothGatt.GATT_SUCCESS) {
                completePending("read", "Read failed status=" + status);
                return;
            }
            String body = value == null ? "" : new String(value, StandardCharsets.UTF_8);
            if ("readIdentity".equals(op.kind)) {
                succeedPending(parseObject(body));
            } else if ("readIndex".equals(op.kind)) {
                succeedPending(parseStringList(body));
            }
        }

        @Override
        @SuppressLint("MissingPermission")
        public void onCharacteristicWrite(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic, int status) {
            Pending op = pending;
            if (status != BluetoothGatt.GATT_SUCCESS) {
                completePending("write", "Write failed status=" + status);
                return;
            }
            if (op != null && op.frames != null && op.frameIndex < op.frames.size() - 1) {
                op.frameIndex++;
                main.removeCallbacks(timeoutRunnable);
                main.postDelayed(timeoutRunnable, 8000);
                final byte[] next = op.frames.get(op.frameIndex);
                final BluetoothGattCharacteristic target = op.characteristic;
                main.post(() -> {
                    if (!startWrite(gatt, target, next)) {
                        completePending("write", "writeCharacteristic returned false");
                    }
                });
                return;
            }
            succeedPending(null);
        }

        @Override
        public void onCharacteristicChanged(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic) {
            onCharacteristicChanged(gatt, characteristic, characteristic.getValue());
        }

        @Override
        public void onCharacteristicChanged(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic,
                                            byte[] value) {
            if (DATA.equals(characteristic.getUuid())) {
                ingestInbound(gatt.getDevice().getAddress(), value);
            }
        }
    };

    @SuppressWarnings("unchecked")
    private static Map<String, Object> parseObject(String body) {
        try {
            org.json.JSONObject json = new org.json.JSONObject(body);
            Map<String, Object> map = new HashMap<>();
            map.put("id", json.optString("id", ""));
            map.put("name", json.optString("name", ""));
            if (json.has("key")) map.put("key", json.optString("key"));
            return map;
        } catch (Exception e) {
            return null;
        }
    }

    private static java.util.ArrayList<String> parseStringList(String body) {
        java.util.ArrayList<String> ids = new java.util.ArrayList<>();
        try {
            org.json.JSONArray array = new org.json.JSONArray(body);
            for (int i = 0; i < array.length(); i++) {
                ids.add(array.getString(i));
            }
        } catch (Exception ignored) {
        }
        return ids;
    }

    private static final class Pending {
        final String kind;
        final String address;
        final Result result;
        List<byte[]> frames;
        int frameIndex;
        BluetoothGatt gatt;
        BluetoothGattCharacteristic characteristic;

        private Pending(String kind, String address, Result result) {
            this.kind = kind;
            this.address = address;
            this.result = result;
        }

        static Pending connect(String address, Result result) {
            return new Pending("connect", address, result);
        }

        static Pending write(String address, Result result, List<byte[]> frames,
                             BluetoothGatt gatt, BluetoothGattCharacteristic characteristic) {
            Pending pending = new Pending("write", address, result);
            pending.frames = frames;
            pending.frameIndex = 0;
            pending.gatt = gatt;
            pending.characteristic = characteristic;
            return pending;
        }

        static Pending readIdentity(String address, Result result) {
            return new Pending("readIdentity", address, result);
        }

        static Pending readIndex(String address, Result result) {
            return new Pending("readIndex", address, result);
        }
    }
}

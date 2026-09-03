import Flutter
import UIKit

/// Registers the native BLE + Bonjour radio with the Flutter engine.
final class MeshRadioPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    static let methods = "com.rohanmorris.anchorpoint/mesh_radio"
    static let events = "com.rohanmorris.anchorpoint/mesh_radio_events"

    private var sink: FlutterEventSink?
    private var ble: BleRadio?
    private var wifi: WifiRadio?
    private var bleEnabled = false
    private var wifiEnabled = false

    static func register(with registrar: FlutterPluginRegistrar) {
        let instance = MeshRadioPlugin()
        let channel = FlutterMethodChannel(name: methods, binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: channel)
        let events = FlutterEventChannel(name: events, binaryMessenger: registrar.messenger())
        events.setStreamHandler(instance)
        instance.ble = BleRadio { event in
            DispatchQueue.main.async { instance.sink?(event) }
        }
        instance.wifi = WifiRadio { event in
            DispatchQueue.main.async { instance.sink?(event) }
        }
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let remoteId = args["remoteId"] as? String
        let wifiPeer = remoteId?.hasPrefix("wifi:") == true
        let reply: BleRadio.Reply = { value, error in
            if let error {
                result(error)
            } else {
                result(value)
            }
        }

        switch call.method {
        case "start":
            bleEnabled = args["bleEnabled"] as? Bool ?? true
            wifiEnabled = args["wifiEnabled"] as? Bool ?? false
            let deviceId = args["deviceId"] as? String ?? ""
            let displayName = args["displayName"] as? String ?? ""
            let identityJson = args["identityJson"] as? String ?? "{}"
            let indexJson = args["broadcastIndexJson"] as? String ?? "[]"
            let txPower = args["txPower"] as? Double ?? 0.7

            if bleEnabled {
                ble?.start(
                    deviceId: deviceId,
                    displayName: displayName,
                    identityJson: identityJson,
                    indexJson: indexJson,
                    txPower: txPower
                ) { value, error in
                    if self.wifiEnabled {
                        self.wifi?.start(deviceId: deviceId, identityJson: identityJson) { wifiValue, wifiError in
                            if let error {
                                result(error)
                            } else if var map = value as? [String: Any] {
                                map["wifiOn"] = wifiError == nil
                                result(map)
                            } else {
                                result(value)
                            }
                            _ = wifiValue
                        }
                    } else if let error {
                        result(error)
                    } else {
                        result(value)
                    }
                }
            } else if wifiEnabled {
                wifi?.start(deviceId: deviceId, identityJson: identityJson, reply: reply)
            } else {
                result(FlutterError(code: "disabled", message: "BLE and Wi-Fi are both disabled", details: nil))
            }

        case "stop":
            ble?.stop()
            wifi?.stop()
            bleEnabled = false
            wifiEnabled = false
            result(nil)

        case "setIdentity":
            ble?.setIdentity(
                displayName: args["displayName"] as? String ?? "",
                identityJson: args["identityJson"] as? String ?? "{}"
            )
            wifi?.setIdentity(identityJson: args["identityJson"] as? String ?? "{}")
            result(nil)

        case "setBroadcastIndex":
            ble?.setBroadcastIndex(json: args["json"] as? String ?? "[]")
            result(nil)

        case "setAdvertising":
            ble?.setAdvertisingEnabled(enabled: args["enabled"] as? Bool ?? false)
            result(nil)

        case "startScan":
            if bleEnabled { ble?.startScan() }
            result(nil)

        case "stopScan":
            ble?.stopScan()
            result(nil)

        case "connect":
            guard let remoteId else {
                result(FlutterError(code: "remoteId", message: "Missing remoteId", details: nil))
                return
            }
            if wifiPeer {
                wifi?.connect(remoteId: remoteId, reply: reply)
            } else {
                ble?.connect(remoteId: remoteId, reply: reply)
            }

        case "disconnect":
            guard let remoteId else {
                result(nil)
                return
            }
            if wifiPeer {
                wifi?.disconnect(remoteId: remoteId, reply: reply)
            } else {
                ble?.disconnect(remoteId: remoteId, reply: reply)
            }

        case "readIdentity":
            guard let remoteId else {
                result(nil)
                return
            }
            if wifiPeer {
                wifi?.readIdentity(remoteId: remoteId, reply: reply)
            } else {
                ble?.readIdentity(remoteId: remoteId, reply: reply)
            }

        case "readBroadcastIndex":
            guard let remoteId else {
                result([String]())
                return
            }
            if wifiPeer {
                wifi?.readBroadcastIndex(remoteId: remoteId, reply: reply)
            } else {
                ble?.readBroadcastIndex(remoteId: remoteId, reply: reply)
            }

        case "writePacket":
            guard let remoteId else {
                result(FlutterError(code: "remoteId", message: "Missing remoteId", details: nil))
                return
            }
            let payload: Data
            if let typed = args["payload"] as? FlutterStandardTypedData {
                payload = typed.data
            } else if let bytes = args["payload"] as? [UInt8] {
                payload = Data(bytes)
            } else {
                result(FlutterError(code: "payload", message: "Missing payload", details: nil))
                return
            }
            if wifiPeer {
                wifi?.writePacket(remoteId: remoteId, payload: payload, reply: reply)
            } else {
                ble?.writePacket(remoteId: remoteId, payload: payload, reply: reply)
            }

        case "getState":
            var state = ble?.snapshot() ?? [:]
            state["wifiOn"] = wifi?.isOn() ?? false
            result(state)

        default:
            result(FlutterMethodNotImplemented)
        }
    }
}

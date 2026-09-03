import CoreBluetooth
import Foundation
import Flutter

/// Dual-role CoreBluetooth radio. Service addition waits until the peripheral
/// manager is `.poweredOn`, which is what the old plugin timed out on.
final class BleRadio: NSObject {
    static let serviceUuid = CBUUID(string: "56d95393-277d-411a-85b9-9749176378e0")
    static let dataUuid = CBUUID(string: "f78ebb0e-110a-4712-9721-e0c210d7a04a")
    static let identityUuid = CBUUID(string: "9c1a2f60-3d5b-4e77-9c2a-6f8b1d4e7a35")
    static let frameMagic: UInt8 = 0xA1
    static let frameVersion: UInt8 = 1
    static let frameHeader = 6
    static let maxAttPayload = 182

    typealias EventSink = ([String: Any]) -> Void
    typealias Reply = (Any?, FlutterError?) -> Void

    private let queue = DispatchQueue(label: "com.rohanmorris.anchorpoint.ble")
    private let emit: EventSink

    private var peripheralManager: CBPeripheralManager?
    private var centralManager: CBCentralManager?
    private var meshService: CBMutableService?
    private var identityCharacteristic: CBMutableCharacteristic?
    private var dataCharacteristic: CBMutableCharacteristic?

    private var running = false
    private var gattReady = false
    private var advertising = false
    private var advertisingWanted = true
    private var scanning = false
    private var deviceId = ""
    private var displayName = ""
    private var identityData = Data("{}".utf8)
    private var indexData = Data("[]".utf8)
    private var txPower: Double = 0.7

    private var startReply: Reply?
    private var peripheralReady = false
    private var centralReady = false

    private var knownPeripherals: [String: CBPeripheral] = [:]
    private var connections: [String: CBPeripheral] = [:]
    private var pending: Pending?
    private var reassembly: [String: Reassembly] = [:]

    init(emit: @escaping EventSink) {
        self.emit = emit
        super.init()
    }

    func start(deviceId: String, displayName: String, identityJson: String,
               indexJson: String, txPower: Double, reply: @escaping Reply) {
        queue.async {
            self.deviceId = deviceId
            self.displayName = displayName
            self.identityData = Data((identityJson.isEmpty ? "{}" : identityJson).utf8)
            self.indexData = Data((indexJson.isEmpty ? "[]" : indexJson).utf8)
            self.txPower = txPower
            self.startReply = reply
            self.running = true
            self.peripheralReady = false
            self.centralReady = false
            self.gattReady = false

            self.peripheralManager = CBPeripheralManager(delegate: self, queue: self.queue, options: [
                CBPeripheralManagerOptionShowPowerAlertKey: true
            ])
            self.centralManager = CBCentralManager(delegate: self, queue: self.queue, options: [
                CBCentralManagerOptionShowPowerAlertKey: true
            ])
            self.queue.asyncAfter(deadline: .now() + 15) {
                if self.startReply != nil && !self.gattReady {
                    self.completeStart(error: FlutterError(
                        code: "timeout",
                        message: "GATT setup timed out waiting for Bluetooth power-on",
                        details: nil
                    ))
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.running = false
            self.gattReady = false
            self.advertising = false
            self.scanning = false
            self.startReply = nil
            self.failPending(code: "stopped", message: "Radio stopped")
            self.centralManager?.stopScan()
            self.peripheralManager?.stopAdvertising()
            self.peripheralManager?.removeAllServices()
            for peripheral in self.connections.values {
                self.centralManager?.cancelPeripheralConnection(peripheral)
            }
            self.connections.removeAll()
            self.knownPeripherals.removeAll()
            self.reassembly.removeAll()
            self.peripheralManager = nil
            self.centralManager = nil
        }
    }

    func setIdentity(displayName: String, identityJson: String) {
        queue.async {
            self.displayName = displayName
            self.identityData = Data((identityJson.isEmpty ? "{}" : identityJson).utf8)
            if self.running && self.gattReady {
                self.startAdvertising()
            }
        }
    }

    func setBroadcastIndex(json: String) {
        queue.async {
            self.indexData = Data((json.isEmpty ? "[]" : json).utf8)
        }
    }

    /// Volunteer switch: scan continues while advertising can be hidden.
    func setAdvertisingEnabled(enabled: Bool) {
        queue.async {
            self.advertisingWanted = enabled
            guard self.running, self.gattReady else { return }
            if enabled {
                self.startAdvertising()
            } else {
                self.peripheralManager?.stopAdvertising()
                self.advertising = false
            }
        }
    }

    func startScan() {
        queue.async {
            guard self.running, let central = self.centralManager, central.state == .poweredOn else { return }
            central.stopScan()
            // Unfiltered: iOS often omits the 128-bit service UUID from the advert.
            central.scanForPeripherals(withServices: nil, options: [
                CBCentralManagerScanOptionAllowDuplicatesKey: true
            ])
            self.scanning = true
            self.log("BLE scan started")
        }
    }

    func stopScan() {
        queue.async {
            self.centralManager?.stopScan()
            self.scanning = false
        }
    }

    func connect(remoteId: String, reply: @escaping Reply) {
        queue.async {
            if self.connections[remoteId] != nil {
                reply(nil, nil)
                return
            }
            guard let peripheral = self.knownPeripherals[remoteId] else {
                reply(nil, FlutterError(code: "unknown", message: "Peer \(remoteId) has not been scanned", details: nil))
                return
            }
            guard self.pending == nil else {
                reply(nil, FlutterError(code: "busy", message: "Another BLE operation is in flight", details: nil))
                return
            }
            self.pending = Pending(kind: .connect, remoteId: remoteId, reply: reply)
            self.centralManager?.connect(peripheral, options: nil)
            self.queue.asyncAfter(deadline: .now() + 12) { self.timeoutPending(remoteId: remoteId) }
        }
    }

    func disconnect(remoteId: String, reply: @escaping Reply) {
        queue.async {
            if let peripheral = self.connections.removeValue(forKey: remoteId) {
                self.centralManager?.cancelPeripheralConnection(peripheral)
            }
            reply(nil, nil)
        }
    }

    func readIdentity(remoteId: String, reply: @escaping Reply) {
        read(remoteId: remoteId, uuid: BleRadio.identityUuid, kind: .readIdentity, reply: reply)
    }

    func readBroadcastIndex(remoteId: String, reply: @escaping Reply) {
        read(remoteId: remoteId, uuid: BleRadio.dataUuid, kind: .readIndex, reply: reply)
    }

    func writePacket(remoteId: String, payload: Data, reply: @escaping Reply) {
        queue.async {
            guard let peripheral = self.connections[remoteId],
                  let characteristic = self.characteristic(on: peripheral, uuid: BleRadio.dataUuid) else {
                reply(nil, FlutterError(code: "disconnected", message: "Not connected to \(remoteId)", details: nil))
                return
            }
            guard self.pending == nil else {
                reply(nil, FlutterError(code: "busy", message: "Another BLE operation is in flight", details: nil))
                return
            }
            let maxAtt = min(peripheral.maximumWriteValueLength(for: .withResponse), BleRadio.maxAttPayload)
            let frames = Self.framePayload(payload, maxAtt: max(20, maxAtt))
            self.pending = Pending(kind: .write, remoteId: remoteId, reply: reply, frames: frames, frameIndex: 0)
            self.log("BLE write \(payload.count) bytes in \(frames.count) frame(s) maxAtt=\(maxAtt)")
            peripheral.writeValue(frames[0], for: characteristic, type: .withResponse)
            self.queue.asyncAfter(deadline: .now() + 8 + 4 * Double(max(0, frames.count - 1))) {
                self.timeoutPending(remoteId: remoteId)
            }
        }
    }

    func snapshot() -> [String: Any] {
        [
            "bleOn": centralManager?.state == .poweredOn || peripheralManager?.state == .poweredOn,
            "advertising": advertising,
            "scanning": scanning,
            "gattReady": gattReady
        ]
    }

    private func read(remoteId: String, uuid: CBUUID, kind: Pending.Kind, reply: @escaping Reply) {
        queue.async {
            guard let peripheral = self.connections[remoteId],
                  let characteristic = self.characteristic(on: peripheral, uuid: uuid) else {
                if kind == .readIdentity {
                    reply(nil, nil)
                } else {
                    reply([String](), nil)
                }
                return
            }
            guard self.pending == nil else {
                reply(nil, FlutterError(code: "busy", message: "Another BLE operation is in flight", details: nil))
                return
            }
            self.pending = Pending(kind: kind, remoteId: remoteId, reply: reply)
            peripheral.readValue(for: characteristic)
            self.queue.asyncAfter(deadline: .now() + 8) { self.timeoutPending(remoteId: remoteId) }
        }
    }

    private func characteristic(on peripheral: CBPeripheral, uuid: CBUUID) -> CBCharacteristic? {
        peripheral.services?
            .first(where: { $0.uuid == BleRadio.serviceUuid })?
            .characteristics?
            .first(where: { $0.uuid == uuid })
    }

    private func ingestInbound(remoteId: String, payload: Data) {
        guard let complete = unwrap(remoteId: remoteId, payload: payload) else { return }
        emit([
            "type": "inbound",
            "remoteId": remoteId,
            "payload": FlutterStandardTypedData(bytes: complete)
        ])
    }

    private func unwrap(remoteId: String, payload: Data) -> Data? {
        let bytes = [UInt8](payload)
        if bytes.count < BleRadio.frameHeader
            || bytes[0] != BleRadio.frameMagic
            || bytes[1] != BleRadio.frameVersion {
            reassembly.removeValue(forKey: remoteId)
            return payload
        }
        let total = (Int(bytes[2]) << 8) | Int(bytes[3])
        let offset = (Int(bytes[4]) << 8) | Int(bytes[5])
        guard total > 0, total <= 64 * 1024, offset >= 0, offset <= total else {
            reassembly.removeValue(forKey: remoteId)
            return nil
        }
        var slot = reassembly[remoteId]
        if offset == 0 || slot == nil || slot?.buf.count != total {
            slot = Reassembly(total: total)
            reassembly[remoteId] = slot
        }
        guard var buffer = slot else { return nil }
        let chunk = payload.subdata(in: BleRadio.frameHeader..<payload.count)
        let n = min(chunk.count, total - offset)
        guard n > 0 else { return nil }
        buffer.buf.replaceSubrange(offset..<(offset + n), with: chunk.prefix(n))
        reassembly[remoteId] = buffer
        if offset + n >= total {
            reassembly.removeValue(forKey: remoteId)
            return Data(buffer.buf)
        }
        return nil
    }

    private static func framePayload(_ payload: Data, maxAtt: Int) -> [Data] {
        if payload.count <= maxAtt { return [payload] }
        let body = max(8, maxAtt - frameHeader)
        var frames: [Data] = []
        var offset = 0
        while offset < payload.count {
            let n = min(body, payload.count - offset)
            var frame = Data(count: frameHeader + n)
            frame[0] = frameMagic
            frame[1] = frameVersion
            frame[2] = UInt8((payload.count >> 8) & 0xff)
            frame[3] = UInt8(payload.count & 0xff)
            frame[4] = UInt8((offset >> 8) & 0xff)
            frame[5] = UInt8(offset & 0xff)
            frame.replaceSubrange(
                frameHeader..<(frameHeader + n),
                with: payload.subdata(in: offset..<(offset + n))
            )
            frames.append(frame)
            offset += n
        }
        return frames
    }

    private func maybeFinishBoot() {
        guard running, peripheralReady, !gattReady else { return }
        addMeshService()
    }

    private func addMeshService() {
        guard let peripheral = peripheralManager, peripheral.state == .poweredOn else { return }
        peripheral.removeAllServices()

        identityCharacteristic = CBMutableCharacteristic(
            type: BleRadio.identityUuid,
            properties: [.read],
            value: nil,
            permissions: [.readable]
        )
        dataCharacteristic = CBMutableCharacteristic(
            type: BleRadio.dataUuid,
            properties: [.read, .write, .writeWithoutResponse, .notify],
            value: nil,
            permissions: [.readable, .writeable]
        )
        let service = CBMutableService(type: BleRadio.serviceUuid, primary: true)
        service.characteristics = [dataCharacteristic, identityCharacteristic].compactMap { $0 }
        meshService = service
        peripheral.add(service)
    }

    private func startAdvertising() {
        guard advertisingWanted else { return }
        guard let peripheral = peripheralManager, peripheral.state == .poweredOn else { return }
        peripheral.stopAdvertising()
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [BleRadio.serviceUuid],
            CBAdvertisementDataLocalNameKey: "AP-\(deviceId)"
        ])
    }

    private func completeStart(error: FlutterError?) {
        let reply = startReply
        startReply = nil
        DispatchQueue.main.async {
            if let error {
                reply?(nil, error)
            } else {
                reply?(self.snapshot(), nil)
            }
        }
    }

    private func succeedPending(_ value: Any?) {
        guard let op = pending else { return }
        pending = nil
        DispatchQueue.main.async { op.reply(value, nil) }
    }

    private func failPending(code: String, message: String) {
        guard let op = pending else { return }
        pending = nil
        if op.kind == .connect {
            if let peripheral = connections.removeValue(forKey: op.remoteId)
                ?? knownPeripherals[op.remoteId] {
                centralManager?.cancelPeripheralConnection(peripheral)
            }
        }
        DispatchQueue.main.async {
            op.reply(nil, FlutterError(code: code, message: message, details: nil))
        }
    }

    private func timeoutPending(remoteId: String) {
        guard let op = pending, op.remoteId == remoteId else { return }
        failPending(code: "timeout", message: "BLE operation timed out")
    }

    private func emitPeer(id: String, name: String, rssi: Int) {
        emit([
            "type": "peer",
            "remoteId": id,
            "name": name,
            "rssi": rssi,
            "transport": "ble"
        ])
    }

    private func log(_ message: String) {
        NSLog("AnchorPointBle: %@", message)
        emit(["type": "log", "message": message])
    }

    private func isAnchorPoint(advertisement: [String: Any], name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("ap-") || lower.contains("anchor") { return true }
        if let uuids = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            return uuids.contains(BleRadio.serviceUuid)
        }
        return false
    }

    private struct Reassembly {
        var buf: [UInt8]
        init(total: Int) { buf = Array(repeating: 0, count: total) }
    }

    private struct Pending {
        enum Kind { case connect, write, readIdentity, readIndex }
        let kind: Kind
        let remoteId: String
        let reply: Reply
        var frames: [Data] = []
        var frameIndex: Int = 0
    }
}

extension BleRadio: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let on = peripheral.state == .poweredOn
        emit(["type": "adapter", "bleOn": on, "wifiOn": false])
        guard running else { return }
        if on {
            peripheralReady = true
            maybeFinishBoot()
        } else if peripheral.state == .unauthorized {
            completeStart(error: FlutterError(code: "permission", message: "Bluetooth permission denied", details: nil))
        } else if peripheral.state == .poweredOff {
            gattReady = false
            advertising = false
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            completeStart(error: FlutterError(code: "gatt", message: error.localizedDescription, details: nil))
            return
        }
        gattReady = true
        log("GATT server ready")
        emit(["type": "status", "gattReady": true, "message": "GATT server ready"])
        startAdvertising()
        startScan()
        completeStart(error: nil)
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        advertising = error == nil
        if let error {
            log("advertising failed: \(error.localizedDescription)")
        } else {
            log("advertising=true")
            emit(["type": "status", "advertising": true, "message": "advertising=true"])
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        let body: Data
        if request.characteristic.uuid == BleRadio.identityUuid {
            body = identityData
        } else if request.characteristic.uuid == BleRadio.dataUuid {
            body = indexData
        } else {
            peripheral.respond(to: request, withResult: .attributeNotFound)
            return
        }
        if request.offset >= body.count {
            request.value = Data()
        } else {
            request.value = body.subdata(in: request.offset..<body.count)
        }
        peripheral.respond(to: request, withResult: .success)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for request in requests {
            if request.characteristic.uuid == BleRadio.dataUuid, let value = request.value, !value.isEmpty {
                ingestInbound(remoteId: request.central.identifier.uuidString, payload: value)
            }
            peripheral.respond(to: request, withResult: .success)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didSubscribeTo characteristic: CBCharacteristic) {
        emit(["type": "subscribed", "remoteId": central.identifier.uuidString])
    }
}

extension BleRadio: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let on = central.state == .poweredOn
        emit(["type": "adapter", "bleOn": on, "wifiOn": false])
        guard running else { return }
        if on {
            centralReady = true
            if self.running { self.startScan() }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? ""
        guard isAnchorPoint(advertisement: advertisementData, name: name) else { return }
        let id = peripheral.identifier.uuidString
        knownPeripherals[id] = peripheral
        emitPeer(id: id, name: name, rssi: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let id = peripheral.identifier.uuidString
        connections[id] = peripheral
        peripheral.delegate = self
        peripheral.discoverServices([BleRadio.serviceUuid])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        failPending(code: "connect", message: error?.localizedDescription ?? "connect failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connections.removeValue(forKey: peripheral.identifier.uuidString)
        if running { startScan() }
        if pending?.remoteId == peripheral.identifier.uuidString {
            failPending(code: "disconnect", message: error?.localizedDescription ?? "Peer disconnected")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            failPending(code: "discover", message: error.localizedDescription)
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == BleRadio.serviceUuid }) else {
            failPending(code: "discover", message: "Peer exposes no mesh service")
            return
        }
        peripheral.discoverCharacteristics([BleRadio.dataUuid, BleRadio.identityUuid], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            failPending(code: "discover", message: error.localizedDescription)
            return
        }
        if let data = service.characteristics?.first(where: { $0.uuid == BleRadio.dataUuid }),
           data.properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: data)
        }
        if pending?.kind == .connect {
            succeedPending(nil)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            if pending != nil {
                failPending(code: "read", message: error.localizedDescription)
            }
            return
        }
        let value = characteristic.value ?? Data()
        if characteristic.uuid == BleRadio.identityUuid, pending?.kind == .readIdentity {
            let body = String(data: value, encoding: .utf8) ?? ""
            succeedPending(Self.parseObject(body))
            return
        }
        if characteristic.uuid == BleRadio.dataUuid, pending?.kind == .readIndex {
            let body = String(data: value, encoding: .utf8) ?? ""
            succeedPending(Self.parseStringList(body))
            return
        }
        if characteristic.uuid == BleRadio.dataUuid, !value.isEmpty {
            ingestInbound(remoteId: peripheral.identifier.uuidString, payload: value)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            failPending(code: "write", message: error.localizedDescription)
            return
        }
        guard var op = pending, op.kind == .write else {
            succeedPending(nil)
            return
        }
        if op.frameIndex < op.frames.count - 1 {
            op.frameIndex += 1
            pending = op
            peripheral.writeValue(op.frames[op.frameIndex], for: characteristic, type: .withResponse)
            return
        }
        succeedPending(nil)
    }

    private static func parseObject(_ body: String) -> [String: Any]? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var map: [String: Any] = [
            "id": json["id"] as? String ?? "",
            "name": json["name"] as? String ?? ""
        ]
        if let key = json["key"] as? String {
            map["key"] = key
        }
        return map
    }

    private static func parseStringList(_ body: String) -> [String] {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return json.compactMap { $0 as? String }
    }
}

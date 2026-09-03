import Foundation
import Flutter
import Network

/// Bonjour / Network.framework transport. Works when peers share a LAN or a
/// personal hotspot. iOS has no Wi-Fi Direct API compatible with Android P2P.
final class WifiRadio {
    static let serviceType = "_anchorpoint._tcp"

    typealias EventSink = ([String: Any]) -> Void
    typealias Reply = (Any?, FlutterError?) -> Void

    private let emit: EventSink
    private let queue = DispatchQueue(label: "com.rohanmorris.anchorpoint.wifi")

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [String: PeerConnection] = [:]
    private var hellos: [String: [String: Any]] = [:]
    private var identityJson = "{}"
    private var deviceId = ""
    private var running = false

    init(emit: @escaping EventSink) {
        self.emit = emit
    }

    func start(deviceId: String, identityJson: String, reply: @escaping Reply) {
        queue.async {
            self.deviceId = deviceId
            self.identityJson = identityJson.isEmpty ? "{}" : identityJson
            self.running = true
            self.startListener()
            self.startBrowser()
            DispatchQueue.main.async {
                reply(["wifiOn": true], nil)
            }
            self.log("Bonjour mesh listener started")
        }
    }

    func stop() {
        queue.async {
            self.running = false
            self.listener?.cancel()
            self.browser?.cancel()
            self.listener = nil
            self.browser = nil
            for connection in self.connections.values {
                connection.cancel()
            }
            self.connections.removeAll()
            self.hellos.removeAll()
        }
    }

    func setIdentity(identityJson: String) {
        queue.async {
            self.identityJson = identityJson.isEmpty ? "{}" : identityJson
        }
    }

    func connect(remoteId: String, reply: @escaping Reply) {
        queue.async {
            let id = Self.strip(remoteId)
            if let existing = self.connections[id], existing.isReady {
                DispatchQueue.main.async { reply(nil, nil) }
                return
            }
            DispatchQueue.main.async {
                reply(nil, FlutterError(
                    code: "unknown",
                    message: "Wi-Fi peer \(remoteId) has not been discovered yet",
                    details: nil
                ))
            }
        }
    }

    func disconnect(remoteId: String, reply: @escaping Reply) {
        queue.async {
            self.connections.removeValue(forKey: Self.strip(remoteId))?.cancel()
            DispatchQueue.main.async { reply(nil, nil) }
        }
    }

    func readIdentity(remoteId: String, reply: @escaping Reply) {
        queue.async {
            let hello = self.hellos[Self.strip(remoteId)]
            DispatchQueue.main.async { reply(hello, nil) }
        }
    }

    func readBroadcastIndex(remoteId: String, reply: @escaping Reply) {
        DispatchQueue.main.async { reply([String](), nil) }
    }

    func writePacket(remoteId: String, payload: Data, reply: @escaping Reply) {
        queue.async {
            guard let connection = self.connections[Self.strip(remoteId)], connection.isReady else {
                DispatchQueue.main.async {
                    reply(nil, FlutterError(code: "disconnected", message: "No Wi-Fi pipe to \(remoteId)", details: nil))
                }
                return
            }
            connection.send(payload) { error in
                DispatchQueue.main.async {
                    if let error {
                        reply(nil, FlutterError(code: "write", message: error.localizedDescription, details: nil))
                    } else {
                        reply(nil, nil)
                    }
                }
            }
        }
    }

    func isOn() -> Bool { running }

    private func startListener() {
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            listener = try NWListener(using: parameters)
            listener?.service = NWListener.Service(name: "AP-\(deviceId)", type: WifiRadio.serviceType)
            listener?.newConnectionHandler = { [weak self] connection in
                self?.attach(connection, idHint: nil)
            }
            listener?.start(queue: queue)
        } catch {
            log("Bonjour listener failed: \(error.localizedDescription)")
        }
    }

    private func startBrowser() {
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        browser = NWBrowser(for: .bonjour(type: WifiRadio.serviceType, domain: nil), using: parameters)
        browser?.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                if case let NWEndpoint.service(name: name, type: _, domain: _, interface: _) = result.endpoint {
                    if name == "AP-\(self.deviceId)" { continue }
                    self.emit([
                        "type": "peer",
                        "remoteId": "wifi:\(name)",
                        "name": name,
                        "rssi": -40,
                        "transport": "wifi"
                    ])
                    let connection = NWConnection(to: result.endpoint, using: .tcp)
                    self.attach(connection, idHint: name)
                }
            }
        }
        browser?.start(queue: queue)
    }

    private func attach(_ connection: NWConnection, idHint: String?) {
        let id = idHint ?? UUID().uuidString
        let peer = PeerConnection(id: id, connection: connection)
        connections[id] = peer
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state {
                peer.isReady = true
                peer.send(Data(self.identityJson.utf8)) { _ in }
                peer.receiveLoop { [weak self] frame in
                    self?.handleFrame(id: id, frame: frame)
                }
            }
        }
        connection.start(queue: queue)
    }

    private func handleFrame(id: String, frame: Data) {
        if hellos[id] == nil, let hello = Self.parseHello(frame) {
            hellos[id] = hello
            return
        }
        emit([
            "type": "inbound",
            "remoteId": "wifi:\(id)",
            "payload": FlutterStandardTypedData(bytes: frame)
        ])
    }

    private static func strip(_ remoteId: String) -> String {
        remoteId.hasPrefix("wifi:") ? String(remoteId.dropFirst(5)) : remoteId
    }

    private static func parseHello(_ body: Data) -> [String: Any]? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return nil
        }
        return [
            "id": json["id"] as? String ?? "",
            "name": json["name"] as? String ?? "",
            "key": json["key"] as? String as Any
        ]
    }

    private func log(_ message: String) {
        NSLog("AnchorPointWifi: %@", message)
        emit(["type": "log", "message": message])
    }
}

private final class PeerConnection {
    let id: String
    let connection: NWConnection
    var isReady = false

    init(id: String, connection: NWConnection) {
        self.id = id
        self.connection = connection
    }

    func send(_ payload: Data, completion: @escaping (Error?) -> Void) {
        var length = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(payload)
        connection.send(content: frame, completion: .contentProcessed { error in
            completion(error)
        })
    }

    func receiveLoop(onFrame: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, error in
            guard let self, error == nil, let header = data, header.count == 4 else { return }
            let length = Int(header.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            guard length > 0, length <= 65536 else { return }
            self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                if error == nil, let body, body.count == length {
                    onFrame(body)
                }
                self.receiveLoop(onFrame: onFrame)
            }
        }
    }

    func cancel() {
        connection.cancel()
    }
}

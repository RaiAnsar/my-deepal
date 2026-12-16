import CoreBluetooth
import DeepalKit
import Foundation

enum LinkError: Error, Equatable {
    case bluetoothOff, notAllowed, unsupported, notFound, disconnected, timeout, busy
}

/// The app's line to the OBD dongle. It carries only `OBDCommand`, which has no case that writes to the car.
@MainActor
protocol ELMLink: AnyObject {
    /// Finds the dongle and gets it ready. Returns at once when it already is.
    func open() async throws
    /// Sends one command and returns the dongle's whole answer.
    func send(_ command: OBDCommand) async throws -> String
    func close()
    /// Drops the remembered dongle, so the next `open` takes whichever one is nearby.
    func forget()
}

/// Keep discovery scoped to known dongles. The vLinker UART is shared with other
/// accessories, so also require the adapter's advertised iOS name for that service.
/// https://buildforpeople.dev/docs/opencarmind/hardware/adapters.html
@MainActor enum DongleBLE {
    static let standard = CBUUID(string: "FFF0")
    static let vLinker = CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2")
    static let serial = CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F")
    static let services = [standard, vLinker]

    static func accepts(_ advertised: [CBUUID], name: String?) -> Bool {
        advertised.contains(standard) ||
            (advertised.contains(vLinker) && name?.uppercased() == "VLINKER MC-IOS")
    }
}

/// An ELM327-compatible dongle over Bluetooth LE.
@MainActor
final class BLELink: NSObject, ELMLink {
    private let savedKey: String
    init(prefix: String = "") {
        savedKey = prefix + "obd.dongle"
        super.init()
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writer: CBCharacteristic?
    private var opening: CheckedContinuation<Void, any Error>?
    private var reply: CheckedContinuation<String, any Error>?
    private var buffer = Data()
    private var openTimer: Task<Void, Never>?
    private var replyTimer: Task<Void, Never>?

    func open() async throws {
        if writer != nil, peripheral?.state == .connected { return }
        guard opening == nil else { throw LinkError.busy }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            opening = continuation
            openTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.finishOpen(.failure(LinkError.notFound))
            }
            if let central {
                react(to: central.state)
            } else {
                // Creating the manager is what makes iOS ask for Bluetooth access the first time.
                central = CBCentralManager(delegate: self, queue: .main)
            }
        }
    }

    func send(_ command: OBDCommand) async throws -> String {
        guard let peripheral, let writer, peripheral.state == .connected else { throw LinkError.disconnected }
        guard reply == nil else { throw LinkError.busy }
        buffer.removeAll(keepingCapacity: true)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, any Error>) in
            reply = continuation
            let limit = command.timeoutSeconds
            replyTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(limit))
                guard !Task.isCancelled else { return }
                self?.finishReply(.failure(LinkError.timeout))
            }
            let type: CBCharacteristicWriteType = writer.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            peripheral.writeValue(Data((command.wire + "\r").utf8), for: writer, type: type)
        }
    }

    func close() {
        finishOpen(.failure(CancellationError()))
        finishReply(.failure(CancellationError()))
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        writer = nil
    }

    func forget() {
        close()
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    // MARK: Steps of opening

    private func react(to state: CBManagerState) {
        guard opening != nil else { return }
        switch state {
        case .poweredOn: search()
        case .poweredOff: finishOpen(.failure(LinkError.bluetoothOff))
        case .unauthorized: finishOpen(.failure(LinkError.notAllowed))
        case .unsupported: finishOpen(.failure(LinkError.unsupported))
        default: break // still starting up; the next state change continues
        }
    }

    private func search() {
        guard let central else { return }
        let saved = UserDefaults.standard.string(forKey: savedKey).flatMap(UUID.init(uuidString:))
        if let saved, let known = central.retrievePeripherals(withIdentifiers: [saved]).first {
            connect(known)
        } else {
            central.scanForPeripherals(withServices: DongleBLE.services)
        }
    }

    private func connect(_ found: CBPeripheral) {
        peripheral = found
        found.delegate = self
        central?.connect(found)
    }

    private func finishOpen(_ result: Result<Void, any Error>) {
        openTimer?.cancel()
        openTimer = nil
        guard let continuation = opening else { return }
        opening = nil
        if case .failure = result {
            central?.stopScan()
            if let peripheral { central?.cancelPeripheralConnection(peripheral) }
            peripheral = nil
            writer = nil
        }
        continuation.resume(with: result)
    }

    private func finishReply(_ result: Result<String, any Error>) {
        replyTimer?.cancel()
        replyTimer = nil
        guard let continuation = reply else { return }
        reply = nil
        continuation.resume(with: result)
    }
}

extension BLELink: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        react(to: central.state)
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard peripheral == nil, opening != nil else { return }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? found.name
        guard DongleBLE.accepts(services, name: name) else { return }
        central.stopScan()
        connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        guard connected === peripheral, opening != nil else { return }
        connected.discoverServices(DongleBLE.services)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: (any Error)?) {
        guard failed === peripheral else { return }
        finishOpen(.failure(LinkError.notFound))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: (any Error)?) {
        guard gone.identifier == peripheral?.identifier else { return }
        peripheral = nil
        writer = nil
        finishOpen(.failure(LinkError.disconnected))
        finishReply(.failure(LinkError.disconnected))
    }
}

extension BLELink: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard peripheral === self.peripheral, opening != nil else { return }
        let services = peripheral.services ?? []
        guard let found = services.first(where: { $0.uuid == DongleBLE.standard }) ??
                services.first(where: { $0.uuid == DongleBLE.vLinker }) else {
            finishOpen(.failure(LinkError.notFound))
            return
        }
        peripheral.discoverCharacteristics(found.uuid == DongleBLE.vLinker ? [DongleBLE.serial] : nil, for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard peripheral === self.peripheral, opening != nil else { return }
        let all = (service.characteristics ?? []).filter { service.uuid == DongleBLE.standard || $0.uuid == DongleBLE.serial }
        let reader = all.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        let canWrite: (CBCharacteristic) -> Bool = { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        writer = all.first { canWrite($0) && $0.uuid != reader?.uuid } ?? all.first(where: canWrite)
        guard let reader, writer != nil else {
            finishOpen(.failure(LinkError.notFound))
            return
        }
        peripheral.setNotifyValue(true, for: reader)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard peripheral === self.peripheral, opening != nil else { return }
        if error != nil || !characteristic.isNotifying {
            finishOpen(.failure(LinkError.notFound))
            return
        }
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: savedKey)
        finishOpen(.success(()))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard peripheral === self.peripheral, reply != nil, let value = characteristic.value else { return }
        buffer.append(value)
        // ">" is the dongle's prompt: the answer is complete.
        if buffer.contains(0x3E) { finishReply(.success(String(decoding: buffer, as: UTF8.self))) }
    }
}

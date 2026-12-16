// Read-only ELM327 helper for the OBD dongle, over Bluetooth LE (service FFF0).
//
// Sends only what is on the lists below: adapter (AT) commands that stay inside the
// dongle, OBD service 01 read requests, and the three services that read fault codes
// (03 stored, 07 pending, 0A permanent). Nothing that clears codes, runs tests or
// writes to the car can be sent through this file.
//
//   swiftc -O obd/elm.swift -o /tmp/elm
//   /tmp/elm --list                      # discover without connecting
//   ELM_DEVICE=<your-adapter-uuid> /tmp/elm ATZ ATE0 ATRV
//
// macOS pairs the dongle's classic side as /dev/cu.OBDII, but that channel refuses
// to open here (RFCOMM open fails), so this talks to the LE side instead.
import CoreBluetooth
import Foundation

let adapterCommands: Set<String> = [
    "ATZ", "ATI", "AT@1", "ATE0", "ATL0", "ATS0", "ATH0", "ATH1", "ATRV",
    "ATDP", "ATDPN", "ATSP6", "ATSP7", "ATAT1", "ATAT2", "ATIGN", "ATS1",
]
let codeReads: Set<String> = ["03", "07", "0A"]

func allowed(_ command: String) -> Bool {
    if adapterCommands.contains(command) || codeReads.contains(command) { return true }
    // Service 01 = current data, read only: one to six PIDs, then optionally how many
    // answers to wait for (one digit), which makes the dongle answer sooner.
    guard command.hasPrefix("01"), command.allSatisfy(\.isHexDigit) else { return false }
    let digits = command.count - 2
    return digits >= 2 && digits <= 13
}

final class Elm: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let selected = ProcessInfo.processInfo.environment["ELM_DEVICE"].flatMap(UUID.init(uuidString:))
    private let service = CBUUID(string: "FFF0")
    private let commands: [String]
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writer: CBCharacteristic?
    private var buffer = Data()
    private var index = 0
    private var deadline: Timer?
    private var sentAt = Date()

    init(commands: [String]) {
        self.commands = commands
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
        Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            if self?.commands == ["--LIST"] { exit(0) }
            if self?.writer == nil { self?.fail("The dongle did not show up over Bluetooth LE within 20 s.") }
        }
    }

    private func fail(_ message: String) -> Never {
        print(message)
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        exit(1)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: central.scanForPeripherals(withServices: [service])
        case .unauthorized: fail("This terminal is not allowed to use Bluetooth.")
        case .poweredOff: fail("Bluetooth is off.")
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if commands == ["--LIST"] {
            print(peripheral.identifier.uuidString, peripheral.name ?? "Unnamed", RSSI, "dBm")
            return
        }
        guard self.peripheral == nil, peripheral.identifier == selected else { return }
        self.peripheral = peripheral
        central.stopScan()
        peripheral.delegate = self
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        fail("Could not connect: \(error?.localizedDescription ?? "unknown")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        fail("The dongle dropped the connection: \(error?.localizedDescription ?? "no reason given")")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let found = peripheral.services?.first(where: { $0.uuid == service }) else { fail("No FFF0 service on the dongle.") }
        peripheral.discoverCharacteristics(nil, for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let all = service.characteristics ?? []
        let reader = all.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        let canWrite: (CBCharacteristic) -> Bool = { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        writer = all.first { canWrite($0) && $0.uuid != reader?.uuid } ?? all.first(where: canWrite)
        guard let reader, writer != nil else {
            fail("The dongle's characteristics are not the usual pair: \(all.map { $0.uuid.uuidString })")
        }
        peripheral.setNotifyValue(true, for: reader)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error { fail("Could not listen to the dongle: \(error.localizedDescription)") }
        sendNext()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        buffer.append(value)
        if buffer.contains(0x3E) { finishCommand() }  // ">" ends every answer
    }

    private func sendNext() {
        guard index < commands.count, let peripheral, let writer else {
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
            exit(0)
        }
        buffer.removeAll()
        sentAt = Date()
        let type: CBCharacteristicWriteType = writer.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data((commands[index] + "\r").utf8), for: writer, type: type)
        deadline = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in self?.fail("Adapter timeout. Stopping before the next request.") }
    }

    private func finishCommand() {
        deadline?.invalidate()
        let text = String(decoding: buffer, as: UTF8.self)
            .replacingOccurrences(of: ">", with: "")
            .split(whereSeparator: { $0 == "\r" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
        // ELM_TIMING=1 adds how long each answer took.
        let ms = Int(Date().timeIntervalSince(sentAt) * 1000)
        let timing = ProcessInfo.processInfo.environment["ELM_TIMING"] == nil ? "" : " [\(ms) ms]"
        print(commands[index], "=>", (text.isEmpty ? "(no answer)" : text) + timing)
        index += 1
        sendNext()
    }
}

let commands = CommandLine.arguments.dropFirst().map { $0.uppercased().replacingOccurrences(of: " ", with: "") }
for command in commands where commands != ["--LIST"] && !allowed(command) {
    print("Refused, not on the read-only list: \(command)")
    exit(64)
}
guard commands == ["--LIST"] || (!commands.isEmpty && ProcessInfo.processInfo.environment["ELM_DEVICE"].flatMap(UUID.init(uuidString:)) != nil) else {
    print("Run elm --list, then ELM_DEVICE=<your-adapter-uuid> elm CMD [CMD ...]")
    exit(64)
}
setvbuf(stdout, nil, _IOLBF, 0)
let elm = Elm(commands: Array(commands))
RunLoop.main.run()

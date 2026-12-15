#if DEBUG
import DeepalKit
import Foundation

/// DEBUG stand-in for the dongle. `-fixtureOBD <name>` picks what it plays: live (default, the engine
/// running on a drive), electric (driving with the engine off), codes (the engine light on), asleep,
/// missing (no dongle around) and setup (never connected).
@MainActor
final class FixtureLink: ELMLink {
    let scenario: String
    private var beat = 0

    init() {
        let args = ProcessInfo.processInfo.arguments
        scenario = args.firstIndex(of: "-fixtureOBD").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "live"
    }

    func open() async throws {
        if scenario == "missing" { throw LinkError.notFound }
    }

    func close() {}
    func forget() {}

    func send(_ command: OBDCommand) async throws -> String {
        try await Task.sleep(for: .milliseconds(15))
        switch command {
        case .adapterVoltage:
            return scenario == "asleep" ? "12.3V\r\r>" : "13.6V\r\r>"
        case .read(let pid):
            return scenario == "asleep" ? "NO DATA\r\r>" : frame(pid)
        case .storedCodes:
            // P0171, U0100 and the maker's own P1604, spread over two frames
            return scenario == "codes" ? "7E8 10 08 43 03 01 71 C1 00\r7E8 21 16 04 AA AA AA AA AA\r\r>" : "7E8 02 43 00\r\r>"
        case .pendingCodes:
            return scenario == "codes" ? "7E8 04 47 01 04 20\r\r>" : "7E8 02 47 00\r\r>"
        case .permanentCodes:
            return "7E8 02 4A 00\r\r>"
        default:
            return "OK\r\r>"
        }
    }

    private func frame(_ pid: OBDPID) -> String {
        beat += 1
        let engineOn = scenario != "electric"
        let rpm = engineOn ? 2140 + (beat / 8 % 3) * 20 : 0
        let data: [UInt8] = switch pid {
        case .supported: [0xBE, 0x3E, 0xB8, 0x13]
        case .monitorStatus: scenario == "codes" ? [0x83, 0x07, 0xA5, 0x00] : [0x00, 0x07, 0xA5, 0x00]
        case .engineLoad: [engineOn ? 0x7A : 0x00]
        case .coolant: [engineOn ? 0x7C : 0x3F]
        case .engineSpeed: [UInt8((rpm * 4) >> 8), UInt8((rpm * 4) & 0xFF)]
        case .roadSpeed: [62]
        case .intakeAir: [0x45]
        case .distanceWithLight: [0x00, scenario == "codes" ? 0x26 : 0x00]
        case .fuelLevel: [0xA4]
        case .distanceSinceCleared: [0x04, 0x5D]
        case .moduleVoltage: [0x35, 0x0A]
        case .absoluteLoad: [0x00, engineOn ? 0x94 : 0x00]
        case .commandedLambda: [0x80, 0x00]
        case .outsideAir: [0x47]
        case .pedal: [0x4C]
        case .driveBattery: [0xEC]
        case .torque: [engineOn ? 147 : 125]
        case .referenceTorque: [0x01, 0x90]
        }
        return String(format: "7E8%02X41%02X", data.count + 2, pid.rawValue) + data.map { String(format: "%02X", $0) }.joined() + "\r\r>"
    }
}
#endif

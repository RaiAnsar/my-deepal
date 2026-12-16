import Foundation
import Testing
@testable import DeepalKit

@Suite struct S05BatteryTests {
    // Synthetic frames, including a negative current, CAN padding and a command echo.
    private let frames: [S05BatteryField: String] = [
        .charge: "22F22F\r7A9 04 62 F2 2F 4D AA AA AA\r>",
        .voltage: "7A90562F2280D48\r>",
        .current: "7a9 05 62 f2 29 17 17",
        .cellHigh: "7A9 05 62 F2 50 0D 1B",
        .cellLow: "7A9 05 62 F2 51 0D 11",
        .tempHigh: "7A9 04 62 F2 52 3F",
        .tempLow: "7A9 04 62 F2 53 3B",
        .healthCandidate: "7A9 06 62 F2 7D 0F 23 30",
    ]

    @Test func snapshot() throws {
        let now = Date()
        let sample = try #require(S05BatterySample(replies: frames, at: now))
        #expect(sample.count == 8)
        #expect(sample.at == now)
        #expect(sample[.charge] == 77)
        #expect(sample[.voltage] == 340)
        #expect(sample[.current] == -10.4)
        #expect(sample.powerKW == -3.536)
        #expect(sample[.cellHigh] == 3355)
        #expect(sample[.cellLow] == 3345)
        #expect(sample.spreadMV == 10)
        #expect(sample[.tempHigh] == 23)
        #expect(sample[.tempLow] == 19)
        #expect(sample[.healthCandidate] == 99.2048)
        #expect(try JSONDecoder().decode(S05BatterySample.self, from: JSONEncoder().encode(sample)) == sample)
    }

    @Test func rejectsBadReplies() {
        for reply in ["NO DATA", "?", "STOPPED", "7A9037F2231", "7E80462F22F40", "7A90462F22E40",
                      "7A90441F22F40", "7A90462F22F", "7A90562F22F4000", "7A90462F22F65",
                      "7A90462F22FFF", "7A90462F22F48\r7A90462F22F49", "7A9100462F22F48",
                      "7A90462F22F4811223344", "7A90462F22F48\rCAN ERROR"] {
            #expect(S05BatteryField.charge.value(in: reply) == nil)
        }
        #expect(S05BatteryField.charge.value(in: "7A90462F22F00") == 0)
        #expect(S05BatteryField.charge.value(in: "22F22F\r\n7A90462F22F31\r\n>") == 49)
        #expect(S05BatteryField.tempLow.value(in: "7A90462F25320") == -8)
        #expect(S05BatteryField.tempLow.value(in: "7A90462F253FF") == nil)
        #expect(S05BatteryField.voltage.value(in: "7A90562F2280000") == nil)
        #expect(S05BatteryField.current.value(in: "7A90562F2290000") == nil)
        #expect(S05BatteryField.current.value(in: "7A90562F229177F") == 0)
        #expect(S05BatteryField.cellHigh.value(in: "7A90562F250FFFF") == nil)
        #expect(S05BatteryField.healthCandidate.value(in: "7A90662F27D0F4241") == nil)
        #expect(S05BatterySample(replies: [.healthCandidate: "7A90662F27D0F4240"], at: Date()) == nil)
    }

    @Test func partialOrInverted() throws {
        var incomplete = frames
        incomplete[.cellLow] = "NO DATA"
        incomplete[.current] = nil
        incomplete[.tempHigh] = "7A90462F25230"
        var sample = try #require(S05BatterySample(replies: incomplete, at: Date()))
        #expect(sample[.cellHigh] == 3355)
        #expect(sample.spreadMV == nil)
        #expect(sample.powerKW == nil)
        #expect(sample[.tempHigh] == nil && sample[.tempLow] == nil)
        incomplete[.cellLow] = "7A90562F2510D23"
        sample = try #require(S05BatterySample(replies: incomplete, at: Date()))
        #expect(sample[.cellLow] == nil && sample[.cellHigh] == nil)
    }

    @MainActor private final class Link {
        var commands = [OBDCommand]()
        var responses: [OBDCommand: String] = [.adapterVoltage: "13.5V\r>", .read(.roadSpeed): "7E803410D00\r>"]
        func send(_ command: OBDCommand) async throws -> String {
            commands.append(command)
            if let reply = responses[command] { return reply }
            return command.staysInDongle ? "OK\r\r>" : "NO DATA\r>"
        }
    }

    @MainActor @Test func serialRouting() async throws {
        let link = Link()
        for (field, reply) in frames { link.responses[.battery(field)] = reply }
        let result = try await S05BatteryCheck.run(active: { true }, send: link.send)
        guard case .sample(let sample) = result else { Issue.record("Missing sample"); return }
        #expect(sample.spreadMV == 10)
        #expect(link.commands.map(\.wire) == ["ATRV", "010D", "ATSH7A1", "ATCRA7A9", "22F22F", "22F228",
                                           "22F229", "22F250", "22F251", "22F252", "22F253", "22F27D", "ATSH7DF", "ATCRA"])
    }

    @MainActor @Test func noWakeOrMovingReads() async throws {
        let link = Link()
        let hidden = try await S05BatteryCheck.run(active: { false }, send: link.send)
        #expect(hidden == .interrupted && link.commands.isEmpty)
        for voltage in ["12.6V", "", "30V"] {
            link.responses[.adapterVoltage] = voltage
            let result = try await S05BatteryCheck.run(active: { true }, send: link.send)
            #expect(result == .notReady)
        }
        #expect(link.commands.allSatisfy { $0.staysInDongle })
        link.responses[.adapterVoltage] = "13.6V"
        for speed in ["7E803410D20", "NO DATA", "7E803410D00\r\n7E903410D04"] {
            link.responses[.read(.roadSpeed)] = speed
            let result = try await S05BatteryCheck.run(active: { true }, send: link.send)
            #expect(result == .notReady)
        }
        #expect(!link.commands.contains(.batteryHeader))
    }

    @Test func resetAndStandardCharge() throws {
        #expect(ELM.resetConfirmed(in: "ATZ\r\nELM327 v2.1\r\n>"))
        #expect(!ELM.resetConfirmed(in: "ATZ\r?\r>"))
        #expect(!ELM.resetConfirmed(in: "OK\r>"))
        #expect(ELM.voltage(in: "ATRV\r\n13.6V\r\n>") == 13.6)
        var reading = OBDReading()
        for (wire, percent) in [("7E803415B7E", 49.4), ("7E803415B7D", 49.0)] {
            reading.apply(.driveBattery, try #require(ELM.data(for: .driveBattery, in: wire)))
            let actual = try #require(reading.driveBattery)
            #expect(abs(actual - percent) < 0.05)
        }
    }

    @MainActor @Test func ambiguousFilterReply() async throws {
        let link = Link()
        link.responses[.batteryFilter] = "ATCRA7A9\rOK\r>"
        let result = try await S05BatteryCheck.run(active: { true }, send: link.send)
        #expect(result == .unsupportedAdapter)
        #expect(link.commands.suffix(2) == [.standardHeader, .standardFilter])
        #expect(!link.commands.contains(.battery(.charge)))
    }

    @MainActor @Test func unsupportedAndInterrupted() async throws {
        for setting in [OBDCommand.batteryHeader, .batteryFilter] {
            let link = Link()
            link.responses[setting] = "?\r>"
            let result = try await S05BatteryCheck.run(active: { true }, send: link.send)
            #expect(result == .unsupportedAdapter)
            #expect(!link.commands.contains(.battery(.charge)))
        }
        let link = Link()
        let result = try await S05BatteryCheck.run(active: { !link.commands.contains(.battery(.charge)) }, send: link.send)
        #expect(result == .interrupted)
        #expect(link.commands.suffix(3) == [.battery(.charge), .standardHeader, .standardFilter])
        let silent = try await S05BatteryCheck.run(active: { true }, send: link.send)
        #expect(silent == .noReadings)
        #expect(link.commands.suffix(2) == [.standardHeader, .standardFilter])
    }

    @MainActor @Test func failClosed() async {
        for control in [OBDCommand.standardFilter, .standardHeader] {
            let link = Link()
            link.responses[control] = "?"
            await #expect(throws: S05BatteryCheck.Failure.restore) {
                try await S05BatteryCheck.run(active: { true }, send: link.send)
            }
            #expect(link.commands.last == control)
        }
    }
}

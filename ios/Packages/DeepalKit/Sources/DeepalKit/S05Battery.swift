import Foundation

/// Fixed service 22 reads from the community S05 profile. No arbitrary identifiers.
/// https://github.com/iternio/ev-obd-pids/tree/1cb4f34b1d50208d99de5a0d019667a5340f9f25/deepal/s05
public enum S05BatteryField: UInt8, CaseIterable, Codable, Sendable {
    case charge = 0x2F, voltage = 0x28, current = 0x29
    case cellHigh = 0x50, cellLow = 0x51, tempHigh = 0x52, tempLow = 0x53
    case healthCandidate = 0x7D

    private var width: Int {
        switch self {
        case .charge, .tempHigh, .tempLow: 1
        case .healthCandidate: 3
        default: 2
        }
    }

    /// Only accept one complete positive response from the addressed controller.
    /// All eight fields fit in a single CAN frame, including the three-byte health candidate.
    func value(in reply: String) -> Double? {
        let lines = reply.split { $0.isNewline || $0 == ">" }
            .map { $0.filter { !$0.isWhitespace }.uppercased() }
            .filter { !$0.isEmpty && $0 != OBDCommand.battery(self).wire }
        guard lines.count == 1, let line = lines.first, line.count <= 19, line.hasPrefix("7A90"),
              let frame = ELM.answers(in: line).first, frame.sender == 0x7A9,
              frame.bytes.count == width + 3, frame.bytes.starts(with: [0x62, 0xF2, rawValue]) else { return nil }
        let bytes = frame.bytes.dropFirst(3)
        guard !bytes.allSatisfy({ $0 == 0xFF }) else { return nil }
        let raw = Double(bytes.reduce(0) { $0 * 256 + Int($1) })
        // Broad decoding guards, never thresholds for judging the condition of a battery.
        switch self {
        case .charge: return raw <= 100 ? raw : nil
        case .voltage: return (1000...8000).contains(raw) ? raw / 10 : nil
        case .current: return (1...12030).contains(raw) ? (raw - 6015) / 10 : nil
        case .cellHigh, .cellLow: return (1500...5000).contains(raw) ? raw : nil // mV
        case .tempHigh, .tempLow: return raw <= 140 ? raw - 40 : nil
        case .healthCandidate: return (1...1_000_000).contains(raw) ? raw / 10_000 : nil
        }
    }
}

/// A single, timestamped pass. A missing value never falls back to a previous scan.
public struct S05BatterySample: Equatable, Codable, Sendable {
    public let at: Date
    private let values: [S05BatteryField: Double]

    init?(replies: [S05BatteryField: String], at: Date) {
        var decoded: [S05BatteryField: Double] = [:]
        for (field, reply) in replies { decoded[field] = field.value(in: reply) }
        for (low, high) in [(S05BatteryField.cellLow, S05BatteryField.cellHigh), (.tempLow, .tempHigh)] {
            if let a = decoded[low], let b = decoded[high], a > b {
                decoded[low] = nil
                decoded[high] = nil
            }
        }
        guard decoded.keys.contains(where: { $0 != .healthCandidate }) else { return nil }
        self.at = at
        self.values = decoded
    }

    public subscript(_ field: S05BatteryField) -> Double? { values[field] }
    public var count: Int { values.count }

    public var powerKW: Double? {
        guard let volts = self[.voltage], let amps = self[.current] else { return nil }
        return volts * amps / 1000
    }

    public var spreadMV: Int? {
        guard let low = self[.cellLow], let high = self[.cellHigh] else { return nil }
        return Int(high - low)
    }
}

/// Run on the existing serial polling loop. Any transport error or unconfirmed restore
/// must close the link before another request. Opening a new session starts with ATZ.
public enum S05BatteryCheck {
    public enum Outcome: Sendable, Equatable {
        case sample(S05BatterySample)
        case notReady, unsupportedAdapter, noReadings, interrupted
    }

    public enum Failure: Error { case restore }

    @MainActor public static func run(
        active: () -> Bool,
        send: (OBDCommand) async throws -> String
    ) async throws -> Outcome {
        func allowed() -> Bool { !Task.isCancelled && active() }
        func acknowledged(_ answer: String) -> Bool {
            answer.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ">"))) == "OK"
        }

        guard allowed() else { return .interrupted }
        guard let volts = ELM.voltage(in: try await send(.adapterVoltage)),
              volts >= TwelveVolt.chargingFrom, volts < 17 else { return .notReady }
        guard allowed() else { return .interrupted }
        let speeds = ELM.answers(in: try await send(.read(.roadSpeed))).filter { $0.bytes.starts(with: [0x41, 0x0D]) }
        guard !speeds.isEmpty, speeds.allSatisfy({ $0.bytes == [0x41, 0x0D, 0] }) else { return .notReady }
        guard allowed() else { return .interrupted }

        let start = ContinuousClock.now
        let addressed = acknowledged(try await send(.batteryHeader))
        var filtered = false
        var filterAttempted = false
        var replies: [S05BatteryField: String] = [:]
        if addressed, allowed() {
            filterAttempted = true
            filtered = acknowledged(try await send(.batteryFilter))
            if filtered {
                for field in S05BatteryField.allCases {
                    guard allowed(), start.duration(to: .now) < .seconds(6) else { break }
                    replies[field] = try await send(.battery(field))
                }
            }
        }

        // Leaving the tab during a drive can keep the ordinary OBD session alive.
        // Restore routing even then. A cancelled session already closed its link.
        try Task.checkCancellation()
        guard acknowledged(try await send(.standardHeader)) else { throw Failure.restore }
        if filterAttempted {
            guard acknowledged(try await send(.standardFilter)) else { throw Failure.restore }
        }
        guard allowed() else { return .interrupted }
        guard addressed && filtered else { return .unsupportedAdapter }
        guard let sample = S05BatterySample(replies: replies, at: Date()) else { return .noReadings }
        return .sample(sample)
    }
}

import Foundation

// Reading the car through an ELM327 dongle on the OBD port. Everything here is pure: text in, values out.
// The Bluetooth side lives in the app.

// MARK: What may be sent

/// The values of OBD service 01 ("current data") that the app reads. The S05 range extender's engine
/// computer answers all of them.
public enum OBDPID: UInt8, Sendable, CaseIterable {
    case supported = 0x00
    case monitorStatus = 0x01
    case engineLoad = 0x04
    case coolant = 0x05
    case engineSpeed = 0x0C
    case roadSpeed = 0x0D
    case intakeAir = 0x0F
    case distanceWithLight = 0x21
    case fuelLevel = 0x2F
    case distanceSinceCleared = 0x31
    case moduleVoltage = 0x42
    case absoluteLoad = 0x43
    case commandedLambda = 0x44
    case outsideAir = 0x46
    case pedal = 0x49
    case driveBattery = 0x5B
    case torque = 0x62
    case referenceTorque = 0x63

    /// How many data bytes the answer carries.
    public var dataBytes: Int {
        switch self {
        case .supported, .monitorStatus: 4
        case .engineSpeed, .distanceWithLight, .distanceSinceCleared, .moduleVoltage, .absoluteLoad,
             .commandedLambda, .referenceTorque: 2
        default: 1
        }
    }
}

/// Everything the app can send to the dongle. There is no case that clears codes, runs a test or writes
/// to the car, so the read-only rule is kept by the type, not by care at each call.
public enum OBDCommand: Sendable, Hashable {
    // These stay inside the dongle.
    case reset, echoOff, linefeedsOff, spacesOff, headersOn, protocolCAN, adapterVoltage
    case batteryHeader, batteryFilter, standardHeader, standardFilter
    // These ask the car to report something.
    case read(OBDPID)
    case battery(S05BatteryField)
    case storedCodes, pendingCodes, permanentCodes

    public var wire: String {
        switch self {
        case .reset: "ATZ"
        case .echoOff: "ATE0"
        case .linefeedsOff: "ATL0"
        case .spacesOff: "ATS0"
        case .headersOn: "ATH1"
        case .protocolCAN: "ATSP6" // CAN, 11-bit identifiers, 500 kbit/s
        case .adapterVoltage: "ATRV"
        case .batteryHeader: "ATSH7A1"
        case .batteryFilter: "ATCRA7A9"
        case .standardHeader: "ATSH7DF"
        case .standardFilter: "ATCRA"
        case .battery(let field): String(format: "22F2%02X", field.rawValue)
        case .read(let pid): String(format: "01%02X", pid.rawValue)
        case .storedCodes: "03"
        case .pendingCodes: "07"
        case .permanentCodes: "0A"
        }
    }

    /// True when the command only talks to the dongle and puts nothing on the car's wiring.
    public var staysInDongle: Bool {
        switch self {
        case .read, .battery, .storedCodes, .pendingCodes, .permanentCodes: false
        default: true
        }
    }

    public var timeoutSeconds: Double {
        switch self {
        case .reset: 4
        case .storedCodes, .pendingCodes, .permanentCodes: 5
        default: 2
        }
    }

    public static let setup: [OBDCommand] = [.reset, .echoOff, .linefeedsOff, .spacesOff, .headersOn, .protocolCAN]
}

// MARK: Reading the dongle's text

public enum ELM {
    /// Reset is the boundary between sessions, including after an interrupted pack scan.
    public static func resetConfirmed(in text: String) -> Bool {
        let lines = text.uppercased().split { $0.isNewline || $0 == ">" }
        guard let banner = lines.last?.trimmingCharacters(in: .whitespaces) else { return false }
        return ["ELM327", "ELM329", "OBDLINK", "STN", "VLINKER"].contains { banner.hasPrefix($0) }
    }

    /// What one of the car's computers sent, with a multi-frame answer joined into one.
    public struct Answer: Sendable, Equatable {
        public var sender: UInt16
        public var bytes: [UInt8]
    }

    /// Splits the dongle's text (headers on, spaces on or off) into answers. Lines that are not frames
    /// ("OK", "NO DATA", an echo) are skipped.
    public static func answers(in text: String) -> [Answer] {
        var partial: [UInt16: (need: Int, bytes: [UInt8])] = [:]
        var done: [Answer] = []
        for raw in text.split(whereSeparator: { $0.isNewline || $0 == ">" }) {
            let line = raw.filter { !$0.isWhitespace }
            guard line.count >= 5, line.count % 2 == 1, line.allSatisfy(\.isHexDigit),
                  let sender = UInt16(line.prefix(3), radix: 16) else { continue }
            var bytes: [UInt8] = []
            var index = line.index(line.startIndex, offsetBy: 3)
            while index < line.endIndex {
                let next = line.index(index, offsetBy: 2)
                guard let byte = UInt8(line[index..<next], radix: 16) else { break }
                bytes.append(byte)
                index = next
            }
            guard let first = bytes.first else { continue }
            switch first >> 4 {
            case 0: // the whole answer in one frame
                let count = Int(first & 0x0F)
                guard count >= 1, bytes.count > count else { continue }
                done.append(Answer(sender: sender, bytes: Array(bytes[1...count])))
            case 1: // first frame of a longer answer
                guard bytes.count >= 2 else { continue }
                partial[sender] = (need: (Int(first & 0x0F) << 8) | Int(bytes[1]), bytes: Array(bytes.dropFirst(2)))
            case 2: // a following frame
                guard var open = partial[sender] else { continue }
                open.bytes.append(contentsOf: bytes.dropFirst())
                partial[sender] = open
            default:
                continue
            }
            if let open = partial[sender], open.bytes.count >= open.need {
                done.append(Answer(sender: sender, bytes: Array(open.bytes.prefix(open.need))))
                partial[sender] = nil
            }
        }
        return done
    }

    /// The data bytes of the answer to one service 01 value, if the car sent it.
    public static func data(for pid: OBDPID, in text: String) -> [UInt8]? {
        for answer in answers(in: text) where answer.bytes.count >= 2 + pid.dataBytes {
            if answer.bytes[0] == 0x41, answer.bytes[1] == pid.rawValue {
                return Array(answer.bytes[2..<(2 + pid.dataBytes)])
            }
        }
        return nil
    }

    /// The dongle's own voltage reading ("13.6V").
    public static func voltage(in text: String) -> Double? {
        for raw in text.split(whereSeparator: { $0.isNewline || $0 == ">" }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasSuffix("V"), let value = Double(line.dropLast()), value > 0, value < 40 { return value }
        }
        return nil
    }

    /// Fault codes in the answer to a code request. An answer with no codes gives an empty list;
    /// no answer at all gives nil.
    public static func codes(in text: String, kind: TroubleCode.Kind) -> [TroubleCode]? {
        let matching = answers(in: text).filter { $0.bytes.first == kind.answerByte }
        guard !matching.isEmpty else { return nil }
        var seen = Set<String>()
        return matching.flatMap { TroubleCode.decode($0.bytes, kind: kind) }.filter { seen.insert($0.code).inserted }
    }
}

// MARK: Values

/// The engine the fuel estimate is worked out for.
public struct OBDCarProfile: Sendable, Equatable {
    public var displacementLitres: Double

    /// Deepal S05 range extender: 1,497 cc, four cylinders (engine JL469Q1).
    public static let s05RangeExtender = OBDCarProfile(displacementLitres: 1.497)
}

/// The latest value of everything read so far. A value stays nil until the car has answered for it.
public struct OBDReading: Sendable, Equatable {
    public var engineSpeed: Double?      // rpm
    public var roadSpeed: Double?        // km/h
    public var engineLoad: Double?       // %
    public var absoluteLoad: Double?     // %, air per stroke against a full cylinder
    public var lambda: Double?           // commanded air-fuel ratio against the ideal one
    public var torquePercent: Double?    // % of the reference torque
    public var referenceTorque: Double?  // Nm
    public var pedal: Double?            // %
    public var coolantC: Double?
    public var intakeAirC: Double?
    public var outsideC: Double?
    public var moduleVoltage: Double?    // V, as the engine computer sees the 12 V system
    public var fuelLevel: Double?        // %
    public var driveBattery: Double?     // %
    public var engineLightOn: Bool?
    public var codeCount: Int?
    public var kmSinceCleared: Int?
    public var kmWithLight: Int?

    public init() {}

    /// Do not carry a previous sample through a timeout or an unsupported PID.
    public mutating func clear(_ pid: OBDPID) {
        switch pid {
        case .supported: break
        case .monitorStatus: engineLightOn = nil; codeCount = nil
        case .engineLoad: engineLoad = nil
        case .coolant: coolantC = nil
        case .engineSpeed: engineSpeed = nil
        case .roadSpeed: roadSpeed = nil
        case .intakeAir: intakeAirC = nil
        case .distanceWithLight: kmWithLight = nil
        case .fuelLevel: fuelLevel = nil
        case .distanceSinceCleared: kmSinceCleared = nil
        case .moduleVoltage: moduleVoltage = nil
        case .absoluteLoad: absoluteLoad = nil
        case .commandedLambda: lambda = nil
        case .outsideAir: outsideC = nil
        case .pedal: pedal = nil
        case .driveBattery: driveBattery = nil
        case .torque: torquePercent = nil
        case .referenceTorque: referenceTorque = nil
        }
    }

    public mutating func apply(_ pid: OBDPID, _ d: [UInt8]) {
        guard d.count >= pid.dataBytes else { return }
        let a = Double(d[0])
        let word = d.count >= 2 ? Double(Int(d[0]) << 8 | Int(d[1])) : 0
        switch pid {
        case .supported: break
        case .monitorStatus:
            engineLightOn = d[0] & 0x80 != 0
            codeCount = Int(d[0] & 0x7F)
        case .engineLoad: engineLoad = a * 100 / 255
        case .coolant: coolantC = a - 40
        case .engineSpeed: engineSpeed = word / 4
        case .roadSpeed: roadSpeed = a
        case .intakeAir: intakeAirC = a - 40
        case .distanceWithLight: kmWithLight = Int(word)
        case .fuelLevel: fuelLevel = a * 100 / 255
        case .distanceSinceCleared: kmSinceCleared = Int(word)
        case .moduleVoltage: moduleVoltage = word / 1000
        case .absoluteLoad: absoluteLoad = word * 100 / 255
        case .commandedLambda: lambda = word / 32768
        case .outsideAir: outsideC = a - 40
        case .pedal: pedal = a * 100 / 255
        case .driveBattery: driveBattery = a * 100 / 255
        case .torque: torquePercent = a - 125
        case .referenceTorque: referenceTorque = word
        }
    }

    public var engineRunning: Bool? { engineSpeed.map { $0 >= 300 } }

    /// What the engine is putting out, from its own torque figure.
    public var enginePowerKW: Double? {
        guard let rpm = engineSpeed, let percent = torquePercent, let reference = referenceTorque else { return nil }
        guard rpm >= 300 else { return 0 }
        return max(0, percent / 100 * reference * rpm / 9549)
    }

    /// Petrol use in litres per hour, estimated from the air the engine takes in. The car reports no
    /// fuel flow itself, so this follows the OBD definition of absolute load (1.184 g of air per litre
    /// of cylinder at 100 %) and the commanded mixture. Expect it to be within roughly a tenth.
    public func fuelLitresPerHour(_ car: OBDCarProfile = .s05RangeExtender) -> Double? {
        guard let rpm = engineSpeed else { return nil }
        guard rpm >= 300 else { return 0 }
        guard let load = absoluteLoad else { return nil }
        let mixture = lambda.flatMap { (0.6...1.6).contains($0) ? $0 : nil } ?? 1
        let airGramsPerSecond = load / 100 * 1.184 * car.displacementLitres * rpm / 120
        let petrolGramsPerSecond = airGramsPerSecond / (14.7 * mixture)
        return petrolGramsPerSecond * 3600 / 745 // 745 g per litre of petrol
    }
}

// MARK: Fault codes

public struct TroubleCode: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case stored, pending, permanent

        public var command: OBDCommand {
            switch self {
            case .stored: .storedCodes
            case .pending: .pendingCodes
            case .permanent: .permanentCodes
            }
        }

        var answerByte: UInt8 {
            switch self {
            case .stored: 0x43
            case .pending: 0x47
            case .permanent: 0x4A
            }
        }

        public var title: String {
            switch self {
            case .stored: "Stored"
            case .pending: "Pending"
            case .permanent: "Permanent"
            }
        }
    }

    public var code: String
    public var kind: Kind
    public var id: String { code + "-" + kind.rawValue }

    public init(code: String, kind: Kind) {
        self.code = code
        self.kind = kind
    }

    /// The part of the car the code belongs to, from its first letter.
    public var system: String {
        switch code.first {
        case "P": "Engine and drive"
        case "C": "Chassis"
        case "B": "Body"
        case "U": "Network"
        default: "Car"
        }
    }

    /// Codes the maker defines itself; the shared list has no meaning for them.
    public var isMakerSpecific: Bool {
        let digits = Array(code.dropFirst())
        guard digits.count == 4 else { return false }
        switch (code.first, digits[0]) {
        case (_, "1"): return true
        case ("P", "3"): return digits[1] < "4"
        case ("P", _): return false
        case (_, "2"): return true
        default: return false
        }
    }

    /// CAN answer to a code request: the answer byte, how many codes, then two bytes for each.
    static func decode(_ bytes: [UInt8], kind: Kind) -> [TroubleCode] {
        guard bytes.count >= 2 else { return [] }
        var codes: [TroubleCode] = []
        var index = 2
        while index + 1 < bytes.count {
            let a = bytes[index], b = bytes[index + 1]
            index += 2
            if a == 0, b == 0 { continue }
            let letter = ["P", "C", "B", "U"][Int(a >> 6)]
            codes.append(TroubleCode(code: String(format: "%@%X%X%X%X", letter, (a >> 4) & 0x3, a & 0xF, b >> 4, b & 0xF), kind: kind))
        }
        return codes
    }
}

/// Plain-language meanings for the codes every maker shares.
public struct TroubleCodeCatalog: Sendable {
    private let meanings: [String: String]

    public init(json data: Data) {
        meanings = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    public var count: Int { meanings.count }

    public func meaning(of code: TroubleCode) -> String {
        if let known = meanings[code.code] { return known }
        return code.isMakerSpecific
            ? "A code Changan defines itself. A dealer tool gives its meaning."
            : "No description for this code."
    }
}

// MARK: 12 V battery

/// What a 12 V reading says. Above 13 V the car is feeding the battery, so the reading shows the
/// charger, not the battery; only a resting reading (car asleep) tells how full it is.
public enum TwelveVolt: Sendable, Equatable {
    case charging, healthy, fair, low, veryLow

    public static let chargingFrom = 13.0

    public init(volts: Double) {
        self = switch volts {
        case Self.chargingFrom...: .charging
        case 12.4...: .healthy
        case 12.2...: .fair
        case 11.9...: .low
        default: .veryLow
        }
    }

    public var words: String {
        switch self {
        case .charging: "Charging from the drive battery"
        case .healthy: "Healthy"
        case .fair: "A little low"
        case .low: "Low"
        case .veryLow: "Very low. The car may not start."
        }
    }

    public var needsAttention: Bool { self == .low || self == .veryLow }
}

// MARK: Drives

/// Adds up distance and petrol while readings keep coming.
public struct TripMeter: Sendable, Equatable, Codable {
    public var km = 0.0
    public var litres = 0.0
    public var seconds = 0.0
    public var engineSeconds = 0.0
    public private(set) var hasGaps = false
    private var last: Date?

    public init(km: Double = 0, litres: Double = 0, seconds: Double = 0, engineSeconds: Double = 0) {
        self.km = km
        self.litres = litres
        self.seconds = seconds
        self.engineSeconds = engineSeconds
    }

    /// Counts the time since the previous reading at the current speed and fuel use. A gap of more than
    /// 10 s is not counted. Return only matched distance and fuel for the long-term average.
    @discardableResult
    public mutating func add(_ reading: OBDReading, at now: Date, car: OBDCarProfile = .s05RangeExtender) -> (km: Double, litres: Double) {
        defer { last = now }
        guard let last else { return (0, 0) }
        let dt = now.timeIntervalSince(last)
        guard dt > 0 else { return (0, 0) }
        guard dt <= 10, let speed = reading.roadSpeed else {
            hasGaps = true
            return (0, 0)
        }
        let stepKm = speed * dt / 3600
        km += stepKm
        seconds += dt
        if reading.engineRunning == true { engineSeconds += dt }
        guard let fuel = reading.fuelLitresPerHour(car) else {
            hasGaps = true
            return (0, 0)
        }
        let stepLitres = fuel * dt / 3600
        litres += stepLitres
        return (stepKm, stepLitres)
    }

    public var kmPerLitre: Double? { hasGaps ? nil : FuelLog.kmPerLitre(km: km, litres: litres) }
}

/// The running total over every logged drive.
public struct FuelLog: Sendable, Equatable, Codable {
    public var km = 0.0
    public var litres = 0.0
    public var since: Date?

    public init(km: Double = 0, litres: Double = 0, since: Date? = nil) {
        self.km = km
        self.litres = litres
        self.since = since
    }

    public var kmPerLitre: Double? { Self.kmPerLitre(km: km, litres: litres) }

    /// Nil until enough petrol has been burned for the figure to mean something.
    static func kmPerLitre(km: Double, litres: Double) -> Double? {
        guard km >= 0.5, litres >= 0.05 else { return nil }
        return km / litres
    }
}

// MARK: Words and numbers

public extension Format {
    private static func fixed(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(digits)))
    }

    static func volts(_ value: Double) -> String { fixed(value, 1) + " V" }
    static func rpm(_ value: Double) -> String { fixed(value, 0) + " rpm" }
    static func kilowatts(_ value: Double) -> String { fixed(value, value < 10 ? 1 : 0) + " kW" }
    static func litresPerHour(_ value: Double) -> String { fixed(value, 1) + " L/h" }
    static func litres(_ value: Double) -> String { fixed(value, value < 10 ? 2 : 1) + " L" }
    static func distance(_ km: Double) -> String { fixed(km, km < 100 ? 1 : 0) + " km" }
    static func kmPerLitre(_ value: Double) -> String { fixed(value, value < 20 ? 1 : 0) + " km/L" }
    static func speed(_ kmh: Double) -> String { fixed(kmh, 0) + " km/h" }
}

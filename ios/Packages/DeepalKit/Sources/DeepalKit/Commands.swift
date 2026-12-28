import Foundation

/// A command for POST /v1/command.
public enum Command: Sendable, Equatable {
    case climate(on: Bool, tempC: Int?)
    case scheduleClimate(startAt: Int, tempC: Int, minutes: Int)
    case cancelClimateTimer(id: String)
    case lock(locked: Bool)
    case windows(open: Bool)
    case trunk(open: Bool)
    case seatHeat(driver: Int?, passenger: Int?)
    case seatVent(driver: Int?, passenger: Int?)
    case steeringHeat(on: Bool)
    case chargeLimit(percent: Int, experimental: Bool = false)
    case chargeSchedule(enabled: Bool, start: String?, end: String?, timeZone: String?, revision: String)
    case flash
    case horn
    case find
    case refresh

    public var type: String {
        switch self {
        case .climate: "climate"
        case .scheduleClimate, .cancelClimateTimer: "climateTimer"
        case .lock: "lock"
        case .windows: "windows"
        case .trunk: "trunk"
        case .seatHeat: "seatHeat"
        case .seatVent: "seatVent"
        case .steeringHeat: "steeringHeat"
        case .chargeLimit: "chargeLimit"
        case .chargeSchedule: "chargeSchedule"
        case .flash: "flash"
        case .horn: "horn"
        case .find: "find"
        case .refresh: "refresh"
        }
    }

    public static let temperatureRange = 18...32
    public static let seatLevels = 0...3
    public static let chargeLimitRange = 50...100
    public static let waitRange = 0...55
}

/// The JSON body: {"type": ..., fields..., "waitSeconds": n}.
public struct CommandRequest: Encodable, Sendable, Equatable {
    public var command: Command
    public var waitSeconds: Int?

    public init(_ command: Command, waitSeconds: Int? = nil) {
        self.command = command
        self.waitSeconds = waitSeconds
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(command.type, forKey: Key("type"))
        switch command {
        case let .climate(on, tempC):
            try c.encode(on, forKey: Key("on"))
            if let tempC { try c.encode(Self.clamp(tempC, Command.temperatureRange), forKey: Key("tempC")) }
        case let .scheduleClimate(startAt, tempC, minutes):
            try c.encode(true, forKey: Key("enabled"))
            try c.encode(true, forKey: Key("confirmed"))
            try c.encode(startAt, forKey: Key("startAt"))
            try c.encode(tempC, forKey: Key("tempC"))
            try c.encode(minutes, forKey: Key("minutes"))
        case let .cancelClimateTimer(id):
            try c.encode(false, forKey: Key("enabled"))
            try c.encode(id, forKey: Key("id"))
        case let .lock(locked):
            try c.encode(locked, forKey: Key("locked"))
        case let .windows(open):
            try c.encode(open, forKey: Key("open"))
        case let .trunk(open):
            try c.encode(open, forKey: Key("open"))
        case let .seatHeat(driver, passenger):
            if let driver { try c.encode(Self.clamp(driver, Command.seatLevels), forKey: Key("driver")) }
            if let passenger { try c.encode(Self.clamp(passenger, Command.seatLevels), forKey: Key("passenger")) }
        case let .seatVent(driver, passenger):
            if let driver { try c.encode(Self.clamp(driver, Command.seatLevels), forKey: Key("driver")) }
            if let passenger { try c.encode(Self.clamp(passenger, Command.seatLevels), forKey: Key("passenger")) }
        case let .steeringHeat(on):
            try c.encode(on, forKey: Key("on"))
        case let .chargeSchedule(enabled, start, end, timeZone, revision):
            try c.encode(enabled, forKey: Key("enabled"))
            try c.encode(revision, forKey: Key("revision"))
            if enabled {
                try c.encodeIfPresent(start, forKey: Key("start"))
                try c.encodeIfPresent(end, forKey: Key("end"))
                try c.encodeIfPresent(timeZone, forKey: Key("timeZone"))
            }
        case let .chargeLimit(percent, experimental):
            if experimental { try c.encode(true, forKey: Key("experimental")) }
            try c.encode(Self.clamp(percent, Command.chargeLimitRange), forKey: Key("percent"))
        case .flash, .horn, .find, .refresh:
            break
        }
        if let waitSeconds { try c.encode(Self.clamp(waitSeconds, Command.waitRange), forKey: Key("waitSeconds")) }
    }

    private static func clamp(_ v: Int, _ range: ClosedRange<Int>) -> Int { min(max(v, range.lowerBound), range.upperBound) }
}

public enum CommandResult: String, Codable, Sendable, Equatable {
    case success
    case alreadyDone = "already_done"
    case failed
    case pending
    case cooldown
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommandResult(rawValue: raw) ?? .unknown
    }
}

public enum CommandErrorCode: String, Codable, Sendable, Equatable {
    case notSignedIn = "not_signed_in"
    case pinRequired = "pin_required"
    case rateLimited = "rate_limited"
    case unknownCommand = "unknown_command"
    case unsupported
    case failed
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CommandErrorCode(rawValue: raw) ?? .unknown
    }
}

/// The answer to POST /v1/command.
public struct CommandResponse: Decodable, Sendable, Equatable {
    public var ok: Bool
    public var result: CommandResult?
    public var message: String?
    public var error: CommandErrorCode?
    public var state: ServiceState?
    public var climateRequestId: String?

    public init(ok: Bool, result: CommandResult? = nil, message: String? = nil, error: CommandErrorCode? = nil, state: ServiceState? = nil) {
        self.ok = ok
        self.result = result
        self.message = message
        self.error = error
        self.state = state
    }

    private enum CodingKeys: String, CodingKey { case ok, result, message, error, state, climateRequestId }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        result = try c.decodeIfPresent(CommandResult.self, forKey: .result)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        error = try c.decodeIfPresent(CommandErrorCode.self, forKey: .error)
        state = try c.decodeIfPresent(ServiceState.self, forKey: .state)
        climateRequestId = try c.decodeIfPresent(String.self, forKey: .climateRequestId)
    }

    /// The car did it, or was already there.
    public var isDone: Bool { ok && (result == .success || result == .alreadyDone) }
    public var isPending: Bool { result == .pending }
}

public extension Command {
    /// What to say when it worked.
    var doneText: String {
        switch self {
        case let .climate(on, tempC):
            if on { return tempC.map { "Requested climate at \($0)°." } ?? "Climate start requested." }
            return "Climate stop requested."
        case .scheduleClimate: return "Climate timer set."
        case .cancelClimateTimer: return "Climate timer cancelled."
        case let .lock(locked): return locked ? "Locked." : "Unlocked."
        case let .windows(open): return open ? "Windows are opening." : "Windows are closing."
        case let .trunk(open): return open ? "Trunk is open." : "Trunk is closed."
        case let .seatHeat(driver, passenger): return Self.seats("heat", driver, passenger)
        case let .seatVent(driver, passenger): return Self.seats("ventilation", driver, passenger)
        case let .steeringHeat(on): return on ? "Steering wheel heat is on." : "Steering wheel heat is off."
        case .chargeSchedule: return "Schedule request accepted. Check the reported plan."
        case let .chargeLimit(percent, _): return "Requested a charge limit of \(percent)%. Check the reported limit."
        case .flash: return "Lights flashed."
        case .horn: return "Horn sounded."
        case .find: return "Lights flashing and horn sounding."
        case .refresh: return "Read the car again."
        }
    }

    private static func seats(_ what: String, _ driver: Int?, _ passenger: Int?) -> String {
        var parts: [String] = []
        if let driver { parts.append("driver seat \(what) " + (driver == 0 ? "off" : "at level \(driver)")) }
        if let passenger { parts.append("passenger seat \(what) " + (passenger == 0 ? "off" : "at level \(passenger)")) }
        guard !parts.isEmpty else { return "Done." }
        let sentence = parts.joined(separator: ", ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst() + "."
    }

    var alreadyText: String {
        switch self {
        case let .climate(on, _): return on ? "Start acknowledged." : "Stop acknowledged."
        case let .lock(locked): return locked ? "Already locked." : "Already unlocked."
        case let .windows(open): return open ? "Windows are already open." : "Windows are already closed."
        case let .trunk(open): return open ? "Trunk is already open." : "Trunk is already closed."
        case .steeringHeat(let on): return on ? "Steering wheel heat is already on." : "Steering wheel heat is already off."
        default: return "Already done."
        }
    }
}

public extension CommandResponse {
    static let pendingText = "Sent. The car is still answering."

    /// One short sentence in plain words, for the screen and for Siri.
    func summary(for command: Command) -> String {
        if let error, !(ok && result != nil && result != .failed) {
            switch error {
            case .pinRequired: return "Save the control PIN in the app first."
            case .notSignedIn: return "The service is not signed in to the car. Sign in from the app."
            case .rateLimited: return message ?? "Too many commands. Try again in a moment."
            case .unknownCommand: return "The service does not know that command."
            case .unsupported: return message ?? "This car does not have that."
            case .failed, .unknown: break
            }
        }
        switch result {
        case .success:
            if command.type == "refresh", let message { return message }
            return command.doneText
        case .alreadyDone: return command.alreadyText
        case .pending: return Self.pendingText
        case .cooldown: return message ?? "The car was woken a moment ago. Try again in a few minutes."
        case .failed: return message ?? "The car did not do it."
        case .unknown, .none:
            if let message { return message }
            return ok ? command.doneText : "The car did not do it."
        }
    }
}

/// The Worker matches the reading and request using its own clock.
public struct ClimateRequest: Equatable, Sendable {
    public let on: Bool
    public var id: String?

    public init(on: Bool, id: String? = nil) {
        self.on = on
        self.id = id
    }

    public func confirmed(by climate: ServiceState.Climate?) -> Bool {
        guard let id else { return false }
        return climate?.confirmedRequestId == id && climate?.on == on
    }
}

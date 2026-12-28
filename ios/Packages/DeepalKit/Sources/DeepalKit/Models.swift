import Foundation

// MARK: - Tolerant enums
// The service may add values later; an unknown raw value decodes to .unknown instead of failing the whole state.

public enum SessionStatus: String, Codable, Sendable, Equatable {
    case ok, expired, none, unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SessionStatus(rawValue: raw) ?? .unknown
    }
}

public enum ChargeState: String, Codable, Sendable, Equatable {
    case scheduled
    case unplugged
    case plugged
    case chargingAC = "charging_ac"
    case chargingDC = "charging_dc"
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ChargeState(rawValue: raw) ?? .unknown
    }

    public var isCharging: Bool { self == .chargingAC || self == .chargingDC }
}

public struct AccountRegion: Codable, Sendable, Equatable {
    public var country: String
    public var environment: String

    public init(country: String, environment: String) {
        self.country = country
        self.environment = environment
    }
}

// MARK: - State

/// GET /v1/state. Every field is optional: the car part is absent before the first read and any leaf can be null.
public struct ServiceState: Codable, Sendable, Equatable {
    public var region: AccountRegion?
    public var session: SessionStatus?
    public var supportReport: String?
    public var lastError: String?
    public var push: Bool?
    public var hasPin: Bool?
    public var vehicle: Vehicle?
    public var capabilities: Capabilities?
    public var secureControls: Capabilities?
    public var accessReportedAt: Int?
    public var accessReport: AccessReport?

    public struct AccessReport: Codable, Sendable, Equatable {
        public let id: String
        public let action: String
        public let at: Int
    }
    public var updatedAt: Int?
    public var polledAt: Int?
    public var awake: Bool?
    public var powerOn: Bool?
    public var odometerKm: Double?
    public var battery: Battery?
    public var fuel: Fuel?
    public var totalRangeKm: Double?
    public var locked: Bool?
    public var openings: Openings?
    public var climate: Climate?
    public var climateTimer: ClimateTimer?

    public struct ClimateTimer: Codable, Sendable, Equatable {
        public var status: String
        public var id: String?
        public var startAt: Int?
        public var tempC: Int?
        public var minutes: Int?

        public init(status: String, id: String? = nil, startAt: Int? = nil, tempC: Int? = nil, minutes: Int? = nil) {
            self.status = status
            self.id = id
            self.startAt = startAt
            self.tempC = tempC
            self.minutes = minutes
        }
    }
    public var comfort: Comfort?
    public var tires: Tires?
    public var warnings: Warnings?
    public var keyBatteryLow: Bool?

    public init() {}

    public struct Vehicle: Codable, Sendable, Equatable {
        public var name: String?
        public var series: String?
        public var plate: String?
        public var imageUrl: String?

        public init() {}
    }

    /// What the car can do, from the maker's own function list. Nil (the whole thing or a leaf) means not known.
    public struct Capabilities: Codable, Sendable, Equatable {
        public var climate: Bool?
        public var lock: Bool?
        public var windows: Bool?
        public var trunk: Bool?
        public var flashHorn: Bool?
        public var seatHeat: Sides?
        public var seatVent: Sides?
        public var steeringHeat: Bool?
        public var chargeLimit: Bool?
        public var chargeSchedule: Bool?
        public var fuel: Bool?

        public init() {}

        public struct Sides: Codable, Sendable, Equatable {
            public var driver: Bool?
            public var passenger: Bool?

            public init(driver: Bool? = nil, passenger: Bool? = nil) {
                self.driver = driver
                self.passenger = passenger
            }
        }
    }

    public struct ChargeSchedule: Codable, Sendable, Equatable {
        public var reportedAt: Int?
        public var enabled: Bool?
        public var editable: Bool?
        public var revision: String?
        public var start: String?
        public var end: String?
        public var timeZone: String?
    }

    public struct Battery: Codable, Sendable, Equatable {
        public var schedule: ChargeSchedule?
        public var limitPercent: Int?
        public var limitReportedAt: Int?
        public var percent: Double?
        public var rangeKm: Double?
        public var chargeState: ChargeState?
        public var charging: Bool?
        public var plugged: Bool?
        public var currentA: Double?
        public var minutesToFull: Int?

        public init() {}
    }

    public struct Fuel: Codable, Sendable, Equatable {
        public var percent: Double?
        public var rangeKm: Double?
    }

    public struct Openings: Codable, Sendable, Equatable {
        public var doors: Doors?
        public var windows: Windows?
        public var windowsUncertain: Bool?
        public var windowsConflict: Bool?
        public var trunk: Bool?
        public var hood: Bool?

        public struct Doors: Codable, Sendable, Equatable {
            public var driver: Bool?
            public var passenger: Bool?
            public var rearLeft: Bool?
            public var rearRight: Bool?
        }

        public struct Windows: Codable, Sendable, Equatable {
            public var frontLeft: Bool?
            public var frontRight: Bool?
            public var rearLeft: Bool?
            public var rearRight: Bool?
        }
    }

    public struct Climate: Codable, Sendable, Equatable {
        public var confirmedRequestId: String?
        public var failedRequestId: String?
        public var reportedAt: Int?
        public var on: Bool?
        public var targetC: Double?
        public var insideC: Double?
        public var outsideC: Double?
        public var humidityPercent: Double?
    }

    public struct Comfort: Codable, Sendable, Equatable {
        public var seatHeat: Seats?
        public var seatVent: Seats?
        public var steeringWheelHeat: Bool?

        public struct Seats: Codable, Sendable, Equatable {
            public var driver: Int?
            public var passenger: Int?
        }
    }

    public struct Tires: Codable, Sendable, Equatable {
        public var frontLeft: Tire?
        public var frontRight: Tire?
        public var rearLeft: Tire?
        public var rearRight: Tire?

        public struct Tire: Codable, Sendable, Equatable {
            public var bar: Double?
            public var alarm: Bool?

            public init() {}
        }
    }

    /// true = light on, false = off, nil = the car has not said (it only reports lights while it is on).
    public struct Warnings: Codable, Sendable, Equatable {
        public var battery12v: Bool?
        public var tpms: Bool?
        public var abs: Bool?
        public var brakeFluid: Bool?
        public var brake: Bool?
        public var eps: Bool?
        public var powerLimit: Bool?
        public var powerSystem: Bool?
        public var tractionBatteryLow: Bool?
    }
}

/// A control the app can offer, if the car has it.
public enum Feature: Sendable, CaseIterable {
    case climate, lock, windows, trunk, flashHorn
    case seatHeatDriver, seatHeatPassenger, seatVentDriver, seatVentPassenger
    case steeringHeat, chargeLimit
}

public extension ServiceState {
    /// False only when the car's own list says it lacks the feature. Not known counts as there, so nothing
    /// disappears because a list failed to load. The charge limit is the exception: it shows only when listed.
    func supports(_ feature: Feature) -> Bool {
        let c = capabilities
        switch feature {
        case .climate: return c?.climate ?? true
        case .lock: return secureControls?.lock ?? c?.lock ?? true
        case .windows: return secureControls?.windows ?? c?.windows ?? true
        case .trunk: return secureControls?.trunk ?? c?.trunk ?? true
        case .flashHorn: return c?.flashHorn ?? true
        case .seatHeatDriver: return c?.seatHeat?.driver ?? true
        case .seatHeatPassenger: return c?.seatHeat?.passenger ?? true
        case .seatVentDriver: return c?.seatVent?.driver ?? true
        case .seatVentPassenger: return c?.seatVent?.passenger ?? true
        case .steeringHeat: return c?.steeringHeat ?? true
        case .chargeLimit: return c?.chargeLimit ?? false
        }
    }

    /// Position is a reading, never permission to remove the other direction.
    func accessChoices(for feature: Feature) -> [ProtectedAction] {
        guard session == .ok, supports(feature) else { return [] }
        switch feature {
        case .lock: return [.lock, .unlock]
        case .windows: return [.closeWindows, .openWindows]
        case .trunk: return [.closeTrunk, .openTrunk]
        default: return []
        }
    }

    /// Age out cached positions even when a foreground refresh fails.
    func accessDisplay(at now: Date) -> Self {
        if session == .ok, let at = accessReportedAt, let report = updatedAt,
           at > 0, at <= report, TimeInterval(report) <= now.timeIntervalSince1970,
           now.timeIntervalSince1970 - TimeInterval(at) < 900 { return self }
        var display = self
        display.locked = nil
        display.openings = nil
        display.accessReport = nil
        return display
    }

    /// Signed out of the car: the banner and the sign-in flow apply.
    var needsSignIn: Bool { session == .expired || session == SessionStatus.none }

    /// The service has read the car at least once.
    var hasReading: Bool {
        updatedAt != nil || battery != nil || fuel != nil || totalRangeKm != nil || locked != nil || climate != nil
            || tires != nil || openings != nil
    }

    var updatedDate: Date? { updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    func showsChargeFlow(at now: Date) -> Bool {
        guard session == .ok, let updatedDate, updatedDate <= now, !Format.isStale(updatedAt, now: now),
              let percent = battery?.percent, percent > 0, percent < 100,
              isCharging, battery?.plugged != false else { return false }
        switch battery?.chargeState {
        case .scheduled, .unplugged, .plugged: return false
        default: return true
        }
    }

    var isCharging: Bool {
        if let charging = battery?.charging { return charging }
        return battery?.chargeState?.isCharging ?? false
    }

    var isPlugged: Bool {
        if let plugged = battery?.plugged { return plugged }
        guard let s = battery?.chargeState else { return false }
        return s != .unplugged && s != .unknown
    }

    // A cached state from before paired readings were available is unverified.
    var windowPositionUncertain: Bool {
        openings?.windowsUncertain ?? (secureControls?.windows == true)
    }

    var windowsOpen: Bool? {
        guard !windowPositionUncertain, let w = openings?.windows else { return nil }
        let values = [w.frontLeft, w.frontRight, w.rearLeft, w.rearRight]
        if values.contains(true) { return true }
        return values.contains(nil) ? nil : false
    }

    var anyWindowOpen: Bool { windowsOpen == true }

    /// Human names of everything that is open, empty when all is closed or unknown.
    var openItems: [String] {
        var items: [String] = []
        if let d = openings?.doors {
            if d.driver == true { items.append("Driver door") }
            if d.passenger == true { items.append("Passenger door") }
            if d.rearLeft == true { items.append("Rear left door") }
            if d.rearRight == true { items.append("Rear right door") }
        }
        // Keep individually verified warnings when another window is uncertain.
        if let w = openings?.windows, openings?.windowsUncertain != nil || !windowPositionUncertain {
            if w.frontLeft == true { items.append("Front left window") }
            if w.frontRight == true { items.append("Front right window") }
            if w.rearLeft == true { items.append("Rear left window") }
            if w.rearRight == true { items.append("Rear right window") }
        }
        if openings?.trunk == true { items.append("Trunk") }
        if openings?.hood == true { items.append("Hood") }
        return items
    }

    /// Lights that are on right now.
    var activeWarnings: [WarningKind] {
        guard let w = warnings else { return [] }
        return WarningKind.allCases.filter { w.value(for: $0) == true }
    }

    /// Every light is null: the car is off and has not said.
    var warningsUnknown: Bool {
        guard let w = warnings else { return true }
        return WarningKind.allCases.allSatisfy { w.value(for: $0) == nil }
    }
}

public enum WarningKind: String, CaseIterable, Sendable, Identifiable {
    case battery12v, tpms, abs, brakeFluid, brake, eps, powerLimit, powerSystem, tractionBatteryLow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .battery12v: "12 V battery"
        case .tpms: "Tire pressure system"
        case .abs: "ABS"
        case .brakeFluid: "Brake fluid"
        case .brake: "Brakes"
        case .eps: "Power steering"
        case .powerLimit: "Power limited"
        case .powerSystem: "Power system"
        case .tractionBatteryLow: "Traction battery low"
        }
    }
}

public extension ServiceState.Warnings {
    func value(for kind: WarningKind) -> Bool? {
        switch kind {
        case .battery12v: battery12v
        case .tpms: tpms
        case .abs: abs
        case .brakeFluid: brakeFluid
        case .brake: brake
        case .eps: eps
        case .powerLimit: powerLimit
        case .powerSystem: powerSystem
        case .tractionBatteryLow: tractionBatteryLow
        }
    }
}

// MARK: - Events

/// One entry of GET /v1/events.
public struct ServiceEvent: Codable, Sendable, Hashable, Identifiable {
    public var t: Int
    public var id: String
    public var title: String
    public var body: String?
    public var urgent: Bool?

    public init(t: Int, id: String, title: String, body: String? = nil, urgent: Bool? = nil) {
        self.t = t
        self.id = id
        self.title = title
        self.body = body
        self.urgent = urgent
    }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(t)) }
    public var isUrgent: Bool { urgent ?? false }

    /// The service ID identifies an alert category, so multiple occurrences
    /// of that category can appear in the same history.
    public static func recentUnique(_ events: [ServiceEvent]) -> [ServiceEvent] {
        var seen = Set<ServiceEvent>()
        return events.filter { seen.insert($0).inserted }.sorted { $0.t > $1.t }
    }
}

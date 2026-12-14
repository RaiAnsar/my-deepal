import Foundation

/// GET/PUT /v1/settings.
public struct ServiceSettings: Codable, Sendable, Equatable {
    public var alerts: [String: Bool]
    public var fullPercent: Int
    public var parkedGraceMin: Int
    public var tireMinBar: Double
    public var lowBatteryPercent: Int
    public var lowFuelPercent: Int
    public var heatC: Int
    public var coolC: Int
    public var climateMinutes: Int

    public static let defaults = ServiceSettings(
        alerts: [:], fullPercent: 99, parkedGraceMin: 10, tireMinBar: 2.2,
        lowBatteryPercent: 20, lowFuelPercent: 15, heatC: 26, coolC: 20, climateMinutes: 30
    )

    public init(
        alerts: [String: Bool], fullPercent: Int, parkedGraceMin: Int, tireMinBar: Double,
        lowBatteryPercent: Int, lowFuelPercent: Int, heatC: Int, coolC: Int, climateMinutes: Int
    ) {
        self.alerts = alerts
        self.fullPercent = fullPercent
        self.parkedGraceMin = parkedGraceMin
        self.tireMinBar = tireMinBar
        self.lowBatteryPercent = lowBatteryPercent
        self.lowFuelPercent = lowFuelPercent
        self.heatC = heatC
        self.coolC = coolC
        self.climateMinutes = climateMinutes
    }

    private enum CodingKeys: String, CodingKey {
        case alerts, fullPercent, parkedGraceMin, tireMinBar, lowBatteryPercent, lowFuelPercent, heatC, coolC, climateMinutes
    }

    /// Missing or null values fall back to the defaults, so a newer or older service never breaks the screen.
    public init(from decoder: any Decoder) throws {
        let d = Self.defaults
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alerts = try c.decodeIfPresent([String: Bool].self, forKey: .alerts) ?? [:]
        fullPercent = try c.decodeIfPresent(Int.self, forKey: .fullPercent) ?? d.fullPercent
        parkedGraceMin = try c.decodeIfPresent(Int.self, forKey: .parkedGraceMin) ?? d.parkedGraceMin
        tireMinBar = try c.decodeIfPresent(Double.self, forKey: .tireMinBar) ?? d.tireMinBar
        lowBatteryPercent = try c.decodeIfPresent(Int.self, forKey: .lowBatteryPercent) ?? d.lowBatteryPercent
        lowFuelPercent = try c.decodeIfPresent(Int.self, forKey: .lowFuelPercent) ?? d.lowFuelPercent
        heatC = try c.decodeIfPresent(Int.self, forKey: .heatC) ?? d.heatC
        coolC = try c.decodeIfPresent(Int.self, forKey: .coolC) ?? d.coolC
        climateMinutes = try c.decodeIfPresent(Int.self, forKey: .climateMinutes) ?? d.climateMinutes
    }

    public func isAlertOn(_ id: String) -> Bool { alerts[id] ?? true }

    /// Apply a patch locally, the way the service will.
    public mutating func apply(_ patch: SettingsPatch) {
        if let v = patch.fullPercent { fullPercent = v }
        if let v = patch.parkedGraceMin { parkedGraceMin = v }
        if let v = patch.tireMinBar { tireMinBar = v }
        if let v = patch.lowBatteryPercent { lowBatteryPercent = v }
        if let v = patch.lowFuelPercent { lowFuelPercent = v }
        if let v = patch.heatC { heatC = v }
        if let v = patch.coolC { coolC = v }
        if let v = patch.climateMinutes { climateMinutes = v }
        for (id, on) in patch.alerts ?? [:] { alerts[id] = on }
    }
}

/// PUT /v1/settings body: only the keys that are set are sent.
public struct SettingsPatch: Encodable, Sendable, Equatable {
    public var alerts: [String: Bool]?
    public var fullPercent: Int?
    public var parkedGraceMin: Int?
    public var tireMinBar: Double?
    public var lowBatteryPercent: Int?
    public var lowFuelPercent: Int?
    public var heatC: Int?
    public var coolC: Int?
    public var climateMinutes: Int?

    public init(
        alerts: [String: Bool]? = nil, fullPercent: Int? = nil, parkedGraceMin: Int? = nil, tireMinBar: Double? = nil,
        lowBatteryPercent: Int? = nil, lowFuelPercent: Int? = nil, heatC: Int? = nil, coolC: Int? = nil,
        climateMinutes: Int? = nil
    ) {
        self.alerts = alerts
        self.fullPercent = fullPercent
        self.parkedGraceMin = parkedGraceMin
        self.tireMinBar = tireMinBar
        self.lowBatteryPercent = lowBatteryPercent
        self.lowFuelPercent = lowFuelPercent
        self.heatC = heatC
        self.coolC = coolC
        self.climateMinutes = climateMinutes
    }
}

/// Plain names for the alert switches.
public struct AlertInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
}

public enum AlertCatalog {
    public static let all: [AlertInfo] = [
        AlertInfo(id: "charge_complete", title: "Fully charged", detail: "Charging ended with the plug in and the battery at the top."),
        AlertInfo(id: "charge_interrupted", title: "Charging stopped early", detail: "Charging ended with the plug in below the top, such as a power cut."),
        AlertInfo(id: "charge_started", title: "Charging started", detail: "Charging began or resumed."),
        AlertInfo(id: "left_unlocked", title: "Left unlocked", detail: "The car has been parked and unlocked for a while."),
        AlertInfo(id: "left_open", title: "Left open", detail: "A door, window, the trunk or the hood is open while parked."),
        AlertInfo(id: "tire_pressure", title: "Tire pressure", detail: "The car raised a tire alarm or a tire is under the minimum."),
        AlertInfo(id: "warning_light", title: "Warning light", detail: "A warning light stayed on while the car was running."),
        AlertInfo(id: "low_battery", title: "Low battery", detail: "The battery is low and the car is not plugged in."),
        AlertInfo(id: "low_fuel", title: "Low fuel", detail: "The fuel level is low."),
        AlertInfo(id: "key_battery", title: "Key fob battery low", detail: "The car says the key battery is running down."),
        AlertInfo(id: "cabin_ready", title: "Cabin ready", detail: "The cabin reached the temperature you started."),
        AlertInfo(id: "connection_lost", title: "Connection lost", detail: "The car session ended, usually because of a sign-in elsewhere."),
        AlertInfo(id: "command_failed", title: "Command failed", detail: "A command you sent did not go through."),
    ]

    public static func info(for id: String) -> AlertInfo {
        if let known = all.first(where: { $0.id == id }) { return known }
        let words = id.replacingOccurrences(of: "_", with: " ")
        return AlertInfo(id: id, title: words.prefix(1).uppercased() + words.dropFirst(), detail: "")
    }

    /// Known alerts first in the usual order, then any the service added later.
    public static func ordered(including ids: some Collection<String>) -> [AlertInfo] {
        let known = all.map(\.id)
        let extra = ids.filter { !known.contains($0) }.sorted()
        return all + extra.map { info(for: $0) }
    }
}

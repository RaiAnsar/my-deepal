import DeepalKit
import Foundation

/// Offline stand-in for the service: serves the saved responses from ios/Fixtures and never touches a network.
actor FixtureAPI: ServiceAPI {
    private var current: ServiceState
    private var currentSettings: ServiceSettings
    private let variant: String?

    init() {
        func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        var state = load("state", as: ServiceState.self) ?? ServiceState()
        // The fixture is a day old; show it as freshly read so the screen looks the way it does in use.
        let now = Int(Date().timeIntervalSince1970)
        state.updatedAt = now - 130
        state.polledAt = now - 128
        state.climateTimer = .init(status: "idle")
        state.vehicle?.imageUrl = nil // the fixture's address is a dead placeholder; show the symbol fallback at once
        // -fixtureVariant <name> shows the other states of the screen: expired, none, empty, error, stale, alarm,
        // full (a car with no function list, so every control shows) and parked (unplugged, seats in use).
        let args = ProcessInfo.processInfo.arguments
        variant = args.firstIndex(of: "-fixtureVariant").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        switch variant {
        case "bev":
            state.capabilities = state.capabilities ?? .init()
            state.capabilities?.fuel = false
            state.fuel = nil
            state.totalRangeKm = state.battery?.rangeKm
            state.battery?.chargeState = .chargingDC
            state.battery?.plugged = true
            state.battery?.charging = true
            state.battery?.percent = 63
        case "expired": state.session = .expired
        case "none": state = ServiceState(); state.session = SessionStatus.none
        case "empty": state = ServiceState(); state.session = .ok; state.vehicle = ServiceState.Vehicle()
        case "stale": state.updatedAt = now - 3 * 3600
        case "full": state.capabilities = nil
        case "windowConflict", "windowUnknown":
            state.capabilities = nil
            state.openings?.windowsUncertain = true
            state.openings?.windowsConflict = variant == "windowConflict"
            state.openings?.windows = nil
        case "parked":
            state.battery?.charging = false
            state.battery?.chargeState = .unplugged
            state.battery?.plugged = false
            state.battery?.percent = 100
            state.battery?.rangeKm = 166
            state.battery?.minutesToFull = nil
            state.totalRangeKm = 764
            state.awake = false
            state.comfort?.seatVent?.driver = 2
            state.comfort?.seatHeat?.passenger = 1
            state.climate?.outsideC = 31
        case "open":
            state.locked = false
            state.openings?.doors?.driver = true
            state.openings?.windows?.frontLeft = true
            state.openings?.trunk = true
        case "alarm":
            state.locked = false
            state.battery?.charging = false
            state.battery?.chargeState = .unplugged
            state.battery?.plugged = false
            state.battery?.percent = 14
            state.battery?.rangeKm = 23
            state.totalRangeKm = 621
            state.battery?.minutesToFull = nil
            state.tires?.frontLeft?.bar = 1.9
            state.tires?.frontLeft?.alarm = true
            state.warnings?.abs = true
            state.warnings?.battery12v = true
            state.warnings?.tpms = false
            state.openings?.windows?.frontLeft = true
            state.openings?.trunk = true
            state.climate?.on = true
            state.keyBatteryLow = true
        default: break
        }
        state.climate?.reportedAt = state.updatedAt
        state.accessReportedAt = state.updatedAt
        state.region = AccountRegion(country: "PK", environment: "release_ase")
        if variant == "charging" {
            state.capabilities?.chargeLimit = true
            state.capabilities?.chargeSchedule = true
            state.battery?.limitPercent = 85
            state.battery?.schedule = try? JSONDecoder().decode(ServiceState.ChargeSchedule.self,
                from: Data(#"{"enabled":false,"editable":true,"revision":"fixture"}"#.utf8))
        }
        current = state
        currentSettings = load("settings", as: ServiceSettings.self) ?? .defaults
    }

    func state() async throws -> ServiceState {
        if variant == "error" { throw APIError.network("Could not reach the service. Check the address in Settings.") }
        return current
    }

    func command(_ command: Command, waitSeconds: Int?) async throws -> CommandResponse {
        try? await Task.sleep(for: .milliseconds(600))
        switch command {
        case let .scheduleClimate(startAt, tempC, minutes):
            current.climateTimer = .init(status: "scheduled", id: UUID().uuidString, startAt: startAt, tempC: tempC, minutes: minutes)
        case .cancelClimateTimer:
            current.climateTimer = .init(status: "idle")
        case let .climate(on, tempC):
            if !on { current.climateTimer = .init(status: "idle") }
            current.climate?.reportedAt = Int(Date().timeIntervalSince1970) + 1
            current.climate?.on = on
            if let tempC { current.climate?.targetC = Double(tempC) }
        case let .lock(locked): current.locked = locked
        case let .windows(open):
            current.openings?.windows?.frontLeft = open
            current.openings?.windows?.frontRight = open
            current.openings?.windows?.rearLeft = open
            current.openings?.windows?.rearRight = open
        case let .trunk(open): current.openings?.trunk = open
        case let .seatHeat(driver, passenger):
            if let driver { current.comfort?.seatHeat?.driver = driver }
            if let passenger { current.comfort?.seatHeat?.passenger = passenger }
        case let .seatVent(driver, passenger):
            if let driver { current.comfort?.seatVent?.driver = driver }
            if let passenger { current.comfort?.seatVent?.passenger = passenger }
        case let .steeringHeat(on): current.comfort?.steeringWheelHeat = on
        case .chargeSchedule, .chargeLimit, .flash, .horn, .find, .refresh: break
        }
        var response = CommandResponse(ok: true, result: .success, state: current)
        if command.type == "climate" {
            let id = UUID().uuidString
            current.climate?.confirmedRequestId = id
            response.climateRequestId = id
            response.state = current
        }
        return response
    }

    private var sampleHistory: [EnergyReading]?

    func history() async throws -> [EnergyReading] {
        if variant == "error" { throw APIError.network("No internet connection.") }
        if variant == "empty" || variant == "none" { return [] }
        if let sampleHistory { return sampleHistory }
        let calendar = Calendar.current
        let now = Date()
        if variant == "firstCharge" {
            let row = EnergyReading(t: Int(now.timeIntervalSince1970) - 60, percent: 68, power: false,
                                    charge: .chargingAC, odometerKm: 1055.9)
            sampleHistory = [row]
            return [row]
        }
        if variant == "fuel" {
            let end = Int(now.timeIntervalSince1970)
            func reading(_ minutes: Int, _ km: Double, _ level: Double, _ fuel: Int,
                         on: Bool = false, engine: Bool = false, charge: ChargeState = .unplugged) -> EnergyReading {
                let t = end - minutes * 60
                return EnergyReading(t: t, percent: level, power: on, charge: charge, odometerKm: km,
                                     driveReportedAt: t, fuelPercent: fuel, engineRunning: engine)
            }
            let rows = [
                reading(0, 1055.9, 66, 67),
                reading(6, 1050, 72, 67, on: true),
                reading(12, 1043.5, 76, 67, on: true),
                reading(14, 1043.5, 76, 67),
                reading(42, 1043.5, 66, 67, charge: .chargingAC),
                reading(44, 1043.5, 66, 67),
                reading(50, 1043.5, 66, 23),
                reading(56, 1039, 68, 24, on: true, engine: true),
                reading(60, 1035.1, 70, 24)
            ]
            sampleHistory = rows
            return rows
        }
        if variant == "recovered" {
            let end = Int(now.timeIntervalSince1970)
            let span = min(8 * 3600, Int(now.timeIntervalSince(calendar.startOfDay(for: now))))
            let start = end - max(10, span)
            let rows: [EnergyReading] = [
                .init(t: end, percent: 60, power: true, charge: .unplugged, odometerKm: 1055.9),
                .init(t: end - 2, percent: 60, power: false, charge: .scheduled, odometerKm: 1055.9),
                .init(t: start + 2, percent: 71, power: false, charge: .unplugged, odometerKm: 1043.4),
                .init(t: start, percent: 71, power: true, charge: .unplugged, odometerKm: 1043.4),
            ]
            sampleHistory = rows
            return rows
        }
        var rows: [EnergyReading] = []
        var km = 1055.9
        // Build backwards so the newest odometer matches the dashboard.
        for day in 0..<14 {
            let base = calendar.date(byAdding: .day, value: -day, to: now)!
            let midnight = calendar.startOfDay(for: base)
            let offset = day == 0 ? min(16 * 3600, Int(now.timeIntervalSince(midnight))) : 18 * 3600
            let end = Int(midnight.timeIntervalSince1970) + offset
            let first = 8 + day % 5
            let second = 5 + day % 3
            let distance = Double(18 + day % 6)
            func add(_ seconds: Int, _ level: Int, _ power: Bool = false, _ charge: ChargeState = .unplugged) {
                let t = end - seconds
                if t >= Int(midnight.timeIntervalSince1970) {
                    rows.append(.init(t: t, percent: Double(level), power: power, charge: charge, odometerKm: km))
                }
            }
            if day == 0 && current.isCharging {
                add(0, 68, false, .chargingAC)
                add(1500, 60, false, .chargingAC)
            } else {
                add(0, 60)
            }
            add(1800, 60)
            add(2800, 60 + second, true)
            km -= 10.4
            add(3000, 60 + second)
            add(5300, 60 + second)
            add(7500, 60 + second + first, true)
            km -= distance
            add(7700, 60 + second + first)
            if day % 2 == 1 {
                add(8300, 60 + second + first, false, .plugged)
                add(9900, 72, false, .chargingDC)
                add(11500, 60, false, .chargingDC)
                add(11600, 60)
            }
        }
        sampleHistory = rows
        return rows
    }

    func events(limit: Int) async throws -> [ServiceEvent] {
        let now = Int(Date().timeIntervalSince1970)
        return [
            ServiceEvent(t: now - 1500, id: "charge_started", title: "Charging started", body: "Plugged in at 41 %.", urgent: false),
            ServiceEvent(t: now - 86_400, id: "charge_complete", title: "Fully charged", body: "The battery reached 99 %.", urgent: false),
            ServiceEvent(t: now - 190_000, id: "left_unlocked", title: "Left unlocked", body: "Parked and unlocked for 10 minutes.", urgent: true),
        ]
    }

    func settings() async throws -> ServiceSettings { currentSettings }

    func updateSettings(_ patch: SettingsPatch) async throws -> ServiceSettings {
        currentSettings.apply(patch)
        return currentSettings
    }

    func setPIN(_ pin: String) async throws { current.hasPin = true }
    func requestLoginCode(contact: APIClient.LoginContact, region: AccountRegion) async throws -> String { "fixture" }
    func verifyLogin(code: String, challenge: String?) async throws -> ServiceState { current }
    func registerDevice(token: String, environment: String, liveActivityStartToken: String?) async throws {}
    func registerLiveActivity(token: String, environment: String?, deviceToken: String?) async throws {}
}

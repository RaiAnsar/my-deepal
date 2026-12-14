#if DEBUG
import DeepalKit
import Foundation

/// DEBUG stand-in for the service: serves the saved responses from ios/Fixtures and never touches a network.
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
        state.vehicle?.imageUrl = nil // the fixture's address is a dead placeholder; show the symbol fallback at once
        // -fixtureVariant <name> shows the other states of the screen: expired, none, empty, error, stale, alarm,
        // full (a car with no function list, so every control shows) and parked (unplugged, seats in use).
        let args = ProcessInfo.processInfo.arguments
        variant = args.firstIndex(of: "-fixtureVariant").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        switch variant {
        case "expired": state.session = .expired
        case "none": state = ServiceState(); state.session = SessionStatus.none
        case "empty": state = ServiceState(); state.session = .ok; state.vehicle = ServiceState.Vehicle()
        case "stale": state.updatedAt = now - 3 * 3600
        case "full": state.capabilities = nil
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
        case "alarm":
            state.locked = false
            state.battery?.charging = false
            state.battery?.chargeState = .unplugged
            state.battery?.plugged = false
            state.battery?.percent = 14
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
        case let .climate(on, tempC):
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
        case .chargeLimit, .flash, .horn, .find, .refresh: break
        }
        return CommandResponse(ok: true, result: .success, state: current)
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
    func requestLoginCode(email: String) async throws {}
    func verifyLogin(code: String) async throws -> ServiceState { current }
    func registerDevice(token: String, environment: String, liveActivityStartToken: String?) async throws {}
    func registerLiveActivity(token: String, environment: String?) async throws {}
}
#endif

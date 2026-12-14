import AppIntents
import DeepalKit
import Foundation

// MARK: Climate

struct HeatUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Heat Up"
    static let description = IntentDescription("Turns the climate on at your heat preset.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let presets = await IntentRunner.presets()
        return .result(dialog: await IntentRunner.perform(.climate(on: true, tempC: presets.heatC)))
    }
}

struct CoolDownIntent: AppIntent {
    static let title: LocalizedStringResource = "Cool Down"
    static let description = IntentDescription("Turns the climate on at your cool preset.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let presets = await IntentRunner.presets()
        return .result(dialog: await IntentRunner.perform(.climate(on: true, tempC: presets.coolC)))
    }
}

struct StartClimateIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Climate"
    static let description = IntentDescription("Turns the climate on, optionally at a temperature from 18 to 32 degrees.")

    @Parameter(title: "Temperature", description: "Degrees Celsius, 18 to 32.", inclusiveRange: (18, 32))
    var temperature: Int?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target: Int
        if let temperature {
            target = temperature
        } else if let cached = ConfigStore.shared.cachedState()?.state.climate?.targetC {
            target = Int(cached.rounded())
        } else {
            target = await IntentRunner.presets().heatC
        }
        return .result(dialog: await IntentRunner.perform(.climate(on: true, tempC: target)))
    }
}

struct StopClimateIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Climate"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.climate(on: false, tempC: nil)))
    }
}

// MARK: Locks and openings

struct LockCarIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.lock(locked: true)))
    }
}

struct UnlockCarIntent: AppIntent {
    static let title: LocalizedStringResource = "Unlock"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.lock(locked: false)))
    }
}

struct OpenWindowsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Windows"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.windows(open: true)))
    }
}

struct CloseWindowsIntent: AppIntent {
    static let title: LocalizedStringResource = "Close Windows"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.windows(open: false)))
    }
}

struct OpenTrunkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Trunk"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.trunk(open: true)))
    }
}

// MARK: Questions

struct BatteryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Battery Status"
    static let description = IntentDescription("Says the battery level, the range and the time to full.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let answer = await IntentRunner.currentState() else { return .result(dialog: IntentRunner.notConfigured) }
        var text = Spoken.battery(answer.state)
        if answer.isCached, answer.state.battery?.percent != nil { text = "I could not reach the service. The last reading was: " + text }
        else if answer.state.battery?.percent == nil, let failure = answer.failure { text = failure }
        return .result(dialog: IntentRunner.dialog(text))
    }
}

struct IsLockedIntent: AppIntent {
    static let title: LocalizedStringResource = "Is It Locked"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let answer = await IntentRunner.currentState() else { return .result(dialog: IntentRunner.notConfigured) }
        var text = Spoken.locked(answer.state)
        if answer.isCached, answer.state.locked != nil { text += " That is the last reading, the service did not answer." }
        else if answer.state.locked == nil, let failure = answer.failure { text = failure }
        return .result(dialog: IntentRunner.dialog(text))
    }
}

struct FindMyCarIntent: AppIntent {
    static let title: LocalizedStringResource = "Find My Car"
    static let description = IntentDescription("Flashes the lights and sounds the horn.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.find))
    }
}

// MARK: Comfort (no spoken phrases; available in Shortcuts)

struct SeatHeatIntent: AppIntent {
    static let title: LocalizedStringResource = "Seat Heating"

    @Parameter(title: "Seat", default: .driver)
    var who: SeatSide

    @Parameter(title: "Level", description: "0 is off, 3 is hottest.", default: 2, inclusiveRange: (0, 3))
    var level: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$who) seat heating to \(\.$level)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let command: Command = switch who {
        case .driver: .seatHeat(driver: level, passenger: nil)
        case .passenger: .seatHeat(driver: nil, passenger: level)
        case .both: .seatHeat(driver: level, passenger: level)
        }
        return .result(dialog: await IntentRunner.perform(command))
    }
}

struct SteeringWheelHeatIntent: AppIntent {
    static let title: LocalizedStringResource = "Steering Wheel Heat"

    @Parameter(title: "On", default: true)
    var on: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn steering wheel heat \(\.$on)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: await IntentRunner.perform(.steeringHeat(on: on)))
    }
}

// MARK: Siri phrases

struct DeepalShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: HeatUpIntent(), phrases: ["Heat up \(.applicationName)", "Warm up \(.applicationName)"], shortTitle: "Heat Up", systemImageName: "flame.fill")
        AppShortcut(intent: CoolDownIntent(), phrases: ["Cool down \(.applicationName)"], shortTitle: "Cool Down", systemImageName: "snowflake")
        AppShortcut(intent: StartClimateIntent(), phrases: ["Start climate in \(.applicationName)"], shortTitle: "Start Climate", systemImageName: "fan")
        AppShortcut(intent: StopClimateIntent(), phrases: ["Stop climate in \(.applicationName)"], shortTitle: "Stop Climate", systemImageName: "fan.slash")
        AppShortcut(intent: LockCarIntent(), phrases: ["Lock \(.applicationName)"], shortTitle: "Lock", systemImageName: "lock.fill")
        AppShortcut(intent: UnlockCarIntent(), phrases: ["Unlock \(.applicationName)"], shortTitle: "Unlock", systemImageName: "lock.open.fill")
        AppShortcut(intent: BatteryStatusIntent(), phrases: ["Battery status in \(.applicationName)", "How is the battery in \(.applicationName)"], shortTitle: "Battery Status", systemImageName: "battery.100percent.bolt")
        AppShortcut(intent: IsLockedIntent(), phrases: ["Is \(.applicationName) locked"], shortTitle: "Is It Locked", systemImageName: "lock.shield.fill")
        AppShortcut(intent: FindMyCarIntent(), phrases: ["Find \(.applicationName)", "Find my car in \(.applicationName)"], shortTitle: "Find My Car", systemImageName: "location.fill")
        AppShortcut(intent: OpenWindowsIntent(), phrases: ["Open windows in \(.applicationName)"], shortTitle: "Open Windows", systemImageName: "car.side.fill")
    }
}

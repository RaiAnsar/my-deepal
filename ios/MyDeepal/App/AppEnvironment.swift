import DeepalKit
import Foundation

enum AppEnvironment {
    static var store: ConfigStore { .shared }

    /// "development" or "production": the APNs environment this build registers with (build setting APS_ENVIRONMENT).
    static var apsEnvironment: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "APSEnvironment") as? String
        return value == "production" ? "production" : "development"
    }

    /// Copy the build-time address and token into the app group so the widgets and Siri intents can reach the service.
    static func bootstrap() {
        let info = Bundle.main
        store.saveBuildValues(
            url: info.object(forInfoDictionaryKey: "ServiceURL") as? String,
            token: info.object(forInfoDictionaryKey: "AppToken") as? String
        )
    }

    /// DEBUG only: launch with -fixture to show the saved service responses instead of using the network.
    static var isFixtureMode: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-fixture")
        #else
        return false
        #endif
    }

    static func makeAPI() -> (any ServiceAPI)? {
        #if DEBUG
        if isFixtureMode { return FixtureAPI() }
        #endif
        guard let config = store.config else { return nil }
        return APIClient(config: config)
    }
}

/// What the app needs from the service; APIClient is the real one, FixtureAPI the DEBUG stand-in.
protocol ServiceAPI: Sendable {
    func state() async throws -> ServiceState
    func command(_ command: Command, waitSeconds: Int?) async throws -> CommandResponse
    func history() async throws -> [EnergyReading]
    func events(limit: Int) async throws -> [ServiceEvent]
    func settings() async throws -> ServiceSettings
    func updateSettings(_ patch: SettingsPatch) async throws -> ServiceSettings
    func setPIN(_ pin: String) async throws
    func requestLoginCode(contact: APIClient.LoginContact, region: AccountRegion) async throws -> String
    func verifyLogin(code: String, challenge: String?) async throws -> ServiceState
    func registerDevice(token: String, environment: String, liveActivityStartToken: String?) async throws
    func registerLiveActivity(token: String, environment: String?, deviceToken: String?) async throws
}

extension APIClient: ServiceAPI {}

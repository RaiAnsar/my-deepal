import Foundation
import Testing
@testable import DeepalKit

@Suite struct ConfigStoreTests {
    private func store() -> ConfigStore { ConfigStore(suiteName: "deepalkit.tests.\(UUID().uuidString)") }

    @Test func urlNormalisation() {
        #expect(ConfigStore.url(from: "https://deepal.example.workers.dev/")?.absoluteString == "https://deepal.example.workers.dev")
        #expect(ConfigStore.url(from: " deepal.example.workers.dev ")?.absoluteString == "https://deepal.example.workers.dev")
        #expect(ConfigStore.url(from: "http://192.168.1.5:8787")?.absoluteString == "http://192.168.1.5:8787")
        #expect(ConfigStore.url(from: "") == nil)
        #expect(ConfigStore.url(from: "$(SERVICE_URL)") == nil)
        #expect(ConfigStore.url(from: "ftp://x.y") == nil)
    }

    @Test func overridesWinOverBuildValuesAndCanBeCleared() {
        let s = store()
        #expect(s.config == nil)
        s.saveBuildValues(url: "https://build.example", token: "build-token")
        #expect(s.config?.baseURL.absoluteString == "https://build.example")
        #expect(s.config?.token == "build-token")
        s.overrideURL = "https://mine.example"
        s.overrideToken = "my-token"
        #expect(s.config?.baseURL.absoluteString == "https://mine.example")
        #expect(s.config?.token == "my-token")
        // Launching again re-copies the build values and leaves the overrides alone.
        s.saveBuildValues(url: "https://build2.example", token: "t2")
        #expect(s.config?.token == "my-token")
        s.clearOverrides()
        #expect(s.config?.baseURL.absoluteString == "https://build2.example")
    }

    @Test func unexpandedBuildVariablesCountAsEmpty() {
        let s = store()
        s.saveBuildValues(url: "$(SERVICE_URL)", token: "$(APP_TOKEN)")
        #expect(s.config == nil)
        #expect(s.buildURL.isEmpty)
    }

    @Test func cachedStateRoundTrips() throws {
        let s = store()
        #expect(s.cachedState() == nil)
        s.saveState(json: try Fixtures.data("state.json"), at: Date(timeIntervalSince1970: 1_797_113_000))
        let cached = try #require(s.cachedState())
        #expect(cached.state.battery?.percent == 68)
        #expect(cached.savedAt == Date(timeIntervalSince1970: 1_797_113_000))
    }

    @Test func presetsFallBackThenFollowSettings() throws {
        let s = store()
        #expect(s.presets() == .fallback)
        let settings = try JSONDecoder().decode(ServiceSettings.self, from: Fixtures.data("settings.json"))
        var changed = settings
        changed.heatC = 24
        s.savePresets(from: changed)
        #expect(s.presets().heatC == 24)
        #expect(s.presets().coolC == 20)
    }

    @Test func settingsPatchAppliesLocally() throws {
        var settings = try JSONDecoder().decode(ServiceSettings.self, from: Fixtures.data("settings.json"))
        settings.apply(SettingsPatch(alerts: ["low_fuel": false], tireMinBar: 2.4, heatC: 25))
        #expect(!settings.isAlertOn("low_fuel"))
        #expect(settings.tireMinBar == 2.4)
        #expect(settings.heatC == 25)
        #expect(settings.coolC == 20)
    }
}

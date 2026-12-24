import Foundation
import Testing
@testable import DeepalKit

@Suite struct WidgetReportTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private func reading(_ seconds: Int) -> ServiceState {
        var state = ServiceState()
        state.session = .ok
        state.updatedAt = seconds
        return state
    }

    @Test func aRecentForegroundReadAvoidsAnotherRequest() async {
        let cached = ConfigStore.CachedState(state: reading(1_999_950), savedAt: now)
        let result = await WidgetReport.refresh(cached: cached, now: now) {
            Issue.record("Unnecessary second request")
            return ServiceState()
        }
        #expect(result?.state == cached.state)
    }

    @Test func reopeningTheAppIsOptional() async {
        let cached = ConfigStore.CachedState(state: reading(1_999_100), savedAt: now.addingTimeInterval(-900))
        let result = await WidgetReport.refresh(cached: cached, now: now) { reading(1_999_997) }
        #expect(result?.state.updatedAt == 1_999_997)
        let newer = ConfigStore.CachedState(state: reading(1_999_999), savedAt: now)
        #expect(WidgetReport.latest(newer, result)?.state == newer.state)
        #expect(WidgetReport.latest(result, newer)?.state == newer.state)
    }

    @Test func offlineFallbackKeepsTheOriginalDateAndExpiredSessionsClear() async {
        let cached = ConfigStore.CachedState(state: reading(1_995_000), savedAt: now.addingTimeInterval(-4200))
        let offline = await WidgetReport.refresh(cached: cached, now: now) { throw APIError.network("offline") }
        #expect(offline?.savedAt == cached.savedAt)
        #expect(offline?.state.updatedAt == cached.state.updatedAt)
        let denied = await WidgetReport.refresh(cached: cached, now: now) { throw APIError.unauthorized }
        #expect(WidgetReport.latest(cached, denied)?.state.updatedAt == nil)
        let expired = await WidgetReport.refresh(cached: cached, now: now) {
            var state = cached.state
            state.session = .expired
            return state
        }
        #expect(WidgetReport.latest(cached, expired)?.state.updatedAt == nil)
    }

    @Test func widgetUsesOnlyTheSavedReportEndpoint() async throws {
        let recorder = Recorder()
        let client = stubClient(body: #"{"session":"ok","updatedAt":1999999}"#, recorder: recorder)
        let report = try await client.widgetState()
        #expect(report.updatedAt == 1_999_999)
        let request = try #require(recorder.last)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/v1/state")
        #expect(request.timeoutInterval == 8)
    }

    @Test func aLaterPollOfAnEarlierReadingCannotRewindTheWidget() {
        var recent = reading(1_999_990)
        recent.polledAt = 1_999_995
        var earlier = reading(1_999_901)
        earlier.polledAt = 1_999_999
        let first = ConfigStore.CachedState(state: recent, savedAt: now.addingTimeInterval(-5))
        let second = ConfigStore.CachedState(state: earlier, savedAt: now)
        #expect(WidgetReport.latest(first, second)?.state == recent)
    }

    @Test func changingTheServiceClearsThePreviousCar() throws {
        let store = ConfigStore(suiteName: "widget.tests.\(UUID().uuidString)")
        store.saveBuildValues(url: "https://vehicle.example", token: "test")
        store.saveState(json: try JSONEncoder().encode(reading(1_999_999)))
        #expect(store.widgetSnapshot() != nil)
        store.overrideToken = "other"
        #expect(store.widgetSnapshot() == nil)
    }
}

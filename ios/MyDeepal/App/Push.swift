import ActivityKit
import DeepalKit
import Foundation
import UIKit
import UserNotifications

/// Sends the APNs device token and the Live Activity start token to the service, whichever arrives first,
/// and again whenever something changed.
actor DeviceRegistrar {
    private var deviceToken: String?
    private var startToken: String?
    private var lastSent: String?
    private var sentConfig: ServiceConfig?
    private var sentDevice: String?
    private var activityID: String?

    func registeredDevice(for config: ServiceConfig) -> String? {
        sentConfig == config && sentDevice == deviceToken ? deviceToken : nil
    }

    func trackActivity(_ id: String, for config: ServiceConfig) {
        if config == AppEnvironment.store.config { activityID = id }
    }

    func setDeviceToken(_ token: String) async {
        deviceToken = token
        await flush()
    }

    func setStartToken(_ token: String) async {
        startToken = token
        await flush()
    }

    /// The service address or token changed; send everything again.
    func invalidate() async {
        lastSent = nil
        sentConfig = nil
        sentDevice = nil
        activityID = nil
        await flush()
    }

    private func flush() async {
        guard let deviceToken, let api = AppEnvironment.makeAPI() else { return }
        let config = AppEnvironment.store.config
        let key = "\(deviceToken)|\(startToken ?? "")"
        guard key != lastSent || sentConfig != config else { return }
        do {
            try await api.registerDevice(token: deviceToken, environment: AppEnvironment.apsEnvironment, liveActivityStartToken: startToken)
            guard config == AppEnvironment.store.config, deviceToken == self.deviceToken else { return }
            let changedPhone = sentDevice != deviceToken || sentConfig != config
            lastSent = key
            sentConfig = config
            sentDevice = deviceToken
            // Registration can replace a previous phone after the activity token arrived.
            if changedPhone, let activityID,
               let token = Activity<ChargingAttributes>.activities.first(where: { $0.id == activityID })?.pushToken {
                try await api.registerLiveActivity(token: token.hexString, environment: AppEnvironment.apsEnvironment,
                                                   deviceToken: deviceToken)
            }
        } catch {
            lastSent = nil
        }
    }
}

@MainActor
final class PushCoordinator {
    private var asked = false

    /// Called after the first successful state load, so the permission prompt comes with something to look at.
    func requestIfNeeded() {
        guard !asked, !AppEnvironment.isFixtureMode else { return }
        asked = true
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                if granted { UIApplication.shared.registerForRemoteNotifications() }
            case .authorized, .provisional, .ephemeral:
                UIApplication.shared.registerForRemoteNotifications()
            default:
                break
            }
        }
    }

    static func authorizationText() async -> String {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return "On"
        case .denied: return "Off in iOS Settings"
        default: return "Not asked yet"
        }
    }
}

/// The charging Live Activity: started here when the app sees charging, or by a push from the service.
@MainActor
final class LiveActivityCoordinator {
    private var registrar: DeviceRegistrar?
    private var observed = Set<String>()
    private var started = false

    /// Begin listening. Must run at launch so push-started activities are noticed and their tokens reported.
    func start(registrar: DeviceRegistrar) {
        guard !started else { return }
        self.registrar = registrar
        started = true
        Task {
            if let token = Activity<ChargingAttributes>.pushToStartToken {
                await registrar.setStartToken(token.hexString)
            }
            for await data in Activity<ChargingAttributes>.pushToStartTokenUpdates {
                await registrar.setStartToken(data.hexString)
            }
        }
        Task { [weak self] in
            for await activity in Activity<ChargingAttributes>.activityUpdates {
                self?.observe(activity)
            }
        }
        for activity in Activity<ChargingAttributes>.activities { observe(activity) }
    }

    private func observe(_ activity: Activity<ChargingAttributes>) {
        guard observed.insert(activity.id).inserted else { return }
        let registrar = self.registrar
        let id = activity.id
        let config = AppEnvironment.store.config
        Task {
            var registered: Data?
            @MainActor func register(_ data: Data) async {
                guard registered != data, let config else { return }
                await registrar?.trackActivity(id, for: config)
                for delay in [0, 2, 8, 30] {
                    if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                    guard !Task.isCancelled, config == AppEnvironment.store.config,
                          activity.activityState == .active || activity.activityState == .stale,
                          activity.pushToken == data, let api = AppEnvironment.makeAPI() else { return }
                    let deviceToken = await registrar?.registeredDevice(for: config)
                    // Self-hosted servers support several phones. Wait for this phone's APNs registration.
                    if config.baseURL != ServiceConfig.communityURL && deviceToken == nil { continue }
                    do {
                        try await api.registerLiveActivity(token: data.hexString, environment: AppEnvironment.apsEnvironment,
                                                           deviceToken: deviceToken)
                        registered = data
                        return
                    } catch APIError.unauthorized {
                        return
                    } catch { continue }
                }
            }
            if let current = activity.pushToken { await register(current) }
            for await data in activity.pushTokenUpdates { await register(data) }
        }
        Task { [weak self] in
            for await s in activity.activityStateUpdates where s == .ended || s == .dismissed {
                self?.observed.remove(id)
                break
            }
        }
    }

    /// Keeps the activity in step with what the app just read: starts one when charging with none running.
    func sync(with state: ServiceState, fullPercent: Int?) {
        guard !AppEnvironment.isFixtureMode, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let running = Activity<ChargingAttributes>.activities
        guard state.session == .ok, let reported = state.updatedDate, reported.timeIntervalSinceNow <= Format.clockSkew,
              Date().timeIntervalSince(reported) < Format.staleAfter, state.battery?.charging != nil else { return }
        guard let level = state.battery?.percent, (0...100).contains(level) else {
            // A confirmed stop can arrive without a charge level. End with the last known reading.
            if state.battery?.charging == false {
                Task { await Self.endAll(nil, through: Int(reported.timeIntervalSince1970)) }
            }
            return
        }
        if state.isCharging {
            let content = ActivityContent(state: Self.contentState(from: state, phase: "charging"), staleDate: reported.addingTimeInterval(Format.staleAfter))
            if running.isEmpty {
                let attributes = ChargingAttributes(vehicleName: state.vehicle?.name ?? "My Deepal")
                if let activity = try? Activity.request(attributes: attributes, content: content, pushType: .token) { observe(activity) }
            } else {
                Task { await Self.updateAll(content) }
            }
        } else {
            let full = Double(fullPercent ?? 99)
            let phase: String
            if level >= full { phase = "complete" }
            else if let limit = state.battery?.limitPercent, level >= Double(limit) { phase = "limit" }
            else if state.battery?.chargeState == .scheduled { phase = "scheduled" }
            else { phase = "interrupted" }
            if running.contains(where: { $0.content.state.phase == "charging" }) {
                let final = ActivityContent(state: Self.contentState(from: state, phase: phase), staleDate: nil)
                Task { await Self.endAll(final, through: final.state.updatedAt) }
            }
        }
    }

    // Activity calls run off the main actor; the activities are looked up there rather than passed across.
    private nonisolated static func updateAll(_ content: ActivityContent<ChargingAttributes.ContentState>) async {
        for activity in Activity<ChargingAttributes>.activities where activity.content.state.updatedAt <= content.state.updatedAt {
            await activity.update(content)
        }
    }

    private nonisolated static func endAll(_ final: ActivityContent<ChargingAttributes.ContentState>?, through reported: Int) async {
        let policy: ActivityUIDismissalPolicy = final == nil ? .immediate : .after(Date().addingTimeInterval(30 * 60))
        for activity in Activity<ChargingAttributes>.activities where activity.content.state.phase == "charging" && activity.content.state.updatedAt <= reported {
            await activity.end(final, dismissalPolicy: policy)
        }
    }

    static func contentState(from state: ServiceState, phase: String) -> ChargingAttributes.ContentState {
        let minutes = phase == "charging" ? state.battery?.minutesToFull : nil
        let now = state.updatedDate ?? .distantPast
        return ChargingAttributes.ContentState(
            percent: Int((state.battery?.percent ?? 0).rounded()),
            phase: phase,
            minutesToFull: minutes,
            endsAt: minutes.map { Int(now.addingTimeInterval(TimeInterval($0 * 60)).timeIntervalSince1970) },
            currentA: phase == "charging" ? state.battery?.currentA : nil,
            rangeKm: state.battery?.rangeKm.map { Int($0.rounded()) },
            updatedAt: Int(now.timeIntervalSince1970)
        )
    }
}

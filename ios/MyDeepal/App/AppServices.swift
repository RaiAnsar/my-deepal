import DeepalKit
import Foundation

/// Owns the long-lived pieces so the app delegate, the views and the intents share one set.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let model = CarModel()
    var diagnostics: DiagnosticsModel { model.diagnostics }
    let registrar = DeviceRegistrar()
    let push = PushCoordinator()
    let liveActivities = LiveActivityCoordinator()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        AppEnvironment.bootstrap()
        model.configure()
        model.onFirstSuccess = { [push] in push.requestIfNeeded() }
        model.onStateApplied = { [liveActivities] state, settings in
            liveActivities.sync(with: state, fullPercent: settings?.fullPercent)
        }
        model.onConfigChanged = { [registrar] in Task { await registrar.invalidate() } }
        if !AppEnvironment.isFixtureMode { liveActivities.start(registrar: registrar) }
    }
}

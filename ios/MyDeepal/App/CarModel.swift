import DeepalKit
import Foundation
import Observation
import LocalAuthentication
import SwiftUI
import WidgetKit
import ActivityKit
import UserNotifications

/// Everything the main screen shows and does. One instance, owned by AppServices.
@MainActor
@Observable
final class CarModel {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var isError: Bool
    }

    // Car
    private(set) var state: ServiceState?
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var loadErrorIsAuth = false
    private(set) var isConfigured = false

    let energy = EnergyModel()
    var batteryOnly: Bool { energy.log.batteryOnly(for: state) }
    private(set) var diagnostics = DiagnosticsModel.make()

    // Alerts and settings
    private(set) var events: [ServiceEvent] = []
    private(set) var eventsFailed = false
    private(set) var settings: ServiceSettings?
    private(set) var settingsFailed = false

    // Commands
    private(set) var busy: Set<String> = []
    /// What a control should show while its command is in flight (0/1 for switches, 0...3 for seat levels).
    private(set) var optimistic: [String: Int] = [:]
    var toast: Toast?
    var targetC = 24
    var pinPrompt = false
    var controlAction: ProtectedAction?
    var usesSecureControls: Bool { ConfigStore.isCommunity && !isSample && !AppEnvironment.isFixtureMode }

    var focusAlerts = false

    @ObservationIgnored private var api: (any ServiceAPI)?
    @ObservationIgnored private var store: ConfigStore { AppEnvironment.store }
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private(set) var climateRequest: ClimateRequest?
    private(set) var stopQueued = false
    private(set) var climateIssue: String?
    @ObservationIgnored private var climateRefresh: Task<Void, Never>?
    @ObservationIgnored private var followUpTask: Task<Void, Never>?
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPatch: SettingsPatch?
    @ObservationIgnored private var targetEdited = false
    @ObservationIgnored private var didFirstSuccess = false

    @ObservationIgnored var onFirstSuccess: (() -> Void)?
    @ObservationIgnored var onStateApplied: ((ServiceState, ServiceSettings?) -> Void)?
    @ObservationIgnored var onConfigChanged: (() -> Void)?

    var presets: (heat: Int, cool: Int) {
        if let s = settings { return (s.heatC, s.coolC) }
        let p = store.presets()
        return (p.heatC, p.coolC)
    }

    var vehicleName: String { state?.vehicle?.name ?? "My Deepal" }

    private(set) var isSample = false
    private var generation = UUID()

    func explore() {
        isSample = true
        api = FixtureAPI()
        isConfigured = true
        energy.configure(api: api, config: nil)
    }

    // MARK: Setup

    func configure() {
        api = AppEnvironment.makeAPI()
        isConfigured = api != nil
        energy.configure(api: api, config: store.config)
        if let cached = store.cachedState(), state == nil, !AppEnvironment.isFixtureMode {
            state = cached.state
            syncTarget(from: cached.state)
        }
    }

    /// After the address or token changed in Settings.
    func reconfigure() async {
        stopQueued = false
        climateRequest = nil
        climateIssue = nil
        climateRefresh?.cancel()
        targetEdited = false
        configure()
        onConfigChanged?()
        Task { await energy.refresh(force: true) }
        loadError = nil
        settings = nil
        await load()
    }

    // MARK: Reading

    /// Re-reads the state (never wakes the car), plus alerts and settings.
    func load(foreground: Bool = false, stateOnly: Bool = false) async {
        guard let api else {
            isConfigured = false
            return
        }
        guard !isLoading else { return }
        let id = generation
        isLoading = true
        defer { if id == generation { isLoading = false } }
        do {
            let config = store.config
            let fresh: ServiceState
            if foreground, let client = api as? APIClient {
                fresh = try await client.foregroundState()
            } else {
                fresh = try await api.state()
            }
            guard id == generation, config == store.config else { return }
            loadError = nil
            loadErrorIsAuth = false
            apply(fresh)
            if !didFirstSuccess {
                didFirstSuccess = true
                onFirstSuccess?()
            }
            if stateOnly { return }
            async let ev: Void = loadEvents(api)
            async let st: Void = loadSettingsIfNeeded(api)
            _ = await (ev, st)
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
            guard id == generation else { return }
            if ConfigStore.isCommunity && !isSample && (error as? APIError) == .unauthorized {
                await clearOwner()
                return
            }
            loadError = Self.words(error)
            loadErrorIsAuth = (error as? APIError) == .unauthorized || (error as? APIError) == .notConfigured
        }
    }

    /// For a silent push: refresh the cache and widgets, then report back.
    func backgroundRefresh() async {
        configure()
        await load()
    }

    private func loadEvents(_ api: any ServiceAPI) async {
        do {
            let id = generation
            let results = try await api.events(limit: 20)
            guard id == generation else { return }
            events = results
            eventsFailed = false
        } catch is CancellationError {
        } catch {
            eventsFailed = true
        }
    }

    private func loadSettingsIfNeeded(_ api: any ServiceAPI) async {
        guard settings == nil else { return }
        await loadSettings(api)
    }

    func loadSettings(_ api: (any ServiceAPI)? = nil) async {
        guard let api = api ?? self.api else { return }
        do {
            let id = generation
            let s = try await api.settings()
            guard id == generation else { return }
            settings = s
            settingsFailed = false
            if !isSample { store.savePresets(from: s) }
        } catch is CancellationError {
        } catch {
            settingsFailed = true
        }
    }

    func pollWhileVisible() async {
        while !Task.isCancelled {
            await load(foreground: true)
            if Task.isCancelled { return }
            // The Worker returns the saved report immediately while a passive check runs.
            if state?.session == .ok, Date().timeIntervalSince1970 - Double(state?.polledAt ?? 0) >= 90 {
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                await load(stateOnly: true)
            }
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    private func apply(_ fresh: ServiceState) {
        state = fresh
        if let id = climateRequest?.id, !isBusy("climate"), fresh.climate?.failedRequestId == id {
            climateRequest = nil
            climateIssue = "Climate request failed. Check the car."
            climateRefresh?.cancel()
        }
        if let request = climateRequest, !isBusy("climate"), request.confirmed(by: fresh.climate) {
            climateRequest = nil
            climateIssue = nil
            climateRefresh?.cancel()
        }
        syncTarget(from: fresh)
        if !isSample, !AppEnvironment.isFixtureMode, let data = try? JSONEncoder().encode(fresh) {
            store.saveState(json: data)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if !isSample { energy.observe(fresh) }
        onStateApplied?(fresh, settings)
    }

    private func syncTarget(from s: ServiceState) {
        guard !targetEdited, let t = s.climate?.targetC else { return }
        targetC = min(max(Int(t.rounded()), Command.temperatureRange.lowerBound), Command.temperatureRange.upperBound)
    }

    // MARK: Commands

    func isBusy(_ key: String) -> Bool { busy.contains(key) }

    /// Sends a command, shows progress, then the service's answer in plain words, and applies the returned state.
    /// Returns that answer too, for a caller that shows it somewhere other than the toast.
    @discardableResult
    func run(_ command: Command, key: String? = nil, wait: Int? = nil, showing value: Int? = nil) async -> (text: String, ok: Bool)? {
        guard let api else {
            let text = "Set the service address and token in Settings first."
            showToast(text, isError: true)
            return (text, false)
        }
        if usesSecureControls, let action = command.protectedAction {
            if controlAction == nil { controlAction = action }
            return nil
        }
        let key = key ?? command.type
        guard !busy.contains(key) else { return nil }
        busy.insert(key)
        if let value { optimistic[key] = value }
        defer {
            busy.remove(key)
            optimistic[key] = nil
        }
        let config = store.config
        do {
            if let action = command.protectedAction, !isSample, !AppEnvironment.isFixtureMode {
                try await ControlKey.authenticate(action, context: LAContext())
                guard config == store.config else { return nil }
            }
            let response = try await api.command(command, waitSeconds: wait)
            guard config == store.config else { return nil }
            if command.type == "climate" { climateRequest?.id = response.climateRequestId }
            if let newState = response.state { apply(newState) }
            let text = response.summary(for: command)
            let checked = command.type == "refresh" && response.ok && response.result == .cooldown
            let ok = response.isDone || response.isPending || checked
            showToast(text, isError: !ok)
            if response.error == .pinRequired { pinPrompt = true }
            if command.type != "climate" && (response.isPending || (["refresh", "chargeLimit", "chargeSchedule"].contains(command.type) && (response.isDone || checked))) { scheduleFollowUp() }
            return (text, ok)
        } catch is CancellationError {
            return nil
        } catch {
            let text = Self.words(error)
            showToast(text, isError: true)
            return (text, false)
        }
    }

    /// A "pending" answer means the car is still working; look again shortly.
    private func scheduleFollowUp() {
        followUpTask?.cancel()
        followUpTask = Task { [weak self] in
            for delay in [8, 20] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                await self?.load(stateOnly: true)
            }
        }
    }

    /// Temperature changes only edit the draft. Only Start, Apply or Stop can send a command.
    func chooseTemperature(_ temperature: Int) {
        targetEdited = true
        targetC = temperature
    }

    func setClimate(on: Bool) async {
        if isBusy("climate") {
            if !on && climateRequest?.on == true { stopQueued = true }
            return
        }
        guard climateRequest == nil || (!on && climateRequest?.on == true) else { return }
        climateRefresh?.cancel()
        climateIssue = nil
        let config = store.config
        climateRequest = ClimateRequest(on: on)
        let reply = await run(.climate(on: on, tempC: on ? targetC : nil), key: "climate", wait: 6)
        guard config == store.config, let request = climateRequest else { return }
        if stopQueued {
            stopQueued = false
            climateRequest = nil
            await setClimate(on: false)
            return
        }
        guard reply?.ok == true else {
            climateRequest = nil
            climateIssue = reply?.text ?? "Request interrupted. Check the car."
            return
        }
        guard request.id != nil else {
            climateRequest = nil
            climateIssue = "Request sent. Update the Worker to verify climate changes."
            scheduleFollowUp()
            return
        }
        if request.confirmed(by: state?.climate) {
            climateRequest = nil
            return
        }
        climateRefresh = Task { [weak self] in
            for delay in [5, 6, 10, 15, 25] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, self?.climateRequest == request else { return }
                await self?.load(stateOnly: true)
            }
            guard !Task.isCancelled, self?.climateRequest == request else { return }
            self?.climateRequest = nil
            self?.climateIssue = on ? "Start unconfirmed. Check the car." : "Stop unconfirmed. Check the car."
        }
    }

    func setSteeringHeat(on: Bool) async {
        await run(.steeringHeat(on: on), key: "steering", showing: on ? 1 : 0)
    }

    func setSeat(driver: Int? = nil, passenger: Int? = nil) async {
        await run(.seatHeat(driver: driver, passenger: passenger), key: driver != nil ? "seat.driver" : "seat.passenger", showing: driver ?? passenger)
    }

    func setSeatVent(driver: Int? = nil, passenger: Int? = nil) async {
        await run(.seatVent(driver: driver, passenger: passenger), key: driver != nil ? "vent.driver" : "vent.passenger", showing: driver ?? passenger)
    }

    // MARK: Toasts

    func showToast(_ text: String, isError: Bool = false) {
        let t = Toast(text: text, isError: isError)
        toast = t
        AccessibilityNotification.Announcement(text).post()
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 6 : 4))
            if !Task.isCancelled, self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    // MARK: Settings

    /// Applies at once and sends after a short pause, so a stepper held down sends one request.
    func update(_ patch: SettingsPatch) {
        guard var s = settings else { return }
        s.apply(patch)
        settings = s
        if !isSample { store.savePresets(from: s) }
        pendingPatch = (pendingPatch ?? SettingsPatch()).merged(with: patch)
        settingsTask?.cancel()
        settingsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            await self.flushSettings()
        }
    }

    private func flushSettings() async {
        guard let api, let patch = pendingPatch else { return }
        pendingPatch = nil
        do {
            let id = generation
            let saved = try await api.updateSettings(patch)
            guard id == generation else { return }
            if pendingPatch == nil { settings = saved }
            store.savePresets(from: saved)
        } catch is CancellationError {
        } catch {
            showToast("Could not save settings. " + Self.words(error), isError: true)
            await loadSettings()
        }
    }

    func savePIN(_ pin: String) async throws {
        guard let api else { throw APIError.notConfigured }
        guard !ConfigStore.isCommunity else { throw APIError.notConfigured }
        if !AppEnvironment.isFixtureMode { try await ControlKey.authenticate(.setup, context: LAContext()) }
        try await api.setPIN(pin)
        state?.hasPin = true
        showToast("PIN saved.")
    }

    // MARK: Sign-in

    func requestLoginCode(contact: APIClient.LoginContact, region: AccountRegion) async throws -> String {
        if ConfigStore.isCommunity {
            return try await APIClient(config: .onboarding).requestLoginCode(contact: contact, region: region)
        }
        guard let api else { throw APIError.notConfigured }
        return try await api.requestLoginCode(contact: contact, region: region)
    }

    private func clearOwner(deleteLocal: Bool = false) async {
        generation = UUID()
        followUpTask?.cancel()
        climateRefresh?.cancel()
        settingsTask?.cancel()
        toastTask?.cancel()
        pendingPatch = nil
        settings = nil
        events = []
        state = nil
        toast = nil
        climateRequest = nil
        climateIssue = nil
        targetC = 24
        targetEdited = false
        stopQueued = false
        optimistic = [:]
        busy = []
        isLoading = false
        didFirstSuccess = false
        loadError = nil
        focusAlerts = false
        controlAction = nil
        ControlKey.forget()
        store.clearAccess()
        api = nil
        // Expiry and grant rotation sign out the UI but preserve local history.
        // Only the explicit deletion action removes this owner's files and pairing.
        if deleteLocal {
            energy.clearCommunityLog()
            diagnostics.clearOwner()
        } else {
            energy.configure(api: nil, config: nil)
            diagnostics.stop()
        }
        diagnostics = DiagnosticsModel.make()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        WidgetCenter.shared.reloadAllTimelines()
        isConfigured = false
        for activity in Activity<ChargingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    func signOut() async throws {
        guard ConfigStore.isCommunity, !isSample, let config = store.config else { throw APIError.notConfigured }
        do { try await APIClient(config: config).signOut() }
        catch APIError.unauthorized { /* The service already revoked this grant. */ }
        if config == store.config { await clearOwner(deleteLocal: true) }
    }

    func verifyLogin(code: String, challenge: String?) async throws {
        if ConfigStore.isCommunity, let challenge {
            let result = try await APIClient(config: .onboarding).signIn(code: code, challenge: challenge)
            if store.config != nil { await clearOwner() }
            do { try store.storeAccess(result.access, localScope: result.localScope) }
            catch {
                try? await APIClient(config: ServiceConfig(baseURL: ServiceConfig.communityURL, token: result.access)).signOut()
                throw error
            }
            diagnostics = DiagnosticsModel.make()
            configure()
            onConfigChanged?()
            apply(result.state)
            await load()
            return
        }
        guard let api else { throw APIError.notConfigured }
        let fresh = try await api.verifyLogin(code: code, challenge: challenge)
        apply(fresh)
        loadError = nil
        showToast("Signed in to the car.")
        await load()
    }

    static func words(_ error: any Error) -> String {
        (error as? APIError)?.errorDescription ?? error.localizedDescription
    }
}

extension SettingsPatch {
    /// Later values win; alert switches are combined.
    func merged(with other: SettingsPatch) -> SettingsPatch {
        var m = self
        if let v = other.fullPercent { m.fullPercent = v }
        if let v = other.parkedGraceMin { m.parkedGraceMin = v }
        if let v = other.tireMinBar { m.tireMinBar = v }
        if let v = other.lowBatteryPercent { m.lowBatteryPercent = v }
        if let v = other.lowFuelPercent { m.lowFuelPercent = v }
        if let v = other.heatC { m.heatC = v }
        if let v = other.coolC { m.coolC = v }
        if let v = other.climateMinutes { m.climateMinutes = v }
        if let a = other.alerts { m.alerts = (m.alerts ?? [:]).merging(a) { _, new in new } }
        return m
    }
}

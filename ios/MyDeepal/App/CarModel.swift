import DeepalKit
import Foundation
import Observation
import SwiftUI
import WidgetKit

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
    var focusAlerts = false

    @ObservationIgnored private var api: (any ServiceAPI)?
    @ObservationIgnored private var store: ConfigStore { AppEnvironment.store }
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var targetTask: Task<Void, Never>?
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
        configure()
        onConfigChanged?()
        Task { await energy.refresh(force: true) }
        loadError = nil
        settings = nil
        await load()
    }

    // MARK: Reading

    /// Re-reads the state (never wakes the car), plus alerts and settings.
    func load() async {
        guard let api else {
            isConfigured = false
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let config = store.config
            let fresh = try await api.state()
            guard config == store.config else { return }
            loadError = nil
            loadErrorIsAuth = false
            apply(fresh)
            if !didFirstSuccess {
                didFirstSuccess = true
                onFirstSuccess?()
            }
            async let ev: Void = loadEvents(api)
            async let st: Void = loadSettingsIfNeeded(api)
            _ = await (ev, st)
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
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
            events = try await api.events(limit: 20)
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
            let s = try await api.settings()
            settings = s
            settingsFailed = false
            store.savePresets(from: s)
        } catch is CancellationError {
        } catch {
            settingsFailed = true
        }
    }

    func pollWhileVisible() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            if Task.isCancelled { break }
            await load()
        }
    }

    private func apply(_ fresh: ServiceState) {
        state = fresh
        syncTarget(from: fresh)
        if !AppEnvironment.isFixtureMode, let data = try? JSONEncoder().encode(fresh) {
            store.saveState(json: data)
            WidgetCenter.shared.reloadAllTimelines()
        }
        energy.observe(fresh)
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
        let key = key ?? command.type
        guard !busy.contains(key) else { return nil }
        busy.insert(key)
        if let value { optimistic[key] = value }
        defer {
            busy.remove(key)
            optimistic[key] = nil
        }
        do {
            let response = try await api.command(command, waitSeconds: wait)
            if let newState = response.state { apply(newState) }
            let text = response.summary(for: command)
            let ok = response.isDone || response.isPending
            showToast(text, isError: !ok)
            if response.error == .pinRequired { pinPrompt = true }
            if response.isPending || command == .refresh && response.isDone { scheduleFollowUp() }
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
                await self?.load()
            }
        }
    }

    func setClimate(on: Bool) async {
        await run(.climate(on: on, tempC: on ? targetC : nil), key: "climate", showing: on ? 1 : 0)
    }

    func setSteeringHeat(on: Bool) async {
        await run(.steeringHeat(on: on), key: "steering", showing: on ? 1 : 0)
    }

    func preset(_ tempC: Int) async {
        targetEdited = true
        targetC = tempC
        await run(.climate(on: true, tempC: tempC), key: "preset")
    }

    /// The stepper moved. If the climate is already running, send the new target after a short pause.
    func targetChanged() {
        targetEdited = true
        guard state?.climate?.on == true else { return }
        targetTask?.cancel()
        targetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, let self else { return }
            await self.run(.climate(on: true, tempC: self.targetC), key: "climate")
        }
    }

    func setSeat(driver: Int? = nil, passenger: Int? = nil) async {
        await run(.seatHeat(driver: driver, passenger: passenger), key: driver != nil ? "seat.driver" : "seat.passenger", showing: driver ?? passenger)
    }

    func setSeatVent(driver: Int? = nil, passenger: Int? = nil) async {
        await run(.seatVent(driver: driver, passenger: passenger), key: driver != nil ? "vent.driver" : "vent.passenger", showing: driver ?? passenger)
    }

    func setChargeLimit(percent: Int) async -> (text: String, ok: Bool)? {
        await run(.chargeLimit(percent: percent), key: "chargeLimit")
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
        store.savePresets(from: s)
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
            let saved = try await api.updateSettings(patch)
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
        try await api.setPIN(pin)
        state?.hasPin = true
        showToast("PIN saved.")
    }

    // MARK: Sign-in

    func requestLoginCode(email: String) async throws {
        guard let api else { throw APIError.notConfigured }
        try await api.requestLoginCode(email: email)
    }

    func verifyLogin(code: String) async throws {
        guard let api else { throw APIError.notConfigured }
        let fresh = try await api.verifyLogin(code: code)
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

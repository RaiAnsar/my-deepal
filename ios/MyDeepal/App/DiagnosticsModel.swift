import DeepalKit
import Foundation
import Observation

/// Reads the car through the OBD dongle while the Diagnostics tab is open, and through a drive once one
/// has started. Two rules keep it from draining the 12 V battery: it asks the car for data only when the
/// car is already awake (or the owner asks), and it stops by itself once the car has stood still for
/// three minutes, so its questions never keep the car's computers up.
@MainActor
@Observable
final class DiagnosticsModel {
    enum Phase: Equatable {
        case setup        // no dongle connected yet
        case idle         // set up, not connected right now
        case connecting
        case bluetoothOff, notAllowed, notFound
        case asleep       // the dongle answers, the car does not: 12 V only
        case live
        case parked       // stopped by itself after standing still
        case failed(String)
    }

    struct Resting: Codable, Equatable {
        var volts: Double
        var at: Date
    }

    struct Charge: Codable, Equatable {
        let percent: Double
        let at: Date
    }

    private(set) var phase: Phase {
        didSet {
            if phase != .live {
                reading = OBDReading()
                batteryRequest = nil
                batteryNote = nil
                checkingCodes = false
                codesWanted = false
            }
            if !isConnected { voltage = nil }
        }
    }
    /// The latest 12 V reading of this session: the engine computer's while live, the dongle's otherwise.
    private(set) var voltage: Double?
    /// The latest reading taken with the car asleep, which is the one that tells how full the battery is.
    private(set) var resting: Resting?
    private(set) var reading = OBDReading()
    private(set) var lastCharge: Charge?
    func chargeIsLive(at now: Date) -> Bool {
        guard phase == .live, reading.driveBattery != nil, let lastCharge else { return false }
        return (0...25).contains(now.timeIntervalSince(lastCharge.at))
    }
    private(set) var batterySample: S05BatterySample?
    private(set) var batteryNote: String?
    private var batteryRequest: UUID?
    var checkingBattery: Bool { batteryRequest != nil }
    var canCheckBattery: Bool {
        phase == .live && reading.roadSpeed == 0 && (TwelveVolt.chargingFrom..<17).contains(voltage ?? 0) && !checkingBattery
    }

    private(set) var codes: [TroubleCode] = []
    private(set) var codesCheckedAt: Date?
    private(set) var checkingCodes = false
    private(set) var trip = TripMeter()
    private(set) var log = FuelLog()
    /// Set when the owner asked to read a sleeping car and it stayed silent.
    private(set) var carStayedSilent = false

    static let parkedAfter: TimeInterval = 180

    @ObservationIgnored private let link: any ELMLink
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var codesWanted = false
    @ObservationIgnored private var lastMoved = Date.distantPast
    @ObservationIgnored private var restPedal: Double?
    @ObservationIgnored private var misses = 0
    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var keepTripOnce = false
    @ObservationIgnored private lazy var catalog: TroubleCodeCatalog = {
        let url = Bundle.main.url(forResource: "TroubleCodes", withExtension: "json")
        return TroubleCodeCatalog(json: url.flatMap { try? Data(contentsOf: $0) } ?? Data())
    }()

    private let keys: Keys
    private struct Keys {
        let prefix: String
        var enabled: String { prefix + "obd.enabled" }
        var charge: String { prefix + "obd.charge" }
        var battery: String { prefix + "obd.s05Battery" }
        var resting: String { prefix + "obd.resting" }
        var codes: String { prefix + "obd.codes" }
        var log: String { prefix + "obd.log" }
    }

    private struct SavedCodes: Codable {
        var codes: [TroubleCode]
        var at: Date
    }

    /// The values read every round (about once a second), and the slower ones read one per round.
    private static let fast: [OBDPID] = [.engineSpeed, .roadSpeed, .absoluteLoad, .commandedLambda, .torque, .engineLoad, .pedal]
    private static let slow: [OBDPID] = [.coolant, .moduleVoltage, .monitorStatus, .fuelLevel, .driveBattery, .outsideAir, .intakeAir]

    init(link: any ELMLink, defaults: UserDefaults = .standard, prefix: String = "") {
        let keys = Keys(prefix: prefix)
        self.keys = keys
        self.link = link
        self.defaults = defaults
        phase = defaults.bool(forKey: keys.enabled) ? .idle : .setup
        lastCharge = Self.load(Charge.self, keys.charge, defaults)
        batterySample = Self.load(S05BatterySample.self, keys.battery, defaults)
        resting = Self.load(Resting.self, keys.resting, defaults)
        log = Self.load(FuelLog.self, keys.log, defaults) ?? FuelLog()
        if let saved = Self.load(SavedCodes.self, keys.codes, defaults) {
            codes = saved.codes
            codesCheckedAt = saved.at
        }
    }

    static func make() -> DiagnosticsModel {
        #if DEBUG
        if AppEnvironment.isFixtureMode {
            // Its own empty store, so screenshots never show or change what the real dongle saved.
            let name = "fixture.obd"
            UserDefaults().removePersistentDomain(forName: name)
            let store = UserDefaults(suiteName: name) ?? .standard
            let link = FixtureLink()
            if link.scenario != "setup" { store.set(true, forKey: Keys(prefix: "").enabled) }
            let model = DiagnosticsModel(link: link, defaults: store)
            if link.scenario != "setup" {
                let engineOn = link.scenario != "electric"
                model.trip = TripMeter(km: 14.2, litres: engineOn ? 0.62 : 0, seconds: 1260, engineSeconds: engineOn ? 380 : 0)
                model.log = FuelLog(km: 412, litres: 9.8, since: Date().addingTimeInterval(-12 * 86400))
                model.resting = Resting(volts: 12.5, at: Date().addingTimeInterval(-6 * 3600))
                model.keepTripOnce = true
            }
            return model
        }
        #endif
        let prefix = ConfigStore.isCommunity ? "hosted." + (ConfigStore.shared.config?.localScope ?? "none") + "." : ""
        return DiagnosticsModel(link: BLELink(prefix: prefix), prefix: prefix)
    }

    var isSetUp: Bool { phase != .setup }
    var isConnected: Bool { phase == .live || phase == .asleep }

    func meaning(of code: TroubleCode) -> String { catalog.meaning(of: code) }

    // MARK: What the screen asks for

    func connectFirstTime() {
        defaults.set(true, forKey: keys.enabled)
        start()
    }

    /// The tab came into view or left it (switching tabs, locking the phone).
    func setVisible(_ now: Bool) {
        visible = now
        if !now { batteryRequest = nil }
        if now {
            if isSetUp, session == nil, phase != .parked { start() }
        } else if phase == .parked {
            phase = .idle // coming back to the tab later starts a fresh session
        } else if !(phase == .live && Date().timeIntervalSince(lastMoved) < Self.parkedAfter && trip.km > 0) {
            // Not on a drive: let go of the dongle. A drive in progress keeps logging in the background.
            stop()
        }
    }

    /// `evenIfAsleep` asks the car once even when the 12 V reading says it is asleep, which can wake it.
    func start(evenIfAsleep: Bool = false) {
        guard session == nil else { return }
        let id = UUID()
        sessionID = id
        session = Task { [weak self] in
            await self?.run(force: evenIfAsleep)
            guard let self, self.sessionID == id else { return }
            self.session = nil
        }
    }

    func stop() {
        session?.cancel()
        session = nil
        sessionID = UUID()
        link.close()
        if phase == .connecting || isConnected { phase = .idle }
        save()
    }

    /// Queue a single pass on the same serial connection as the engine and code reads.
    func checkBattery() {
        guard visible, canCheckBattery else { return }
        batteryNote = nil
        batteryRequest = UUID()
    }

    func checkCodes() {
        guard phase == .live else { return }
        codesWanted = true
        checkingCodes = true
    }

    func resetLog() {
        log = FuelLog()
        save()
    }

    func clearOwner() {
        setVisible(false)
        forgetDongle()
        trip = TripMeter()
        log = FuelLog()
        defaults.removeObject(forKey: keys.log)
    }

    func forgetDongle() {
        stop()
        link.forget()
        for key in [keys.enabled, keys.resting, keys.codes, keys.battery, keys.charge] { defaults.removeObject(forKey: key) }
        lastCharge = nil
        batterySample = nil
        batteryNote = nil
        resting = nil
        codes = []
        codesCheckedAt = nil
        voltage = nil
        reading = OBDReading()
        phase = .setup
    }

    // MARK: The session

    private func run(force: Bool) async {
        phase = .connecting
        carStayedSilent = false
        if keepTripOnce { keepTripOnce = false } else { trip = TripMeter() }
        do {
            try await link.open()
            // A previous connection may have ended while the battery filter was active.
            for command in OBDCommand.setup {
                try Task.checkCancellation()
                let reply = try await link.send(command)
                try Task.checkCancellation()
                if command == .reset && !ELM.resetConfirmed(in: reply) { throw LinkError.disconnected }
            }
            var force = force
            while true {
                try Task.checkCancellation()
                let volts = ELM.voltage(in: try await ask(.adapterVoltage))
                voltage = volts
                if (volts ?? 0) >= TwelveVolt.chargingFrom || force {
                    if try await carAnswers() {
                        carStayedSilent = false
                        try await live()
                        if phase == .parked { break }
                    } else if force {
                        carStayedSilent = true
                    }
                    force = false
                }
                // The car is asleep, or awake but silent: only the dongle's own 12 V reading is left.
                if let volts, volts < TwelveVolt.chargingFrom {
                    resting = Resting(volts: volts, at: Date())
                }
                phase = .asleep
                save()
                guard visible else { break }
                try await Task.sleep(for: .seconds(20))
            }
        } catch is CancellationError {
            return // stop() already put things away
        } catch is S05BatteryCheck.Failure {
            guard !Task.isCancelled else { return }
            phase = .failed("The dongle could not switch back to standard OBD. Reconnect to reset it.")
        } catch let error as LinkError {
            guard !Task.isCancelled else { return }
            phase = Self.phase(for: error)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed("The dongle stopped answering.")
        }
        link.close()
        save()
        if phase == .asleep || phase == .connecting || phase == .live { phase = .idle }
    }

    /// Reads until the car has stood still for three minutes (phase becomes .parked) or stops answering.
    private func live() async throws {
        phase = .live
        misses = 0
        lastMoved = Date()
        restPedal = nil
        // One pass over everything first, so the screen fills at once instead of over several rounds.
        for pid in [OBDPID.referenceTorque, .distanceSinceCleared, .distanceWithLight] + Self.fast + Self.slow {
            try await read(pid)
            if misses >= 4 { return }
        }
        recordTrip(at: Date())
        try await readCodes()
        #if DEBUG
        if let fixture = link as? FixtureLink, fixture.scenario.hasPrefix("pack") { checkBattery() }
        #endif
        var turn = 0
        while true {
            try Task.checkCancellation()
            if let id = batteryRequest {
                try await readBattery(id)
            }
            for pid in Self.fast {
                try await read(pid)
                if misses >= 4 { return }
            }
            try await read(Self.slow[turn % Self.slow.count])
            turn += 1
            if let volts = reading.moduleVoltage { voltage = volts }

            let now = Date()
            recordTrip(at: now)
            if codesWanted { try await readCodes() }
            if carInUse() { lastMoved = now }
            if now.timeIntervalSince(lastSaved) > 30 { save() }
            if now.timeIntervalSince(lastMoved) > Self.parkedAfter {
                phase = .parked
                return
            }
        }
    }

    private func readBattery(_ id: UUID) async throws {
        let result = try await S05BatteryCheck.run(active: {
            self.visible && self.batteryRequest == id && self.phase == .live &&
                Date().timeIntervalSince(self.lastMoved) < Self.parkedAfter
        }, send: link.send)
        try Task.checkCancellation()
        guard batteryRequest == id else { return }
        batteryRequest = nil
        switch result {
        case .sample(let sample):
            batterySample = sample
            Self.store(sample, keys.battery, defaults)
        case .notReady:
            batteryNote = "The car needs to be on and stationary for a battery scan."
        case .unsupportedAdapter:
            batteryNote = "The dongle declined the S05 settings. Standard OBD readings are still available."
        case .noReadings:
            batteryNote = "No S05 pack data returned. Standard OBD is still connected."
        case .interrupted:
            batteryNote = "Scan paused. Reconnect to try again."
        }
    }

    private func recordTrip(at now: Date) {
        let step = trip.add(reading, at: now)
        if step.km > 0 || step.litres > 0 {
            log.km += step.km
            log.litres += step.litres
            if log.since == nil { log.since = now }
        }
    }

    /// Driving, the engine running, or a foot on the pedal: the car is in use, so reading may go on.
    private func carInUse() -> Bool {
        if (reading.roadSpeed ?? 0) > 0 || reading.engineRunning == true { return true }
        guard let pedal = reading.pedal else { return false }
        let rest = min(restPedal ?? pedal, pedal)
        restPedal = rest
        return pedal > rest + 3
    }

    private func carAnswers() async throws -> Bool {
        ELM.data(for: .supported, in: try await ask(.read(.supported))) != nil
    }

    private func read(_ pid: OBDPID) async throws {
        if let data = ELM.data(for: pid, in: try await ask(.read(pid))) {
            reading.apply(pid, data)
            if pid == .driveBattery, let percent = reading.driveBattery {
                lastCharge = Charge(percent: percent, at: Date())
            }
            misses = 0
        } else {
            reading.clear(pid)
            misses += 1
        }
    }

    private func readCodes() async throws {
        checkingCodes = true
        defer {
            checkingCodes = false
            codesWanted = false
        }
        var found: [TroubleCode] = []
        var answered = false
        var sampledAt = Date()
        for kind in TroubleCode.Kind.allCases {
            let answer = try await ask(kind.command)
            // A slow code scan can span several five-second timeouts. Refresh the trip
            // inputs between requests so the meter does not silently lose the entire scan.
            if Date().timeIntervalSince(sampledAt) >= 2 {
                for pid in [OBDPID.engineSpeed, .roadSpeed, .absoluteLoad, .commandedLambda] {
                    try await read(pid)
                    if misses >= 4 { return }
                }
                sampledAt = Date()
                recordTrip(at: sampledAt)
            }
            guard let list = ELM.codes(in: answer, kind: kind) else { continue }
            answered = true
            // A code can be both stored and permanent; show it once, under the first list it is in.
            found += list.filter { new in !found.contains { $0.code == new.code } }
        }
        try await read(.monitorStatus)
        guard answered else { return }
        codes = found
        codesCheckedAt = Date()
        save()
    }

    /// One command; an answer that never comes counts as an empty one, so a single lost reply does not end the session.
    private func ask(_ command: OBDCommand) async throws -> String {
        do {
            try Task.checkCancellation()
            let response = try await link.send(command)
            try Task.checkCancellation()
            return response
        } catch LinkError.timeout {
            return ""
        }
    }

    private static func phase(for error: LinkError) -> Phase {
        switch error {
        case .bluetoothOff: .bluetoothOff
        case .notAllowed: .notAllowed
        case .notFound, .unsupported: .notFound
        case .disconnected, .timeout, .busy: .failed("The dongle dropped the connection.")
        }
    }

    // MARK: Keeping

    private func save() {
        lastSaved = Date()
        Self.store(lastCharge, keys.charge, defaults)
        Self.store(resting, keys.resting, defaults)
        Self.store(log, keys.log, defaults)
        Self.store(codesCheckedAt.map { SavedCodes(codes: codes, at: $0) }, keys.codes, defaults)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func store<T: Encodable>(_ value: T?, _ key: String, _ defaults: UserDefaults) {
        guard let value, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

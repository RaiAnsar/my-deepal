import CryptoKit
import DeepalKit
import Foundation
import Observation

@Observable @MainActor
final class EnergyModel {
    private(set) var log = EnergyLog()
    private(set) var visits: [EnergyVisit] = []
    private(set) var loading = false
    private(set) var error: String?
    private(set) var storageError: String?
    private var file: URL?
    private var unreadable = false
    private var lastFetch: Date?
    private var request: UUID?
    @ObservationIgnored private var api: (any ServiceAPI)?

    func configure(api: (any ServiceAPI)?, config: ServiceConfig?) {
        self.api = api
        #if DEBUG
        if AppEnvironment.isFixtureMode {
            if !ProcessInfo.processInfo.arguments.contains("unpriced") {
                log.rate = ElectricityRate(capacity: 27.28, price: 48.5, currency: "PKR",
                                           tankCapacity: 44.9, fuelPrice: 301)
            }
            return
        }
        #endif
        // Each service owns one vehicle. Replacing its access token must keep the same log.
        let url = config.map {
            let service = $0.baseURL.standardized.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let owner = $0.localScope ?? ""
            let hash = SHA256.hash(data: Data((service + owner).utf8))
            let prefix = $0.localScope == nil ? "energy-" : "hosted-energy-"
            return URL.applicationSupportDirectory.appending(path: prefix + Data(hash).hexString + ".json")
        }
        guard url != file else { return }
        file = url
        unreadable = false
        request = nil
        loading = false
        lastFetch = nil
        error = nil
        storageError = nil
        log = EnergyLog()
        visits = []
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            log = try JSONDecoder().decode(EnergyLog.self, from: Data(contentsOf: file))
            log.merge([])
            visits = log.visits
        } catch {
            storageError = "Couldn’t read the saved energy log. The original file is unchanged."
            unreadable = true // Keep the file for recovery or explicit deletion.
        }
    }

    func maintenanceKey(electric: Bool) -> String? {
        #if DEBUG
        if AppEnvironment.isFixtureMode { return electric ? "fixture.service.ev" : "fixture.service.oil" }
        #endif
        return file.map { "service." + $0.lastPathComponent + (electric ? ".ev" : ".oil") }
    }

    func clearCommunityLog() {
        if let file {
            for suffix in [".ev", ".oil"] { UserDefaults.standard.removeObject(forKey: "service." + file.lastPathComponent + suffix) }
            try? FileManager.default.removeItem(at: file)
        }
        configure(api: nil, config: nil)
        unreadable = false
        request = nil
        visits = []
        log = EnergyLog()
        storageError = nil
    }

    func observe(_ state: ServiceState) {
        guard !AppEnvironment.isFixtureMode, state.session == .ok else { return }
        let old = log
        log.observe(state)
        if old != log { save() }
    }

    func refresh(force: Bool = false) async {
        guard let api, !loading else { return }
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < 110 { return }
        let id = UUID()
        request = id
        loading = true
        defer { if request == id { loading = false } }
        do {
            let history = try await api.history()
            guard request == id, !Task.isCancelled else { return }
            let old = log
            log.merge(history)
            #if DEBUG
            if AppEnvironment.isFixtureMode && lastFetch == nil && !ProcessInfo.processInfo.arguments.contains("fuel") {
                for visit in log.visits where visit.kind == .drive && (visit.distance ?? 0) < 15 {
                    if visit.gap != nil && !ProcessInfo.processInfo.arguments.contains("-fixtureEV") { continue }
                    log.markEV(visit.id, enabled: true)
                }
            }
            #endif
            if log != old || storageError != nil { save() }
            visits = log.visits
            lastFetch = Date()
            error = nil
        } catch is CancellationError {
        } catch {
            if request == id { self.error = CarModel.words(error) }
        }
    }

    func setPowertrain(_ choice: Powertrain) {
        log.powertrain = choice == .automatic ? nil : choice
        save()
    }

    func setPrice(_ price: Decimal?, for purchase: EnergyLog.Purchase) {
        log.setPrice(price, for: purchase)
        save()
    }

    func setRate(_ rate: ElectricityRate, powertrain: Powertrain? = nil) {
        if let powertrain { log.powertrain = powertrain }
        log.updateRate(rate)
        save()
    }

    func setMode(_ visit: EnergyVisit, _ mode: EnergyVisit.Mode) {
        log.setMode(visit.id, mode)
        visits = log.visits
        save()
    }

    #if DEBUG
    /// Only the private build can initiate a copy. A hosted sign-in never scans
    /// for or imports another service's records.
    func copyToTestFlight() -> String {
        guard !ConfigStore.isCommunity, !AppEnvironment.isFixtureMode,
              let file, file.lastPathComponent.hasPrefix("energy-"), !unreadable, storageError == nil else {
            return "Check that your Xcode Energy history is saved and try again."
        }
        do {
            let targets = try EarlierSignIns.files()
            guard targets.count == 1, let target = targets.first else {
                return "This iPhone needs exactly one saved TestFlight Energy log. Keep your existing logs and check which account you used in TestFlight."
            }
            let count = try EnergyLog.copyHistory(from: file, to: target)
            return "Your TestFlight history now has \(count) readings. Install the update over this app and use the same account."
        } catch EnergyLog.TransferError.insufficientOverlap {
            return "The histories need matching readings at two different odometer values. Back up both logs before switching builds."
        } catch EnergyLog.TransferError.conflictingRate {
            return "Energy costs differ between builds. Check the prices and capacities in Energy costs before copying."
        } catch EnergyLog.TransferError.conflictingSettings {
            return "Check the powertrain and corrected drives in both histories. Copying could change a drive you marked."
        } catch {
            return "Couldn’t safely combine these histories. Both logs are intact."
        }
    }
    #endif

    private func save() {
        guard let file, !unreadable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageError = nil
        } catch {
            storageError = "Couldn’t save your energy log on this iPhone."
        }
    }
}


/// Even after an expired grant, the owner can remove records from earlier
/// sign-ins on this device. Private builds use a separate file and key prefix.
@MainActor
enum EarlierSignIns {
    fileprivate static func files() throws -> [URL] {
        let directory = URL.applicationSupportDirectory
        let urls: [URL]
        do { urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        return urls.filter { $0.lastPathComponent.range(of: #"^hosted-energy-[0-9a-f]{64}\.json$"#, options: .regularExpression) != nil }
    }

    private static var keys: [String] {
        UserDefaults.standard.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("service.hosted-energy-") || $0.range(of: #"^hosted\.[0-9a-f]{64}\.obd\."#, options: .regularExpression) != nil
        }
    }

    static var hasRecords: Bool {
        guard ConfigStore.isCommunity, ConfigStore.shared.config == nil else { return false }
        return !keys.isEmpty || (try? files().isEmpty) != true
    }

    static func remove() throws {
        guard ConfigStore.isCommunity, ConfigStore.shared.config == nil else { return }
        for file in try files() { try FileManager.default.removeItem(at: file) }
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
    }
}

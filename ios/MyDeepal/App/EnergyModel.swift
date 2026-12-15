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
    private var lastFetch: Date?
    private var request: UUID?
    @ObservationIgnored private var api: (any ServiceAPI)?

    func configure(api: (any ServiceAPI)?, config: ServiceConfig?) {
        self.api = api
        #if DEBUG
        if AppEnvironment.isFixtureMode {
            if !ProcessInfo.processInfo.arguments.contains("unpriced") {
                log.rate = ElectricityRate(capacity: 27.28, price: 48.5, currency: "PKR")
            }
            return
        }
        #endif
        // Each service owns one vehicle. Replacing its access token must keep the same log.
        let url = config.map {
            let service = $0.baseURL.standardized.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let hash = SHA256.hash(data: Data(service.utf8))
            return URL.applicationSupportDirectory.appending(path: "energy-" + Data(hash).hexString + ".json")
        }
        guard url != file else { return }
        file = url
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
            self.file = nil
        }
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
            if AppEnvironment.isFixtureMode && lastFetch == nil {
                for visit in log.visits where visit.kind == .drive && (visit.distance ?? 0) < 15 {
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

    func setRate(_ rate: ElectricityRate) {
        log.rate = rate
        save()
    }

    func markEV(_ visit: EnergyVisit, enabled: Bool) {
        log.markEV(visit.id, enabled: enabled)
        visits = log.visits
        save()
    }

    private func save() {
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageError = nil
        } catch {
            storageError = "Couldn’t save your energy log on this iPhone."
        }
    }
}

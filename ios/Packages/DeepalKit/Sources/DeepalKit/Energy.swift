import Foundation

/// The existing history endpoint interleaves state changes and command receipts.
public struct EnergyReading: Codable, Equatable, Sendable {
    public let t: Int
    public let percent: Double?
    public let power: Bool?
    public let charge: ChargeState?
    public let odometerKm: Double?
    public let command: String?
    public let driveReportedAt: Int?
    public let fuelPercent: Int?
    public let engineRunning: Bool?

    public init(t: Int, percent: Double?, power: Bool?, charge: ChargeState?, odometerKm: Double? = nil,
                driveReportedAt: Int? = nil, fuelPercent: Int? = nil, engineRunning: Bool? = nil) {
        self.t = t
        self.percent = percent
        self.power = power
        self.charge = charge
        self.odometerKm = odometerKm
        self.driveReportedAt = driveReportedAt
        self.fuelPercent = fuelPercent
        self.engineRunning = engineRunning
        self.command = nil
    }

    var freshFuel: Int? {
        guard let driveReportedAt, driveReportedAt > t - 180, driveReportedAt <= t + 30,
              let fuelPercent, (0...100).contains(fuelPercent) else { return nil }
        return fuelPercent
    }

    var date: Date { Date(timeIntervalSince1970: TimeInterval(t)) }
    var connected: Bool { charge == .plugged || charge == .scheduled || charge?.isCharging == true }
    var level: Double? { percent.flatMap { (0...100).contains($0) ? $0 : nil } }
    var odo: Double? { odometerKm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
}

/// The price is a what-if estimate at the owner's current tariff, never a bill or a currency conversion.
public struct ElectricityRate: Codable, Equatable, Sendable {
    public let capacity: Double
    public let price: Decimal?
    public let currency: String
    public let tankCapacity: Double?
    public let fuelPrice: Decimal?
    public let dcPrice: Decimal?

    public init?(capacity: Double, price: Decimal?, currency: String,
                 tankCapacity: Double? = nil, fuelPrice: Decimal? = nil, dcPrice: Decimal? = nil) {
        guard capacity.isFinite, capacity > 0, capacity <= 1000,
              price.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              tankCapacity.map({ $0.isFinite && $0 > 0 && $0 <= 1000 }) ?? true,
              fuelPrice.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              dcPrice.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        self.capacity = capacity
        self.price = price
        self.currency = currency
        self.tankCapacity = tankCapacity
        self.fuelPrice = fuelPrice
        self.dcPrice = dcPrice
    }

    public func kWh(points: Double) -> Double { points * capacity / 100 }

    public func cost(points: Double) -> Decimal? { cost(points: points, at: price) }

    fileprivate func cost(points: Double, at price: Decimal?) -> Decimal? {
        guard let price, let percent = Decimal(string: String(points)), let kWh = Decimal(string: String(capacity)) else { return nil }
        return percent * kWh / 100 * price
    }

    /// Energy stored between two charge levels, excluding charger losses.
    public func chargeEstimate(from percent: Double, to target: Int, dc: Bool = false) -> (kWh: Double, cost: Decimal?)? {
        guard (0...100).contains(percent), (0...100).contains(target) else { return nil }
        let points = max(0, Double(target) - percent)
        return (kWh(points: points), cost(points: points, at: dc ? dcPrice : price))
    }

    public func litres(points: Double) -> Double? { tankCapacity.map { points * $0 / 100 } }

    public func petrolCost(points: Double) -> Decimal? {
        guard let fuelPrice, let tankCapacity, let tank = Decimal(string: String(tankCapacity)),
              let percent = Decimal(string: String(points)) else { return nil }
        return percent * tank / 100 * fuelPrice
    }

    /// Accept a single decimal separator, never silently parse a prefix or interpret grouping.
    public static func parse(_ text: String, locale: Locale = .current) -> Decimal? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = locale.decimalSeparator {
            value = value.replacingOccurrences(of: separator, with: ".")
        }
        guard !value.isEmpty, value.count <= 18,
              value.contains(where: { $0.wholeNumberValue != nil }),
              value.filter({ $0 == "." }).count <= 1 else { return nil }
        var normalized = ""
        for c in value {
            if c == "." { normalized.append(c) }
            else if let n = c.wholeNumberValue, (0...9).contains(n) { normalized += String(n) }
            else { return nil }
        }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Compare every report, since a refill can hide a drop between equal endpoints.
public struct DriveFuel: Equatable, Sendable {
    public enum Status: Sendable { case insufficient, steady, changed, engine, possibleRefuel }
    public let first: Int?
    public let last: Int?
    public let status: Status
    public let points: Double?
    fileprivate let steps: [EnergyVisit.Step]
    fileprivate static let refillThreshold = 5
    fileprivate static let coverageWindow = 600

    fileprivate init(_ rows: [EnergyReading], complete: Bool, recovered: Bool = false, visitStart: Date? = nil) {
        first = rows.first?.freshFuel
        last = rows.last?.freshFuel
        let levels = rows.compactMap(\.freshFuel)
        let pairs = zip(rows, rows.dropFirst())
        let refills = EnergyLog.refuels(rows)
        let samples = EnergyLog.fuelSamples(rows)
        let start = visitStart ?? rows.first?.date ?? .distantPast
        steps = zip(samples, samples.dropFirst()).compactMap { a, b in
            let drop = a.fuel - b.fuel
            return drop > 0 ? .init(from: max(a.date, start), to: max(b.date, start), change: Double(drop)) : nil
        }
        // A gap with a rising gauge cannot establish how much was filled or used.
        // A repeated vehicle report is also insufficient to measure a change.
        if let first, let last, samples.count > 1,
           samples.last?.time == rows.last?.driveReportedAt,
           samples.last?.fuel == last,
           !recovered || (rows.allSatisfy({ !$0.connected }) && first >= last) {
            let added = refills.reduce(0) { $0 + $1.after - $1.before }
            // An unexplained rise cannot establish zero consumption.
            let net = first - last + added
            if net < 0 || (net == 0 && rows.contains(where: { $0.engineRunning == true })) {
                points = nil
            } else {
                points = Double(net)
            }
        } else {
            points = nil
        }
        if !refills.isEmpty {
            status = .possibleRefuel
        } else if rows.contains(where: { $0.engineRunning == true }) {
            status = .engine
        } else if Set(levels).count > 1 {
            status = .changed
        } else if complete, rows.count > 1, levels.count == rows.count,
                  rows.allSatisfy({ $0.charge == .unplugged }),
                  pairs.allSatisfy({ a, b in
                      guard let x = a.driveReportedAt, let y = b.driveReportedAt,
                            let from = a.odo, let to = b.odo, to >= from,
                            let before = a.level, let after = b.level else { return false }
                      // A stationary gain could be an unobserved charge. A moving
                      // car may regenerate. Neither is evidence of fuel consumption.
                      return y > x && y - x <= Self.coverageWindow && b.t - a.t <= Self.coverageWindow && (to > from || after <= before)
                  }) {
            status = .steady
        } else {
            status = .insufficient
        }
    }
}

public struct EnergyVisit: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case drive, charge }

    /// A gap can end exactly when another session starts. Keep its confirmation
    /// tied to the original pair of readings, even if history is filled in later.
    public struct Gap: Hashable, Codable, Sendable {
        fileprivate let from: Int
        fileprivate let to: Int
        public let firstKm: Double
        public let lastKm: Double
    }

    public enum ID: Hashable, Codable, Sendable {
        case session(Int)
        case recovered(Gap)
    }

    public let kind: Kind
    public let id: ID
    public var gap: Gap? {
        if case let .recovered(bounds) = id { return bounds }
        return nil
    }
    public let start: Date
    public let end: Date
    public let initial: Double
    public let final: Double
    public let distance: Double?
    public let hasMeasurement: Bool
    public let partial: Bool
    public let chargingMode: ChargeState?
    public enum Mode: Sendable { case automatic, electric, fuel }
    public fileprivate(set) var mode: Mode = .automatic
    public let fuel: DriveFuel?
    public var evOnly: Bool { mode == .electric }
    public var likelyEV: Bool { mode == .automatic && fuel?.status == .steady }
    public var includedInEV: Bool { evOnly || likelyEV }
    public var points: Double { max(0, kind == .drive ? initial - final : final - initial) }

    public enum Charger: String, Sendable {
        case ac = "AC", dc = "DC", likelyDC = "Likely DC", unknown = "Type unknown", conflict = "AC and DC reported"
    }

    public func charger(capacity: Double?) -> Charger {
        switch chargingMode {
        case .chargingAC: return .ac
        case .chargingDC: return .dc
        case .unknown: return .conflict
        default:
            let seconds = end.timeIntervalSince(start)
            guard kind == .charge, let capacity, seconds >= 300, points >= 2,
                  points * capacity * 36 / seconds > 10 else { return .unknown }
            return .likelyDC
        }
    }

    /// Allocate a crossing visit between calendar periods. Fit observed changes to the net
    /// change so that regeneration cannot increase the total for a drive.
    fileprivate struct Step: Equatable, Sendable {
        let from: Date
        let to: Date
        let change: Double

        func fraction(in period: DateInterval) -> Double {
            if from == to { return period.start <= from && from < period.end ? 1 : 0 }
            let seconds = min(period.end, to).timeIntervalSince(max(period.start, from))
            return max(0, seconds) / to.timeIntervalSince(from)
        }
    }
    fileprivate let steps: [Step]
    fileprivate let gainSteps: [Step]

    /// Observed battery changes in either direction. Coarse samples miss
    /// consumption and replenishment that occur between reports.
    public func batteryDraw(in period: DateInterval) -> Double {
        guard kind == .drive, overlaps(period) else { return 0 }
        if gap != nil { return points }
        return steps.reduce(0) { $0 + $1.change * $1.fraction(in: period) }
    }

    public func batteryGain(in period: DateInterval) -> Double {
        guard kind == .drive, overlaps(period), gap == nil else { return 0 }
        return gainSteps.reduce(0) { $0 + $1.change * $1.fraction(in: period) }
    }

    public var fuelPoints: Double? {
        guard kind == .drive else { return nil }
        if mode == .electric { return 0 }
        if mode == .fuel && fuel?.points == 0 { return nil }
        return fuel?.points
    }

    public func fuelPoints(in period: DateInterval) -> Double? {
        guard overlaps(period), let points = fuelPoints else { return nil }
        if gap != nil || (start >= period.start && end <= period.end) || points == 0 { return points }
        guard let fuel else { return nil }
        let total = fuel.steps.reduce(0) { $0 + $1.change }
        guard total > 0 else { return nil }
        return points * fuel.steps.reduce(0) { $0 + $1.change * $1.fraction(in: period) } / total
    }

    public func overlaps(_ period: DateInterval) -> Bool {
        // An unobserved interval may span nights parked. Count it once on
        // the date the extra distance appeared, without inventing drive times.
        if gap != nil { return period.start <= end && end < period.end }
        return start < period.end && (end > period.start || start >= period.start)
    }

    public func points(in period: DateInterval) -> Double {
        guard overlaps(period) else { return 0 }
        if gap != nil || (start >= period.start && end <= period.end) { return points }
        let total = steps.reduce(0) { $0 + $1.change }
        guard total > 0 else { return 0 }
        return points * steps.reduce(0) { $0 + $1.change * $1.fraction(in: period) } / total
    }
}

public enum Powertrain: String, Codable, Sendable, CaseIterable {
    case automatic, batteryOnly, rangeExtender
}

public struct EnergyLog: Codable, Equatable, Sendable {
    public private(set) var readings: [EnergyReading] = []
    private var evDrives: Set<Int> = []
    private var evGaps: Set<EnergyVisit.Gap>?
    private var fuelDrives: Set<EnergyVisit.ID>?
    // Older services have only the current odometer. Preserve each fresh observation separately
    // so it cannot create a second power transition or change a visit's identity.
    private var observations: [Int: Double] = [:]
    public var rate: ElectricityRate?
    // Optional so older logs decode without migration. Never relabel a custom price in another currency.
    private var purchasePrices: [String: Decimal]?

    public enum Purchase: Sendable {
        case charge(Date), refuel(Date)
        fileprivate func key(_ currency: String, tariff: String = "c") -> String {
            switch self {
            case .charge(let date): return currency + "-" + tariff + String(Int(date.timeIntervalSince1970))
            case .refuel(let date): return currency + "-f" + String(Int(date.timeIntervalSince1970))
            }
        }
    }

    public func customPrice(for purchase: Purchase) -> Decimal? {
        guard let rate else { return nil }
        return purchasePrices?[purchase.key(rate.currency)]
    }

    public func hasSavedPrice(for purchase: Purchase) -> Bool {
        guard let rate else { return false }
        return ["c", "a", "d"].contains { purchasePrices?[purchase.key(rate.currency, tariff: $0)] != nil }
    }

    public mutating func setPrice(_ price: Decimal?, for purchase: Purchase) {
        guard let rate, price.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true else { return }
        if purchasePrices == nil { purchasePrices = [:] }
        if price == nil {
            for tariff in ["a", "d"] { purchasePrices?[purchase.key(rate.currency, tariff: tariff)] = nil }
        }
        purchasePrices?[purchase.key(rate.currency)] = price
        if purchasePrices?.isEmpty == true { purchasePrices = nil }
    }

    /// Preserve the original prices of existing purchases when changing defaults.
    public mutating func updateRate(_ next: ElectricityRate) {
        if let old = rate {
            let changingCurrency = old.currency != next.currency
            if changingCurrency || old.price != next.price || old.dcPrice != next.dcPrice {
                // Keep both outgoing tariffs. New evidence can still change the charger type.
                var prices = purchasePrices ?? [:]
                for visit in visits where visit.kind == .charge {
                    let purchase = Purchase.charge(visit.start)
                    for (tariff, value) in [("a", old.price), ("d", old.dcPrice)] {
                        let key = purchase.key(old.currency, tariff: tariff)
                        if prices[key] == nil { prices[key] = value }
                    }
                }
                purchasePrices = prices.isEmpty ? nil : prices
            }
            if let price = old.fuelPrice, changingCurrency || price != next.fuelPrice {
                for stop in Self.refuels(readings) where customPrice(for: .refuel(stop.id)) == nil {
                    setPrice(price, for: .refuel(stop.id))
                }
            }
        }
        rate = next
    }

    public func unitPrice(for visit: EnergyVisit) -> Decimal? {
        guard visit.kind == .charge else { return rate?.price }
        guard let rate else { return nil }
        let purchase = Purchase.charge(visit.start)
        if let custom = customPrice(for: purchase) { return custom }
        switch visit.charger(capacity: rate.capacity) {
        case .dc, .likelyDC: return purchasePrices?[purchase.key(rate.currency, tariff: "d")] ?? rate.dcPrice
        case .ac, .unknown: return purchasePrices?[purchase.key(rate.currency, tariff: "a")] ?? rate.price
        case .conflict: return nil
        }
    }

    public func electricCost(for visit: EnergyVisit, points: Double) -> Decimal? {
        rate?.cost(points: points, at: unitPrice(for: visit))
    }

    public func chargingCost(_ visits: [EnergyVisit], in period: DateInterval) -> Decimal? {
        var total: Decimal = 0
        for visit in visits where visit.kind == .charge && visit.overlaps(period) {
            let points = visit.points(in: period)
            guard visit.hasMeasurement else { return nil }
            if points == 0 { continue }
            guard let cost = electricCost(for: visit, points: points) else { return nil }
            total += cost
        }
        return total
    }

    public func fuelRate(for stop: Refuel) -> Decimal? {
        customPrice(for: .refuel(stop.id)) ?? rate?.fuelPrice
    }

    public func refuelCost(_ stop: Refuel) -> Decimal? {
        guard let price = fuelRate(for: stop), let tank = rate?.tankCapacity,
              let size = Decimal(string: String(tank)) else { return nil }
        return price * size * Decimal(stop.after - stop.before) / 100
    }

    /// Each vehicle has one capacity per resource, so percentage weights and unit weights are proportional.
    public func averagePrices(_ visits: [EnergyVisit]) -> (charge: Decimal?, fuel: Decimal?) {
        guard let rate else { return (nil, nil) }
        var charge: Decimal = 0, energy: Decimal = 0, fuel: Decimal = 0, filled: Decimal = 0
        for visit in visits where visit.kind == .charge && visit.hasMeasurement && visit.points > 0 {
            if let price = unitPrice(for: visit), let units = Decimal(string: String(visit.points)) {
                charge += units * price
                energy += units
            }
        }
        if rate.tankCapacity != nil {
            for stop in Self.refuels(readings) {
                guard let price = fuelRate(for: stop) else { continue }
                let units = Decimal(stop.after - stop.before)
                fuel += units * price
                filled += units
            }
        }
        return (energy > 0 ? charge / energy : nil, filled > 0 ? fuel / filled : nil)
    }

    // Optional for logs written before vehicle preferences were available.
    public var powertrain: Powertrain?

    public func batteryOnly(for state: ServiceState?) -> Bool {
        switch powertrain ?? .automatic {
        case .batteryOnly: return true
        case .rangeExtender: return false
        case .automatic:
            // A missing reading alone says nothing about the drivetrain. Even an
            // empty tank is evidence of a gauge on a range-extended vehicle.
            guard state?.capabilities?.fuel == false, state?.battery != nil,
                  state?.fuel?.percent == nil, state?.fuel?.rangeKm == nil else { return false }
            return !readings.contains { $0.fuelPercent != nil || $0.engineRunning == true }
        }
    }

    public init() {}

    public mutating func observe(_ state: ServiceState) {
        guard let t = state.updatedAt, let km = state.odometerKm, km.isFinite, km >= 0 else { return }
        observations[t] = km
    }

    public mutating func markEV(_ id: Int, enabled: Bool) {
        markEV(.session(id), enabled: enabled)
    }

    public mutating func markEV(_ id: EnergyVisit.ID, enabled: Bool) {
        setMode(id, enabled ? .electric : .automatic)
    }

    public mutating func setMode(_ id: EnergyVisit.ID, _ mode: EnergyVisit.Mode) {
        if mode == .fuel {
            if fuelDrives == nil { fuelDrives = [] }
            fuelDrives?.insert(id)
        } else {
            fuelDrives?.remove(id)
            if fuelDrives?.isEmpty == true { fuelDrives = nil }
        }
        let enabled = mode == .electric
        switch id {
        case .session(let t):
            if enabled { evDrives.insert(t) } else { evDrives.remove(t) }
        case .recovered(let bounds):
            if enabled {
                if evGaps == nil { evGaps = [] }
                evGaps?.insert(bounds)
            } else {
                evGaps?.remove(bounds)
                if evGaps?.isEmpty == true { evGaps = nil }
            }
        }
    }

    public enum TransferError: Error {
        case insufficientOverlap, conflictingHistory, conflictingSettings, conflictingRate, incompatibleFile
    }

    /// The destination belongs to a different build and may use a newer schema.
    /// Refuse to overwrite anything this build cannot round-trip.
    public static func copyHistory(from source: URL, to destination: URL) throws -> Int {
        let original = try Data(contentsOf: destination)
        let target = try transferLog(original)
        let combined = try target.addingHistory(from: transferLog(Data(contentsOf: source)))
        guard combined != target else { return target.readings.count }
        let data = try JSONEncoder().encode(combined)
        guard try JSONDecoder().decode(Self.self, from: data) == combined,
              try Data(contentsOf: destination) == original else { throw TransferError.conflictingHistory }
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return combined.readings.count
    }

    private static func transferLog(_ data: Data) throws -> Self {
        let log = try JSONDecoder().decode(Self.self, from: data)
        func fields(_ bytes: Data) throws -> NSDictionary {
            guard var object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                throw TransferError.incompatibleFile
            }
            // Codable writes sets in arbitrary order. Reading order still matters.
            for key in ["evDrives", "evGaps", "fuelDrives"] {
                if let values = object[key] as? [Any] { object[key] = NSCountedSet(array: values) }
            }
            return object as NSDictionary
        }
        guard try fields(data) == fields(JSONEncoder().encode(log)) else { throw TransferError.incompatibleFile }
        return log
    }

    /// For an explicit transfer between the owner's builds only. Check the overlap
    /// before combining. Normal server refresh replaces samples and ages out old rows.
    func addingHistory(from source: EnergyLog) throws -> EnergyLog {
        var result = self
        guard Set(readings.map(\.t)).count == readings.count,
              Set(source.readings.map(\.t)).count == source.readings.count else { throw TransferError.conflictingHistory }
        var samples = Dictionary(uniqueKeysWithValues: readings.map { ($0.t, $0) })
        var sharedKM = Set<Double>()
        for row in source.readings {
            if let previous = samples.updateValue(row, forKey: row.t) {
                guard previous == row else { throw TransferError.conflictingHistory }
                if let km = row.odo { sharedKM.insert(km) }
            }
        }
        guard sharedKM.count >= 2 else { throw TransferError.insufficientOverlap }
        result.readings = samples.values.sorted { $0.t < $1.t }
        try result.observations.merge(source.observations) { a, b in
            guard a == b else { throw TransferError.conflictingHistory }
            return a
        }
        if let rate, let other = source.rate, rate != other { throw TransferError.conflictingRate }
        if let powertrain, let other = source.powertrain, powertrain != other { throw TransferError.conflictingSettings }
        result.rate = rate ?? source.rate
        // Align each log independently before checking for disagreements between devices.
        result.purchasePrices = result.alignedPrices(purchasePrices)
        if let other = result.alignedPrices(source.purchasePrices) {
            result.purchasePrices = try (result.purchasePrices ?? [:]).merging(other) { a, b in
                guard a == b else { throw TransferError.conflictingRate }
                return a
            }
        }
        result.powertrain = powertrain ?? source.powertrain
        result.evDrives.formUnion(source.evDrives)
        if let gaps = source.evGaps { result.evGaps = (evGaps ?? []).union(gaps) }
        if let fuel = source.fuelDrives { result.fuelDrives = (fuelDrives ?? []).union(fuel) }
        for id in result.fuelDrives ?? [] {
            switch id {
            case .session(let t) where result.evDrives.contains(t): throw TransferError.conflictingSettings
            case .recovered(let gap) where result.evGaps?.contains(gap) == true: throw TransferError.conflictingSettings
            default: break
            }
        }
        // A session can keep its start ID but gain distance the owner never marked.
        let corrected = (visits + source.visits).filter { $0.mode != .automatic }
        let mergedCorrections = result.visits.filter { $0.mode != .automatic }
        guard corrected.allSatisfy(mergedCorrections.contains),
              mergedCorrections.allSatisfy(corrected.contains) else { throw TransferError.conflictingSettings }
        return result
    }

    // A late reading can move the start of an existing visit or the first
    // recorded rise at a fuel stop. Match only inside that same event.
    private func alignedPrices(_ supplied: [String: Decimal]?) -> [String: Decimal]? {
        guard var prices = supplied, !prices.isEmpty else { return nil }
        func align(_ events: [(Date, Date)], fuel: Bool) {
            var index = 0
            let keys = prices.keys.compactMap { key -> (Int, String)? in
                guard key.count > 5, (key.dropFirst(4).first == "f") == fuel,
                      let time = Int(key.dropFirst(5)) else { return nil }
                return (time, key)
            }.sorted { $0.0 < $1.0 }
            for (time, key) in keys {
                let date = Date(timeIntervalSince1970: TimeInterval(time))
                while index < events.count && events[index].1 < date { index += 1 }
                guard index < events.count, events[index].0 < date else { continue }
                let target = String(key.prefix(5)) + String(Int(events[index].0.timeIntervalSince1970))
                // A joined event uses its first price. Discard duplicate keys
                // so a reset cannot bring a superseded price back on refresh.
                let value = prices.removeValue(forKey: key)
                if prices[target] == nil { prices[target] = value }
            }
        }
        align(visits.reversed().filter { $0.kind == .charge }.map { ($0.start, $0.end) }, fuel: false)
        align(Self.refuels(readings).map { ($0.id, $0.lastObserved) }, fuel: true)
        return prices
    }

    /// Keep six months on the phone even as the service's 400-row window rolls over.
    public mutating func merge(_ history: [EnergyReading], now: Date = .now) {
        let cutoff = Int(now.timeIntervalSince1970) - 180 * 86_400
        var samples = Dictionary(readings.map { ($0.t, $0) }, uniquingKeysWith: { _, latest in latest })
        for row in history.reversed() where row.command == nil && row.t > 0 && row.t <= Int(now.timeIntervalSince1970) + 300 {
            samples[row.t] = row
        }
        readings = samples.values.filter { $0.t >= cutoff }.sorted { $0.t < $1.t }
        purchasePrices = alignedPrices(purchasePrices)
        observations = observations.filter { $0.key >= cutoff }
        purchasePrices = purchasePrices?.filter { (Int($0.key.dropFirst(5)) ?? 0) >= cutoff }
        if purchasePrices?.isEmpty == true { purchasePrices = nil }
        evDrives = evDrives.filter { $0 >= cutoff }
        if let fuelDrives {
            let remaining = fuelDrives.filter { id in
                switch id {
                case .session(let t): t >= cutoff
                case .recovered(let bounds): bounds.from >= cutoff
                }
            }
            self.fuelDrives = remaining.isEmpty ? nil : remaining
        }
        if let evGaps {
            let remaining = evGaps.filter { $0.from >= cutoff }
            self.evGaps = remaining.isEmpty ? nil : remaining
        }
    }

    private static let departureWindow = 1200
    private static let sessionWindow = 3600

    /// Only bridge an odometer increase that the ordinary drive builder
    /// cannot consume. Scheduled/plugged is common on arrival before charging.
    private func recovery(from a: EnergyReading, to b: EnergyReading) -> EnergyVisit? {
        guard let first = a.odo, let last = b.odo, last > first,
              let initial = a.level, let final = b.level,
              a.charge?.isCharging == false, b.charge?.isCharging == false else { return nil }
        let elapsed = b.t - a.t
        if !a.connected && !b.connected {
            if a.power == true && elapsed <= Self.sessionWindow { return nil }
            if a.power == false && b.power == true && elapsed <= Self.departureWindow { return nil }
        }
        let bounds = EnergyVisit.Gap(from: a.t, to: b.t, firstKm: first, lastKm: last)
        return EnergyVisit(kind: .drive, id: .recovered(bounds), start: a.date, end: b.date,
                           initial: initial, final: final, distance: last - first,
                           hasMeasurement: initial > final, partial: false, chargingMode: nil,
                           fuel: DriveFuel([a, b], complete: initial > final && !a.connected && !b.connected, recovered: true),
                           steps: [], gainSteps: [])
    }

    public var visits: [EnergyVisit] {
        var result: [EnergyVisit] = []
        var visit: VisitBuilder?
        var previous: EnergyReading?
        var maxOdo: Double = 0
        for row in readings {
            defer { maxOdo = max(maxOdo, row.odo ?? 0) }
            guard row.level != nil, row.charge != nil, row.charge != .unknown, row.power != nil || row.connected else {
                if let value = visit?.finish(partial: true) { result.append(value) }
                visit = nil
                previous = nil
                continue
            }
            if let last = previous {
                // A rollback followed by a return to the old reading isn't a trip.
                let recovered = last.odo == maxOdo ? recovery(from: last, to: row) : nil
                if recovered != nil || (visit != nil && row.t - last.t > Self.sessionWindow) {
                    if let value = visit?.finish(partial: true) { result.append(value) }
                    if let recovered { result.append(recovered) }
                    visit = nil
                    previous = nil
                }
            }
            let kind: EnergyVisit.Kind? = row.connected ? .charge : (row.power == true ? .drive : nil)
            if let active = visit, active.kind != kind {
                // The first stopped sample carries the last part of the trip or charge. A direct
                // change of mode has no measured boundary, so don't attribute that gap to either.
                if kind == nil { visit?.append(row) }
                if let value = visit?.finish(partial: kind != nil) { result.append(value) }
                visit = nil
            }
            if let kind {
                if visit == nil {
                    let parked = previous.flatMap {
                        !$0.connected && $0.power == false && row.t - $0.t <= Self.departureWindow ? $0 : nil
                    }
                    let stationaryStart = kind == .drive && (previous.map {
                        $0.power == false && !$0.connected && $0.odo != nil && $0.odo == row.odo
                    } ?? false)
                    visit = VisitBuilder(kind: kind, first: row, parked: parked, stationaryStart: stationaryStart)
                } else {
                    visit?.append(row)
                }
            }
            previous = row
        }
        if let value = visit?.finish(partial: true) { result.append(value) }
        for index in result.indices where result[index].kind == .drive {
            let id = result[index].id
            if fuelDrives?.contains(id) == true {
                result[index].mode = .fuel
            } else {
                switch id {
                case .session(let t) where evDrives.contains(t): result[index].mode = .electric
                case .recovered(let bounds) where evGaps?.contains(bounds) == true: result[index].mode = .electric
                default: break
                }
            }
        }
        return result.reversed()
    }

    public struct Refuel: Identifiable, Sendable {
        public let id: Date
        fileprivate var lastObserved: Date
        public let before: Int
        public let after: Int
    }

    /// The time is when the higher level was first reported, not the time at the pump.
    public func possibleRefuels(in period: DateInterval) -> [Refuel] {
        Self.refuels(readings).filter { period.start <= $0.id && $0.id < period.end }.reversed()
    }

    fileprivate struct FuelSample {
        let time: Int
        let fuel: Int
        let km: Double?
        let date: Date
    }

    fileprivate static func fuelSamples(_ rows: [EnergyReading]) -> [FuelSample] {
        var samples: [FuelSample] = []
        for row in rows {
            guard let fuel = row.freshFuel, let time = row.driveReportedAt,
                  time > (samples.last?.time ?? 0) else { continue }
            samples.append(FuelSample(time: time, fuel: fuel, km: row.odo, date: row.date))
        }
        return samples
    }

    fileprivate static func refuels(_ rows: [EnergyReading]) -> [Refuel] {
        var rise: (start: Int, before: Int, km: Double?, detected: Date?)?
        var stops: [Refuel] = []
        let samples = fuelSamples(rows)
        for (last, sample) in zip(samples, samples.dropFirst()) {
            let fuel = sample.fuel
            let time = sample.time
            // Several rises at one stop can be a single fill. Keep the
            // first detection time and show the latest reported gauge.
            let nearStop = rise?.km.flatMap { origin in sample.km.map { abs($0 - origin) <= 0.2 } } ?? false
            if fuel < last.fuel || !nearStop ||
                time - (rise?.start ?? time) > DriveFuel.coverageWindow {
                rise = nil
            }
            if fuel > last.fuel {
                var event = rise ?? (start: time, before: last.fuel, km: sample.km, detected: nil)
                if fuel - event.before >= DriveFuel.refillThreshold {
                    if event.detected != nil { stops.removeLast() }
                    let detected = event.detected ?? sample.date
                    stops.append(Refuel(id: detected, lastObserved: sample.date, before: event.before, after: fuel))
                    event.detected = detected
                }
                rise = event
            } else if rise?.detected != nil {
                stops[stops.count - 1].lastObserved = sample.date
            }
        }
        return stops
    }

    /// Give the bounds alongside their difference. On older services coverage may start
    /// well after midnight and a lone observation is not evidence of zero travel.
    public struct Mileage: Sendable {
        public let first: Double
        public let latest: Double
        public let firstAt: Date
        public let distance: Double?
    }

    public func mileage(in period: DateInterval) -> Mileage? {
        var samples = observations
        for row in readings {
            if let km = row.odo { samples[row.t] = km }
        }
        let times = samples.keys.filter {
            let t = TimeInterval($0)
            return t >= period.start.timeIntervalSince1970 && t < period.end.timeIntervalSince1970
        }
        guard let a = times.min(), let b = times.max(), let first = samples[a], let latest = samples[b] else { return nil }
        return Mileage(first: first, latest: latest, firstAt: Date(timeIntervalSince1970: TimeInterval(a)),
                       distance: b > a && latest >= first ? latest - first : nil)
    }
}

private struct VisitBuilder {
    let kind: EnergyVisit.Kind
    let first: EnergyReading
    let parked: EnergyReading?
    let stationaryStart: Bool
    var rows: [EnergyReading] = []

    init(kind: EnergyVisit.Kind, first: EnergyReading, parked: EnergyReading?, stationaryStart: Bool) {
        self.kind = kind
        self.first = first
        self.parked = parked
        self.stationaryStart = stationaryStart
        rows = [first]
    }

    mutating func append(_ row: EnergyReading) { rows.append(row) }

    func finish(partial: Bool) -> EnergyVisit? {
        guard let last = rows.last, let firstLevel = first.level, let final = last.level else { return nil }
        // The first active poll can already show movement or a charging gain. Only use a
        // nearby parked baseline when the direction of change is supported by the car.
        let moved = parked?.odo.flatMap { km in first.odo.map { $0 > km } } ?? false
        var initial = firstLevel
        if let before = parked?.level {
            if kind == .drive && moved && firstLevel < before { initial = before }
            if kind == .charge && first.charge?.isCharging == true && firstLevel > before { initial = before }
        }
        var mode = rows.first(where: { $0.charge?.isCharging == true })?.charge
        if rows.contains(where: { $0.charge?.isCharging == true && $0.charge != mode }) { mode = .unknown }
        if kind == .charge && mode == nil && final <= initial { return nil }
        let startOdo = parked?.odo ?? first.odo
        var distance: Double?
        if kind == .drive, rows.count > 1 || moved, let startOdo, let end = last.odo, end >= startOdo {
            distance = end - startOdo
        }
        var steps = zip(rows, rows.dropFirst()).compactMap { a, b -> EnergyVisit.Step? in
            guard let x = a.level, let y = b.level else { return nil }
            let delta = kind == .drive ? x - y : y - x
            return delta > 0 ? .init(from: a.date, to: b.date, change: delta) : nil
        }
        let gainSteps = kind == .drive ? zip(rows, rows.dropFirst()).compactMap { a, b -> EnergyVisit.Step? in
            guard let x = a.level, let y = b.level, y > x else { return nil }
            return .init(from: a.date, to: b.date, change: y - x)
        } : []
        if initial != firstLevel {
            steps.insert(.init(from: first.date, to: first.date, change: abs(initial - firstLevel)), at: 0)
        }
        var fuel: DriveFuel?
        if kind == .drive {
            // After a long idle the first active report can anchor the trip
            // only if the odometer still matches the last parked reading.
            let baseline = parked.flatMap { moved || first.t - $0.t <= DriveFuel.coverageWindow ? $0 : nil }
            let evidence = baseline.map { [$0] + rows } ?? rows
            let complete = !partial && (moved || stationaryStart) && (distance ?? 0) > 0 && initial > final
            fuel = DriveFuel(evidence, complete: complete, visitStart: first.date)
        }
        return EnergyVisit(kind: kind, id: .session(first.t), start: first.date, end: last.date,
                           initial: initial, final: final, distance: distance,
                           hasMeasurement: rows.count > 1 || initial != firstLevel,
                           partial: partial || (parked == nil && !stationaryStart),
                           chargingMode: mode, fuel: fuel, steps: steps, gainSteps: gainSteps)
    }
}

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

    public init?(capacity: Double, price: Decimal?, currency: String,
                 tankCapacity: Double? = nil, fuelPrice: Decimal? = nil) {
        guard capacity.isFinite, capacity > 0, capacity <= 1000,
              price.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              tankCapacity.map({ $0.isFinite && $0 > 0 && $0 <= 1000 }) ?? true,
              fuelPrice.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        self.capacity = capacity
        self.price = price
        self.currency = currency
        self.tankCapacity = tankCapacity
        self.fuelPrice = fuelPrice
    }

    public func kWh(points: Double) -> Double { points * capacity / 100 }

    public func cost(points: Double) -> Decimal? {
        guard let price, let percent = Decimal(string: String(points)), let kWh = Decimal(string: String(capacity)) else { return nil }
        return percent * kWh / 100 * price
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

public extension ElectricityRate {
    /// The currency used in a two-letter country, when the system knows one that can be saved.
    static func currency(country: String?) -> String? {
        guard let code = country?.trimmingCharacters(in: .whitespaces).uppercased(), code.count == 2,
              code.allSatisfy({ $0.isASCII && $0.isLetter }),
              let currency = Locale(identifier: "und_" + code).currency?.identifier,
              Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        return currency
    }

    /// The account country decides first, so an English (US) phone signed in to Pakistan starts in PKR.
    static func defaultCurrency(country: String?, locale: Locale = .current) -> String {
        if let currency = currency(country: country) { return currency }
        if let currency = locale.currency?.identifier, Locale.commonISOCurrencyCodes.contains(currency) { return currency }
        return "PKR"
    }
}

/// Brochure pack and tank sizes to start from. They are unverified and may be gross rather than usable capacity,
/// so the app labels them as estimates and owners can edit them.
public struct VehiclePreset: Identifiable, Equatable, Sendable {
    public let series: String
    public let petrol: Bool
    public let capacity: Double
    public let tank: Double?

    public var id: String { series + (petrol ? "-reev-" : "-ev-") + String(capacity) }

    public static let all = [
        VehiclePreset(series: "S05", petrol: true, capacity: 27.28, tank: 45),
        VehiclePreset(series: "S05", petrol: false, capacity: 56.12, tank: nil),
        VehiclePreset(series: "S05", petrol: false, capacity: 68.8, tank: nil),
        VehiclePreset(series: "S07", petrol: true, capacity: 31.73, tank: nil),
        VehiclePreset(series: "S07", petrol: true, capacity: 39.05, tank: nil),
        VehiclePreset(series: "S07", petrol: false, capacity: 79.97, tank: nil),
        VehiclePreset(series: "L07", petrol: true, capacity: 28.39, tank: nil),
        VehiclePreset(series: "L07", petrol: true, capacity: 35.07, tank: nil),
    ]

    /// Only the reported series when it is listed, otherwise every model. A known powertrain also filters the list,
    /// which can leave it empty. A nil `petrol` means the car has not reported its powertrain.
    public static func suggestions(series: String?, petrol: Bool?) -> [VehiclePreset] {
        let name = series?.uppercased() ?? ""
        let matches = all.filter { name.contains($0.series) }
        return (matches.isEmpty ? all : matches).filter { petrol == nil || $0.petrol == petrol }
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

public struct EnergyLog: Codable, Equatable, Sendable {
    public private(set) var readings: [EnergyReading] = []
    private var evDrives: Set<Int> = []
    private var evGaps: Set<EnergyVisit.Gap>?
    private var fuelDrives: Set<EnergyVisit.ID>?
    // Older services have only the current odometer. Preserve each fresh observation separately
    // so it cannot create a second power transition or change a visit's identity.
    private var observations: [Int: Double] = [:]
    public var rate: ElectricityRate?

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

    /// Keep six months on the phone even as the service's 400-row window rolls over.
    public mutating func merge(_ history: [EnergyReading], now: Date = .now) {
        let cutoff = Int(now.timeIntervalSince1970) - 180 * 86_400
        var samples = Dictionary(readings.map { ($0.t, $0) }, uniquingKeysWith: { _, latest in latest })
        for row in history.reversed() where row.command == nil && row.t > 0 && row.t <= Int(now.timeIntervalSince1970) + 300 {
            samples[row.t] = row
        }
        readings = samples.values.filter { $0.t >= cutoff }.sorted { $0.t < $1.t }
        observations = observations.filter { $0.key >= cutoff }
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
                    stops.append(Refuel(id: detected, before: event.before, after: fuel))
                    event.detected = detected
                }
                rise = event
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
        let mode = rows.first(where: { $0.charge?.isCharging == true })?.charge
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

import Foundation

/// The existing history endpoint interleaves state changes and command receipts.
public struct EnergyReading: Codable, Equatable, Sendable {
    public let t: Int
    public let percent: Double?
    public let power: Bool?
    public let charge: ChargeState?
    public let odometerKm: Double?
    public let command: String?

    public init(t: Int, percent: Double?, power: Bool?, charge: ChargeState?, odometerKm: Double? = nil) {
        self.t = t
        self.percent = percent
        self.power = power
        self.charge = charge
        self.odometerKm = odometerKm
        self.command = nil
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

    public init?(capacity: Double, price: Decimal?, currency: String) {
        guard capacity.isFinite, capacity > 0, capacity <= 1000,
              price.map({ !$0.isNaN && $0 >= 0 && $0 <= 1_000_000_000 }) ?? true,
              Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        self.capacity = capacity
        self.price = price
        self.currency = currency
    }

    public func kWh(points: Double) -> Double { points * capacity / 100 }

    public func cost(points: Double) -> Decimal? {
        guard let price, let percent = Decimal(string: String(points)), let kWh = Decimal(string: String(capacity)) else { return nil }
        return percent * kWh / 100 * price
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

public struct EnergyVisit: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case drive, charge }
    public let kind: Kind
    public let id: Int
    public let start: Date
    public let end: Date
    public let initial: Double
    public let final: Double
    public let distance: Double?
    public let hasMeasurement: Bool
    public let partial: Bool
    public let chargingMode: ChargeState?
    public let evOnly: Bool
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

    public func overlaps(_ period: DateInterval) -> Bool {
        start < period.end && (end > period.start || start >= period.start)
    }

    public func points(in period: DateInterval) -> Double {
        guard overlaps(period) else { return 0 }
        if start >= period.start && end <= period.end { return points }
        let total = steps.reduce(0) { $0 + $1.change }
        guard total > 0 else { return 0 }
        return points * steps.reduce(0) { $0 + $1.change * $1.fraction(in: period) } / total
    }
}

public struct EnergyLog: Codable, Equatable, Sendable {
    public private(set) var readings: [EnergyReading] = []
    private var evDrives: Set<Int> = []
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
        if enabled { evDrives.insert(id) } else { evDrives.remove(id) }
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
    }

    public var visits: [EnergyVisit] {
        var result: [EnergyVisit] = []
        var visit: VisitBuilder?
        var previous: EnergyReading?
        for row in readings {
            // A long gap while active or a missing gauge is a boundary. Never bill the missing interval.
            if let last = previous, visit != nil && row.t - last.t > 3600 {
                if let value = visit?.finish(evDrives, partial: true) { result.append(value) }
                visit = nil
                previous = nil
            }
            guard row.level != nil, row.charge != nil, row.charge != .unknown, row.power != nil || row.connected else {
                if let value = visit?.finish(evDrives, partial: true) { result.append(value) }
                visit = nil
                previous = nil
                continue
            }
            let kind: EnergyVisit.Kind? = row.connected ? .charge : (row.power == true ? .drive : nil)
            if let active = visit, active.kind != kind {
                // The first stopped sample carries the last part of the trip or charge. A direct
                // change of mode has no measured boundary, so don't attribute that gap to either.
                if kind == nil { visit?.append(row) }
                if let value = visit?.finish(evDrives, partial: kind != nil) { result.append(value) }
                visit = nil
            }
            if let kind {
                if visit == nil {
                    let parked = previous.flatMap { !$0.connected && $0.power == false ? $0 : nil }
                    visit = VisitBuilder(kind: kind, first: row, parked: parked)
                } else {
                    visit?.append(row)
                }
            }
            previous = row
        }
        if let value = visit?.finish(evDrives, partial: true) { result.append(value) }
        return result.reversed()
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
    var rows: [EnergyReading] = []

    init(kind: EnergyVisit.Kind, first: EnergyReading, parked: EnergyReading?) {
        self.kind = kind
        self.first = first
        self.parked = parked
        rows = [first]
    }

    mutating func append(_ row: EnergyReading) { rows.append(row) }

    func finish(_ ev: Set<Int>, partial: Bool) -> EnergyVisit? {
        guard let last = rows.last, let firstLevel = first.level, let final = last.level else { return nil }
        // The first active poll can already show movement or a charging gain. Only use a
        // nearby parked baseline when the direction of change is supported by the car.
        let recent = parked.flatMap { first.t - $0.t <= 1200 ? $0 : nil }
        let moved = recent?.odo.flatMap { km in first.odo.map { $0 > km } } ?? false
        var initial = firstLevel
        if let before = recent?.level {
            if kind == .drive && moved && firstLevel < before { initial = before }
            if kind == .charge && first.charge?.isCharging == true && firstLevel > before { initial = before }
        }
        let mode = rows.first(where: { $0.charge?.isCharging == true })?.charge
        if kind == .charge && mode == nil && final <= initial { return nil }
        let startOdo = recent?.odo ?? first.odo
        var distance: Double?
        if kind == .drive, rows.count > 1 || moved, let startOdo, let end = last.odo, end >= startOdo {
            distance = end - startOdo
        }
        var steps = zip(rows, rows.dropFirst()).compactMap { a, b -> EnergyVisit.Step? in
            guard let x = a.level, let y = b.level else { return nil }
            let delta = kind == .drive ? x - y : y - x
            return delta > 0 ? .init(from: a.date, to: b.date, change: delta) : nil
        }
        if initial != firstLevel {
            steps.insert(.init(from: first.date, to: first.date, change: abs(initial - firstLevel)), at: 0)
        }
        let missedStart = recent == nil && (parked?.level != firstLevel || parked?.odo != first.odo)
        return EnergyVisit(kind: kind, id: first.t, start: first.date, end: last.date,
                           initial: initial, final: final, distance: distance,
                           hasMeasurement: rows.count > 1 || initial != firstLevel,
                           partial: partial || parked == nil || missedStart,
                           chargingMode: mode, evOnly: kind == .drive && ev.contains(first.t), steps: steps)
    }
}

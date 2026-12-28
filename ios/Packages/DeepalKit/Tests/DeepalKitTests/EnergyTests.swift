import Foundation
import Testing
@testable import DeepalKit

@Suite struct EnergyTests {
    @Test func targetDoesNotInventChargeOrPrice() throws {
        let rate = try #require(ElectricityRate(capacity: 28, price: 50, currency: "PKR"))
        let estimate = try #require(rate.chargeEstimate(from: 48, to: 80))
        #expect(estimate.kWh == 8.96)
        #expect(estimate.cost == 448)
        #expect(rate.chargeEstimate(from: 82, to: 80)?.kWh == 0)
        #expect(rate.chargeEstimate(from: .nan, to: 80) == nil)
        #expect(rate.chargeEstimate(from: 42, to: 101) == nil)
        let unknown = try #require(ElectricityRate(capacity: 60, price: nil, currency: "PKR"))
        #expect(unknown.chargeEstimate(from: 40, to: 80)?.cost == nil)
    }

    private let base = 1_798_761_600
    func row(_ seconds: Int, _ level: Double?, _ power: Bool = false, _ charge: ChargeState = .unplugged, km: Double? = nil) -> EnergyReading {
        EnergyReading(t: base + seconds, percent: level, power: power, charge: charge, odometerKm: km)
    }
    func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(base + seconds)) }
    func log(_ rows: [EnergyReading]) -> EnergyLog {
        var log = EnergyLog()
        log.merge(rows.reversed(), now: date(90_000))
        return log
    }

    @Test func buildTransferRetainsBothHistoriesAndCorrectionsExactlyOnce() throws {
        let shared = [row(-60, 80, km: 10), row(0, 80, true, km: 10), row(60, 79, km: 11)]
        var hosted = log(shared + [row(8000, 76, km: 14)])
        var local = log([row(-2200, 82, true, km: 9), row(-2000, 80, km: 10)] + shared)
        hosted.setMode(.session(base), .fuel)
        let gap = try #require(hosted.visits.first { $0.gap != nil })
        hosted.markEV(gap.id, enabled: true)
        local.markEV(base - 2200, enabled: true)
        local.rate = ElectricityRate(capacity: 28, price: 50, currency: "PKR")
        var state = ServiceState()
        state.updatedAt = base + 30
        state.odometerKm = 10.5
        local.observe(state)
        let combined = try hosted.addingHistory(from: local)
        #expect(combined.readings.map(\.t) == [base - 2200, base - 2000, base - 60, base, base + 60, base + 8000])
        #expect(combined.rate == local.rate)
        #expect(combined.visits.contains { $0.id == gap.id && $0.evOnly })
        #expect(try combined.addingHistory(from: local) == combined)
        #expect(try local.addingHistory(from: hosted) == combined)
        #expect(try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(combined)) == combined)
        state.odometerKm = 10.6
        hosted.observe(state)
        #expect(throws: EnergyLog.TransferError.conflictingHistory) { try hosted.addingHistory(from: local) }
    }

    @Test func transferRejectsBackfillThatWouldHideADriveCorrection() throws {
        var short = log([row(0, 80, true, km: 10), row(60, 79, true, km: 11)])
        short.markEV(base, enabled: true)
        let longer = log(short.readings + [row(90, 75, km: 14)])
        #expect(throws: EnergyLog.TransferError.conflictingSettings) { try longer.addingHistory(from: short) }

        var target = log([row(0, 80, km: 10), row(8000, 76, km: 14)])
        let gap = try #require(target.visits.first { $0.gap != nil })
        target.markEV(gap.id, enabled: true)
        let source = log(target.readings + [row(4000, 78, km: 12)])
        #expect(throws: EnergyLog.TransferError.conflictingSettings) { try target.addingHistory(from: source) }
    }

    @Test func buildTransferWritesOnlyTheExistingDestinationAndRefusesUnknownFields() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "local.json")
        let target = dir.appending(path: "testflight.json")
        let shared = [row(0, 80, true, km: 10), row(60, 79, km: 11)]
        let data = try JSONEncoder().encode(log(shared + [row(120, 78, km: 12)]))
        try data.write(to: source)
        #expect(throws: (any Error).self) { try EnergyLog.copyHistory(from: source, to: target) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        var existing = log(shared + [row(8000, 74, km: 16)])
        existing.setMode(.session(base), .fuel)
        let gap = try #require(existing.visits.first { $0.gap != nil })
        existing.markEV(gap.id, enabled: true)
        existing.rate = ElectricityRate(capacity: 28, price: 50, currency: "PKR")
        var state = ServiceState()
        state.updatedAt = base + 30
        state.odometerKm = 10.5
        existing.observe(state)
        let original = try JSONEncoder().encode(existing)
        var newer = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        newer["futureField"] = true
        let newerData = try JSONSerialization.data(withJSONObject: newer)
        try newerData.write(to: target)
        #expect(throws: EnergyLog.TransferError.incompatibleFile) { try EnergyLog.copyHistory(from: source, to: target) }
        #expect(try Data(contentsOf: target) == newerData)
        try original.write(to: target)
        try data.write(to: source)
        #expect(throws: EnergyLog.TransferError.conflictingSettings) { try EnergyLog.copyHistory(from: source, to: target) }
        #expect(try Data(contentsOf: target) == original)
        let extra = row(8100, 73, km: 16)
        let compatible = try JSONEncoder().encode(log(shared + [extra]))
        try compatible.write(to: source)
        #expect(try EnergyLog.copyHistory(from: source, to: target) == 4)
        let firstCopy = try Data(contentsOf: target)
        existing.merge([extra], now: date(9000))
        #expect(try JSONDecoder().decode(EnergyLog.self, from: firstCopy) == existing)
        #expect(try EnergyLog.copyHistory(from: source, to: target) == 4)
        #expect(try Data(contentsOf: target) == firstCopy)
        #expect(try Data(contentsOf: source) == compatible)
    }

    @Test func buildTransferRejectsInsufficientEvidenceAndConflicts() {
        let shared = [row(0, 80, true, km: 10), row(60, 79, km: 11)]
        var hosted = log(shared)
        let stationary = log([shared[0], row(20, 80, km: 10)])
        #expect(throws: EnergyLog.TransferError.insufficientOverlap) { try stationary.addingHistory(from: stationary) }
        #expect(throws: EnergyLog.TransferError.insufficientOverlap) { try hosted.addingHistory(from: log([])) }
        let changed = log([shared[0], row(60, 75, km: 11)])
        #expect(throws: EnergyLog.TransferError.conflictingHistory) { try hosted.addingHistory(from: changed) }
        var local = hosted
        hosted.setMode(.session(base), .fuel)
        local.markEV(base, enabled: true)
        #expect(throws: EnergyLog.TransferError.conflictingSettings) { try hosted.addingHistory(from: local) }
        local.markEV(base, enabled: false)
        hosted.rate = ElectricityRate(capacity: 28, price: 50, currency: "PKR")
        local.rate = ElectricityRate(capacity: 28, price: 60, currency: "PKR")
        #expect(throws: EnergyLog.TransferError.conflictingRate) { try hosted.addingHistory(from: local) }
    }

    @Test func historyUsesTheFullWindowAndIgnoresCommandReceipts() async throws {
        let rec = Recorder()
        let client = stubClient(body: """
        [{"t":1798761660,"power":false,"percent":73,"charge":"unplugged"},
         {"t":1798761659,"command":"flash"},
         {"t":1798761600,"power":true,"percent":76,"charge":"unplugged"}]
        """, recorder: rec)
        let rows = try await client.history()
        #expect(rec.last?.httpMethod == "GET")
        #expect(rec.last?.url?.path == "/v1/history")
        #expect(rec.last?.url?.query == "limit=400")
        var energy = log([])
        energy.merge(rows, now: date(200))
        energy.merge(rows, now: date(300))
        #expect(energy.readings.count == 2)
        #expect(energy.visits.first?.points == 3)
        #expect(energy.visits.first?.distance == nil)
        #expect(energy.visits.first?.partial == true)
    }

    @Test func chargingPauseWhilePluggedIsOneVisitAndCannotAlsoBeADrive() throws {
        let energy = log([row(0, 15), row(60, 15, false, .plugged), row(120, 16, true, .chargingAC),
                          row(500, 21, false, .plugged), row(600, 22, true, .chargingAC), row(700, 23)])
        #expect(energy.visits.count == 1)
        let visit = try #require(energy.visits.first)
        #expect(visit.kind == .charge)
        #expect(visit.points == 8)
        #expect(!visit.partial)
        #expect(visit.chargingMode == .chargingAC)
        #expect(log([row(0, 19, false, .plugged), row(100, 19)]).visits.isEmpty)
    }

    @Test func midnightSplitIncludesRegenerationOnlyOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = calendar.startOfDay(for: date(0))
        #expect(midnight == date(0))
        let yesterday = try #require(calendar.dateInterval(of: .day, for: date(-1)))
        let today = try #require(calendar.dateInterval(of: .day, for: date(0)))
        let energy = log([row(-1200, 80), row(-900, 80, true), row(300, 76, true), row(400, 78, true), row(500, 74)])
        let visit = try #require(energy.visits.first)
        #expect(visit.points == 6)
        #expect(visit.points(in: yesterday) == 2.25)
        #expect(visit.points(in: today) == 3.75)
        #expect(visit.points(in: try #require(calendar.dateInterval(of: .weekOfYear, for: date(0)))) == 6)
        let boundary = try #require(log([row(-300, 5, true), row(0, 3)]).visits.first)
        #expect(!boundary.overlaps(today))
        #expect(boundary.points(in: yesterday) == 2)
    }

    @Test func gapsInvalidSamplesAndModeChangesDoNotInventEnergy() {
        let energy = log([row(0, 75, true), row(120, 72, true), row(200, nil), row(300, 50, true), row(400, 110),
                          row(500, 45, true), row(8000, 10, false, .chargingDC), row(8300, 16, false, .chargingDC),
                          row(8500, 30, true), row(8700, 31)])
        #expect(energy.visits.reduce(0) { $0 + $1.points } == 9)
        #expect(energy.visits.allSatisfy { $0.partial })
    }

    @Test func loneOrAmbiguousReadingsDoNotBecomeFreeDrives() throws {
        let started = try #require(log([row(0, 70, true, km: 120)]).visits.first)
        #expect(!started.hasMeasurement)
        #expect(started.distance == nil)
        let unknown = EnergyReading(t: base, percent: 84, power: true, charge: nil)
        #expect(log([unknown, row(10, 80)]).visits.isEmpty)
        let unchanged = try #require(log([row(0, 90, true), row(300, 90)]).visits.first)
        #expect(unchanged.hasMeasurement)
        #expect(unchanged.points == 0)
    }

    @Test func firstPollCountsEarlyMovementOrChargingButNeverAnUnobservedGap() throws {
        let started = log([row(0, 75, km: 110), row(100, 73, true, km: 112), row(300, 73, km: 113),
                           row(400, 76, false, .chargingDC), row(1000, 82)])
        let drive = try #require(started.visits.last)
        #expect(drive.points == 2)
        #expect(drive.distance == 3)
        #expect(started.visits.first?.points == 9)
        let parked = log([row(0, 90, km: 100), row(7200, 80, true, km: 110), row(7500, 78, km: 111)])
        #expect(parked.visits.first?.points == 2)
        #expect(parked.visits.first?.partial == true)
        let still = log([row(0, 90, km: 100), row(100, 88, true, km: 100), row(300, 87, km: 101)])
        #expect(still.visits.first?.points == 1)
    }

    @Test func evMarkingAndTariffSurviveRefreshAndRoundTrip() throws {
        let rows = [row(0, 90, km: 101), row(100, 90, true, km: 102), row(700, 80, km: 113.5),
                    row(800, 80, true), row(900, 78)]
        var energy = log(rows)
        energy.markEV(base + 100, enabled: true)
        energy.rate = ElectricityRate(capacity: 20, price: 42.5, currency: "PKR")
        energy.merge(rows.reversed(), now: date(1000))
        let saved = try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(energy))
        #expect(energy == saved)
        let ev = saved.visits.filter(\.evOnly)
        #expect(ev.count == 1)
        #expect(ev.first?.distance == 12.5)
        #expect(saved.rate?.cost(points: ev[0].points) == 85)
        #expect(saved.rate?.kWh(points: ev[0].points) == 2)
        energy.markEV(base + 100, enabled: false)
        #expect(energy.visits.allSatisfy { !$0.evOnly })
        energy.merge([], now: date(181 * 86400))
        #expect(energy.visits.isEmpty)
    }

    @Test func oldServiceOdometerNeedsTwoRealReadingsAndRejectsRollback() {
        var energy = log([])
        let day = DateInterval(start: date(0), end: date(86400))
        var state = ServiceState()
        state.updatedAt = base
        state.odometerKm = 100
        energy.observe(state)
        #expect(energy.mileage(in: day)?.distance == nil)
        state.updatedAt = base + 600
        state.odometerKm = 115
        energy.observe(state)
        #expect(energy.mileage(in: day)?.distance == 15)
        state.updatedAt = base + 700
        state.odometerKm = 85
        energy.observe(state)
        #expect(energy.mileage(in: day)?.distance == nil)
        #expect(energy.visits.isEmpty)
    }

    @Test func stationarySessionsAroundMissingTripRecoverOnceAndRequireConfirmation() throws {
        let rows = [row(0, 82, km: 200), row(30, 82, true, km: 200), row(120, 82, km: 200),
                    row(60_000, 55, false, .scheduled, km: 230.5),
                    row(62_000, 55, true, km: 230.5), row(62_300, 55, false, .scheduled, km: 230.5)]
        var energy = log(rows)
        energy.rate = ElectricityRate(capacity: 28, price: 50, currency: "PKR")
        // The on-device log predates gap confirmations.
        let old = try JSONEncoder().encode(energy)
        #expect(!String(decoding: old, as: UTF8.self).contains("evGaps"))
        energy = try JSONDecoder().decode(EnergyLog.self, from: old)
        let visit = try #require(energy.visits.first { $0.gap != nil })
        #expect(!visit.evOnly)
        #expect(visit.hasMeasurement)
        #expect(visit.gap?.firstKm == 200 && visit.gap?.lastKm == 230.5)
        #expect(visit.distance == 30.5 && visit.points == 27)
        #expect(energy.rate?.kWh(points: visit.points) == 7.56)
        #expect(energy.rate?.cost(points: visit.points) == 378)
        energy.markEV(visit.id, enabled: true)
        energy = try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(energy))
        energy.merge(rows.reversed(), now: date(70_000))
        let day = DateInterval(start: date(0), end: date(86_400))
        let week = DateInterval(start: date(-172_800), duration: 604_800)
        for period in [day, week] {
            #expect(energy.mileage(in: period)?.distance == 30.5)
            for visits in [energy.visits, energy.visits.filter(\.evOnly)] {
                #expect(visits.reduce(0) { $0 + $1.points(in: period) } == 27)
                #expect(visits.compactMap(\.distance).reduce(0, +) == 30.5)
            }
        }
        #expect(energy.readings == rows)
        #expect(energy.visits.filter(\.evOnly).map(\.id) == [visit.id])
        energy.markEV(visit.id, enabled: false)
        #expect(energy.visits.allSatisfy { !$0.evOnly })
        energy.markEV(visit.id, enabled: true)
        energy.merge([], now: date(182 * 86_400))
        #expect(!String(decoding: try JSONEncoder().encode(energy), as: UTF8.self).contains("evGaps"))
    }

    @Test func lateReportsReplaceEstimatesAndDoNotLeakEVConfirmation() throws {
        var energy = log([row(0, 70, km: 50), row(900, 57, km: 65)])
        let gap = try #require(energy.visits.first)
        energy.markEV(gap.id, enabled: true)
        energy.merge([row(300, 66, true, km: 55), row(600, 60, true, km: 62)], now: date(1000))
        #expect(energy.visits.count == 1)
        let drive = try #require(energy.visits.first)
        #expect(drive.gap == nil && !drive.evOnly)
        #expect(drive.distance == 15 && drive.points == 13)

        var split = log([row(0, 70, km: 50), row(900, 57, km: 65)])
        split.markEV(gap.id, enabled: true)
        split.merge([row(300, 66, km: 55)], now: date(1000))
        #expect(split.visits.count == 2)
        #expect(split.visits.allSatisfy { !$0.evOnly })
        #expect(split.visits.reduce(0) { $0 + $1.points } == 13)
    }

    @Test func missedMovementAndObservedDrivesNeverOverlap() throws {
        let energy = log([row(0, 100, km: 0), row(1200, 97, true, km: 3), row(4800, 94, km: 6),
                          row(6001, 92, true, km: 8), row(6100, 90, true, km: 10),
                          row(9701, 81, true, km: 19), row(9800, 80, km: 20)])
        let visits = energy.visits
        #expect(Set(visits.map(\.id)).count == visits.count)
        #expect(visits.filter { $0.gap != nil }.map(\.points) == [9, 2])
        #expect(visits.reduce(0) { $0 + $1.points } == 20)
        #expect(visits.compactMap(\.distance).reduce(0, +) == 20)
        let direct = log([row(0, 80, true, km: 10), row(60, 77, true, km: 13),
                          row(120, 75, false, .plugged, km: 15), row(180, 80, false, .chargingAC, km: 15)])
        #expect(direct.visits.filter { $0.kind == .drive }.reduce(0) { $0 + $1.points } == 5)
        #expect(direct.visits.filter { $0.kind == .charge }.map(\.points) == [5])
    }

    @Test func gapAtMidnightCountsOnTheReportingDayOnly() throws {
        let energy = log([row(-80_000, 75, km: 10), row(0, 60, km: 30)])
        let gap = try #require(energy.visits.first)
        let before = DateInterval(start: date(-86_400), end: date(0))
        let after = DateInterval(start: date(0), end: date(86_400))
        #expect(!gap.overlaps(before) && gap.points(in: before) == 0)
        #expect(gap.overlaps(after) && gap.points(in: after) == 15)
    }

    @Test func recoveryRejectsUnreliableReadingsAndSeparatesDistanceFromEnergy() throws {
        let parked = row(0, 75, km: 200)
        for next in [row(100, 70, km: 200), row(100, 72, km: 199), row(100, 60),
                     row(100, nil, km: 210), row(100, -1, km: 210), row(100, 70, km: .infinity),
                     row(100, 70, false, .unknown, km: 210), row(100, 70, false, .chargingAC, km: 210)] {
            #expect(log([parked, next]).visits.allSatisfy { $0.gap == nil })
        }
        #expect(log([parked, row(100, 70, km: 150), row(120, 65, km: 200)]).visits.isEmpty)
        for final in [75.0, 80.0] {
            let gap = try #require(log([parked, row(500, final, km: 210)]).visits.first)
            #expect(gap.distance == 10 && !gap.hasMeasurement && gap.points == 0)
        }
    }

    @Test func pricesDistinguishFreeFromUnsetAndRejectInvalidInput() {
        #expect(ElectricityRate(capacity: 20, price: 0, currency: "EUR")?.cost(points: 31) == 0)
        #expect(ElectricityRate(capacity: 20, price: nil, currency: "EUR")?.cost(points: 31) == nil)
        #expect(ElectricityRate(capacity: 20, price: -1, currency: "USD") == nil)
        #expect(ElectricityRate(capacity: 0, price: 1, currency: "USD") == nil)
        #expect(ElectricityRate(capacity: 20, price: 1, currency: "FAKE") == nil)
        #expect(ElectricityRate.parse(" 0,173 ", locale: Locale(identifier: "de_DE")) == 0.173)
        for bad in ["", ".", "NaN", "3.2.5", "45k", "-0.3", "34 2", "1e6"] {
            #expect(ElectricityRate.parse(bad) == nil)
        }
    }
}

extension EnergyTests {
    private func report(_ time: Int, _ km: Double, _ soc: Double, _ fuel: Int? = 60,
                        on: Bool = false, engine: Bool? = nil, lag: Int = 0,
                        charge: ChargeState = .unplugged) -> EnergyReading {
        EnergyReading(t: base + time, percent: soc, power: on, charge: charge, odometerKm: km,
                      driveReportedAt: base + time - lag, fuelPercent: fuel, engineRunning: engine)
    }

    @Test func mixedDriveAccountsForRefillAndEngineReplenishment() throws {
        let energy = log([report(0, 100, 19, 15, on: true),
                          report(120, 104, 18, 14, on: true),
                          report(240, 104, 18, 67, on: true),
                          report(360, 104.1, 18, 70, on: true),
                          report(480, 150, 35, 50, on: true, engine: true),
                          report(600, 180, 20, 40, on: true),
                          report(720, 210, 34, 25, on: true, engine: true),
                          report(840, 539.7, 18, 6)])
        let visit = try #require(energy.visits.first)
        let day = DateInterval(start: date(0), end: date(86_400))
        let refill = try #require(energy.possibleRefuels(in: day).first)
        #expect(refill.before == 14 && refill.after == 70)
        #expect(visit.fuelPoints == 65)
        #expect(visit.fuelPoints(in: day) == 65)
        #expect(visit.batteryDraw(in: day) == 32)
        #expect(visit.batteryGain(in: day) == 31)
        #expect(visit.points == 1)
        let rate = try #require(ElectricityRate(capacity: 28, price: 50, currency: "PKR", tankCapacity: 44.9, fuelPrice: 301))
        #expect(abs((rate.litres(points: 65) ?? 0) - 29.185) < 0.00001)
        #expect(rate.petrolCost(points: 65) == Decimal(string: "8784.685"))
        #expect(rate.cost(points: 1) == 14)
    }

    @Test func fuelAndBatteryChangesSplitAcrossDaysAndMissingFuelRemainsUnknown() throws {
        let energy = log([report(-240, 100, 70, 80, on: true),
                          report(240, 110, 64, 76, on: true),
                          report(360, 120, 66, 74)])
        let visit = try #require(energy.visits.first)
        let previous = DateInterval(start: date(-86400), end: date(0))
        let today = DateInterval(start: date(0), end: date(86400))
        #expect(visit.fuelPoints(in: previous) == 2)
        #expect(visit.fuelPoints(in: today) == 4)
        #expect(visit.batteryDraw(in: previous) == 3)
        #expect(visit.batteryDraw(in: today) == 3)
        #expect(visit.batteryGain(in: today) == 2)
        #expect(log([report(0, 100, 60, on: true), report(120, 102, 59, nil)]).visits.first?.fuelPoints == nil)
        #expect(log([report(0, 100, 60, 40), report(2000, 104, 59, 80)]).visits.first?.fuelPoints == nil)
        #expect(log([report(0, 100, 60, 40), report(2000, 104, 59, 37)]).visits.first?.fuelPoints == 3)
        #expect(log([report(0, 100, 60, 40, on: true), report(120, 104, 59, 40, engine: true)]).visits.first?.fuelPoints == nil)
        let oldRate = try JSONDecoder().decode(ElectricityRate.self, from: Data(#"{"capacity":28,"price":50,"currency":"PKR"}"#.utf8))
        #expect(oldRate.capacity == 28 && oldRate.price == 50)
        #expect(oldRate.tankCapacity == nil && oldRate.fuelPrice == nil)
        #expect(oldRate.petrolCost(points: 65) == nil)
    }

    @Test func netBatteryEstimatesAddUpAcrossVisitsAndDayBoundaries() {
        let energy = log([report(-240, 100, 70, 80, on: true),
                          report(240, 110, 60, 78),
                          report(360, 110, 60, 78, on: true, engine: true),
                          report(480, 115, 65, 73)])
        let drives = energy.visits
        let previous = DateInterval(start: date(-86400), end: date(0))
        let today = DateInterval(start: date(0), end: date(86400))
        let both = DateInterval(start: previous.start, end: today.end)
        #expect(drives.count == 2)
        #expect(drives.reduce(0) { $0 + $1.points(in: previous) } == 5)
        #expect(drives.reduce(0) { $0 + $1.points(in: today) } == 5)
        #expect(drives.reduce(0) { $0 + $1.points(in: both) } == 10)
        #expect(drives.reduce(0) { $0 + $1.batteryGain(in: both) } == 5)
    }

    @Test func fuelEvidenceIsAnEstimateAndOwnersCanOverrideEitherWay() throws {
        var energy = log([report(0, 100, 80), report(120, 101, 79, on: true), report(360, 105, 76)])
        let drive = try #require(energy.visits.first)
        #expect(drive.likelyEV && drive.includedInEV && !drive.evOnly)
        #expect(drive.fuel?.first == 60 && drive.fuel?.last == 60)
        energy.setMode(drive.id, .fuel)
        energy = try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(energy))
        #expect(energy.visits.first?.includedInEV == false)
        #expect(energy.visits.first?.mode == .fuel)
        energy.setMode(drive.id, .electric)
        #expect(energy.visits.first?.evOnly == true && energy.visits.first?.likelyEV == false)
        energy.setMode(drive.id, .automatic)
        #expect(energy.visits.first?.likelyEV == true)
        energy.setMode(drive.id, .fuel)
        energy.merge([], now: date(182 * 86400))
        let encoded = try JSONEncoder().encode(energy)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("fuelDrives"))
    }

    @Test func unexplainedSmallGaugeRiseIsNotZeroLitres() throws {
        let energy = log([report(0, 100, 80, 40), report(60, 102, 79, 42, on: true),
                          report(120, 105, 78, 42)])
        let visit = try #require(energy.visits.first)
        #expect(visit.fuelPoints == nil)
    }

    @Test func intermediateChangesInvalidateFlatEndpoints() throws {
        let begin = report(0, 100, 80)
        let end = report(240, 105, 75)
        let cases: [(EnergyReading, DriveFuel.Status)] = [
            (report(120, 102, 78, 59, on: true), .changed),
            (report(120, 102, 78, 61, on: true), .changed),
            (report(120, 102, 78, 55, on: true), .possibleRefuel),
            (report(120, 102, 78, on: true, engine: true), .engine),
            (report(120, 102, 78, nil, on: true), .insufficient),
            (report(120, 102, 78, 255, on: true), .insufficient),
            (report(120, 102, 78, on: true, lag: 180), .insufficient),
            (report(120, 102, 78, on: true, lag: 120), .insufficient),
            (report(120, 102, 78, on: true, lag: -31), .insufficient),
            (report(120, 106, 78, on: true), .insufficient),
            (report(120, 100, 81, on: true), .insufficient)
        ]
        for (middle, expected) in cases {
            let drive = try #require(log([begin, middle, end]).visits.first)
            #expect(!drive.includedInEV)
            #expect(drive.fuel?.status == expected)
        }
        let changed = log([begin, report(120, 102, 78, on: true), report(240, 105, 75, 59)])
        #expect(changed.visits.first?.fuel?.status == .changed)
    }

    @Test func splitDrivesAroundARefillAndChargeWithoutNettingThem() throws {
        let rows = [report(0, 100, 80), report(120, 102, 78, on: true), report(360, 105, 76),
                    report(480, 105, 76, 86), report(600, 105, 76, 86, charge: .chargingAC),
                    report(1800, 105, 88, 86), report(1920, 105, 88, 86, on: true),
                    report(2040, 108, 85, 86, on: true), report(2200, 110, 84, 86)]
        var energy = log(rows)
        energy.merge(rows.reversed(), now: date(86_400))
        let day = DateInterval(start: date(0), end: date(86_400))
        let stops = energy.possibleRefuels(in: day)
        #expect(stops.count == 1)
        #expect(stops.first?.before == 60 && stops.first?.after == 86)
        #expect(energy.possibleRefuels(in: DateInterval(start: date(0), end: date(480))).isEmpty)
        #expect(energy.visits.map(\.points) == [4, 12, 4])
        #expect(energy.visits.filter(\.includedInEV).reduce(0) { $0 + $1.points(in: day) } == 8)
        #expect(energy.visits.filter(\.includedInEV).map { $0.fuel?.first } == [86, 60])
        #expect(energy.visits.filter { $0.kind == .charge }.first?.fuel == nil)
    }

    @Test func groupRisingGaugeAtTheSameStopAndIgnoreNoise() throws {
        let energy = log([report(0, 100, 75, 20), report(120, 100, 75, 23), report(240, 100, 75, 26),
                          report(360, 100, 75, 60), report(480, 100, 75, 61), report(600, 105, 71, 60),
                          report(720, 105, 71, 62), report(840, 105, 71, 64), report(960, 110, 68, 65)])
        let stops = energy.possibleRefuels(in: DateInterval(start: date(0), end: date(1200)))
        #expect(stops.count == 1)
        #expect(stops.first?.id == date(240))
        #expect(stops.first?.before == 20 && stops.first?.after == 61)
    }

    @Test func requireMeaningfulDistanceBatteryDropAndCoverage() throws {
        let start = report(0, 100, 80)
        let moving = report(120, 102, 78, on: true)
        let end = report(300, 105, 75)
        for rows in [[start, moving], [moving, end], [start, moving, report(800, 105, 75)],
                     [start, report(120, 100, 79, on: true), report(300, 100, 78)],
                     [start, moving, report(300, 105, 81)], [start, report(800, 105, 75)],
                     [start, report(240, 105, 75, charge: .scheduled)],
                     [row(0, 80, km: 100), moving, end], [start, moving, row(300, 75, km: 105)]] {
            #expect(log(rows).visits.allSatisfy { !$0.includedInEV })
        }
        let morning = log([start, report(36_000, 100, 80, on: true), report(36_180, 105, 75)])
        #expect(morning.visits.first?.likelyEV == true)
        var gapLog = log([start, end])
        let gap = try #require(gapLog.visits.first)
        #expect(gap.gap != nil && gap.likelyEV)
        gapLog.setMode(gap.id, .fuel)
        gapLog = try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(gapLog))
        #expect(gapLog.visits.first?.includedInEV == false)
        gapLog.merge([moving], now: date(600))
        #expect(gapLog.visits.first?.likelyEV == true)
    }
}

extension EnergyTests {
    @Test func chargerEvidencePrecedesAveragePower() throws {
        func visit(_ type: ChargeState, _ points: Double, _ last: ChargeState = .plugged) throws -> EnergyVisit {
            try #require(log([row(0, 20, false, type), row(600, 20 + points, false, last)]).visits.first)
        }
        let ac = try visit(.chargingAC, 30)
        let dc = try visit(.chargingDC, 1)
        let fast = try visit(.plugged, 12)
        let conflict = try visit(.chargingDC, 12, .chargingAC)
        #expect(ac.charger(capacity: 50) == .ac)
        #expect(dc.charger(capacity: 50) == .dc)
        #expect(fast.charger(capacity: nil) == .unknown)
        #expect(fast.charger(capacity: 50) == .likelyDC)
        #expect(conflict.charger(capacity: 50) == .conflict)
        var book = EnergyLog()
        book.rate = ElectricityRate(capacity: 50, price: 10, currency: "PKR", dcPrice: 120)
        #expect(book.unitPrice(for: conflict) == nil)
        #expect(book.unitPrice(for: dc) == 120)
        #expect(book.unitPrice(for: fast) == 120)
        #expect(book.rate?.chargeEstimate(from: 20, to: 30, dc: true)?.cost == 600)
        #expect(ElectricityRate(capacity: 50, price: 10, currency: "PKR", dcPrice: -1) == nil)
    }

    @Test func individualPurchasesPersistAndAreWeightedByAmount() throws {
        var book = log([report(0, 30, 20, 10, charge: .chargingAC),
                        report(150, 30, 24, 10, charge: .plugged),
                        report(250, 30, 24, 10, charge: .chargingAC),
                        report(300, 30, 27, 10, charge: .plugged),
                        report(400, 30, 27, 10, charge: .chargingAC),
                        report(600, 30, 30, 10), report(1000, 30, 30, 30, charge: .chargingDC),
                        report(3400, 30, 60, 30), report(4200, 31, 60, 40)])
        let period = DateInterval(start: date(-1), end: date(4300))
        let charges = book.visits.filter { $0.kind == .charge }
        #expect(charges.count == 2)
        let old = try #require(ElectricityRate(capacity: 50, price: 50, currency: "PKR", tankCapacity: 40, fuelPrice: 300))
        book.rate = old
        let legacy = try JSONEncoder().encode(book)
        #expect(try JSONDecoder().decode(EnergyLog.self, from: legacy) == book)
        #expect(book.chargingCost(charges, in: period) == nil)
        book.updateRate(try #require(ElectricityRate(capacity: 50, price: 50, currency: "PKR",
                                                    tankCapacity: 40, fuelPrice: 300, dcPrice: 110)))
        #expect(book.chargingCost(charges, in: period) == 1900)
        #expect(book.averagePrices(charges).charge == 95)
        let purchase = EnergyLog.Purchase.charge(date(1000))
        book.setPrice(0, for: purchase)
        #expect(book.chargingCost(charges, in: period) == 250)
        book.setPrice(120, for: purchase)
        let latest = try #require(book.possibleRefuels(in: period).first)
        book.setPrice(330, for: .refuel(latest.id))
        #expect(book.refuelCost(latest) == 1320)
        #expect(book.averagePrices(charges).fuel == 310)
        book.updateRate(try #require(ElectricityRate(capacity: 50, price: 80, currency: "PKR",
                                                    tankCapacity: 40, fuelPrice: 400, dcPrice: 150)))
        #expect(book.averagePrices(charges).fuel == 310)
        #expect(book.averagePrices(charges).charge == 102.5)
        #expect(book.chargingCost(charges, in: period) == 2050)
        #expect(book.chargingCost(charges, in: DateInterval(start: date(1000), end: date(2200))) == 900)
        let saved = try JSONEncoder().encode(book)
        let restored = try JSONDecoder().decode(EnergyLog.self, from: saved)
        #expect(restored == book)
        let overlapping = log(book.readings)
        #expect(try overlapping.addingHistory(from: restored) == restored)
        book.setPrice(111, for: purchase)
        #expect(throws: EnergyLog.TransferError.conflictingRate) { try book.addingHistory(from: restored) }
        book.setPrice(nil, for: purchase)
        #expect(book.chargingCost(charges, in: period) == 2500)
        book.updateRate(try #require(ElectricityRate(capacity: 50, price: 1, currency: "USD")))
        #expect(book.customPrice(for: .refuel(latest.id)) == nil)
        book.updateRate(old)
        #expect(book.customPrice(for: .refuel(latest.id)) == 330)
        book.merge([], now: date(181 * 86400))
        #expect(book.customPrice(for: .refuel(latest.id)) == nil)
    }
}

extension EnergyTests {
    @Test func laterEvidenceKeepsPurchaseAndSelectsOriginalTariff() throws {
        let old = try #require(ElectricityRate(capacity: 50, price: 50, currency: "PKR", tankCapacity: 40, fuelPrice: 300, dcPrice: 110))
        let next = try #require(ElectricityRate(capacity: 50, price: 80, currency: "PKR", tankCapacity: 40, fuelPrice: 400, dcPrice: 150))
        var book = log([report(0, 10, 20, 10), report(300, 10, 20, 30, charge: .plugged),
                        report(450, 10, 21, 30, charge: .plugged)])
        book.rate = old
        book.updateRate(try #require(ElectricityRate(capacity: 50, price: 50, currency: "USD", tankCapacity: 40, fuelPrice: 300)))
        book.updateRate(next)
        #expect(book.averagePrices(book.visits).fuel == 300)
        #expect(book.averagePrices(book.visits).charge == 50)
        book.merge([report(900, 10, 30, 30, charge: .chargingDC)], now: date(1200))
        #expect(book.averagePrices(book.visits).charge == 110)
        book.merge([report(1000, 10, 31, 30, charge: .chargingAC)], now: date(1200))
        #expect(book.averagePrices(book.visits).charge == nil)
        book.setPrice(0, for: .charge(date(300)))
        book.setPrice(330, for: .refuel(date(300)))
        book.merge([report(150, 10, 18, 30, charge: .plugged)], now: date(1200))
        #expect(book.customPrice(for: .charge(date(150))) == 0)
        #expect(book.averagePrices(book.visits).charge == 0)
        #expect(book.customPrice(for: .refuel(date(150))) == 330)
        #expect(book.averagePrices(book.visits).fuel == 330)
        book.setPrice(nil, for: .charge(date(150)))
        #expect(book.averagePrices(book.visits).charge == nil)
    }
}

extension EnergyTests {
    @Test func joinedChargeHasOnePriceAfterTransferAndReset() throws {
        let rows = [report(0, 10, 20, charge: .chargingAC), report(300, 10, 22, charge: .plugged),
                    report(4200, 10, 40, charge: .chargingAC), report(4500, 10, 42), report(5000, 15, 40)]
        let middle = report(2100, 10, 30, charge: .chargingAC)
        var book = log(rows)
        book.rate = ElectricityRate(capacity: 50, price: 50, currency: "PKR")
        #expect(book.visits.filter { $0.kind == .charge }.count == 2)
        book.setPrice(80, for: .charge(date(0)))
        book.setPrice(40, for: .charge(date(4200)))
        let united = log(rows + [middle])
        var transferred = try united.addingHistory(from: book)
        book.merge([middle], now: date(5100))
        #expect(book == transferred)
        #expect(transferred.averagePrices(transferred.visits).charge == 80)
        transferred.setPrice(nil, for: .charge(date(0)))
        transferred.merge([middle], now: date(5100))
        #expect(transferred.averagePrices(transferred.visits).charge == 50)
    }
}

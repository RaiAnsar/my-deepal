import Foundation
import Testing
@testable import DeepalKit

@Suite struct EnergyTests {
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

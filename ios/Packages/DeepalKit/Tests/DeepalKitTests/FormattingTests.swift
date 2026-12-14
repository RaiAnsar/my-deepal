import Foundation
import Testing
@testable import DeepalKit

@Suite struct FormattingTests {
    @Test func durations() {
        #expect(Format.duration(minutes: 229) == "3 h 49 min")
        #expect(Format.duration(minutes: 221) == "3 h 41 min")
        #expect(Format.duration(minutes: 45) == "45 min")
        #expect(Format.duration(minutes: 120) == "2 h")
        #expect(Format.duration(minutes: 0) == "0 min")
        #expect(Format.duration(minutes: -5) == "0 min")
        #expect(Format.spokenDuration(minutes: 221) == "3 hours 41 minutes")
        #expect(Format.spokenDuration(minutes: 61) == "1 hour 1 minute")
        #expect(Format.spokenDuration(minutes: 1) == "1 minute")
        #expect(Format.spokenDuration(minutes: 120) == "2 hours")
    }

    @Test func rangeSplit() {
        #expect(Format.rangeSplit(electricKm: 111, fuelKm: 598) == "111 km electric + 598 km fuel")
        #expect(Format.rangeSplit(electricKm: 110.6, fuelKm: 597.5) == "111 km electric + 598 km fuel")
        #expect(Format.rangeSplit(electricKm: 111, fuelKm: nil) == "111 km electric")
        #expect(Format.rangeSplit(electricKm: nil, fuelKm: 598) == "598 km fuel")
        #expect(Format.rangeSplit(electricKm: nil, fuelKm: nil) == nil)
    }

    @Test func relativeTimes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ seconds: Int) -> String { Format.updatedAgo(1_800_000_000 - seconds, now: now) }
        #expect(ago(5) == "updated just now")
        #expect(ago(60) == "updated 1 min ago")
        #expect(ago(120) == "updated 2 min ago")
        #expect(ago(59 * 60) == "updated 59 min ago")
        #expect(ago(2 * 3600) == "updated 2 h ago")
        #expect(ago(3 * 86400) == "updated 3 d ago")
        #expect(ago(-30) == "updated just now") // a clock slightly behind the service
        #expect(Format.updatedAgo(nil, now: now) == "not read yet")
    }

    @Test func staleness() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!Format.isStale(1_800_000_000 - 600, now: now))
        #expect(Format.isStale(1_800_000_000 - 3600, now: now))
        #expect(!Format.isStale(nil, now: now))
    }

    @Test func smallFormatters() {
        #expect(Format.km(711.6) == "712 km")
        #expect(Format.percent(67.4) == "67%")
        #expect(Format.degrees(17) == "17°")
        #expect(Format.psi(bar: 2.7) == "39 psi")
        #expect(Format.psiValue(bar: 2.2) == 32)
        for p in 22...51 { #expect(Format.psiValue(bar: Format.bar(psi: p)) == p) }
        #expect(Format.amps(12.3) == "12.3 A")
    }

    @Test func fullAtUsesTheCalendarGiven() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00:00 UTC
        #expect(Format.fullAt(minutes: 221, now: now, calendar: cal) == "11:41")
    }

    @Test func chargeStateWords() throws {
        let s = try Fixtures.state()
        #expect(Format.chargeStateWords(s.battery) == "Charging on AC")
        #expect(Format.chargeStateWords(nil) == "Unknown")
        var done = s
        done.battery?.chargeState = .plugged
        done.battery?.charging = false
        done.battery?.percent = 100
        #expect(Format.chargeStateWords(done.battery) == "Fully charged")
        done.battery?.percent = 80
        #expect(Format.chargeStateWords(done.battery) == "Plugged in, not charging")
    }

    @Test func spokenBatteryAnswer() throws {
        var s = try Fixtures.state()
        #expect(Spoken.battery(s) == "68 percent, 114 kilometres electric and 598 on fuel. About 3 hours 41 minutes to full.")
        s.battery?.chargeState = .unplugged
        s.battery?.charging = false
        #expect(Spoken.battery(s) == "68 percent, 114 kilometres electric and 598 on fuel.")
        s.fuel = nil
        #expect(Spoken.battery(s) == "68 percent, 114 kilometres electric.")
        #expect(Spoken.locked(try Fixtures.state()) == "Yes, the car is locked.")
    }
}

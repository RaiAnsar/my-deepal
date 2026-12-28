import Foundation
import Testing
@testable import DeepalKit

@Suite struct DecodingTests {
    @Test func supportReportIsOptional() throws {
        let data = Data(#"{"session":"ok","supportReport":"Live same timestamp\nCloud older"}"#.utf8)
        let state = try JSONDecoder().decode(ServiceState.self, from: data)
        #expect(state.supportReport == "Live same timestamp\nCloud older")
        #expect(try Fixtures.state().supportReport == nil)
    }

    @Test func stateFixtureDecodes() throws {
        let s = try Fixtures.state()
        #expect(s.session == .ok)
        #expect(s.lastError == nil)
        #expect(s.hasPin == false)
        #expect(s.vehicle?.name == "My Deepal S05")
        #expect(s.vehicle?.plate == "EV 0505")
        #expect(s.updatedAt == 1797112877)
        #expect(s.awake == true)
        #expect(s.powerOn == false)
        #expect(s.odometerKm == 1055.9)
        #expect(s.battery?.percent == 68)
        #expect(s.battery?.chargeState == .chargingAC)
        #expect(s.battery?.currentA == 12.3)
        #expect(s.battery?.minutesToFull == 221)
        #expect(s.fuel?.rangeKm == 598)
        #expect(s.totalRangeKm == 712)
        #expect(s.locked == true)
        #expect(s.openings?.windows?.frontLeft == false)
        #expect(s.climate?.targetC == 28)
        #expect(s.climate?.outsideC == nil)
        #expect(s.comfort?.seatHeat?.driver == 0)
        #expect(s.capabilities?.steeringHeat == false)
        #expect(s.capabilities?.seatVent?.passenger == true)
        #expect(!s.supports(.steeringHeat))
        #expect(s.supports(.seatVentDriver))
        #expect(!s.supports(.chargeLimit))
        #expect(s.tires?.rearRight?.bar == 2.72)
        #expect(s.tires?.frontLeft?.alarm == false)
        #expect(s.warnings?.abs == nil)
        #expect(s.keyBatteryLow == false)
        #expect(s.isCharging)
        #expect(s.isPlugged)
        #expect(s.hasReading)
        #expect(!s.needsSignIn)
        #expect(s.warningsUnknown)
        #expect(s.activeWarnings.isEmpty)
        #expect(s.openItems.isEmpty)
    }

    @Test func settingsFixtureDecodes() throws {
        let s = try JSONDecoder().decode(ServiceSettings.self, from: Fixtures.data("settings.json"))
        #expect(s.alerts.count == 13)
        #expect(s.alerts["charge_complete"] == true)
        #expect(s.fullPercent == 99)
        #expect(s.parkedGraceMin == 10)
        #expect(s.tireMinBar == 2.2)
        #expect(s.lowBatteryPercent == 20)
        #expect(s.lowFuelPercent == 15)
        #expect(s.heatC == 26)
        #expect(s.coolC == 20)
        #expect(s.climateMinutes == 30)
        // Every alert in the fixture has a plain name in the app.
        for id in s.alerts.keys { #expect(AlertCatalog.all.contains { $0.id == id }, "no plain name for \(id)") }
    }

    @Test func settingsFallBackToDefaultsWhenKeysAreMissing() throws {
        let s = try JSONDecoder().decode(ServiceSettings.self, from: Data(#"{"heatC": 24, "tireMinBar": null}"#.utf8))
        #expect(s.heatC == 24)
        #expect(s.tireMinBar == 2.2)
        #expect(s.coolC == 20)
        #expect(s.isAlertOn("anything"))
    }

    @Test func stateWithEveryLeafNull() throws {
        let json = #"""
        {"session":"ok","lastError":null,"push":null,"hasPin":null,"vehicle":{"name":null,"series":null,"plate":null,"imageUrl":null},
         "updatedAt":null,"polledAt":null,"awake":null,"powerOn":null,"odometerKm":null,
         "battery":{"percent":null,"rangeKm":null,"chargeState":null,"charging":null,"plugged":null,"currentA":null,"minutesToFull":null},
         "fuel":{"percent":null,"rangeKm":null},"totalRangeKm":null,"locked":null,
         "openings":{"doors":null,"windows":{"frontLeft":null,"frontRight":null,"rearLeft":null,"rearRight":null},"trunk":null,"hood":null},
         "climate":{"on":null,"targetC":null,"insideC":null,"outsideC":null,"humidityPercent":null},
         "comfort":{"seatHeat":null,"seatVent":{"driver":null,"passenger":null},"steeringWheelHeat":null},
         "tires":{"frontLeft":{"bar":null,"alarm":null},"frontRight":null,"rearLeft":null,"rearRight":null},
         "warnings":null,"keyBatteryLow":null}
        """#
        let s = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        #expect(s.session == .ok)
        #expect(s.battery?.percent == nil)
        #expect(s.battery?.chargeState == nil)
        #expect(!s.isCharging)
        #expect(!s.isPlugged)
        #expect(s.activeWarnings.isEmpty)
        #expect(s.warningsUnknown)
        #expect(!s.anyWindowOpen)
        #expect(Spoken.battery(s) == "I don't have a battery reading yet.")
        #expect(Spoken.locked(s).hasPrefix("I don't know"))
    }

    @Test func stateWithTheCarPartMissing() throws {
        let s = try JSONDecoder().decode(ServiceState.self, from: Data(#"{"session":"none","lastError":null,"push":false,"hasPin":false,"vehicle":null}"#.utf8))
        #expect(s.session == SessionStatus.none)
        #expect(s.needsSignIn)
        #expect(s.vehicle == nil)
        #expect(s.battery == nil)
        #expect(!s.hasReading)
        #expect(s.updatedDate == nil)
        let empty = try JSONDecoder().decode(ServiceState.self, from: Data("{}".utf8))
        #expect(empty.session == nil)
        #expect(!empty.hasReading)
    }

    @Test func unknownValuesDoNotBreakTheState() throws {
        let json = #"{"session":"sleepy","battery":{"chargeState":"warp"}}"#
        let s = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        #expect(s.session == .unknown)
        #expect(s.battery?.chargeState == .unknown)
        #expect(Format.chargeStateWords(s.battery) == "Unknown")
    }

    @Test func trueWarningsAndOpenItems() throws {
        let json = #"{"warnings":{"abs":true,"tpms":false,"brake":null},"openings":{"trunk":true,"windows":{"frontLeft":true}},"keyBatteryLow":true}"#
        let s = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        #expect(s.activeWarnings == [.abs])
        #expect(!s.warningsUnknown)
        #expect(s.anyWindowOpen)
        #expect(s.openItems == ["Front left window", "Trunk"])
    }

    @Test func eventsDecode() throws {
        let json = #"[{"t":1797112000,"id":"charge_complete","title":"Fully charged","body":"99 %","urgent":false},{"t":1,"id":"x","title":"T","body":null}]"#
        let e = try JSONDecoder().decode([ServiceEvent].self, from: Data(json.utf8))
        #expect(e.count == 2)
        #expect(e[0].title == "Fully charged")
        #expect(e[1].body == nil)
        #expect(!e[1].isUrgent)
    }

    @Test func repeatedAlertCategoriesKeepDistinctOccurrences() {
        let oldest = ServiceEvent(t: 100, id: "charge_started", title: "Charging started")
        let latest = ServiceEvent(t: 300, id: "charge_started", title: "Charging resumed")
        let stopped = ServiceEvent(t: 200, id: "charge_stopped", title: "Charging stopped")
        let events = ServiceEvent.recentUnique([oldest, latest, stopped, latest, oldest])
        #expect(events == [latest, stopped, oldest])
        #expect(Set(events).count == 3)
    }

    @Test func withoutAListEveryControlStaysExceptTheChargeLimit() {
        let unknown = ServiceState()
        for feature in Feature.allCases where feature != .chargeLimit { #expect(unknown.supports(feature)) }
        #expect(!unknown.supports(.chargeLimit))

        var partial = ServiceState()
        partial.capabilities = ServiceState.Capabilities()
        partial.capabilities?.seatHeat = .init(driver: true, passenger: false)
        partial.capabilities?.chargeLimit = true
        #expect(partial.supports(.seatHeatDriver))
        #expect(!partial.supports(.seatHeatPassenger))
        #expect(partial.supports(.steeringHeat))
        #expect(partial.supports(.chargeLimit))
    }
}

@Suite struct VehicleDisplayTests {
    @Test func batteryOnlyRequiresEvidenceAndHonoursMode() throws {
        var s = try Fixtures.state()
        var log = EnergyLog()
        s.fuel = nil
        s.capabilities = nil
        #expect(!log.batteryOnly(for: s))
        s.capabilities = .init()
        s.capabilities?.fuel = true
        #expect(!log.batteryOnly(for: s))
        s.capabilities?.fuel = false
        #expect(log.batteryOnly(for: s))
        s.fuel = try JSONDecoder().decode(ServiceState.Fuel.self, from: Data(#"{"percent":0}"#.utf8))
        #expect(!log.batteryOnly(for: s))
        s.fuel = nil
        let t = Int(Date().timeIntervalSince1970)
        log.merge([.init(t: t, percent: 80, power: false, charge: .unplugged, fuelPercent: 20)])
        #expect(!log.batteryOnly(for: s))
        log.powertrain = .batteryOnly
        let copy = try JSONDecoder().decode(EnergyLog.self, from: JSONEncoder().encode(log))
        #expect(copy.batteryOnly(for: s))
        #expect(copy.readings == log.readings)
        log.powertrain = .rangeExtender
        #expect(!log.batteryOnly(for: s))
    }

    @Test func motionRequiresFreshActiveCharge() throws {
        var s = try Fixtures.state()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        s.updatedAt = 1_800_000_000
        s.battery?.plugged = true
        s.battery?.percent = 42
        s.battery?.charging = true
        for mode in [ChargeState.chargingAC, .chargingDC] {
            s.battery?.chargeState = mode
            #expect(s.showsChargeFlow(at: now))
        }
        #expect(!s.showsChargeFlow(at: now.addingTimeInterval(Format.staleAfter + 1)))
        #expect(!s.showsChargeFlow(at: now.addingTimeInterval(-1)))
        s.battery?.charging = false
        #expect(!s.showsChargeFlow(at: now))
        s.battery?.charging = true
        s.battery?.percent = 100
        #expect(!s.showsChargeFlow(at: now))
        s.battery?.percent = nil
        #expect(!s.showsChargeFlow(at: now))
        s.battery?.percent = 42
        for mode in [ChargeState.scheduled, .plugged, .unplugged] {
            s.battery?.chargeState = mode
            #expect(!s.showsChargeFlow(at: now))
        }
        s.session = .expired
        s.battery?.chargeState = .chargingAC
        #expect(!s.showsChargeFlow(at: now))
        s.session = .ok
        s.updatedAt = nil
        #expect(!s.showsChargeFlow(at: now))
    }
}

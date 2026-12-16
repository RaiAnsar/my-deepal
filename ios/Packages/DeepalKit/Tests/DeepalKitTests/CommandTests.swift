import Foundation
import Testing
@testable import DeepalKit

@Suite struct CommandTests {
    @Test func climateTimerDecodesWithOldAndNewWorkers() throws {
        let decoder = JSONDecoder()
        let idle = try decoder.decode(ServiceState.ClimateTimer.self, from: Data(#"{"status":"idle"}"#.utf8))
        #expect(idle.id == nil)
        let scheduled = try decoder.decode(ServiceState.ClimateTimer.self, from: Data(
            #"{"status":"scheduled","id":"demo","startAt":1800000000,"minutes":15,"tempC":28}"#.utf8))
        #expect(scheduled == .init(status: "scheduled", id: "demo", startAt: 1800000000, tempC: 28, minutes: 15))
        let legacy = try decoder.decode(ServiceState.self, from: Data(#"{"session":"ok"}"#.utf8))
        #expect(legacy.climateTimer == nil)
    }

    @Test func encodesEveryCommandType() throws {
        let cases: [(Command, NSDictionary)] = [
            (.climate(on: true, tempC: 26), ["type": "climate", "on": true, "tempC": 26]),
            (.climate(on: false, tempC: nil), ["type": "climate", "on": false]),
            (.scheduleClimate(startAt: 1800000000, tempC: 28, minutes: 15),
             ["type": "climateTimer", "enabled": true, "confirmed": true, "startAt": 1800000000, "tempC": 28, "minutes": 15]),
            (.cancelClimateTimer(id: "fixture"), ["type": "climateTimer", "enabled": false, "id": "fixture"]),
            (.lock(locked: true), ["type": "lock", "locked": true]),
            (.windows(open: true), ["type": "windows", "open": true]),
            (.trunk(open: false), ["type": "trunk", "open": false]),
            (.seatHeat(driver: 2, passenger: nil), ["type": "seatHeat", "driver": 2]),
            (.seatHeat(driver: 0, passenger: 3), ["type": "seatHeat", "driver": 0, "passenger": 3]),
            (.steeringHeat(on: true), ["type": "steeringHeat", "on": true]),
            (.seatVent(driver: nil, passenger: 1), ["type": "seatVent", "passenger": 1]),
            (.chargeLimit(percent: 80), ["type": "chargeLimit", "percent": 80]),
            (.chargeSchedule(enabled: true, start: "2300", end: nil, timeZone: "GMT+05:00", revision: "v1"),
             ["type": "chargeSchedule", "enabled": true, "start": "2300", "timeZone": "GMT+05:00", "revision": "v1"]),
            (.chargeSchedule(enabled: false, start: "2300", end: "0600", timeZone: "GMT+05:00", revision: "v2"),
             ["type": "chargeSchedule", "enabled": false, "revision": "v2"]),
            (.flash, ["type": "flash"]),
            (.horn, ["type": "horn"]),
            (.find, ["type": "find"]),
            (.refresh, ["type": "refresh"]),
        ]
        for (command, expected) in cases {
            #expect(try encodedObject(CommandRequest(command)) == expected, "\(command)")
        }
    }

    @Test func waitSecondsIsIncludedAndClamped() throws {
        #expect(try encodedObject(CommandRequest(.find, waitSeconds: 20)) == ["type": "find", "waitSeconds": 20])
        #expect(try encodedObject(CommandRequest(.find, waitSeconds: 500))["waitSeconds"] as? Int == 55)
        #expect(try encodedObject(CommandRequest(.find, waitSeconds: -4))["waitSeconds"] as? Int == 0)
    }

    @Test func valuesAreClampedToWhatTheServiceAccepts() throws {
        #expect(try encodedObject(CommandRequest(.climate(on: true, tempC: 40)))["tempC"] as? Int == 32)
        #expect(try encodedObject(CommandRequest(.climate(on: true, tempC: 5)))["tempC"] as? Int == 18)
        #expect(try encodedObject(CommandRequest(.seatHeat(driver: 9, passenger: -1)))["driver"] as? Int == 3)
        #expect(try encodedObject(CommandRequest(.seatHeat(driver: 9, passenger: -1)))["passenger"] as? Int == 0)
    }

    @Test func responseDecodes() throws {
        let ok = try JSONDecoder().decode(CommandResponse.self, from: Data(#"{"ok":true,"result":"success","state":{"session":"ok","locked":false}}"#.utf8))
        #expect(ok.isDone)
        #expect(ok.state?.locked == false)
        let already = try JSONDecoder().decode(CommandResponse.self, from: Data(#"{"ok":true,"result":"already_done"}"#.utf8))
        #expect(already.result == .alreadyDone)
        #expect(already.isDone)
        let pin = try JSONDecoder().decode(CommandResponse.self, from: Data(#"{"ok":false,"error":"pin_required","message":"Save the PIN"}"#.utf8))
        #expect(!pin.isDone)
        #expect(pin.error == .pinRequired)
        let odd = try JSONDecoder().decode(CommandResponse.self, from: Data(#"{"ok":false,"result":"melted","error":"gremlins"}"#.utf8))
        #expect(odd.result == .unknown)
        #expect(odd.error == .unknown)
    }

    @Test func summariesAreInPlainWords() {
        let climate = Command.climate(on: true, tempC: 26)
        #expect(CommandResponse(ok: true, result: .success).summary(for: climate) == "Requested climate at 26°.")
        #expect(CommandResponse(ok: true, result: .alreadyDone).summary(for: .lock(locked: true)) == "Already locked.")
        #expect(CommandResponse(ok: true, result: .pending).summary(for: .find) == "Sent. The car is still answering.")
        #expect(CommandResponse(ok: false, result: .cooldown, message: "Woken 2 min ago").summary(for: .refresh) == "Woken 2 min ago")
        #expect(CommandResponse(ok: false, result: .cooldown).summary(for: .refresh).contains("woken"))
        #expect(CommandResponse(ok: false, result: .failed, message: "The car is out of range.").summary(for: .horn) == "The car is out of range.")
        #expect(CommandResponse(ok: false, result: .failed).summary(for: .horn) == "The car did not do it.")
        #expect(CommandResponse(ok: false, error: .pinRequired).summary(for: .trunk(open: true)) == "Save the control PIN in the app first.")
        #expect(Command.seatHeat(driver: 2, passenger: 0).doneText == "Driver seat heat at level 2, passenger seat heat off.")
        #expect(Command.seatVent(driver: 1, passenger: nil).doneText == "Driver seat ventilation at level 1.")
        #expect(Command.chargeLimit(percent: 80).doneText == "The car accepted a charge limit of 80%.")
    }

    @Test func stoppingRequiresANewerClimateReading() throws {
        let stop = ClimateRequest(on: false, id: "stop")
        var reading = try JSONDecoder().decode(ServiceState.Climate.self, from: Data(#"{"on":false,"reportedAt":99}"#.utf8))
        #expect(!stop.confirmed(by: reading))
        reading.confirmedRequestId = "older"
        #expect(!stop.confirmed(by: reading))
        reading.confirmedRequestId = "stop"
        #expect(stop.confirmed(by: reading))
        reading.on = true
        #expect(!stop.confirmed(by: reading))
        reading.on = nil
        #expect(!stop.confirmed(by: reading))
        #expect(!stop.confirmed(by: nil))
        #expect(CommandResponse(ok: true, result: .success).summary(for: .climate(on: false, tempC: nil)) == "Climate stop requested.")
    }

    @Test func aCommandTheCarLacksSaysSo() throws {
        let refused = try JSONDecoder().decode(CommandResponse.self, from: Data(#"{"ok":false,"error":"unsupported","message":"This car has no steering wheel heating."}"#.utf8))
        #expect(refused.error == .unsupported)
        #expect(refused.summary(for: .steeringHeat(on: true)) == "This car has no steering wheel heating.")
        #expect(CommandResponse(ok: false, error: .unsupported).summary(for: .steeringHeat(on: true)) == "This car does not have that.")
        #expect(try encodedObject(CommandRequest(.chargeLimit(percent: 20)))["percent"] as? Int == 50)
    }
}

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
        #expect(CommandResponse(ok: true, result: .success, message: "No newer report.").summary(for: .refresh) == "No newer report.")
        #expect(CommandResponse(ok: false, result: .cooldown, message: "Woken 2 min ago").summary(for: .refresh) == "Woken 2 min ago")
        #expect(CommandResponse(ok: false, result: .cooldown).summary(for: .refresh).contains("woken"))
        #expect(CommandResponse(ok: false, result: .failed, message: "The car is out of range.").summary(for: .horn) == "The car is out of range.")
        #expect(CommandResponse(ok: false, result: .failed).summary(for: .horn) == "The car did not do it.")
        #expect(CommandResponse(ok: false, error: .pinRequired).summary(for: .trunk(open: true)) == "Save the control PIN in the app first.")
        #expect(Command.seatHeat(driver: 2, passenger: 0).doneText == "Driver seat heat at level 2, passenger seat heat off.")
        #expect(Command.seatVent(driver: 1, passenger: nil).doneText == "Driver seat ventilation at level 1.")
        #expect(Command.chargeLimit(percent: 80).doneText == "Requested a charge limit of 80%. Check the reported limit.")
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

@Suite struct ProtectedActionTests {
    @Test func missingReadingsCannotImplyClosedWindows() throws {
        func state(_ flags: String) throws -> ServiceState {
            try JSONDecoder().decode(ServiceState.self, from: Data(#"{"openings":{"windows":{\#(flags)}}}"#.utf8))
        }
        #expect(try state("").windowsOpen == nil)
        #expect(try state(#""frontLeft":false"#).windowsOpen == nil)
        #expect(try state(#""frontRight":true"#).windowsOpen == true)
        #expect(try state(#""frontLeft":false,"frontRight":false,"rearLeft":false,"rearRight":false"#).windowsOpen == false)
    }

    @Test func onlySixDirectionsCanBeAuthorized() throws {
        let actions = ProtectedAction.allCases.compactMap(\.command)
        #expect(actions.count == 6)
        for action in actions { #expect(action.protectedAction?.command == action) }
        #expect(Command.horn.protectedAction == nil)
        #expect(Command.refresh.protectedAction == nil)
        #expect(String(decoding: ProtectedAction.unlock.input(challenge: "nonce", publicKey: "key", safeCode: ""), as: UTF8.self)
                == "mydeepal/control/v1\nnonce\nunlock\nkey\n")
        let masked = try JSONDecoder().decode(ServiceState.self, from: Data(#"{"capabilities":{"lock":false,"trunk":false,"windows":false},"secureControls":{"lock":true,"trunk":false,"windows":true}}"#.utf8))
        #expect(masked.supports(.lock) && masked.supports(.windows) && !masked.supports(.trunk))
    }

    @Test func onlySixASCIIDigitsAndRandomizedCiphertext() throws {
        for pin in ["01234","0123456"," 12345","٠١٢٣٤٥","xxxxxx"] {
            #expect(throws: APIError.self) { try ProtectedAction.encrypt(pin) }
        }
        let one = try ProtectedAction.encrypt("012345")
        let two = try ProtectedAction.encrypt("012345")
        #expect(one != two)
        #expect(Data(base64Encoded: one)?.count == 256)
    }

    @Test func hostedCommandsCannotTakeLegacyPaths() async {
        let client = APIClient(config: .onboarding, session: stubSession())
        await #expect(throws: APIError.self) { try await client.command(.trunk(open: true)) }
        await #expect(throws: APIError.notConfigured) { try await client.setPIN("012345") }
    }
}

extension CommandTests {
    @Test func accessObservationsNeedTheMatchingNewReport() throws {
        let json = #"{"session":"ok","updatedAt":102,"accessReportedAt":101,"locked":true,"openings":{"windowsUncertain":false,"trunk":false,"windows":{"frontLeft":true,"frontRight":true,"rearLeft":true,"rearRight":true}}}"#
        var state = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        for action in ProtectedAction.allCases {
            state.accessReport = .init(id: "prior", action: action.rawValue, at: 101)
            #expect(action.observation(in: state, requestId: "new") == nil)
            state.accessReport = .init(id: "new", action: action.rawValue, at: 100)
            #expect(action.observation(in: state, requestId: "new") == nil)
            state.accessReport = .init(id: "new", action: action.rawValue, at: 101)
            #expect(action.observation(in: state, requestId: nil) == nil)
            if action == .setup {
                #expect(action.observation(in: state, requestId: "new") == nil)
                continue
            }
            let expected = [ProtectedAction.openWindows, .lock, .closeTrunk].contains(action)
            #expect(action.observation(in: state, requestId: "new")?.matches == expected)
            var opposite = state
            opposite.locked = false
            opposite.openings?.trunk = true
            opposite.openings?.windows = .init(frontLeft: false, frontRight: false, rearLeft: false, rearRight: false)
            #expect(action.observation(in: opposite, requestId: "new")?.matches == !expected)
            opposite.session = .expired
            #expect(action.observation(in: opposite, requestId: "new") == nil)
        }
    }

    @Test func conflictingAndPartialWindowsNeverConfirm() throws {
        let json = #"{"session":"ok","secureControls":{"windows":true},"updatedAt":101,"accessReportedAt":101,"accessReport":{"id":"new","action":"openWindows","at":101},"openings":{"windows":{"frontLeft":true,"frontRight":true,"rearLeft":true,"rearRight":true}}}"#
        var state = try JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        let open = ProtectedAction.openWindows
        #expect(state.windowsOpen == nil)
        #expect(state.openItems.isEmpty)
        #expect(open.observation(in: state, requestId: "new") == nil)
        state.openings?.windowsUncertain = true
        #expect(open.observation(in: state, requestId: "new") == nil)
        state.openings?.windowsUncertain = false
        state.openings?.windows?.rearRight = nil
        #expect(open.observation(in: state, requestId: "new") == nil)
        state.openings?.windows?.rearRight = false
        #expect(open.observation(in: state, requestId: "new")?.matches == false)
        #expect(ProtectedAction.closeWindows.observation(in: state, requestId: "new") == nil)
        state.accessReport = .init(id: "new", action: "closeWindows", at: 101)
        #expect(ProtectedAction.closeWindows.observation(in: state, requestId: "new")?.matches == false)
    }
}

extension CommandTests {
    @Test func positionsExpireWithoutHidingEitherControlDirection() throws {
        let now = Date(timeIntervalSince1970: 20_000)
        var state = try JSONDecoder().decode(ServiceState.self, from: Data("""
        {"session":"ok","updatedAt":20000,"locked":true,"openings":{"trunk":false},
         "secureControls":{"lock":true,"windows":true,"trunk":true}}
        """.utf8))
        for at: Int? in [nil, 100, 19_100, 19_101, 20_000, 20_001] {
            state.accessReportedAt = at
            for locked in [true, false] {
                state.locked = locked
                let display = state.accessDisplay(at: now)
                let fresh = at == 19_101 || at == 20_000
                #expect(display.locked == (fresh ? locked : nil))
                #expect(display.openings?.trunk == (fresh ? false : nil))
                #expect(display.accessChoices(for: .lock) == [.lock, .unlock])
                #expect(display.accessChoices(for: .windows) == [.closeWindows, .openWindows])
                #expect(display.accessChoices(for: .trunk) == [.closeTrunk, .openTrunk])
                #expect(state.locked == locked)
            }
        }
        state.secureControls?.windows = false
        #expect(state.accessChoices(for: .windows).isEmpty)
        state.session = .expired
        #expect(state.accessChoices(for: .lock).isEmpty)
        #expect(state.accessChoices(for: .trunk).isEmpty)
    }
}

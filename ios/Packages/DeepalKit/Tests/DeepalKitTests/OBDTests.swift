import Foundation
import Testing
@testable import DeepalKit

/// Sample S05 dongle responses and synthetic test frames.
@Suite struct OBDTests {
    @Test func nothingThatWritesCanBeSent() {
        var all: [OBDCommand] = OBDCommand.setup + [.adapterVoltage, .storedCodes, .pendingCodes, .permanentCodes]
        all += OBDPID.allCases.map(OBDCommand.read)
        all += [.batteryHeader, .batteryFilter, .standardHeader, .standardFilter]
        all += S05BatteryField.allCases.map(OBDCommand.battery)
        let batteryReads: Set<String> = ["22F22F", "22F228", "22F229", "22F250", "22F251", "22F252", "22F253", "22F27D"]
        #expect(Set(S05BatteryField.allCases.map { OBDCommand.battery($0).wire }) == batteryReads)
        for command in all {
            let wire = command.wire
            let adapter = wire.hasPrefix("AT")
            let readValue = wire.count == 4 && wire.hasPrefix("01")
            let readCodes = ["03", "07", "0A"].contains(wire)
            #expect(adapter || readValue || readCodes || batteryReads.contains(wire), "unexpected command \(wire)")
            #expect(command.staysInDongle == adapter)
        }
        #expect(OBDCommand.read(.engineSpeed).wire == "010C")
        #expect(OBDCommand.read(.moduleVoltage).wire == "0142")
    }

    @Test func singleFramesWithAndWithoutSpaces() {
        #expect(ELM.answers(in: "7E8 06 41 00 BE 3E B8 13\r\r>") == [ELM.Answer(sender: 0x7E8, bytes: [0x41, 0x00, 0xBE, 0x3E, 0xB8, 0x13])])
        #expect(ELM.data(for: .moduleVoltage, in: "7E8044142350F\r\r>") == [0x35, 0x0F])
        #expect(ELM.data(for: .engineSpeed, in: "7E804410C0000") == [0x00, 0x00])
        // An answer for another value, an echo, and the dongle's own words are not mistaken for it.
        #expect(ELM.data(for: .engineSpeed, in: "7E8 03 41 0D 00") == nil)
        #expect(ELM.data(for: .engineSpeed, in: "NO DATA\r>") == nil)
        #expect(ELM.answers(in: "ATE0\rOK\r>").isEmpty)
        #expect(ELM.answers(in: "ELM327 v2.1\r>").isEmpty)
    }

    @Test func valuesFromTheCar() {
        var r = OBDReading()
        func feed(_ pid: OBDPID, _ text: String) {
            if let data = ELM.data(for: pid, in: text) { r.apply(pid, data) }
        }
        feed(.monitorStatus, "7E8 06 41 01 00 07 A5 00")
        feed(.engineSpeed, "7E8 04 41 0C 00 00")
        feed(.roadSpeed, "7E8 03 41 0D 00")
        feed(.coolant, "7E8 03 41 05 38")
        feed(.fuelLevel, "7E8 03 41 2F A4")
        feed(.driveBattery, "7E8 03 41 5B EC")
        feed(.outsideAir, "7E8 03 41 46 38")
        feed(.distanceSinceCleared, "7E8 04 41 31 04 5D")
        feed(.distanceWithLight, "7E8 04 41 21 00 00")
        feed(.moduleVoltage, "7E8 04 41 42 34 B9")
        feed(.referenceTorque, "7E8 04 41 63 01 90")
        feed(.torque, "7E8 03 41 62 7D")
        feed(.absoluteLoad, "7E8 04 41 43 00 00")
        feed(.pedal, "7E8 03 41 49 26")
        #expect(r.engineLightOn == false)
        #expect(r.codeCount == 0)
        #expect(r.engineSpeed == 0)
        #expect(r.engineRunning == false)
        #expect(r.coolantC == 16)
        #expect(r.outsideC == 16)
        #expect(abs((r.fuelLevel ?? 0) - 64.3) < 0.05)
        #expect(abs((r.driveBattery ?? 0) - 92.5) < 0.05)
        #expect(r.kmSinceCleared == 1117)
        #expect(r.kmWithLight == 0)
        #expect(abs((r.moduleVoltage ?? 0) - 13.497) < 0.0001)
        #expect(r.referenceTorque == 400)
        #expect(r.torquePercent == 0)
        #expect(r.enginePowerKW == 0)
        #expect(r.fuelLitresPerHour() == 0)
        #expect(abs((r.pedal ?? 0) - 14.9) < 0.05)
    }

    @Test func engineLightAndCount() {
        var r = OBDReading()
        r.apply(.monitorStatus, [0x82, 0x07, 0xA5, 0x00]) // made up: light on, two codes
        #expect(r.engineLightOn == true)
        #expect(r.codeCount == 2)
    }

    @Test func voltageFromTheDongle() {
        #expect(ELM.voltage(in: "13.6V\r\r>") == 13.6)
        #expect(ELM.voltage(in: "ATRV\r12.4V\r>") == 12.4)
        #expect(ELM.voltage(in: "OK\r>") == nil)
    }

    @Test func noCodes() {
        #expect(ELM.codes(in: "7E8 02 43 00", kind: .stored) == [])
        #expect(ELM.codes(in: "7E8 02 47 00", kind: .pending) == [])
        #expect(ELM.codes(in: "7E8 02 4A 00", kind: .permanent) == [])
        // No answer is not the same as no codes.
        #expect(ELM.codes(in: "NO DATA", kind: .stored) == nil)
        #expect(ELM.codes(in: "7E8 02 47 00", kind: .stored) == nil)
    }

    @Test func codesAcrossSeveralFrames() {
        // Made up: four codes, which no longer fit one frame.
        let text = "7E8 10 0A 43 04 01 71 04 20\r7E8 21 03 00 C1 00 AA AA AA\r\r>"
        let codes = ELM.codes(in: text, kind: .stored)
        #expect(codes?.map(\.code) == ["P0171", "P0420", "P0300", "U0100"])
        #expect(codes?.first?.kind == .stored)
        #expect(ELM.codes(in: "7E80647020171C100", kind: .pending)?.map(\.code) == ["P0171", "U0100"])
        // Two computers reporting the same code count once.
        #expect(ELM.codes(in: "7E8 04 43 01 01 71\r7E9 04 43 01 01 71", kind: .stored)?.count == 1)
    }

    @Test func codeFamilies() {
        #expect(TroubleCode(code: "P0171", kind: .stored).system == "Engine and drive")
        #expect(TroubleCode(code: "U0100", kind: .stored).system == "Network")
        #expect(TroubleCode(code: "P0171", kind: .stored).isMakerSpecific == false)
        #expect(TroubleCode(code: "P2096", kind: .stored).isMakerSpecific == false)
        #expect(TroubleCode(code: "P1604", kind: .stored).isMakerSpecific)
        #expect(TroubleCode(code: "P3100", kind: .stored).isMakerSpecific)
        #expect(TroubleCode(code: "P3400", kind: .stored).isMakerSpecific == false)
        #expect(TroubleCode(code: "U0100", kind: .stored).isMakerSpecific == false)
        #expect(TroubleCode(code: "C1234", kind: .stored).isMakerSpecific)
        #expect(TroubleCode(code: "B2345", kind: .stored).isMakerSpecific)
    }

    @Test func catalog() {
        let catalog = TroubleCodeCatalog(json: Data(#"{"P0171":"System Too Lean (Bank 1)"}"#.utf8))
        #expect(catalog.meaning(of: TroubleCode(code: "P0171", kind: .stored)) == "System Too Lean (Bank 1)")
        #expect(catalog.meaning(of: TroubleCode(code: "P1604", kind: .stored)).contains("Changan"))
        #expect(catalog.meaning(of: TroubleCode(code: "P0999", kind: .stored)) == "No description for this code.")
        #expect(TroubleCodeCatalog(json: Data("not json".utf8)).count == 0)
    }

    @Test func powerAndFuelWhileTheEngineRuns() {
        var r = OBDReading()
        r.engineSpeed = 2140
        r.torquePercent = 22
        r.referenceTorque = 400
        r.absoluteLoad = 58
        r.lambda = 1
        // 22 % of 400 Nm at 2,140 rpm
        #expect(abs((r.enginePowerKW ?? 0) - 19.72) < 0.01)
        // air: 0.58 x 1.184 g/L x 1.497 L x 2140 / 120 = 18.33 g/s; petrol: / 14.7 = 1.247 g/s = 6.03 L/h
        #expect(abs((r.fuelLitresPerHour() ?? 0) - 6.03) < 0.01)
        // A richer mixture burns more; a nonsense mixture value is ignored.
        r.lambda = 0.9
        #expect(abs((r.fuelLitresPerHour() ?? 0) - 6.70) < 0.01)
        r.lambda = 0.66
        #expect(abs((r.fuelLitresPerHour() ?? 0) - 9.13) < 0.01)
        r.lambda = 0.2
        #expect(abs((r.fuelLitresPerHour() ?? 0) - 6.03) < 0.01)
        r.absoluteLoad = nil
        #expect(r.fuelLitresPerHour() == nil)
    }

    @Test func twelveVoltWords() {
        #expect(TwelveVolt(volts: 13.6) == .charging)
        #expect(TwelveVolt(volts: 13.0) == .charging)
        #expect(TwelveVolt(volts: 12.9) == .healthy)
        #expect(TwelveVolt(volts: 12.4) == .healthy)
        #expect(TwelveVolt(volts: 12.3) == .fair)
        #expect(TwelveVolt(volts: 12.0) == .low)
        #expect(TwelveVolt(volts: 11.8) == .veryLow)
        #expect(TwelveVolt(volts: 12.0).needsAttention)
        #expect(!TwelveVolt(volts: 12.3).needsAttention)
    }

    @Test func aDriveAddsUp() {
        var r = OBDReading()
        r.roadSpeed = 60
        r.engineSpeed = 2140
        r.absoluteLoad = 58
        r.lambda = 1
        var trip = TripMeter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(trip.add(r, at: start) == (0, 0)) // the first reading only starts the clock
        for second in 1...600 { trip.add(r, at: start.addingTimeInterval(Double(second))) }
        #expect(abs(trip.km - 10) < 0.001)           // 60 km/h for 10 minutes
        #expect(abs(trip.litres - 1.005) < 0.001)    // 6.03 L/h for 10 minutes
        #expect(trip.seconds == 600)
        #expect(trip.engineSeconds == 600)
        #expect(abs((trip.kmPerLitre ?? 0) - 9.95) < 0.01)
        // A gap (the link dropped) is not counted as driving.
        trip.add(r, at: start.addingTimeInterval(900))
        #expect(abs(trip.km - 10) < 0.001)
        #expect(trip.hasGaps)
        #expect(trip.kmPerLitre == nil)
    }

    @Test func missingEngineDataCannotCountAsElectricMileage() {
        var r = OBDReading()
        r.roadSpeed = 60
        r.engineSpeed = 2100
        r.absoluteLoad = 56
        var trip = TripMeter()
        let start = Date(timeIntervalSince1970: 1000)
        trip.add(r, at: start)
        r.clear(.absoluteLoad)
        #expect(trip.add(r, at: start.addingTimeInterval(6)) == (0, 0))
        #expect(trip.hasGaps)
        #expect(trip.km == 0.1)
        r.clear(.engineSpeed)
        #expect(r.engineRunning == nil)
        #expect(trip.add(r, at: start.addingTimeInterval(12)) == (0, 0))
        r.engineSpeed = 0
        #expect(trip.add(r, at: start.addingTimeInterval(18)) == (0.1, 0))
        #expect(trip.kmPerLitre == nil)
    }

    @Test func electricDrivingHasNoAverage() {
        var r = OBDReading()
        r.roadSpeed = 50
        r.engineSpeed = 0
        r.absoluteLoad = 0
        var trip = TripMeter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        for second in 0...360 { trip.add(r, at: start.addingTimeInterval(Double(second))) }
        #expect(abs(trip.km - 5) < 0.001)
        #expect(trip.litres == 0)
        #expect(trip.engineSeconds == 0)
        #expect(trip.kmPerLitre == nil)
        #expect(FuelLog(km: 412, litres: 9.8).kmPerLitre.map { Int($0.rounded()) } == 42)
        #expect(FuelLog(km: 0.2, litres: 1).kmPerLitre == nil)
    }

    @Test func numbers() {
        #expect(Format.volts(13.58) == "13.6 V")
        #expect(Format.rpm(2140) == "2,140 rpm")
        #expect(Format.kilowatts(19.72) == "20 kW")
        #expect(Format.kilowatts(4.26) == "4.3 kW")
        #expect(Format.litresPerHour(6.03) == "6.0 L/h")
        #expect(Format.litres(0.314) == "0.31 L")
        #expect(Format.litres(12.34) == "12.3 L")
        #expect(Format.distance(14.23) == "14.2 km")
        #expect(Format.distance(412.4) == "412 km")
        #expect(Format.kmPerLitre(46.2) == "46 km/L")
        #expect(Format.kmPerLitre(9.95) == "9.9 km/L" || Format.kmPerLitre(9.95) == "10.0 km/L")
        #expect(Format.speed(61.6) == "62 km/h")
    }
}

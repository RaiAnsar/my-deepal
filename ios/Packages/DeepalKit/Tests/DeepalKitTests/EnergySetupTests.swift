import Testing
import Foundation
@testable import DeepalKit

@Suite struct EnergySetupTests {
    @Test func dcPriceCountsAsAnEditAndRoundTrips() throws {
        var form = setup(country: "PK")
        form.capacity = "27"
        form.dcPrice = "112.5"
        form.countryArrived("GB")
        let rate = try #require(form.rate)
        #expect(rate.currency == "PKR" && rate.dcPrice == 112.5)
        #expect(setup(rate: rate).rate == rate)
        form.dcPrice = "-1"
        #expect(form.rate == nil)
    }

    @Test func currencyFollowsTheAccountCountryBeforeThePhone() {
        let phone = Locale(identifier: "en_US")
        #expect(ElectricityRate.defaultCurrency(country: "PK", locale: phone) == "PKR")
        #expect(ElectricityRate.defaultCurrency(country: "co", locale: phone) == "COP")
        #expect(ElectricityRate.defaultCurrency(country: "DE", locale: phone) == "EUR")
        #expect(ElectricityRate.defaultCurrency(country: nil, locale: phone) == "USD")
        #expect(ElectricityRate.defaultCurrency(country: "", locale: Locale(identifier: "en_GB")) == "GBP")
        for bad in ["ZZ", "PAK", "P1", "en_US"] {
            #expect(ElectricityRate.currency(country: bad) == nil)
        }
        #expect(ElectricityRate.defaultCurrency(country: "ZZ", locale: Locale(identifier: "en")) == "PKR")
    }

    @Test func presetsMatchTheReportedSeriesAndAlwaysSave() {
        #expect(VehiclePreset.suggestions(series: "S05", petrol: nil).map(\.capacity) == [27.28, 56.12, 68.8])
        #expect(VehiclePreset.suggestions(series: "Deepal s07 REEV", petrol: nil).allSatisfy { $0.series == "S07" })
        #expect(VehiclePreset.suggestions(series: nil, petrol: nil) == VehiclePreset.all)
        #expect(VehiclePreset.suggestions(series: "G318", petrol: nil) == VehiclePreset.all)
        #expect(Set(VehiclePreset.all.map(\.id)).count == VehiclePreset.all.count)
        for preset in VehiclePreset.all {
            #expect(preset.petrol || preset.tank == nil)
            #expect(ElectricityRate(capacity: preset.capacity, price: nil, currency: "PKR", tankCapacity: preset.tank) != nil)
        }
    }

    private func setup(rate: ElectricityRate? = nil, country: String? = nil, fuel: Bool? = nil,
                       phone: String = "en_GB") -> EnergySetup {
        EnergySetup(rate: rate, country: country, reportsFuel: fuel, locale: Locale(identifier: phone))
    }

    private func preset(_ series: String, _ capacity: Double) throws -> VehiclePreset {
        try #require(VehiclePreset.all.first { $0.series == series && $0.capacity == capacity })
    }

    @Test func savedFuelCostsDoNotOverrideElectricOnly() throws {
        let saved = try #require(ElectricityRate(capacity: 28, price: 50, currency: "PKR",
                                                  tankCapacity: 45, fuelPrice: 250))
        var form = setup(rate: saved, fuel: false)
        #expect(!form.usesPetrol)
        form.price = "60"
        let edited = try #require(form.rate)
        #expect(edited.price == 60 && edited.fuelPrice == 250 && edited.tankCapacity == 45)
        #expect(setup(rate: edited, fuel: true).rate == edited)
        form.choose(currency: "GBP")
        #expect(form.rate?.fuelPrice == nil)
    }

    @Test func presetsRespectTheReportedPowertrain() {
        #expect(VehiclePreset.suggestions(series: "S05", petrol: true).map(\.capacity) == [27.28])
        #expect(VehiclePreset.suggestions(series: "S05", petrol: false).map(\.capacity) == [56.12, 68.8])
        // Every listed L07 is a range extender, so an electric one is entered by hand.
        #expect(VehiclePreset.suggestions(series: "L07", petrol: false).isEmpty)
        #expect(!setup(fuel: false).usesPetrol)
        #expect(VehiclePreset.suggestions(series: nil, petrol: false).allSatisfy { !$0.petrol })
    }

    @Test func switchingPresetsClearsOnlyAFilledInTankSize() throws {
        let s05 = try preset("S05", 27.28), s07 = try preset("S07", 31.73)
        var form = setup()
        form.fill(s05)
        #expect(form.tank == "45")
        form.fill(s07)
        #expect(form.tank.isEmpty && form.usesPetrol)
        #expect(form.rate?.capacity == 31.73 && form.rate?.litres(points: 10) == nil)
        form.fill(s05)
        #expect(form.tank == "45")

        form.tank = "50"
        form.fill(s07)
        #expect(form.tank == "50")
        form.fill(s05)
        #expect(form.tank == "50" && form.capacity == "27.28")

        // The same rule holds after saving and reopening the form.
        var filled = setup(rate: ElectricityRate(capacity: 27.28, price: nil, currency: "GBP", tankCapacity: 45))
        filled.fill(s07)
        #expect(filled.tank.isEmpty)
        var entered = setup(rate: ElectricityRate(capacity: 27.28, price: nil, currency: "GBP", tankCapacity: 50))
        entered.fill(s07)
        #expect(entered.tank == "50")
    }

    @Test func lateCountryNeverRelabelsAnEnteredPrice() {
        var untouched = setup()
        #expect(untouched.currency == "GBP")
        untouched.capacity = "20"
        untouched.countryArrived("AE")
        #expect(untouched.currency == "AED")
        untouched.countryArrived(nil)
        #expect(untouched.currency == "AED")

        var electricity = setup()
        electricity.capacity = "20"
        electricity.price = "0.25"
        electricity.countryArrived("AE")
        #expect(electricity.rate?.currency == "GBP" && electricity.rate?.price == Decimal(string: "0.25"))

        var petrol = setup()
        petrol.petrol = "1.40"
        petrol.countryArrived("AE")
        #expect(petrol.currency == "GBP")

        var chosen = setup()
        chosen.choose(currency: "USD")
        chosen.countryArrived("AE")
        #expect(chosen.currency == "USD")

        var saved = setup(rate: ElectricityRate(capacity: 20, price: nil, currency: "GBP"))
        saved.countryArrived("AE")
        #expect(saved.currency == "GBP")
    }

    @Test func latePowertrainFollowsTheCarUntilTheOwnerChooses() {
        var untouched = setup()
        #expect(untouched.usesPetrol)
        untouched.carArrived(reportsFuel: false)
        #expect(!untouched.usesPetrol)
        untouched.carArrived(reportsFuel: true)
        #expect(untouched.usesPetrol)

        var chosen = setup()
        chosen.usesPetrol = false
        chosen.carArrived(reportsFuel: true)
        #expect(!chosen.usesPetrol)

        var entered = setup()
        entered.tank = "50"
        entered.carArrived(reportsFuel: false)
        #expect(entered.usesPetrol && entered.tank == "50")
    }
}

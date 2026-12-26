import Foundation

/// The Energy costs form. It tracks which values the owner entered, so late car reports and presets never replace them.
public struct EnergySetup: Equatable, Sendable {
    public var capacity: String
    public var price: String { didSet { if price != oldValue { followsCountry = false } } }
    public var petrol: String { didSet { if petrol != oldValue { followsCountry = false; followsCar = false } } }
    public var tank: String {
        didSet {
            guard tank != oldValue else { return }
            followsCar = false
            if tank != presetTank { presetTank = nil }
        }
    }
    public var usesPetrol: Bool { didSet { if usesPetrol != oldValue { followsCar = false } } }
    public private(set) var currency: String

    /// The account country sets the currency until the owner picks one, enters a price or saves.
    private var followsCountry: Bool
    /// The car's report sets the powertrain until the owner picks one, enters petrol details or saves.
    private var followsCar: Bool
    /// The tank size a preset filled in, while it is still untouched.
    private var presetTank: String?
    private let locale: Locale

    /// `reportsFuel` is nil until the car says whether it has a fuel tank. Unknown cars keep the petrol fields.
    public init(rate: ElectricityRate?, country: String?, reportsFuel: Bool?, locale: Locale = .current) {
        let style = Decimal.FormatStyle(locale: locale).grouping(.never).precision(.fractionLength(0...16))
        self.locale = locale
        capacity = rate.map { Self.text($0.capacity, locale) } ?? ""
        price = rate?.price?.formatted(style) ?? ""
        petrol = rate?.fuelPrice?.formatted(style) ?? ""
        tank = rate?.tankCapacity.map { Self.text($0, locale) } ?? ""
        currency = rate?.currency ?? ElectricityRate.defaultCurrency(country: country, locale: locale)
        usesPetrol = rate?.tankCapacity != nil || rate?.fuelPrice != nil || reportsFuel ?? true
        followsCountry = rate == nil
        followsCar = rate == nil
        // A saved size that still matches its preset was filled in, not measured by the owner.
        if let rate, let size = rate.tankCapacity,
           VehiclePreset.all.contains(where: { $0.capacity == rate.capacity && $0.tank == size }) {
            presetTank = tank
        }
    }

    /// Nil while a required value is missing or any value is invalid.
    public var rate: ElectricityRate? {
        guard let kWh = parse(capacity) else { return nil }
        let amount = parse(price)
        let litres = usesPetrol ? parse(tank) : nil
        let fuelAmount = usesPetrol ? parse(petrol) : nil
        guard price.isEmpty || amount != nil else { return nil }
        guard !usesPetrol || ((tank.isEmpty || litres != nil) && (petrol.isEmpty || fuelAmount != nil)) else { return nil }
        return ElectricityRate(capacity: NSDecimalNumber(decimal: kWh).doubleValue, price: amount, currency: currency,
                               tankCapacity: litres.map { NSDecimalNumber(decimal: $0).doubleValue }, fuelPrice: fuelAmount)
    }

    public var edited: Bool {
        !capacity.isEmpty || !price.isEmpty || (usesPetrol && (!tank.isEmpty || !petrol.isEmpty))
    }

    public mutating func choose(currency code: String) {
        currency = code
        followsCountry = false
    }

    public mutating func countryArrived(_ country: String?) {
        guard followsCountry, country != nil else { return }
        currency = ElectricityRate.defaultCurrency(country: country, locale: locale)
    }

    public mutating func carArrived(reportsFuel: Bool?) {
        guard followsCar, let reportsFuel else { return }
        usesPetrol = reportsFuel
        followsCar = true
    }

    /// Replaces a tank size from an earlier preset, but never one the owner entered.
    public mutating func fill(_ preset: VehiclePreset) {
        capacity = Self.text(preset.capacity, locale)
        usesPetrol = preset.petrol
        followsCar = false
        guard tank.isEmpty || presetTank != nil else { return }
        let size = preset.tank.map { Self.text($0, locale) }
        presetTank = size
        tank = size ?? ""
    }

    private func parse(_ text: String) -> Decimal? { ElectricityRate.parse(text, locale: locale) }

    private static func text(_ value: Double, _ locale: Locale) -> String {
        value.formatted(FloatingPointFormatStyle<Double>(locale: locale).grouping(.never).precision(.fractionLength(0...12)))
    }
}

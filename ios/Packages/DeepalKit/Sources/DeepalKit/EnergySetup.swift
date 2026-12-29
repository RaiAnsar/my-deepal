// Adapted from Shahid Bangash’s Energy setup (my-deepal PR #1).
import Foundation

/// The Energy costs form. It tracks which values the owner entered, so late car reports and presets never replace them.
public struct EnergySetup: Equatable, Sendable {
    public var capacity: String
    public var price: String { didSet { if price != oldValue { followsCountry = false } } }
    public var dcPrice: String { didSet { if dcPrice != oldValue { followsCountry = false } } }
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
    // Preserve settings hidden when the form opens in electric-only mode.
    private let hiddenFuel: ElectricityRate?
    private let locale: Locale

    /// `reportsFuel` is nil until the car says whether it has a fuel tank. Unknown cars keep the petrol fields.
    public init(rate: ElectricityRate?, country: String?, reportsFuel: Bool?, locale: Locale = .current) {
        let style = Decimal.FormatStyle(locale: locale).grouping(.never).precision(.fractionLength(0...16))
        self.locale = locale
        capacity = rate.map { Self.text($0.capacity, locale) } ?? ""
        price = rate?.price?.formatted(style) ?? ""
        dcPrice = rate?.dcPrice?.formatted(style) ?? ""
        petrol = rate?.fuelPrice?.formatted(style) ?? ""
        tank = rate?.tankCapacity.map { Self.text($0, locale) } ?? ""
        currency = rate?.currency ?? ElectricityRate.defaultCurrency(country: country, locale: locale)
        // A saved fuel rate can outlive a change to electric-only.
        hiddenFuel = reportsFuel == false ? rate : nil
        usesPetrol = reportsFuel ?? true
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
        let fast = parse(dcPrice)
        guard dcPrice.isEmpty || fast != nil else { return nil }
        let litres = usesPetrol ? parse(tank) : nil
        let fuelAmount = usesPetrol ? parse(petrol) : nil
        guard price.isEmpty || amount != nil else { return nil }
        guard !usesPetrol || ((tank.isEmpty || litres != nil) && (petrol.isEmpty || fuelAmount != nil)) else { return nil }
        let previous = usesPetrol ? nil : hiddenFuel
        return ElectricityRate(capacity: NSDecimalNumber(decimal: kWh).doubleValue, price: amount, currency: currency,
                               tankCapacity: litres.map { NSDecimalNumber(decimal: $0).doubleValue } ?? previous?.tankCapacity,
                               fuelPrice: fuelAmount ?? (previous?.currency == currency ? previous?.fuelPrice : nil),
                               dcPrice: fast)
    }

    public var edited: Bool {
        !capacity.isEmpty || !dcPrice.isEmpty || !price.isEmpty || (usesPetrol && (!tank.isEmpty || !petrol.isEmpty))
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

public extension ElectricityRate {
    /// The currency used in a two-letter country, when the system knows one that can be saved.
    static func currency(country: String?) -> String? {
        guard let code = country?.trimmingCharacters(in: .whitespaces).uppercased(), code.count == 2,
              code.allSatisfy({ $0.isASCII && $0.isLetter }),
              let currency = Locale(identifier: "und_" + code).currency?.identifier,
              Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        return currency
    }

    /// The account country decides first, so an English (US) phone signed in to Pakistan starts in PKR.
    static func defaultCurrency(country: String?, locale: Locale = .current) -> String {
        if let currency = currency(country: country) { return currency }
        if let currency = locale.currency?.identifier, Locale.commonISOCurrencyCodes.contains(currency) { return currency }
        return "PKR"
    }
}

/// Brochure pack and tank sizes to start from. They are unverified and may be gross rather than usable capacity,
/// so the app labels them as estimates and owners can edit them.
public struct VehiclePreset: Identifiable, Equatable, Sendable {
    public let series: String
    public let petrol: Bool
    public let capacity: Double
    public let tank: Double?

    public var id: String { series + (petrol ? "-reev-" : "-ev-") + String(capacity) }

    public static let all = [
        VehiclePreset(series: "S05", petrol: true, capacity: 27.28, tank: 45),
        VehiclePreset(series: "S05", petrol: false, capacity: 56.12, tank: nil),
        VehiclePreset(series: "S05", petrol: false, capacity: 68.8, tank: nil),
        VehiclePreset(series: "S07", petrol: true, capacity: 31.73, tank: nil),
        VehiclePreset(series: "S07", petrol: true, capacity: 39.05, tank: nil),
        VehiclePreset(series: "S07", petrol: false, capacity: 79.97, tank: nil),
        VehiclePreset(series: "L07", petrol: true, capacity: 28.39, tank: nil),
        VehiclePreset(series: "L07", petrol: true, capacity: 35.07, tank: nil),
    ]

    /// Only the reported series when it is listed, otherwise every model. A known powertrain also filters the list,
    /// which can leave it empty. A nil `petrol` means the car has not reported its powertrain.
    public static func suggestions(series: String?, petrol: Bool?) -> [VehiclePreset] {
        let name = series?.uppercased() ?? ""
        let matches = all.filter { name.contains($0.series) }
        return (matches.isEmpty ? all : matches).filter { petrol == nil || $0.petrol == petrol }
    }
}

import DeepalKit
import SwiftUI

struct ElectricitySettings: View {
    let energy: EnergyModel
    private let country: String?
    private let presets: [VehiclePreset]
    @Environment(\.dismiss) private var dismiss
    @State private var capacity: String
    @State private var price: String
    @State private var currency: String
    @State private var tank: String
    @State private var petrol: String
    @State private var usesPetrol: Bool
    @State private var choosingCurrency = false
    /// Until the owner picks or saves one, the currency follows the account country.
    @State private var followsCountry: Bool

    private static let amount = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...12))

    init(energy: EnergyModel, state: ServiceState? = nil) {
        self.energy = energy
        let rate = energy.log.rate
        let style = Decimal.FormatStyle.number.grouping(.never).precision(.fractionLength(0...16))
        country = state?.region?.country
        presets = VehiclePreset.suggestions(series: state?.vehicle?.series)
        _capacity = State(initialValue: rate.map { $0.capacity.formatted(Self.amount) } ?? "")
        _price = State(initialValue: rate?.price?.formatted(style) ?? "")
        _currency = State(initialValue: rate?.currency ?? ElectricityRate.defaultCurrency(country: state?.region?.country))
        _tank = State(initialValue: rate?.tankCapacity?.formatted(Self.amount) ?? "")
        _petrol = State(initialValue: rate?.fuelPrice?.formatted(style) ?? "")
        // Unknown cars keep the petrol fields. A car that reports no fuel starts as electric only.
        let reportsFuel = state.map { $0.capabilities?.fuel ?? ($0.fuel?.percent != nil) } ?? true
        _usesPetrol = State(initialValue: rate?.tankCapacity != nil || rate?.fuelPrice != nil || reportsFuel)
        _followsCountry = State(initialValue: rate == nil)
    }

    private var rate: ElectricityRate? {
        guard let kWh = ElectricityRate.parse(capacity) else { return nil }
        let amount = ElectricityRate.parse(price)
        let litres = usesPetrol ? ElectricityRate.parse(tank) : nil
        let fuelAmount = usesPetrol ? ElectricityRate.parse(petrol) : nil
        guard price.isEmpty || amount != nil else { return nil }
        guard !usesPetrol || ((tank.isEmpty || litres != nil) && (petrol.isEmpty || fuelAmount != nil)) else { return nil }
        return ElectricityRate(capacity: NSDecimalNumber(decimal: kWh).doubleValue, price: amount, currency: currency,
                               tankCapacity: litres.map { NSDecimalNumber(decimal: $0).doubleValue }, fuelPrice: fuelAmount)
    }

    private var edited: Bool {
        !capacity.isEmpty || !price.isEmpty || (usesPetrol && (!tank.isEmpty || !petrol.isEmpty))
    }

    /// Shown until the owner saves, so the starting currency never looks arbitrary.
    private var currencySource: String? {
        guard energy.log.rate == nil, let country, ElectricityRate.currency(country: country) == currency,
              let name = Locale.current.localizedString(forRegionCode: country) else { return nil }
        return "From your account country, " + name
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Your car runs on", selection: $usesPetrol) {
                        Text("Electric + petrol").tag(true)
                        Text("Electric only").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Menu {
                        ForEach(presets) { preset in
                            Button { fill(preset) } label: {
                                Text(preset.series + (preset.petrol ? " range extender" : " electric"))
                                Text(preset.summary)
                            }
                        }
                    } label: {
                        HStack {
                            Label("Fill in for my Deepal", systemImage: "car.side")
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.muted)
                        }
                        .frame(minHeight: 30).contentShape(Rectangle())
                    }
                    field("Battery size", $capacity, required: true, wrong: wrong(capacity, above: 0)) {
                        Text("kWh").foregroundStyle(Theme.muted)
                    }
                } header: {
                    Text("Your car")
                } footer: {
                    Text("Battery size is the kWh figure in your car’s brochure or spec sheet. It turns battery % into energy: using 10% of a 27 kWh battery is about 2.7 kWh. Pick your model to fill it in, then adjust if yours differs.")
                }
                Section {
                    Button { choosingCurrency = true } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text("Currency").foregroundStyle(Color.primary)
                                Spacer()
                                Text(CurrencyPicker.name(currency) + " · " + currency).foregroundStyle(Theme.muted)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.muted)
                            }
                            if let currencySource {
                                Text(currencySource).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint("Search and choose a currency")
                    field("Price per kWh", $price, wrong: wrong(price, above: nil)) { currencyButton }
                } header: {
                    Text("Electricity")
                } footer: {
                    Text("One kWh is one “unit” on your electricity bill. To find your price, divide the bill total by the units used. Leave it blank to track energy without cost, or enter 0 for free charging.")
                }
                if usesPetrol {
                    Section {
                        field("Fuel tank size", $tank, wrong: wrong(tank, above: 0)) {
                            Text("L").foregroundStyle(Theme.muted)
                        }
                        field("Price per litre", $petrol, wrong: wrong(petrol, above: nil)) { currencyButton }
                    } header: {
                        Text("Petrol")
                    } footer: {
                        Text("Tank size is in the brochure too. Use the pump price you usually pay. Leave both blank to skip petrol costs.")
                    }
                }
                if let rate {
                    let charge = rate.cost(points: 100)
                    let fill = rate.petrolCost(points: 100)
                    if charge != nil || fill != nil {
                        Section {
                            if let charge {
                                LabeledContent("Full charge", value: "about " + charge.formatted(.currency(code: currency)))
                            }
                            if let fill {
                                LabeledContent("Full tank", value: "about " + fill.formatted(.currency(code: currency)))
                            }
                        } header: {
                            Text("Quick check")
                        } footer: {
                            Text("If these look far from what you pay, check the sizes and prices above. Changing them recalculates every estimate without converting currencies.")
                        }
                        .monospacedDigit()
                    }
                } else if edited {
                    Text(capacity.isEmpty ? "Add your battery size to save. Prices are optional."
                         : "Sizes must be above zero and prices zero or more. Use numbers without thousands separators.")
                        .foregroundStyle(Theme.warn)
                }
                if let message = energy.storageError { Text(message).foregroundStyle(Theme.warn) }
            }
            .navigationTitle("Energy costs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let rate {
                            energy.setRate(rate)
                            if energy.storageError == nil { dismiss() }
                        }
                    }
                    .disabled(rate == nil)
                }
            }
            .sheet(isPresented: $choosingCurrency) {
                CurrencyPicker(currency: Binding(get: { currency }, set: { currency = $0; followsCountry = false }),
                               country: country)
            }
            // The sheet can open before the first state arrives with the account country.
            .onChange(of: country) { _, value in
                if followsCountry { currency = ElectricityRate.defaultCurrency(country: value) }
            }
        }
        .appAppearance()
    }

    private var currencyButton: some View {
        Button { choosingCurrency = true } label: {
            HStack(spacing: 3) {
                Text(currency)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Currency, " + CurrencyPicker.name(currency))
        .accessibilityHint("Search and choose a currency")
    }

    private func fill(_ preset: VehiclePreset) {
        capacity = preset.capacity.formatted(Self.amount)
        usesPetrol = preset.petrol
        if let litres = preset.tank { tank = litres.formatted(Self.amount) }
    }

    /// Blank is allowed here. Save stays off until the required battery size is present.
    private func wrong(_ text: String, above minimum: Decimal?) -> Bool {
        guard !text.isEmpty else { return false }
        guard let value = ElectricityRate.parse(text) else { return true }
        return minimum.map { value <= $0 } ?? false
    }

    private func field(_ title: String, _ value: Binding<String>, required: Bool = false, wrong: Bool,
                       @ViewBuilder unit: () -> some View) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(required ? "Required" : "Optional", text: value)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                    .foregroundStyle(wrong ? Theme.warn : Color.primary)
                    .accessibilityLabel(title)
                    .accessibilityValue(wrong ? value.wrappedValue + ", not a valid number" : value.wrappedValue)
                unit().fixedSize()
            }
        }
    }
}

private extension VehiclePreset {
    var summary: String {
        let battery = capacity.formatted(.number.precision(.fractionLength(0...2))) + " kWh battery"
        guard let tank else { return battery }
        return battery + " · " + tank.formatted(.number.precision(.fractionLength(0...1))) + " L tank"
    }
}

private struct CurrencyPicker: View {
    @Binding var currency: String
    let country: String?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private static let codes = Locale.commonISOCurrencyCodes.sorted { name($0).localizedCompare(name($1)) == .orderedAscending }

    /// Countries by currency, so typing “Pakistan” or “Germany” finds PKR or EUR.
    private static let countries: [String: [String]] = {
        var map: [String: [String]] = [:]
        for region in Locale.Region.isoRegions.map(\.identifier) where region.count == 2 {
            guard let code = ElectricityRate.currency(country: region),
                  let name = Locale.current.localizedString(forRegionCode: region) else { continue }
            map[code, default: []].append(name)
        }
        return map.mapValues { $0.sorted() }
    }()

    static func name(_ code: String) -> String { Locale.current.localizedString(forCurrencyCode: code) ?? code }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [String] {
        Self.codes.filter { code in
            code.localizedCaseInsensitiveContains(query) || Self.name(code).localizedCaseInsensitiveContains(query)
                || Self.countries[code]?.contains { $0.localizedCaseInsensitiveContains(query) } == true
        }
    }

    private var suggested: [String] {
        var codes: [String] = []
        for code in [ElectricityRate.currency(country: country), currency, Locale.current.currency?.identifier] {
            if let code, Locale.commonISOCurrencyCodes.contains(code), !codes.contains(code) { codes.append(code) }
        }
        return codes
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section("Suggested") { ForEach(suggested, id: \.self, content: row) }
                    Section("All currencies") { ForEach(Self.codes, id: \.self, content: row) }
                } else {
                    ForEach(results, id: \.self, content: row)
                }
            }
            .navigationTitle("Currency").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search country, currency or code")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .overlay {
                if !query.isEmpty && results.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
        .appAppearance()
    }

    private func row(_ code: String) -> some View {
        Button {
            currency = code
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.name(code)).foregroundStyle(Color.primary)
                    Text(detail(code)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                }
                Spacer()
                if code == currency { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(code == currency ? .isSelected : [])
    }

    private func detail(_ code: String) -> String {
        guard let places = Self.countries[code], let first = places.first else { return code }
        if places.count == 1 { return code + " · " + first }
        // While searching, name the country that matched.
        guard let match = places.first(where: { !query.isEmpty && $0.localizedCaseInsensitiveContains(query) }) else {
            return code + " · \(places.count) countries"
        }
        return code + " · " + match + " and \(places.count - 1) more"
    }
}

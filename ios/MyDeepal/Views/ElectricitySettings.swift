import DeepalKit
import SwiftUI

struct ElectricitySettings: View {
    let energy: EnergyModel
    private let state: ServiceState?
    private let country: String?
    private let series: String?
    /// Nil until the car says whether it has a fuel tank.
    private let reportsFuel: Bool?
    @Environment(\.dismiss) private var dismiss
    @State private var setup: EnergySetup
    @State private var choosingCurrency = false

    init(energy: EnergyModel, state: ServiceState? = nil) {
        self.energy = energy
        self.state = state
        country = state?.region?.country
        series = state?.vehicle?.series
        // A car that reports no fuel starts as electric only.
        reportsFuel = energy.log.batteryOnly(for: state) ? false :
            (energy.log.powertrain == .rangeExtender || state?.fuel?.percent != nil || state?.fuel?.rangeKm != nil ||
             state?.capabilities?.fuel == true ? true : nil)
        _setup = State(initialValue: EnergySetup(rate: energy.log.rate, country: country, reportsFuel: reportsFuel))
    }

    private var rate: ElectricityRate? { setup.rate }
    private var currency: String { setup.currency }

    /// Once the car has reported its powertrain, the list follows the choice above it.
    private var presets: [VehiclePreset] {
        VehiclePreset.suggestions(series: series, petrol: reportsFuel == nil ? nil : setup.usesPetrol)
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
                    Picker("Your car runs on", selection: $setup.usesPetrol) {
                        Text("Electric + petrol").tag(true)
                        Text("Electric only").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if presets.isEmpty {
                        Text("No listed size matches your car. Enter its usable battery size below.")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    } else {
                        Menu {
                            Section("Brochure estimates") {
                                ForEach(presets) { preset in
                                    Button { setup.fill(preset) } label: {
                                        Text(preset.series + (preset.petrol ? " range extender" : " electric"))
                                        Text(preset.summary)
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Label("Estimate for my Deepal", systemImage: "car.side")
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.muted)
                            }
                            .frame(minHeight: 30).contentShape(Rectangle())
                        }
                    }
                    field("Usable battery", $setup.capacity, required: true, wrong: wrong(setup.capacity, above: 0)) {
                        Text("kWh").foregroundStyle(Theme.muted)
                    }
                } header: {
                    Text("Your car")
                } footer: {
                    Text("The energy you can drive on. Using 10% of 27 kWh is about 2.7 kWh. Model sizes are brochure estimates and can be too high, so enter the usable (net) kWh if you know it.")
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
                    field("DC per kWh", $setup.dcPrice, wrong: wrong(setup.dcPrice, above: nil)) { currencyButton }
                    field("AC and driving per kWh", $setup.price, wrong: wrong(setup.price, above: nil)) { currencyButton }
                } header: {
                    Text("Electricity")
                } footer: {
                    Text("One kWh is one “unit” on your electricity bill. Edit individual charges or refuels in Energy. Changing rates keeps prior purchase prices in their currency. Leave it blank to track energy without cost, or enter 0 for free charging.")
                }
                if setup.usesPetrol {
                    Section {
                        field("Fuel tank size", $setup.tank, wrong: wrong(setup.tank, above: 0)) {
                            Text("L").foregroundStyle(Theme.muted)
                        }
                        field("Price per litre", $setup.petrol, wrong: wrong(setup.petrol, above: nil)) { currencyButton }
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
                                LabeledContent("Full battery (AC)", value: "about " + charge.formatted(.currency(code: currency)))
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
                } else if setup.edited {
                    Text(setup.capacity.isEmpty ? "Add your usable battery size to save. Prices are optional."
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
                            energy.setRate(rate, powertrain: setup.usesPetrol == energy.log.batteryOnly(for: state)
                                ? (setup.usesPetrol ? .rangeExtender : .batteryOnly) : nil)
                            if energy.storageError == nil { dismiss() }
                        }
                    }
                    .disabled(rate == nil)
                }
            }
            .sheet(isPresented: $choosingCurrency) {
                CurrencyPicker(currency: Binding(get: { currency }, set: { setup.choose(currency: $0) }),
                               country: country)
            }
            // The sheet can open before the first state arrives with the account country and powertrain.
            .onChange(of: country) { _, value in setup.countryArrived(value) }
            .onChange(of: reportsFuel) { _, value in setup.carArrived(reportsFuel: value) }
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
        let battery = "About " + capacity.formatted(.number.precision(.fractionLength(0...2))) + " kWh"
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

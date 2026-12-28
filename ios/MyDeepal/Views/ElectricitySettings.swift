import DeepalKit
import SwiftUI

struct ElectricitySettings: View {
    let energy: EnergyModel
    let batteryOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var capacity: String
    @State private var price: String
    @State private var dcPrice: String
    @State private var currency: String
    @State private var tank: String
    @State private var petrol: String

    init(energy: EnergyModel, batteryOnly: Bool) {
        self.batteryOnly = batteryOnly
        self.energy = energy
        let rate = energy.log.rate
        let style = Decimal.FormatStyle.number.grouping(.never).precision(.fractionLength(0...16))
        _capacity = State(initialValue: rate.map { $0.capacity.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) } ?? "")
        _price = State(initialValue: rate?.price?.formatted(style) ?? "")
        _dcPrice = State(initialValue: rate?.dcPrice?.formatted(style) ?? "")
        _currency = State(initialValue: rate?.currency ?? Locale.current.currency?.identifier ?? "PKR")
        _tank = State(initialValue: rate?.tankCapacity?.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) ?? "")
        _petrol = State(initialValue: rate?.fuelPrice?.formatted(style) ?? "")
    }

    private var rate: ElectricityRate? {
        guard let kWh = ElectricityRate.parse(capacity) else { return nil }
        let amount = ElectricityRate.parse(price)
        let fast = ElectricityRate.parse(dcPrice)
        let litres = ElectricityRate.parse(tank)
        let fuelAmount = ElectricityRate.parse(petrol)
        guard dcPrice.isEmpty || fast != nil, price.isEmpty || amount != nil, tank.isEmpty || litres != nil,
              petrol.isEmpty || fuelAmount != nil else { return nil }
        return ElectricityRate(capacity: NSDecimalNumber(decimal: kWh).doubleValue, price: amount, currency: currency,
                               tankCapacity: litres.map { NSDecimalNumber(decimal: $0).doubleValue }, fuelPrice: fuelAmount, dcPrice: fast)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Usable capacity", "kWh", $capacity, required: true)
                } header: {
                    Text("Battery")
                } footer: {
                    Text("Use your car’s usable battery capacity. A 10% drop on a 20 kWh battery uses about 2 kWh.")
                }
                Section {
                    NavigationLink {
                        CurrencyList(currency: $currency)
                    } label: {
                        LabeledContent("Currency", value: currency)
                    }
                    field("AC and driving per kWh", currency, $price)
                    field("DC per kWh", currency, $dcPrice)
                } header: {
                    Text("Electricity")
                } footer: {
                    Text("Leave prices blank to track energy alone or enter 0 for free charging. Changing a rate keeps previous purchase prices in this currency. You can edit each purchase in Energy. Drives use standard electricity and fuel prices.")
                }
                if !batteryOnly {
                    Section {
                        field("Fuel tank capacity", "L", $tank)
                        field("Price per litre", currency, $petrol)
                    } header: {
                        Text("Petrol")
                    } footer: {
                        Text("Enter the tank capacity for your car and the price you paid per litre. Fuel estimates use changes in the fuel gauge, including possible refills.")
                    }
                }
                if let rate {
                    if let amount = rate.cost(points: 100) {
                        LabeledContent("Full battery (AC)", value: amount.formatted(.currency(code: currency)))
                            .monospacedDigit()
                    }
                } else if !capacity.isEmpty || !price.isEmpty || !dcPrice.isEmpty || !tank.isEmpty || !petrol.isEmpty {
                    Text("Enter capacities above zero and prices of zero or more. Use numbers without thousands separators.")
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
        }
        .appAppearance()
    }

    private func field(_ title: String, _ unit: String, _ value: Binding<String>, required: Bool = false) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(required ? "Required" : "Optional", text: value)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                    .accessibilityLabel(title)
                    .accessibilityHint(unit)
                Text(unit).fixedSize().foregroundStyle(Theme.muted)
            }
        }
    }
}

private struct CurrencyList: View {
    @Binding var currency: String
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    private var codes: [String] {
        Locale.commonISOCurrencyCodes.filter { code in
            search.isEmpty || code.localizedCaseInsensitiveContains(search) || name(code).localizedCaseInsensitiveContains(search)
        }.sorted()
    }

    private func name(_ code: String) -> String { Locale.current.localizedString(forCurrencyCode: code) ?? code }

    var body: some View {
        List(codes, id: \.self) { code in
            Button {
                currency = code
                dismiss()
            } label: {
                HStack {
                    Text(code).font(.headline)
                    Text(name(code)).foregroundStyle(Theme.muted)
                    Spacer()
                    if code == currency { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(code == currency ? .isSelected : [])
        }
        .navigationTitle("Currency")
        .searchable(text: $search, prompt: "Name or code")
        .overlay {
            if codes.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }
}

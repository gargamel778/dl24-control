import DL24Core
import SwiftUI

/// The load's own settings, as on its settings menu.
struct DeviceSettingsView: View {
    @Environment(LoadModel.self) private var model
    @State private var confirm: Action?

    enum Action: Identifiable {
        case zeroNoLoad, zeroData, restore
        var id: Self { self }
        var title: String {
            switch self {
            case .zeroNoLoad: "Zero the no-load current?"
            case .zeroData: "Zero all data?"
            case .restore: "Restore the load's default settings?"
            }
        }
        var message: String {
            switch self {
            case .zeroNoLoad: "Disconnect everything from the load's input first: the load takes the current it measures now as zero."
            case .zeroData: "This clears the load's Wh, mAh and run time."
            case .restore: "This resets the protections, the display settings and the external-temperature calibration. The voltage and current calibration stay."
            }
        }
        var command: LoadCommand {
            switch self {
            case .zeroNoLoad: .zeroNoLoadCurrent
            case .zeroData: .zeroData
            case .restore: .restoreDefaults
            }
        }
    }

    private let columns = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

    var body: some View {
        let s = model.settings
        VStack(alignment: .leading, spacing: 12) {
            TopBar(title: "Settings")
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    section("Protection") {
                        ValueField(label: "Over-current", unit: "A", current: s.ocpA, decimals: 2,
                                   enabled: model.can(.ocp), range: 0...30) { model.send(.ocp($0)) }
                        ValueField(label: "Over-power", unit: "W", current: s.oppW, decimals: 0,
                                   enabled: model.can(.opp), range: 0...1000) { model.send(.opp($0)) }
                        ValueField(label: "Over-temp. external", unit: "°C", current: s.otExtC, decimals: 0,
                                   enabled: model.can(.otExt), range: 0...150) { model.send(.otExt($0)) }
                        ValueField(label: "Over-temp. MOSFET", unit: "°C", current: s.otMosC, decimals: 0,
                                   enabled: model.can(.otMos), range: 0...120) { model.send(.otMos($0)) }
                        linkNote([.ocp, .opp])
                    }
                    section("Discharge") {
                        ValueField(label: "Cut-off voltage", unit: "V", current: s.cutoffV, decimals: 2,
                                   enabled: model.can(.cutoffV), range: 0...200) { model.send(.cutoffV($0)) }
                        TimerField()
                        Text("Time limit 00:00 = no limit.").font(.caption).foregroundStyle(Theme.dim)
                    }
                    section("Charge cut-off") {
                        if model.linkSupports(.chargeFullV) {
                            ValueField(label: "Full voltage", unit: "V", current: s.chargeFullV, decimals: 2,
                                       enabled: model.can(.chargeFullV), range: 0.9...200) { model.send(.chargeFullV($0)) }
                        } else {
                            ReadValue(label: "Full voltage", value: fmt(s.chargeFullV, 2), unit: "V")
                        }
                        ReadValue(label: "Full current", value: fmt(s.chargeFullA, 3), unit: "A")
                        Text("Read-only over USB: no command for them is known.").font(.caption).foregroundStyle(Theme.dim)
                    }
                    section("Display") {
                        if model.link == .wifi {
                            IntField(label: "Screen brightness", current: nil, range: 1...9,
                                     enabled: model.can(.displayBrightness)) { model.send(.displayBrightness($0)) }
                            Text("The ESP cannot read the brightness back.").font(.caption).foregroundStyle(Theme.dim)
                        } else {
                            IntField(label: "Display brightness", current: s.displayBrightness, range: 0...9,
                                     enabled: model.can(.displayBrightness)) { model.send(.displayBrightness($0)) }
                            IntField(label: "Standby brightness", current: s.standbyBrightness, range: 0...9,
                                     enabled: model.can(.standbyBrightness)) { model.send(.standbyBrightness($0)) }
                            IntField(label: "Standby after (s)", current: s.standbyTimeS, range: 0...255,
                                     enabled: model.can(.standbyTime)) { model.send(.standbyTime($0)) }
                        }
                    }
                    section("Calibration (read-only)") {
                        ReadValue(label: "Voltage factor", value: fmt(s.calV, 4))
                        ReadValue(label: "Current factor", value: fmt(s.calI, 4))
                        ReadValue(label: "Ext. temperature factor", value: fmt(s.calExt, 4))
                        Text("Not writable here: calibration writes rescale every reading and have been reported to reboot the load. Note these values before a restore.")
                            .font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    section("Actions") {
                        HStack {
                            Button("Zero no-load current") { confirm = .zeroNoLoad }.disabled(!model.can(.zeroNoLoadCurrent))
                            Button("Zero all data") { confirm = .zeroData }.disabled(!model.can(.zeroData))
                        }
                        Button("Restore defaults") { confirm = .restore }.disabled(!model.can(.restoreDefaults))
                        Text("Each asks first. The values above are re-read from the load after every change.")
                            .font(.caption).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .padding(14)
        .confirmationDialog(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            presenting: confirm) { a in
            Button(a == .zeroData ? "Zero data" : a == .restore ? "Restore defaults" : "Zero current", role: .destructive) {
                model.send(a.command)
            }
            Button("Cancel", role: .cancel) {}
        } message: { a in
            Text(a.message)
        }
    }

    @ViewBuilder
    private func linkNote(_ kinds: [CommandKind]) -> some View {
        if model.connected, kinds.contains(where: { !model.linkSupports($0) }) {
            Text("Over Wi-Fi the load does not report or accept these; use USB.").font(.caption).foregroundStyle(Theme.energy)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.headline)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A whole-number setting with a stepper-free field.
struct IntField: View {
    var label: String
    var current: Int?
    var range: ClosedRange<Int>
    var enabled: Bool
    var onSet: (Int) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(Theme.dim)
            TextField(current.map(String.init) ?? "–", text: $text)
                .textFieldStyle(.roundedBorder).frame(width: 60).multilineTextAlignment(.trailing)
                .onSubmit(apply)
            Text("\(range.lowerBound)–\(range.upperBound)").font(.caption).foregroundStyle(Theme.dim)
            Button("Set", action: apply).disabled(text.isEmpty)
        }
        .disabled(!enabled)
    }

    private func apply() {
        guard let v = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(v) else { return }
        onSet(v)
        text = ""
    }
}

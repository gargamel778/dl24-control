import DL24Core
import SwiftUI

struct TestView: View {
    @Environment(LoadModel.self) private var model
    @State private var pending: LoadMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TopBar(title: model.settings.mode?.title ?? model.settings.modeText ?? "Live view")
            Readouts()
            ControlRow(pending: $pending)
            if let n = model.notice { NoticeBanner(notice: n) }
            ChartsPanel()
        }
        .padding(14)
        .modifier(ModeSwitcher(pending: $pending))
    }
}

struct Readouts: View {
    @Environment(LoadModel.self) private var model

    var body: some View {
        let r = model.readings
        HStack(spacing: 10) {
            Panel(tint: Theme.volt) {
                VStack(alignment: .leading, spacing: 2) {
                    big("Volt", fmt(r.voltage, 3, width: 7), "V", Theme.volt)
                    big("Curr", fmt(r.current, 4, width: 7), "A", Theme.curr)
                }
            }
            Panel(tint: Theme.power) {
                VStack(alignment: .leading, spacing: 2) {
                    big("Power", fmt(r.power, 2, width: 7), "W", Theme.power)
                    big("Res", r.resistance.map { $0 > 9999 ? "  ----" : fmt($0, 2, width: 7) } ?? "  ----", "Ω", Theme.res)
                }
            }
            Panel(tint: Theme.energy) {
                VStack(alignment: .leading, spacing: 2) {
                    big("Ele", fmt(r.energyWh, 3, width: 8), "Wh", Theme.energy)
                    big("Cap", fmt(r.capacityMAh, 1, width: 8), "mAh", Theme.capacity)
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Other").font(.caption).foregroundStyle(Theme.dim)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                        GridRow {
                            small("CPU", fmt(r.cpuC, 1), "°C")
                            small("MOS", fmt(r.mosC, 1), "°C")
                        }
                        GridRow {
                            small("NTC", r.extC.map { fmt($0, 1) } ?? "--.-", "°C")
                            small("Fan", r.fanRPM.map { String(format: "%04d", $0) } ?? "----", "RPM")
                        }
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        small("On for", model.elapsedText, "")
                    }
                }
                .frame(minWidth: 210, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func big(_ label: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
            Text(value).font(Theme.digits(34)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(unit).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
        }
    }

    private func small(_ label: String, _ value: String, _ unit: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.dim)
            Text(value).font(.system(size: 13, design: .monospaced))
            Text(unit).foregroundStyle(Theme.dim)
        }
        .font(.system(size: 12))
    }
}

struct ControlRow: View {
    @Environment(LoadModel.self) private var model
    @Binding var pending: LoadMode?

    var body: some View {
        let s = model.settings
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Picker("Mode", selection: Binding(
                        get: { s.mode ?? .cc },
                        set: { m in _ = model.requestMode(m, pending: &pending) }
                    )) {
                        ForEach(LoadMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .disabled(!model.can(.mode))
                    .help("Each mode keeps its own set value on the load. CV: the load asks for Go on on its own screen each time it is switched on.")

                    ValueField(label: "Set", unit: s.mode?.unit ?? "", current: s.setpoint,
                               decimals: s.mode == .cr ? 2 : 3, enabled: model.can(.setpoint),
                               range: 0...9999) { model.send(.setpoint($0)) }
                    Spacer()
                    LoadButton()
                }
                HStack(spacing: 18) {
                    ValueField(label: "Cut-off", unit: "V", current: s.cutoffV, decimals: 2,
                               enabled: model.can(.cutoffV), width: 70, range: 0...200) { model.send(.cutoffV($0)) }
                    TimerField()
                    ReadValue(label: "Full U", value: fmt(s.chargeFullV, 1), unit: "V")
                    ReadValue(label: "Full I", value: fmt(s.chargeFullA, 2), unit: "A")
                    ReadValue(label: "OPP", value: fmt(s.oppW, 0), unit: "W")
                    ReadValue(label: "OCP", value: fmt(s.ocpA, 1), unit: "A")
                }
                .font(.system(size: 12))
            }
        }
    }
}

/// Discharge time limit, hours and minutes (USB only). 0:00 = no limit.
struct TimerField: View {
    @Environment(LoadModel.self) private var model
    @State private var h = ""
    @State private var m = ""

    var body: some View {
        let s = model.settings
        HStack(spacing: 4) {
            Text("Time").foregroundStyle(Theme.dim)
            TextField(s.timerH.map { String(format: "%02d", $0) } ?? "--", text: $h)
                .frame(width: 34).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
            Text(":")
            TextField(s.timerM.map { String(format: "%02d", $0) } ?? "--", text: $m)
                .frame(width: 34).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
            Button("Set") {
                let hh = Int(h) ?? s.timerH ?? 0, mm = Int(m) ?? s.timerM ?? 0
                model.send(.timer(hours: max(0, min(99, hh)), minutes: max(0, min(59, mm))))
                h = ""
                m = ""
            }
            .disabled(h.isEmpty && m.isEmpty)
            .fixedSize()
        }
        .fixedSize()
        .disabled(!model.can(.timer))
        .help(model.linkSupports(.timer) ? "Discharge time limit, hours : minutes. 00:00 = no limit."
                                         : "The time limit is not reachable over Wi-Fi.")
    }
}

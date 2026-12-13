import AppKit
import Charts
import DL24Core
import SwiftUI
import UniformTypeIdentifiers

enum ChartWindow: Double, CaseIterable, Identifiable {
    case m1 = 60, m5 = 300, m15 = 900, h1 = 3600, all = 0
    var id: Double { rawValue }
    var label: String {
        switch self {
        case .m1: "1 min"
        case .m5: "5 min"
        case .m15: "15 min"
        case .h1: "1 h"
        case .all: "All"
        }
    }
}

struct ChartsPanel: View {
    @Environment(LoadModel.self) private var model
    @State private var window: ChartWindow = .m5
    @State private var showTemps = false
    @State private var showEnergy = false

    var body: some View {
        @Bindable var model = model
        Panel {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text("Real-time chart").font(.headline)
                    Picker("", selection: $window) {
                        ForEach(ChartWindow.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(width: 300).labelsHidden()
                    Toggle("Temperatures", isOn: $showTemps).toggleStyle(.button)
                    Toggle("Energy / capacity", isOn: $showEnergy).toggleStyle(.button)
                    Spacer()
                    Toggle("Record", isOn: $model.recording).toggleStyle(.switch).controlSize(.small)
                    Text("\(model.samples.count) rows").font(.caption).foregroundStyle(Theme.dim)
                    Menu {
                        Button("Export data (.csv)…") { Exporter.csv(model.samples) }
                        Button("Export image (.png)…") {
                            Exporter.png(ChartStack(samples: model.samples, window: window, showTemps: showTemps,
                                                    showEnergy: showEnergy, title: model.deviceName))
                        }
                        Divider()
                        Button("Clear recording", role: .destructive) { model.clearRecording() }
                    } label: {
                        Label("Data", systemImage: "square.and.arrow.up")
                    }
                    .frame(width: 90)
                }
                ChartStack(samples: model.samples, window: window, showTemps: showTemps, showEnergy: showEnergy,
                           title: nil)
            }
        }
    }
}

private struct Point: Identifiable {
    let id: Int
    let t: Double
    let v: Double
    let series: String
}

/// Stacked charts on one time axis: voltage, current, power, and optional temperatures and energy.
struct ChartStack: View {
    var samples: [Sample]
    var window: ChartWindow
    var showTemps: Bool
    var showEnergy: Bool
    var title: String?

    private var slice: ArraySlice<Sample> {
        guard window != .all, let last = samples.last else { return samples[...] }
        let from = last.t - window.rawValue
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].t < from { lo = mid + 1 } else { hi = mid }
        }
        return samples[lo...]
    }

    private var domain: ClosedRange<Double> {
        let s = slice
        guard let last = s.last else { return 0...60 }
        if window == .all { return (s.first?.t ?? 0)...max(last.t, (s.first?.t ?? 0) + 1) }
        return max(0, last.t - window.rawValue)...max(last.t, window.rawValue)
    }

    private func points(_ series: String, _ f: @escaping (Readings) -> Double?) -> [Point] {
        decimate(slice, maxPoints: 700, value: f).enumerated().map { Point(id: $0.offset, t: $0.element.0, v: $0.element.1, series: series) }
    }

    var body: some View {
        VStack(spacing: 4) {
            if let title { Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading) }
            series("Voltage", "V", Theme.volt, points("V") { $0.voltage })
            series("Current", "A", Theme.curr, points("A") { $0.current })
            series("Power", "W", Theme.power, points("W") { $0.power })
            if showTemps {
                multi("Temperature", "°C",
                      points("MOS") { $0.mosC } + points("CPU") { $0.cpuC } + points("NTC") { $0.extC },
                      ["MOS": Theme.temp, "CPU": Theme.res, "NTC": Theme.capacity])
            }
            if showEnergy {
                multi("Energy", "Wh / Ah",
                      points("Wh") { $0.energyWh } + points("Ah") { $0.capacityMAh / 1000 },
                      ["Wh": Theme.energy, "Ah": Theme.capacity])
            }
        }
    }

    private func axis(_ t: Double) -> String {
        let s = Int(t.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func series(_ name: String, _ unit: String, _ color: Color, _ pts: [Point]) -> some View {
        Chart(pts) { p in
            LineMark(x: .value("Time", p.t), y: .value(name, p.v))
                .interpolationMethod(.linear)
                .lineStyle(StrokeStyle(lineWidth: 1.4))
        }
        .foregroundStyle(color)
        .chartXScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 8)) { v in
                AxisGridLine().foregroundStyle(Theme.panelLine.opacity(0.5))
                AxisValueLabel { if let t = v.as(Double.self) { Text(axis(t)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Theme.panelLine.opacity(0.5))
                AxisValueLabel()
            }
        }
        .chartYAxisLabel("\(name) (\(unit))", position: .leading)
        .frame(minHeight: 90)
    }

    private func multi(_ name: String, _ unit: String, _ pts: [Point], _ colors: [String: Color]) -> some View {
        Chart(pts) { p in
            LineMark(x: .value("Time", p.t), y: .value(name, p.v), series: .value("Series", p.series))
                .foregroundStyle(by: .value("Series", p.series))
                .lineStyle(StrokeStyle(lineWidth: 1.4))
        }
        .chartForegroundStyleScale(domain: Array(colors.keys).sorted(), range: Array(colors.keys).sorted().map { colors[$0]! })
        .chartXScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 8)) { v in
                AxisGridLine().foregroundStyle(Theme.panelLine.opacity(0.5))
                AxisValueLabel { if let t = v.as(Double.self) { Text(axis(t)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Theme.panelLine.opacity(0.5))
                AxisValueLabel()
            }
        }
        .chartYAxisLabel("\(name) (\(unit))", position: .leading)
        .chartLegend(position: .topTrailing)
        .frame(minHeight: 90)
    }
}

/// Save panels open without blocking; the file is written when the user answers.
@MainActor
enum Exporter {
    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.string(from: Date())
    }

    static func csv(_ samples: [Sample]) {
        let text = CSVExport.text(samples)
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = "dl24_\(stamp()).csv"
        p.begin { r in
            guard r == .OK, let url = p.url else { return }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func png(_ view: ChartStack) {
        let content = view
            .padding(16)
            .frame(width: 1400, height: 820)
            .background(Theme.rgb(0x0B1B38))
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
        let r = ImageRenderer(content: content)
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .png, properties: [:])
        else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.png]
        p.nameFieldStringValue = "dl24_\(stamp()).png"
        p.begin { resp in
            guard resp == .OK, let url = p.url else { return }
            try? data.write(to: url)
        }
    }
}

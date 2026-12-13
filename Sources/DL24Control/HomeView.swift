import DL24Core
import SwiftUI

struct HomeView: View {
    @Environment(LoadModel.self) private var model
    @State private var pending: LoadMode?

    private let columns = Array(repeating: GridItem(.fixed(190), spacing: 22), count: 4)
    /// Modes the load has but this app cannot select over USB (no command known).
    private let panelOnly: [(String, String)] = [
        ("BRT", "Internal resistance"), ("PT", "Power tester"), ("CT", "Cable tester"), ("CDC", "Charge / discharge"),
    ]

    var body: some View {
        VStack(spacing: 18) {
            Text("Home").font(.title3.weight(.semibold)).padding(.top, 14)
            LazyVGrid(columns: columns, spacing: 22) {
                Tile(code: nil, symbol: "gearshape.2.fill", caption: "Settings", color: Theme.tile("Settings"),
                     enabled: true) { model.page = .settings }
                Tile(code: nil, symbol: "waveform.path.ecg", caption: "Live view", color: Theme.rgb(0x1E6FB8),
                     enabled: true) { model.page = .test }
                ForEach(LoadMode.allCases) { m in
                    Tile(code: m.label, symbol: nil, caption: m.title, color: Theme.tile(m.label),
                         enabled: model.can(.mode), active: model.settings.mode == m,
                         note: m == .cv ? "press Go on at the load" : nil) {
                        if model.requestMode(m, pending: &pending) { model.page = .test }
                    }
                }
                ForEach(panelOnly, id: \.0) { code, caption in
                    Tile(code: code, symbol: nil, caption: caption, color: Theme.tile(code), enabled: false,
                         note: "on the load's panel")
                }
            }
            .padding(.horizontal, 30)
            Spacer()
            Text(model.connected
                 ? "Picking a mode sends it to the load. Nothing is switched on until you press ON."
                 : "Connect the load by USB, or pick Wi-Fi in the sidebar.")
                .font(.callout).foregroundStyle(Theme.dim).padding(.bottom, 16)
        }
        .modifier(ModeSwitcher(pending: $pending) { model.page = .test })
    }
}

struct Tile: View {
    var code: String?
    var symbol: String?
    var caption: String
    var color: Color
    var enabled: Bool
    var active = false
    var note: String? = nil
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if let code {
                    Text(code).font(.system(size: code.count > 3 ? 34 : 44, weight: .medium, design: .rounded))
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 38))
                }
                Text(caption).font(.system(size: 12))
                if let note { Text(note).font(.system(size: 10)).opacity(0.8) }
            }
            .frame(width: 190, height: 112)
            .foregroundStyle(.white)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(enabled ? 1 : 0.35)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? .white : .clear, lineWidth: 2))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

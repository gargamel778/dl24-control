import DL24Core
import SwiftUI

struct ContentView: View {
    @Environment(LoadModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 232)
                .background(Theme.sidebar)
            ZStack {
                Theme.background.ignoresSafeArea()
                switch model.page {
                case .home: HomeView()
                case .test: TestView()
                case .settings: DeviceSettingsView()
                }
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(Theme.text)
    }
}

struct Sidebar: View {
    @Environment(LoadModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.horizontal.circle.fill").font(.title2).foregroundStyle(Theme.curr)
                Text("DL24 Control").font(.headline)
            }
            .padding(.top, 8)

            if !model.demo {
                Picker("Link", selection: $model.link) {
                    Text("USB").tag(Link.usb)
                    Text("Wi-Fi").tag(Link.wifi)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: model.link) { _, _ in model.connect() }
            }

            Text("Devices").font(.caption).foregroundStyle(Theme.dim)
            DeviceCard()

            HStack {
                Button(model.connected ? "Reconnect" : "Connect") { model.connect() }
                if !model.demo {
                    Button("Disconnect") { model.disconnect() }.disabled(!model.connected)
                }
            }
            .controlSize(.small)

            Spacer()

            if let e = model.lastError {
                Text(e).font(.caption).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            Text(model.status).font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Button {
                openSettings()
            } label: {
                Label("App settings", systemImage: "gearshape")
            }
            .buttonStyle(.link)
            .font(.caption)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 12)
    }
}

struct DeviceCard: View {
    @Environment(LoadModel.self) private var model
    var body: some View {
        let on = model.connected
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.deviceName ?? (model.link == .wifi ? "ESP (Wi-Fi)" : "No load"))
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
            }
            HStack {
                Text(model.link.rawValue)
                Spacer()
                Text(on ? "Online" : "Offline")
            }
            .font(.system(size: 11))
            if on, let m = model.settings.modeText {
                Text("Mode \(m) · \(model.readings.loadOn ? "load ON" : "load off")").font(.system(size: 11))
            }
        }
        .padding(8)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Theme.ok.opacity(0.85) : Theme.off.opacity(0.6)))
    }
}

/// The bar at the top of the test and settings pages.
struct TopBar: View {
    @Environment(LoadModel.self) private var model
    var title: String
    var body: some View {
        HStack {
            Button {
                model.page = .home
            } label: {
                Label("Home", systemImage: "chevron.backward")
            }
            Text(model.deviceName ?? "not connected")
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 10).padding(.vertical, 3)
                .overlay(Capsule().strokeBorder(model.connected ? Theme.ok : Theme.off))
            Spacer()
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            if model.page != .test {
                Button { model.page = .test } label: { Label("Live", systemImage: "waveform.path.ecg") }
            }
            if model.page != .settings {
                Button { model.page = .settings } label: { Label("Settings", systemImage: "gearshape.2") }
            }
        }
    }
}

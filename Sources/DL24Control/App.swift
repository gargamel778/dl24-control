import AppKit
import IOKit
import DL24Core
import SwiftUI

@main
struct DL24ControlApp: App {
    init() {
        // `DL24Control --set-idle`: send SET_IDLE(0) to the load, print the result, exit.
        if CommandLine.arguments.contains("--set-idle") {
            let rc = USBIdle.setIdleZero(vendorID: HIDProtocol.vendorID, productID: HIDProtocol.productID)
            print(String(format: "SET_IDLE rc 0x%08x", rc))
            exit(rc == kIOReturnSuccess ? 0 : 1)
        }
        // `DL24Control --selftest`: exercise every USB control against the load and restore it
        // (SelfTest.swift; only with nothing connected to the input).
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest().run())
        }
        // `DL24Control --selftest-wifi`: the Wi-Fi controls, cross-checked over USB (SelfTest.swift).
        if CommandLine.arguments.contains("--selftest-wifi") {
            exit(WiFiSelfTest().run())
        }
    }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = LoadModel(demo: ProcessInfo.processInfo.environment["DL24_DEMO"] == "1")

    var body: some Scene {
        Window("DL24 Control", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1180, minHeight: 780)
                .onAppear {
                    delegate.model = model
                    Capture.prepare(model)
                    model.connect()
                    Capture.scheduleIfAsked(model)
                }
        }
        .defaultSize(width: 1360, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
        Settings {
            AppSettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: LoadModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.loadOffForQuit() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                model.shutdown()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        model.shutdown()
        return .terminateNow
    }
}

struct AppSettingsView: View {
    @Environment(LoadModel.self) private var model
    @AppStorage(Pref.host) private var host = "atorch-dl24-12f.local"
    @AppStorage(Pref.user) private var user = "admin"
    @AppStorage(Pref.pollMs) private var pollMs = 200
    @AppStorage(Pref.offOnQuit) private var offOnQuit = true
    @State private var password = ""
    @State private var saved = false

    var body: some View {
        Form {
            Section("USB") {
                Stepper(value: $pollMs, in: 100...1000, step: 50) {
                    Text("Poll every \(pollMs) ms")
                }
                Text("Each poll asks the load for its readings; every fifth asks for its settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Wi-Fi (ESPHome web server)") {
                TextField("Host", text: $host)
                TextField("User", text: $user)
                SecureField("Password", text: $password)
                    .onSubmit(savePassword)
                HStack {
                    Button("Save password", action: savePassword).disabled(password.isEmpty)
                    if saved { Text("Saved in the keychain").font(.caption).foregroundStyle(.secondary) }
                }
                Text("The password is the ESPHome web_password. It is kept in the login keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Safety") {
                Toggle("Switch the load off when the app quits", isOn: $offOnQuit)
            }
            Section {
                Button("Reconnect now") { model.connect() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
    }

    private func savePassword() {
        Keychain.setPassword(password, account: user)
        password = ""
        saved = true
    }
}

/// Captures: DL24_CAPTURE=out.png [DL24_DEMO=1] [DL24_PAGE=home|test|settings] [DL24_WINDOW=1360x880]
/// [DL24_CAPTURE_AFTER=seconds, default 3] [DL24_DEMO_STATE=cv-start].
/// Saves the window as a PNG after that delay, then exits at once: on a live link it has only
/// polled (reads) by then, and exiting this way sends nothing more.
@MainActor
enum Capture {
    static var env: [String: String] { ProcessInfo.processInfo.environment }

    static func prepare(_ model: LoadModel) {
        switch env["DL24_PAGE"] {
        case "home": model.page = .home
        case "settings": model.page = .settings
        case "test": model.page = .test
        default: break
        }
    }

    static func scheduleIfAsked(_ model: LoadModel) {
        guard let path = env["DL24_CAPTURE"] else { return }
        if let w = env["DL24_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), w.count == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.windows.first(where: { $0.isVisible })?.setContentSize(NSSize(width: w[0], height: w[1]))
            }
        }
        let after = min(60, max(1, Double(env["DL24_CAPTURE_AFTER"] ?? "") ?? 3))
        DispatchQueue.main.asyncAfter(deadline: .now() + after) {
            guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { exit(3) }
            do {
                try data.write(to: URL(fileURLWithPath: path))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("capture: \(error)\n".utf8))
                exit(4)
            }
        }
    }
}

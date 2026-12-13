import DL24Core
import Foundation
import Observation

enum Link: String, CaseIterable, Identifiable {
    case usb = "USB"
    case wifi = "Wi-Fi"
    case demo = "Demo"
    var id: String { rawValue }
}

enum Page: Equatable {
    case home, test, settings
}

/// Preference keys (UserDefaults); the Wi-Fi password is in the keychain.
enum Pref {
    static let link = "link"
    static let host = "wifiHost"
    static let user = "wifiUser"
    static let pollMs = "pollMs"
    static let offOnQuit = "loadOffOnQuit"
    static let defaults: [String: Any] = [
        link: Link.usb.rawValue, host: "atorch-dl24-12f.local", user: "admin", pollMs: 200, offOnQuit: true,
    ]
}

/// The app's state: one link at a time, the last readings and settings it reported, and the recording.
@MainActor @Observable
final class LoadModel {
    var link: Link
    var page: Page = .home
    var connected = false
    var deviceName: String?
    var status = "Starting"
    var lastError: String?
    var readings = Readings()
    var settings = DeviceSettings()
    var samples: [Sample] = []
    var recording = true
    var recordStart = Date()
    var loadOnSince: Date?
    /// A message above the live view: the CV confirmation, or how a CV start ended.
    var notice: Notice?
    let demo: Bool

    struct Notice: Equatable {
        enum Style { case action, warning }
        var style: Style
        var text: String
    }

    @ObservationIgnored private var cvWatcher = CVStartWatcher()

    @ObservationIgnored private var transport: Transport?
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var lastSampleAt = Date.distantPast
    static let maxSamples = 400_000

    init(demo: Bool) {
        self.demo = demo
        UserDefaults.standard.register(defaults: Pref.defaults)
        link = demo ? .demo : Link(rawValue: UserDefaults.standard.string(forKey: Pref.link) ?? "") ?? .usb
        if demo { page = .test }
    }

    var mode: LoadMode? { settings.mode }

    func can(_ kind: CommandKind) -> Bool { connected && (transport?.supports(kind) ?? false) }
    func linkSupports(_ kind: CommandKind) -> Bool { transport?.supports(kind) ?? false }

    func connect() {
        transport?.stop()
        connected = false
        deviceName = nil
        readings = Readings()
        settings = DeviceSettings()
        loadOnSince = nil
        notice = nil
        cvWatcher.stop()
        let d = UserDefaults.standard
        let t: Transport
        switch link {
        case .usb:
            t = HIDTransport(interval: Double(max(100, d.integer(forKey: Pref.pollMs))) / 1000)
        case .wifi:
            let user = d.string(forKey: Pref.user) ?? "admin"
            t = WiFiTransport(host: d.string(forKey: Pref.host) ?? "", user: user,
                              password: Keychain.password(account: user))
        case .demo:
            let dt = DemoTransport(loadOn: true)
            samples = dt.history(seconds: 240, start: Date().addingTimeInterval(-240))
            nextID = samples.count
            recordStart = samples.first?.time ?? Date()
            loadOnSince = Date().addingTimeInterval(-200)
            // DL24_DEMO_STATE=cv-start: CV 10 V, then the ON button pressed, as at the bench.
            if ProcessInfo.processInfo.environment["DL24_DEMO_STATE"] == "cv-start" {
                dt.prepareCVStart()
                loadOnSince = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.switchLoad(true) }
            }
            t = dt
        }
        t.onEvent = { [weak self] e in self?.handle(e) }
        transport = t
        if !demo { d.set(link.rawValue, forKey: Pref.link) }
        t.start()
    }

    func disconnect() {
        transport?.stop()
        transport = nil
        connected = false
        status = "\(link.rawValue): disconnected"
    }

    private func handle(_ e: TransportEvent) {
        switch e {
        case .status(let c, let name, let message):
            connected = c
            if let name { deviceName = name }
            if !c { deviceName = nil }
            status = message
        case .readings(let r):
            if r.loadOn && loadOnSince == nil { loadOnSince = Date() }
            if !r.loadOn { loadOnSince = nil }
            readings = r
            record(r)
            switch cvWatcher.update(r, at: Date()) {
            case .running?, .timedOut?: notice = nil
            case .cancelled?:
                notice = Notice(style: .warning, text: "The load cancelled CV: Go on was not pressed on its screen in time. Switch on again and press Go on at the load within about 6 s.")
            case nil: break
            }
        case .settings(let s):
            settings = s
        case .error(let m):
            lastError = m
        }
    }

    private func record(_ r: Readings) {
        guard recording else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSampleAt) >= 0.3 else { return }
        lastSampleAt = now
        if samples.isEmpty { recordStart = now }
        samples.append(Sample(id: nextID, time: now, t: now.timeIntervalSince(recordStart), r: r))
        nextID += 1
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
    }

    func clearRecording() {
        samples.removeAll()
        recordStart = Date()
    }

    func send(_ c: LoadCommand) {
        guard connected, let t = transport, t.supports(c.kind) else { return }
        lastError = nil
        t.send(c)
    }

    func selectMode(_ m: LoadMode) {
        send(.mode(m))
        settings.mode = m
    }

    /// The ON/OFF button. In CV the load first asks on its own screen (BW150 1.1.0): say so.
    func switchLoad(_ on: Bool) {
        guard can(.load) else { return }
        send(.load(on))
        if on, settings.mode == .cv {
            cvWatcher.start(at: Date())
            notice = Notice(style: .action, text: "CV needs a confirmation at the load: press Go on on its screen within about 6 s. Otherwise it cancels and switches off.")
        } else {
            cvWatcher.stop()
            notice = nil
        }
    }

    /// For quitting: switch the load off if the preference says so. Returns whether it sent a command.
    func loadOffForQuit() -> Bool {
        guard UserDefaults.standard.bool(forKey: Pref.offOnQuit), readings.loadOn, connected, link != .demo else {
            return false
        }
        transport?.send(.load(false))
        return true
    }

    func shutdown() {
        transport?.stop()
        transport = nil
    }

    var elapsedText: String {
        guard let since = loadOnSince else { return "00:00:00" }
        let s = Int(Date().timeIntervalSince(since))
        return String(format: "%02d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
    }
}

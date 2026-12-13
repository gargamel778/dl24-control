import DL24Core
import Foundation

/// `DL24Control --selftest`: drives the USB link with the commands the app's controls send and
/// checks each against the load's read-back, then puts every setting back.
/// Run it only with nothing connected to the load's input: it refuses unless the input reads
/// under 0.05 V and 5 mA with the load off. The load-on step watches the current and switches off
/// at once above 50 mA. Not run: zero no-load current (not reversible) and restore defaults.
@MainActor
final class SelfTest {
    private let link = HIDTransport(interval: 0.15)
    private var settings: DeviceSettings?
    private var readings: Readings?
    private var connected = false
    private var settingsAt = Date.distantPast
    private var readingsAt = Date.distantPast
    private var failures = 0
    private var loadOnTest = false
    private var tripped = false

    private func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        print("\(f.string(from: Date())) \(s)")
        fflush(stdout)
    }

    private func handle(_ e: TransportEvent) {
        switch e {
        case .status(let c, _, let m):
            connected = c
            log("status: \(m)")
        case .settings(let s):
            settings = s
            settingsAt = Date()
        case .readings(let r):
            readings = r
            readingsAt = Date()
            if loadOnTest, r.loadOn, r.current > 0.05 || r.voltage > 0.5 {
                tripped = true
                link.send(.load(false))
                log(String(format: "SAFETY: %.3f V %.4f A with the load on: switched off", r.voltage, r.current))
            }
        case .error(let m):
            log("error: \(m)")
        }
    }

    private func wait(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        return done()
    }

    /// Send, then wait for a settings frame read after the send that passes `ok`.
    @discardableResult
    private func check(_ name: String, _ c: LoadCommand, _ ok: @escaping (DeviceSettings) -> Bool,
                       show: @escaping (DeviceSettings) -> String) -> Bool
    {
        let sent = Date()
        link.send(c)
        let pass = wait(3) { [self] in
            guard let s = settings, settingsAt > sent.addingTimeInterval(0.2) else { return false }
            return ok(s)
        }
        if !pass { failures += 1 }
        log("\(pass ? "PASS" : "FAIL") \(name): read back \(settings.map(show) ?? "nothing")")
        return pass
    }

    private static func near(_ a: Double?, _ b: Double, _ tol: Double = 0.005) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tol
    }

    private func numberRoundTrip(_ name: String, _ current: Double?, _ delta: Double,
                                 _ make: (Double) -> LoadCommand, _ get: @escaping (DeviceSettings) -> Double?)
    {
        guard let orig = current else {
            failures += 1
            log("FAIL \(name): no value read")
            return
        }
        let test = orig + delta
        check("\(name) \(orig) -> \(test)", make(test), { Self.near(get($0), test) }, show: { "\(get($0) ?? .nan)" })
        check("\(name) back to \(orig)", make(orig), { Self.near(get($0), orig) }, show: { "\(get($0) ?? .nan)" })
    }

    private func intRoundTrip(_ name: String, _ current: Int?, _ test: Int,
                              _ make: (Int) -> LoadCommand, _ get: @escaping (DeviceSettings) -> Int?)
    {
        guard let orig = current else {
            failures += 1
            log("FAIL \(name): no value read")
            return
        }
        check("\(name) \(orig) -> \(test)", make(test), { get($0) == test }, show: { "\(get($0).map(String.init) ?? "-")" })
        check("\(name) back to \(orig)", make(orig), { get($0) == orig }, show: { "\(get($0).map(String.init) ?? "-")" })
    }

    private func describe(_ s: DeviceSettings) -> String {
        String(format: "mode %@ set %.3f cutoff %.2f OCP %.2f OPP %.1f OText %.0f OTmos %.0f timer %d:%02d bright %d/%d standby %d s",
               s.modeText ?? "?", s.setpoint ?? .nan, s.cutoffV ?? .nan, s.ocpA ?? .nan, s.oppW ?? .nan,
               s.otExtC ?? .nan, s.otMosC ?? .nan, s.timerH ?? -1, s.timerM ?? -1,
               s.displayBrightness ?? -1, s.standbyBrightness ?? -1, s.standbyTimeS ?? -1)
    }

    func run() -> Int32 {
        link.onEvent = { [weak self] e in self?.handle(e) }
        link.start()
        defer { link.stop() }
        guard wait(8, { [self] in connected && settings != nil && readings != nil }),
              let orig = settings, let r0 = readings
        else {
            log("ABORT: no answer from the load on USB")
            return 2
        }
        log("before: \(describe(orig))")
        log(String(format: "input: %.3f V %.4f A, load %@", r0.voltage, r0.current, r0.loadOn ? "ON" : "off"))
        guard r0.voltage < 0.05, r0.current < 0.005, !r0.loadOn else {
            log("ABORT: the input is not empty or the load is on; nothing was sent")
            return 3
        }

        // Each mode, with its own set value as read back; then back to the original mode.
        var modeSetpoints: [LoadMode: Double] = [:]
        for m in LoadMode.allCases {
            check("mode \(m.label)", .mode(m), { $0.mode == m }, show: { "mode \($0.modeText ?? "?") set \($0.setpoint ?? .nan)" })
            if let v = settings?.setpoint { modeSetpoints[m] = v }
        }
        let origMode = orig.mode ?? .cc
        check("mode back to \(origMode.label)", .mode(origMode), { $0.mode == origMode }, show: { "mode \($0.modeText ?? "?")" })
        log("set values per mode: " + LoadMode.allCases.map { "\($0.label) \(modeSetpoints[$0].map { String($0) } ?? "?")" }.joined(separator: ", "))

        let s = settings ?? orig
        numberRoundTrip("set value (\(origMode.label))", s.setpoint, origMode == .cc ? -0.5 : 1, { .setpoint($0) }, { $0.setpoint })
        numberRoundTrip("cut-off V", s.cutoffV, 0.1, { .cutoffV($0) }, { $0.cutoffV })
        numberRoundTrip("OCP A", s.ocpA, -1, { .ocp($0) }, { $0.ocpA })
        numberRoundTrip("OPP W", s.oppW, -1, { .opp($0) }, { $0.oppW })
        numberRoundTrip("over-temp ext C", s.otExtC, -1, { .otExt($0) }, { $0.otExtC })
        numberRoundTrip("over-temp MOSFET C", s.otMosC, -1, { .otMos($0) }, { $0.otMosC })

        if let h = s.timerH, let m = s.timerM {
            check("time limit \(h):\(m) -> 1:30", .timer(hours: 1, minutes: 30), { $0.timerH == 1 && $0.timerM == 30 },
                  show: { "\($0.timerH ?? -1):\($0.timerM ?? -1)" })
            check("time limit back to \(h):\(m)", .timer(hours: h, minutes: m), { $0.timerH == h && $0.timerM == m },
                  show: { "\($0.timerH ?? -1):\($0.timerM ?? -1)" })
        }
        intRoundTrip("display brightness", s.displayBrightness, (s.displayBrightness ?? 9) > 5 ? 5 : 8,
                     { .displayBrightness($0) }, { $0.displayBrightness })
        intRoundTrip("standby brightness", s.standbyBrightness, (s.standbyBrightness ?? 3) > 5 ? 2 : 6,
                     { .standbyBrightness($0) }, { $0.standbyBrightness })
        intRoundTrip("standby time s", s.standbyTimeS, (s.standbyTimeS ?? 60) == 30 ? 90 : 30,
                     { .standbyTime($0) }, { $0.standbyTimeS })

        // Zero data: the Wh and mAh counters go to 0. BW150 1.1.0 keeps 0.5 mAh after a reset (its
        // own Tuya reset leaves it too, 2026-12-13), so with nothing having flowed there is nothing to see.
        let before = readings
        let sentZero = Date()
        link.send(.zeroData)
        let zeroed = wait(3) { [self] in
            guard let r = readings, readingsAt > sentZero.addingTimeInterval(0.2) else { return false }
            return r.capacityMAh <= 0.5 && r.energyWh == 0
        }
        let floor = (before?.capacityMAh ?? 1) <= 0.5 && (before?.energyWh ?? 1) == 0
        let counters = readings.map { "\($0.capacityMAh) mAh \($0.energyWh) Wh" } ?? "-"
        if floor {
            log("NOT VERIFIABLE zero data: the counters were already at their floor (\(counters)); needs a run with current first")
        } else {
            if !zeroed { failures += 1 }
            log("\(zeroed ? "PASS" : "FAIL") zero data: \(counters)")
        }

        // Load on and off, in the original mode with nothing connected.
        loadOnTest = true
        func onOff(_ label: String) -> Bool {
            let sentOn = Date()
            link.send(.load(true))
            let wentOn = wait(2) { [self] in (readings?.loadOn ?? false) && readingsAt > sentOn.addingTimeInterval(0.1) }
            let r = readings
            log(String(format: "load ON (%@): %@, %.3f V %.4f A", label, wentOn ? "on" : "did not stay on",
                       r?.voltage ?? .nan, r?.current ?? .nan))
            _ = wait(1) { false }
            let sentOff = Date()
            link.send(.load(false))
            let wentOff = wait(2) { [self] in !(readings?.loadOn ?? true) && readingsAt > sentOff.addingTimeInterval(0.1) }
            log("\(wentOff ? "PASS" : "FAIL") load OFF (\(label))")
            if !wentOff { failures += 1 }
            return wentOn
        }
        var onOK = onOff("cut-off \(fmt(settings?.cutoffV, 2)) V")
        if !onOK, !tripped, let cut = settings?.cutoffV, cut > 0 {
            log("the load did not stay on with 0 V below the cut-off; trying with the cut-off at 0 V")
            check("cut-off V -> 0", .cutoffV(0), { Self.near($0.cutoffV, 0) }, show: { "\($0.cutoffV ?? .nan)" })
            onOK = onOff("cut-off 0 V")
            check("cut-off V back to \(cut)", .cutoffV(cut), { Self.near($0.cutoffV, cut) }, show: { "\($0.cutoffV ?? .nan)" })
        }
        loadOnTest = false
        if !onOK { failures += 1 }
        log("\(onOK ? "PASS" : "FAIL") load ON")

        // Make sure it is off and every setting is as found.
        if readings?.loadOn ?? false {
            link.send(.load(false))
            _ = wait(2) { [self] in !(readings?.loadOn ?? true) }
        }
        let after = Date()
        _ = wait(2) { [self] in settingsAt > after.addingTimeInterval(0.3) }
        guard let fin = settings else { return 1 }
        log("after:  \(describe(fin))")
        let same = fin.mode == orig.mode && Self.near(fin.setpoint, orig.setpoint ?? .nan)
            && Self.near(fin.cutoffV, orig.cutoffV ?? .nan) && Self.near(fin.ocpA, orig.ocpA ?? .nan)
            && Self.near(fin.oppW, orig.oppW ?? .nan) && Self.near(fin.otExtC, orig.otExtC ?? .nan)
            && Self.near(fin.otMosC, orig.otMosC ?? .nan) && fin.timerH == orig.timerH && fin.timerM == orig.timerM
            && fin.displayBrightness == orig.displayBrightness && fin.standbyBrightness == orig.standbyBrightness
            && fin.standbyTimeS == orig.standbyTimeS && Self.near(fin.calV, orig.calV ?? .nan)
            && Self.near(fin.calI, orig.calI ?? .nan, 1e-6)
        if !same { failures += 1 }
        log("\(same ? "PASS" : "FAIL") every setting as found; load \(readings?.loadOn ?? false ? "ON" : "off")")
        log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}

/// `DL24Control --selftest-wifi`: the Wi-Fi controls, each sent to the ESP over the network and
/// checked twice: in the ESP's own state and in the load's USB settings read-back (when the USB
/// link answers). Puts everything back. Same input check as the USB test; while the load is on,
/// it switches it off over USB and Wi-Fi at once above 50 mA.
@MainActor
final class WiFiSelfTest {
    private let wifi: WiFiTransport
    private let usb = HIDTransport(interval: 0.15)
    private var w = DeviceSettings()
    private var wr: Readings?
    private var u: DeviceSettings?
    private var ur: Readings?
    private var wifiUp = false
    private var usbUp = false
    private var wAt = Date.distantPast
    private var uAt = Date.distantPast
    private var failures = 0
    private var watchOn = false

    init() {
        let d = UserDefaults.standard
        d.register(defaults: Pref.defaults)
        let user = d.string(forKey: Pref.user) ?? "admin"
        wifi = WiFiTransport(host: d.string(forKey: Pref.host) ?? "", user: user, password: Keychain.password(account: user))
    }

    private func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        print("\(f.string(from: Date())) \(s)")
        fflush(stdout)
    }

    private func wait(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        return done()
    }

    private func guardCurrent(_ r: Readings, _ via: String) {
        guard watchOn, r.loadOn, r.current > 0.05 || r.voltage > 0.5 else { return }
        usb.send(.load(false))
        wifi.send(.load(false))
        log(String(format: "SAFETY (%@): %.3f V %.4f A with the load on: switched off", via, r.voltage, r.current))
    }

    private static func near(_ a: Double?, _ b: Double, _ tol: Double = 0.006) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tol
    }

    /// Send over Wi-Fi; pass when the ESP's state and (if USB answers) the USB read-back agree.
    @discardableResult
    private func check(_ name: String, _ c: LoadCommand, wifiOK: ((DeviceSettings) -> Bool)?,
                       usbOK: ((DeviceSettings) -> Bool)?, show: @escaping (DeviceSettings) -> String) -> Bool
    {
        let sent = Date()
        wifi.send(c)
        let okW = wifiOK == nil || wait(6) { [self] in wifiOK!(w) && wAt > sent }
        let okU = usbOK == nil || !usbUp || wait(4) { [self] in
            guard let u, uAt > sent.addingTimeInterval(0.3) else { return false }
            return usbOK!(u)
        }
        let pass = okW && okU
        if !pass { failures += 1 }
        let viaU = usbUp ? (u.map(show) ?? "-") : "no USB"
        log("\(pass ? "PASS" : "FAIL") \(name): Wi-Fi \(wifiOK == nil ? "(write-only)" : show(w)) | USB \(viaU)")
        return pass
    }

    func run() -> Int32 {
        wifi.onEvent = { [weak self] e in
            guard let self else { return }
            switch e {
            case .status(let c, _, let m): self.wifiUp = c; self.log("wifi: \(m)")
            case .settings(let s): self.w = s; self.wAt = Date()
            case .readings(let r): self.wr = r; self.guardCurrent(r, "Wi-Fi")
            case .error(let m): self.log("wifi error: \(m)")
            }
        }
        usb.onEvent = { [weak self] e in
            guard let self else { return }
            switch e {
            case .status(let c, _, let m): self.usbUp = c; self.log("usb: \(m)")
            case .settings(let s): self.u = s; self.uAt = Date()
            case .readings(let r): self.ur = r; self.guardCurrent(r, "USB")
            case .error(let m): self.log("usb error: \(m)")
            }
        }
        wifi.start()
        usb.start()
        defer {
            wifi.stop()
            usb.stop()
        }
        guard wait(15, { [self] in wifiUp && w.mode != nil && w.setpoint != nil && w.cutoffV != nil && wr != nil }) else {
            log("ABORT: the Wi-Fi link did not come up with the load's states")
            return 2
        }
        _ = wait(4) { [self] in u != nil && ur != nil }
        let w0 = w
        let u0 = u
        log("Wi-Fi before: mode \(w0.modeText ?? "?") set \(w0.setpoint ?? .nan) cutoff \(w0.cutoffV ?? .nan) full V \(w0.chargeFullV ?? .nan) OT \(w0.otExtC ?? .nan)/\(w0.otMosC ?? .nan)")
        log(usbUp ? "USB answers: cross-checking every change" : "USB does not answer: Wi-Fi state only")
        let inputs = [wr, ur].compactMap { $0 }
        guard inputs.allSatisfy({ $0.voltage < 0.05 && $0.current < 0.005 && !$0.loadOn }) else {
            log("ABORT: the input is not empty or the load is on; nothing was sent")
            return 3
        }

        // Only modes that change something: the ESP reports a state only when it changes.
        let mode0 = w0.mode ?? .cc
        for m in LoadMode.allCases where m != mode0 {
            check("mode \(m.label)", .mode(m), wifiOK: { $0.mode == m }, usbOK: { $0.mode == m },
                  show: { "mode \($0.modeText ?? "?")" })
        }
        check("mode back to \(mode0.label)", .mode(mode0), wifiOK: { $0.mode == mode0 }, usbOK: { $0.mode == mode0 },
              show: { "mode \($0.modeText ?? "?")" })

        func round(_ name: String, _ orig: Double?, _ delta: Double, _ make: (Double) -> LoadCommand,
                   _ get: @escaping (DeviceSettings) -> Double?)
        {
            guard let o = orig else { failures += 1; log("FAIL \(name): no value"); return }
            let t = o + delta
            check("\(name) \(o) -> \(t)", make(t), wifiOK: { Self.near(get($0), t) }, usbOK: { Self.near(get($0), t) },
                  show: { "\(get($0) ?? .nan)" })
            check("\(name) back to \(o)", make(o), wifiOK: { Self.near(get($0), o) }, usbOK: { Self.near(get($0), o) },
                  show: { "\(get($0) ?? .nan)" })
        }
        round("set value (\(mode0.label))", w0.setpoint, mode0 == .cc ? -0.5 : 1, { .setpoint($0) }, { $0.setpoint })
        round("cut-off V", w0.cutoffV, 0.1, { .cutoffV($0) }, { $0.cutoffV })
        round("charge full V", w0.chargeFullV, -1, { .chargeFullV($0) }, { $0.chargeFullV })
        round("over-temp ext C", w0.otExtC, -1, { .otExt($0) }, { $0.otExtC })
        round("over-temp MOSFET C", w0.otMosC, -1, { .otMos($0) }, { $0.otMosC })

        // Screen brightness: the ESP cannot read it back; USB can.
        if let b0 = u0?.displayBrightness, b0 >= 1 {
            let t = b0 > 5 ? 5 : 8
            check("screen brightness \(b0) -> \(t)", .displayBrightness(t), wifiOK: nil,
                  usbOK: { $0.displayBrightness == t }, show: { "\($0.displayBrightness ?? -1)" })
            check("screen brightness back to \(b0)", .displayBrightness(b0), wifiOK: nil,
                  usbOK: { $0.displayBrightness == b0 }, show: { "\($0.displayBrightness ?? -1)" })
        } else {
            log("SKIP screen brightness: no USB read-back to compare")
        }

        // Load on, then off, over Wi-Fi.
        watchOn = true
        let sentOn = Date()
        wifi.send(.load(true))
        let on = wait(5) { [self] in (wr?.loadOn ?? false) && (!usbUp || (ur?.loadOn ?? false)) }
        log(String(format: "load ON over Wi-Fi: %@ (Wi-Fi %@, USB %@) %.3f V %.4f A after %.1f s", on ? "on" : "not seen",
                   (wr?.loadOn ?? false) ? "on" : "off", usbUp ? ((ur?.loadOn ?? false) ? "on" : "off") : "-",
                   ur?.voltage ?? wr?.voltage ?? .nan, ur?.current ?? wr?.current ?? .nan, Date().timeIntervalSince(sentOn)))
        _ = wait(1) { false }
        wifi.send(.load(false))
        let off = wait(5) { [self] in !(wr?.loadOn ?? true) && (!usbUp || !(ur?.loadOn ?? true)) }
        watchOn = false
        if !on { failures += 1 }
        if !off {
            failures += 1
            usb.send(.load(false))
            _ = wait(2) { false }
        }
        log("\(on ? "PASS" : "FAIL") load ON over Wi-Fi")
        log("\(off ? "PASS" : "FAIL") load OFF over Wi-Fi")

        // Everything as found?
        let after = Date()
        _ = wait(3) { [self] in uAt > after.addingTimeInterval(0.3) && wAt > Date.distantPast }
        var same = w.mode == w0.mode && Self.near(w.setpoint, w0.setpoint ?? .nan) && Self.near(w.cutoffV, w0.cutoffV ?? .nan)
            && Self.near(w.chargeFullV, w0.chargeFullV ?? .nan) && Self.near(w.otExtC, w0.otExtC ?? .nan)
            && Self.near(w.otMosC, w0.otMosC ?? .nan)
        if let u0, let u {
            same = same && u.mode == u0.mode && Self.near(u.setpoint, u0.setpoint ?? .nan) && Self.near(u.cutoffV, u0.cutoffV ?? .nan)
                && Self.near(u.ocpA, u0.ocpA ?? .nan) && Self.near(u.oppW, u0.oppW ?? .nan)
                && Self.near(u.otExtC, u0.otExtC ?? .nan) && Self.near(u.otMosC, u0.otMosC ?? .nan)
                && Self.near(u.chargeFullV, u0.chargeFullV ?? .nan) && u.displayBrightness == u0.displayBrightness
                && u.standbyBrightness == u0.standbyBrightness && u.standbyTimeS == u0.standbyTimeS
        }
        if !same { failures += 1 }
        log("\(same ? "PASS" : "FAIL") every setting as found; load \((ur ?? wr)?.loadOn ?? false ? "ON" : "off")")
        log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}

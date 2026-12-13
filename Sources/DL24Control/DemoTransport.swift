import DL24Core
import Foundation

/// A simulated load in front of a 12 V source with 0.08 Ω behind it. No device is reached.
final class DemoTransport: Transport {
    var onEvent: ((TransportEvent) -> Void)?
    private var timer: Timer?
    private var r = Readings()
    private var s = DeviceSettings()
    private var mos = 28.0
    private var last = Date()
    /// Like BW150 1.1.0: switched on in CV, the load shows its "Go on" dialog, draws nothing, and
    /// cancels after about 6 s. The demo has no Go on to press.
    private var cvDialogUntil: Date?
    private let sourceV = 12.0, sourceR = 0.08

    init(loadOn: Bool = false) {
        s.mode = .cc
        s.modeText = "CC"
        s.setpoint = 2.0
        s.cutoffV = 3.2
        s.chargeFullV = 36
        s.chargeFullA = 0.05
        s.ocpA = 25
        s.oppW = 185
        s.otExtC = 75
        s.otMosC = 100
        s.calExt = 1
        s.calV = 1.0024
        s.calI = 0.9716
        s.displayBrightness = 9
        s.standbyBrightness = 3
        s.standbyTimeS = 60
        s.timerH = 0
        s.timerM = 0
        r.loadOn = loadOn
        r.cpuC = 30
        r.fanRPM = 0
    }

    func supports(_ kind: CommandKind) -> Bool { true }

    func start() {
        onEvent?(.status(connected: true, name: "Demo load (simulated)", message: "Demo: simulated load, no device"))
        onEvent?(.settings(s))
        last = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.step() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// The steady state for the current mode and set value.
    /// For the cv-start demo state: CV at 10 V, load off.
    func prepareCVStart() {
        r.loadOn = false
        s.mode = .cv
        s.modeText = "CV"
        s.setpoint = 10
    }

    func solve() -> (v: Double, i: Double) {
        if let until = cvDialogUntil, Date() < until { return (sourceV, 0) }
        guard r.loadOn, let mode = s.mode, let x = s.setpoint, x > 0 else { return (sourceV, 0) }
        var i: Double
        switch mode {
        case .cc: i = x
        case .cv: i = x >= sourceV ? 0 : (sourceV - x) / sourceR
        case .cr: i = sourceV / (x + sourceR)
        case .cp:
            // P = (Vs - I R) I  ->  R I^2 - Vs I + P = 0, the smaller root.
            let d = sourceV * sourceV - 4 * sourceR * x
            i = d < 0 ? sourceV / (2 * sourceR) : (sourceV - d.squareRoot()) / (2 * sourceR)
        }
        i = min(i, s.ocpA ?? 25)
        var v = sourceV - i * sourceR
        if let opp = s.oppW, v * i > opp { i = opp / v; v = sourceV - i * sourceR }
        return (v, i)
    }

    func step(dt: Double? = nil) {
        let now = Date()
        let dt = dt ?? now.timeIntervalSince(last)
        last = now
        if let until = cvDialogUntil, now >= until {
            cvDialogUntil = nil
            r.loadOn = false
        }
        var (v, i) = solve()
        let noise = Double.random(in: -1...1)
        v += noise * 0.004
        if i > 0 { i += noise * 0.0015 }
        r.voltage = max(0, v)
        r.current = max(0, i)
        r.power = r.voltage * r.current
        r.resistance = r.current > 0.0005 ? r.voltage / r.current : nil
        r.energyWh += r.power * dt / 3600
        r.capacityMAh += r.current * dt / 3.6
        mos += ((28 + r.power * 0.35) - mos) * min(1, dt / 40)
        r.mosC = mos
        r.fanRPM = mos > 40 ? Int(900 + (mos - 40) * 40) : 0
        if r.loadOn, let c = s.cutoffV, r.voltage < c { r.loadOn = false }
        onEvent?(.readings(r))
    }

    func send(_ command: LoadCommand) {
        switch command {
        case .mode(let m): s.mode = m; s.modeText = m.label
        case .setpoint(let v): s.setpoint = v
        case .load(let on):
            r.loadOn = on
            cvDialogUntil = on && s.mode == .cv ? Date().addingTimeInterval(6) : nil
        case .cutoffV(let v): s.cutoffV = v
        case .chargeFullV(let v): s.chargeFullV = v
        case .ocp(let v): s.ocpA = v
        case .opp(let v): s.oppW = v
        case .otExt(let v): s.otExtC = v
        case .otMos(let v): s.otMosC = v
        case .timer(let h, let m): s.timerH = h; s.timerM = m
        case .displayBrightness(let v): s.displayBrightness = v
        case .standbyBrightness(let v): s.standbyBrightness = v
        case .standbyTime(let v): s.standbyTimeS = v
        case .zeroNoLoadCurrent: break
        case .zeroData: r.energyWh = 0; r.capacityMAh = 0
        case .restoreDefaults: s.oppW = 185; s.ocpA = 25; s.otExtC = 75; s.otMosC = 100
        }
        onEvent?(.settings(s))
    }

    /// History for demo captures: a stepped CC run before the window opens.
    func history(seconds: Int, start: Date) -> [Sample] {
        let steps: [(Double, Double)] = [(0.0, 0), (0.5, 0.15), (1.0, 0.3), (2.0, 0.45), (3.0, 0.6), (2.0, 0.8)]
        var out: [Sample] = []
        let saved = (r, s.setpoint, mos)
        r.loadOn = true
        for k in 0..<seconds * 2 {
            let t = Double(k) / 2
            let frac = t / Double(seconds)
            let stage = steps.last(where: { frac >= $0.1 })!
            s.setpoint = stage.0
            r.loadOn = stage.0 > 0
            self.step(dt: 0.5)
            out.append(Sample(id: k, time: start.addingTimeInterval(t), t: t, r: r))
        }
        s.setpoint = saved.1 ?? 2
        let keep = r
        r = saved.0
        r.energyWh = keep.energyWh
        r.capacityMAh = keep.capacityMAh
        r.loadOn = true
        mos = keep.mosC ?? saved.2
        return out
    }
}

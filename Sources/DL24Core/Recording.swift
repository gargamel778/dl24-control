import Foundation

/// One recorded row.
public struct Sample: Sendable, Identifiable {
    public var id: Int
    public var time: Date
    /// Seconds since the recording started.
    public var t: Double
    public var r: Readings
    public init(id: Int, time: Date, t: Double, r: Readings) {
        self.id = id
        self.time = time
        self.t = t
        self.r = r
    }
}

public enum CSVExport {
    /// Columns follow the vendor app's export, with ISO local times.
    public static let header =
        "DATE,VOLTAGE(V),CURRENT(A),POWER(W),RESISTANCE(Ohm),E_QUANTITY(Wh),E_CAPACITY(mAh),NTC_TEMP(C),CPU_TEMP(C),MOS_TEMP(C),FAN_SPEED(RPM),LOAD_ON"

    public static func text(_ samples: [Sample]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        func o(_ d: Double?, _ p: Int) -> String { d.map { String(format: "%.\(p)f", $0) } ?? "" }
        var lines = [header]
        lines.reserveCapacity(samples.count + 1)
        for s in samples {
            let r = s.r
            lines.append([
                f.string(from: s.time), o(r.voltage, 3), o(r.current, 4), o(r.power, 3), o(r.resistance, 3),
                o(r.energyWh, 3), o(r.capacityMAh, 1), o(r.extC, 1), o(r.cpuC, 1), o(r.mosC, 1),
                r.fanRPM.map(String.init) ?? "", r.loadOn ? "1" : "0",
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Thin a series for drawing: at most `maxPoints`, keeping each bucket's min and max of `value`.
public func decimate(_ samples: ArraySlice<Sample>, maxPoints: Int, value: (Readings) -> Double?) -> [(Double, Double)] {
    let pts: [(Double, Double)] = samples.compactMap { s in value(s.r).map { (s.t, $0) } }
    guard pts.count > maxPoints, maxPoints >= 4 else { return pts }
    let buckets = maxPoints / 2
    let size = Double(pts.count) / Double(buckets)
    var out: [(Double, Double)] = []
    out.reserveCapacity(maxPoints)
    for b in 0..<buckets {
        let lo = Int(Double(b) * size), hi = min(pts.count, Int(Double(b + 1) * size))
        guard lo < hi else { continue }
        var mn = pts[lo], mx = pts[lo]
        for p in pts[lo..<hi] {
            if p.1 < mn.1 { mn = p }
            if p.1 > mx.1 { mx = p }
        }
        if mn.0 <= mx.0 { out.append(mn); if mx.0 != mn.0 { out.append(mx) } } else { out.append(mx); out.append(mn) }
    }
    return out
}

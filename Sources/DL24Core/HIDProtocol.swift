import Foundation

/// The load's USB HID protocol: 64-byte reports, no report ID, request/response.
/// Host to load `55 05 01 <cmd> <args> EE FF`, load to host `AA 05 01 <cmd> <payload> EE FF`.
///
/// Sources: a hidapi tool used on this unit (after sophusand/atorch-dl24p-python), the EEVblog "newer USB variant" write-up and its web
/// panel (mosafet, 2026-06), cross-checked against this unit's BW150 1.1.0 settings frame on
/// 2026-12-13. Verified on this unit: the 0x03/0x05 reads. Writes 0x21, 0x25, 0x29, 0x2C, 0x2D and
/// 0x47-0x4A were used on it under DL24 1.0.9; the others come from the community capture only.
public enum HIDProtocol {
    public static let vendorID = 0x0483
    public static let productID = 0x5750
    public static let reportSize = 64

    public static let readSettings: UInt8 = 0x03
    public static let readLive: UInt8 = 0x05

    public static func frame(_ cmd: UInt8, _ args: [UInt8] = [0, 0, 0, 0]) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: reportSize)
        b[0] = 0x55
        b[1] = 0x05
        b[2] = 0x01
        b[3] = cmd
        for (i, v) in args.enumerated() { b[4 + i] = v }
        b[4 + args.count] = 0xEE
        b[5 + args.count] = 0xFF
        return b
    }

    static func f32be(_ x: Double) -> [UInt8] {
        let u = Float(x).bitPattern
        return [UInt8(u >> 24 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
    }

    static func u32be(_ x: Int) -> [UInt8] {
        let u = UInt32(clamping: max(0, x))
        return [UInt8(u >> 24 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
    }

    /// The frames for a command, in order, or nil when USB cannot do it.
    public static func frames(for command: LoadCommand) -> [[UInt8]]? {
        switch command {
        case .mode(let m): [frame(0x47 + UInt8(m.rawValue))]
        case .setpoint(let v): [frame(0x21, f32be(v))]
        case .load(let on): [frame(0x25, [on ? 1 : 0, 0, 0, 0])]
        case .cutoffV(let v): [frame(0x29, f32be(v))]
        case .chargeFullV: nil
        case .ocp(let v): [frame(0x2C, f32be(v))]
        case .opp(let v): [frame(0x2D, f32be(v))]
        case .otExt(let v): [frame(0x2E, f32be(v))]
        case .otMos(let v): [frame(0x2F, f32be(v))]
        case .timer(let h, let m):
            // One field per frame: [value, 0, 0, selector], 1 = hours, 2 = minutes.
            [frame(0x31, [UInt8(clamping: max(0, min(99, h))), 0, 0, 1]),
             frame(0x31, [UInt8(clamping: max(0, min(59, m))), 0, 0, 2])]
        case .displayBrightness(let v): [frame(0x22, u32be(v))]
        case .standbyBrightness(let v): [frame(0x23, u32be(v))]
        case .standbyTime(let v): [frame(0x24, u32be(v))]
        case .zeroNoLoadCurrent: [frame(0x32)]
        case .restoreDefaults: [frame(0x33)]
        case .zeroData: [frame(0x34)]
        }
    }

    public static func supports(_ kind: CommandKind) -> Bool { kind != .chargeFullV }

    public enum Reply: Equatable {
        case live(Readings)
        case settings(DeviceSettings)
        case other(UInt8)
    }

    public static func parse(_ b: [UInt8]) -> Reply? {
        guard b.count >= 8, b[0] == 0xAA, b[1] == 0x05 else { return nil }
        switch b[3] {
        case readLive: return b.count >= 62 ? .live(parseLive(b)) : nil
        case readSettings: return b.count >= 55 ? .settings(parseSettings(b)) : nil
        default: return .other(b[3])
        }
    }

    static func u32le(_ b: [UInt8], _ o: Int) -> Double {
        Double(UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24)
    }

    static func f32(_ b: [UInt8], _ o: Int) -> Double {
        let u = UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
        return Double(Float(bitPattern: u))
    }

    /// Reply to 0x05: little-endian integers, most of them x1000.
    public static func parseLive(_ b: [UInt8]) -> Readings {
        var r = Readings()
        r.voltage = u32le(b, 8) / 1000
        r.current = u32le(b, 12) / 1000
        r.power = u32le(b, 16) / 1000
        let mOhm = u32le(b, 20)
        r.resistance = mOhm >= 9_999_990 ? nil : mOhm / 1000
        r.energyWh = u32le(b, 24) / 1000
        r.capacityMAh = u32le(b, 28) / 1000
        r.cpuC = u32le(b, 32) / 1000
        let probeAbsent = b[60] & 0x20 != 0
        r.extC = probeAbsent ? nil : u32le(b, 36) / 1000
        r.mosC = u32le(b, 40) / 1000
        r.fanRPM = Int(u32le(b, 44) / 1000)
        r.loadOn = b[52] == 1 || b[60] & 0x80 != 0
        return r
    }

    /// Reply to 0x03: big-endian floats from offset 4, then bytes.
    public static func parseSettings(_ b: [UInt8]) -> DeviceSettings {
        var s = DeviceSettings()
        s.setpoint = f32(b, 4)
        s.calExt = f32(b, 8)
        s.calV = f32(b, 12)
        s.calI = f32(b, 16)
        s.cutoffV = f32(b, 20)
        s.chargeFullV = f32(b, 24)
        s.chargeFullA = f32(b, 28)
        s.ocpA = f32(b, 32)
        s.oppW = f32(b, 36)
        s.otExtC = f32(b, 40)
        s.otMosC = f32(b, 44)
        s.mode = LoadMode(rawValue: Int(b[48]))
        s.modeText = s.mode?.label ?? String(format: "mode %d", b[48])
        s.displayBrightness = Int(b[50])
        s.standbyBrightness = Int(b[51])
        s.standbyTimeS = Int(b[52])
        s.timerH = Int(b[53])
        s.timerM = Int(b[54])
        return s
    }
}

import Foundation

/// The four regulation modes both links can select.
public enum LoadMode: Int, CaseIterable, Identifiable, Sendable {
    case cc = 0, cv, cr, cp

    public var id: Int { rawValue }
    public var label: String { ["CC", "CV", "CR", "CP"][rawValue] }
    public var title: String {
        ["Constant Current", "Constant Voltage", "Constant Resistance", "Constant Power"][rawValue]
    }
    public var unit: String { ["A", "V", "Ω", "W"][rawValue] }
    public init?(label: String) {
        guard let m = LoadMode.allCases.first(where: { $0.label == label.uppercased() }) else { return nil }
        self = m
    }
}

/// One set of live readings. Optional fields are nil when the link does not report them.
public struct Readings: Equatable, Sendable {
    public var voltage: Double = 0
    public var current: Double = 0
    public var power: Double = 0
    public var resistance: Double?
    public var energyWh: Double = 0
    public var capacityMAh: Double = 0
    public var cpuC: Double?
    public var mosC: Double?
    /// nil when the external probe is absent.
    public var extC: Double?
    public var fanRPM: Int?
    public var loadOn: Bool = false
    public init() {}
}

/// The load's stored settings, as read back. nil = not reported by the link.
public struct DeviceSettings: Equatable, Sendable {
    public var mode: LoadMode?
    /// Mode text as the link reported it, for modes this app cannot select (Wi-Fi: BRT, PT, ...).
    public var modeText: String?
    public var setpoint: Double?
    public var cutoffV: Double?
    public var chargeFullV: Double?
    public var chargeFullA: Double?
    public var ocpA: Double?
    public var oppW: Double?
    public var otExtC: Double?
    public var otMosC: Double?
    public var calExt: Double?
    public var calV: Double?
    public var calI: Double?
    public var displayBrightness: Int?
    public var standbyBrightness: Int?
    public var standbyTimeS: Int?
    public var timerH: Int?
    public var timerM: Int?
    public init() {}
}

/// Everything the app can ask the load to do.
public enum LoadCommand: Equatable, Sendable {
    case mode(LoadMode)
    case setpoint(Double)
    case load(Bool)
    case cutoffV(Double)
    case chargeFullV(Double)
    case ocp(Double)
    case opp(Double)
    case otExt(Double)
    case otMos(Double)
    case timer(hours: Int, minutes: Int)
    case displayBrightness(Int)
    case standbyBrightness(Int)
    case standbyTime(Int)
    case zeroNoLoadCurrent
    case zeroData
    case restoreDefaults

    public var kind: CommandKind {
        switch self {
        case .mode: .mode
        case .setpoint: .setpoint
        case .load: .load
        case .cutoffV: .cutoffV
        case .chargeFullV: .chargeFullV
        case .ocp: .ocp
        case .opp: .opp
        case .otExt: .otExt
        case .otMos: .otMos
        case .timer: .timer
        case .displayBrightness: .displayBrightness
        case .standbyBrightness: .standbyBrightness
        case .standbyTime: .standbyTime
        case .zeroNoLoadCurrent: .zeroNoLoadCurrent
        case .zeroData: .zeroData
        case .restoreDefaults: .restoreDefaults
        }
    }
}

public enum CommandKind: CaseIterable, Sendable {
    case mode, setpoint, load, cutoffV, chargeFullV, ocp, opp, otExt, otMos, timer
    case displayBrightness, standbyBrightness, standbyTime, zeroNoLoadCurrent, zeroData, restoreDefaults
}

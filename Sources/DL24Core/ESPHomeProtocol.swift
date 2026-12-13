import Foundation

/// The load over Wi-Fi: the ESP-12F's ESPHome `web_server` (version 3), REST plus the `/events`
/// server-sent events. Entity names are those of esphome/atorch-dl24-12f.yaml.
/// Since ESPHome 2026.8 an event's `id` is `domain/Name`; older firmware sent `domain-object_id`.
/// Both are matched through a normalised key (`domain/name_in_snake_case`).
public enum ESPHomeProtocol {
    public struct Request: Equatable, Sendable {
        public var path: String
        public var query: [(String, String)]
        public static func == (a: Request, b: Request) -> Bool {
            a.path == b.path && a.query.elementsEqual(b.query, by: { $0 == $1 })
        }
    }

    static func segment(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func post(_ domain: String, _ name: String, _ action: String, _ query: [(String, String)] = [])
        -> Request
    {
        Request(path: "/\(domain)/\(segment(name))/\(action)", query: query)
    }

    static func number(_ name: String, _ v: Double) -> Request {
        post("number", name, "set", [("value", String(format: "%.3f", v))])
    }

    /// The request for a command, or nil when the ESPHome config has no entity for it.
    public static func request(for command: LoadCommand) -> Request? {
        switch command {
        case .mode(let m): post("select", "Mode", "set", [("option", m.label)])
        case .setpoint(let v): number("Set value", v)
        case .load(let on): post("switch", "Load enabled", on ? "turn_on" : "turn_off")
        case .cutoffV(let v): number("Discharge cutoff voltage", v)
        case .chargeFullV(let v): number("Charge cutoff voltage", v)
        case .otExt(let v): number("Temp limit external", v)
        case .otMos(let v): number("Temp limit MOSFET", v)
        case .displayBrightness(let v): number("Screen brightness", Double(v))
        case .zeroData: post("button", "Reset statistics", "press")
        case .ocp, .opp, .timer, .standbyBrightness, .standbyTime, .zeroNoLoadCurrent, .restoreDefaults: nil
        }
    }

    public static func supports(_ kind: CommandKind) -> Bool {
        switch kind {
        case .mode, .setpoint, .load, .cutoffV, .chargeFullV, .otExt, .otMos, .displayBrightness, .zeroData: true
        default: false
        }
    }

    /// `sensor/MOSFET Temperature` or `sensor-mosfet_temperature` to `sensor/mosfet_temperature`.
    public static func key(forID id: String) -> String? {
        if let slash = id.firstIndex(of: "/") {
            let domain = id[..<slash]
            let name = id[id.index(after: slash)...]
            return "\(domain)/\(snake(String(name)))"
        }
        if let dash = id.firstIndex(of: "-") {
            return "\(id[..<dash])/\(id[id.index(after: dash)...].lowercased())"
        }
        return nil
    }

    static func snake(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }

    /// The value of an event or GET body: a number, a bool or, for a select, the option text.
    public enum Value: Equatable {
        case number(Double)
        case bool(Bool)
        case text(String)
    }

    /// Parse one `state` event's JSON into a key and value.
    public static func parseState(_ json: Data) -> (key: String, value: Value)? {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = (obj["id"] as? String) ?? (obj["name_id"] as? String),
              let key = key(forID: (obj["name_id"] as? String) ?? id)
        else { return nil }
        if key.hasPrefix("select/") || key.hasPrefix("text_sensor/") {
            if let s = obj["state"] as? String { return (key, .text(s)) }
            if let s = obj["value"] as? String { return (key, .text(s)) }
            return nil
        }
        if let b = obj["value"] as? Bool, key.hasPrefix("switch/") || key.hasPrefix("binary_sensor/") {
            return (key, .bool(b))
        }
        if let n = obj["value"] as? NSNumber {
            if key.hasPrefix("switch/") { return (key, .bool(n.boolValue)) }
            return (key, .number(n.doubleValue))
        }
        // ESPHome 2026.11 sends a number entity's value as text: "value":"3.20" (sensors are numbers).
        if let t = obj["value"] as? String, let d = Double(t.trimmingCharacters(in: .whitespaces)) {
            return (key, .number(d))
        }
        if let s = obj["state"] as? String, key.hasPrefix("switch/") { return (key, .bool(s == "ON")) }
        return nil
    }

    /// Apply one entity update to the readings and settings it belongs to.
    /// Returns false when the key is not one this app shows.
    @discardableResult
    public static func apply(_ key: String, _ value: Value, to r: inout Readings, _ s: inout DeviceSettings) -> Bool {
        func num() -> Double? { if case .number(let d) = value, d.isFinite { d } else { nil } }
        switch key {
        case "sensor/voltage": r.voltage = num() ?? r.voltage
        case "sensor/current": r.current = num() ?? r.current
        case "sensor/power": r.power = num() ?? r.power
        case "sensor/capacity": r.capacityMAh = num() ?? r.capacityMAh
        case "sensor/energy": r.energyWh = num() ?? r.energyWh
        case "sensor/cpu_temperature": r.cpuC = num()
        case "sensor/mosfet_temperature": r.mosC = num()
        case "sensor/external_temperature": r.extC = num()
        case "switch/load_enabled": if case .bool(let b) = value { r.loadOn = b }
        case "select/mode":
            if case .text(let t) = value {
                s.mode = LoadMode(label: t)
                s.modeText = t
            }
        case "number/set_value": s.setpoint = num()
        case "number/discharge_cutoff_voltage": s.cutoffV = num()
        case "number/charge_cutoff_voltage": s.chargeFullV = num()
        case "number/temp_limit_external": s.otExtC = num()
        case "number/temp_limit_mosfet": s.otMosC = num()
        default: return false
        }
        if key.hasPrefix("sensor/voltage") || key.hasPrefix("sensor/current") {
            r.resistance = r.current > 0.0005 ? r.voltage / r.current : nil
        }
        return true
    }

    /// Server-sent events: feed lines, get (event, data) pairs. ESPHome sends one data line per event.
    public struct SSEParser {
        var event = "message"
        public init() {}
        public mutating func feed(_ line: String) -> (event: String, data: String)? {
            if line.isEmpty { event = "message"; return nil }
            if line.hasPrefix(":") { return nil }
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                return nil
            }
            if line.hasPrefix("data:") {
                var d = String(line.dropFirst(5))
                if d.hasPrefix(" ") { d.removeFirst() }
                return (event, d)
            }
            return nil
        }
    }
}

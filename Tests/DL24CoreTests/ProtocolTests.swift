import XCTest
@testable import DL24Core

final class ProtocolTests: XCTestCase {
    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        return out + [UInt8](repeating: 0, count: max(0, 64 - out.count))
    }

    // Captured from this unit on BW150 1.1.0, 2026-12-13 21:57 (USB settings and live frames, nothing on the input).
    let settings = bytes(
        "aa0501033f8000003f8000003f804fab3f78b8f900000000421000003d4ccccd41c80000433900004296000042c80000000309033c000066666666666666eeff")
    let live = bytes(
        "aa050105000000000000000000000000000000007796980000000000f401000030750000e5b4000048800000000000000000000000000000000000002000eeff")

    func testFrameLayout() {
        let f = HIDProtocol.frame(0x2D, HIDProtocol.f32be(185))
        XCTAssertEqual(f.count, 64)
        XCTAssertEqual(Array(f[0..<10]), [0x55, 0x05, 0x01, 0x2D, 0x43, 0x39, 0x00, 0x00, 0xEE, 0xFF])
        XCTAssertTrue(f[10...].allSatisfy { $0 == 0 })
    }

    func testCommandFrames() {
        XCTAssertEqual(HIDProtocol.frames(for: .mode(.cp))?.first?[3], 0x4A)
        XCTAssertEqual(Array(HIDProtocol.frames(for: .load(true))![0][0..<10]),
                       [0x55, 0x05, 0x01, 0x25, 0x01, 0x00, 0x00, 0x00, 0xEE, 0xFF])
        XCTAssertEqual(Array(HIDProtocol.frames(for: .cutoffV(3.2))![0][3..<8]), [0x29, 0x40, 0x4C, 0xCC, 0xCD])
        XCTAssertEqual(Array(HIDProtocol.frames(for: .setpoint(1))![0][3..<8]), [0x21, 0x3F, 0x80, 0x00, 0x00])
        let t = HIDProtocol.frames(for: .timer(hours: 2, minutes: 30))!
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(Array(t[0][3..<8]), [0x31, 2, 0, 0, 1])
        XCTAssertEqual(Array(t[1][3..<8]), [0x31, 30, 0, 0, 2])
        XCTAssertEqual(Array(HIDProtocol.frames(for: .standbyTime(60))![0][3..<8]), [0x24, 0, 0, 0, 60])
        XCTAssertNil(HIDProtocol.frames(for: .chargeFullV(36)))
    }

    func testParseSettings() {
        guard case .settings(let s) = HIDProtocol.parse(settings) else { return XCTFail() }
        XCTAssertEqual(s.mode, .cc)
        XCTAssertEqual(s.setpoint!, 1.0, accuracy: 1e-6)
        XCTAssertEqual(s.calV!, 1.0024, accuracy: 1e-4)
        XCTAssertEqual(s.calI!, 0.9716, accuracy: 1e-4)
        XCTAssertEqual(s.cutoffV!, 0.0, accuracy: 1e-6)
        XCTAssertEqual(s.chargeFullV!, 36.0, accuracy: 1e-6)
        XCTAssertEqual(s.chargeFullA!, 0.05, accuracy: 1e-6)
        XCTAssertEqual(s.ocpA!, 25.0, accuracy: 1e-6)
        XCTAssertEqual(s.oppW!, 185.0, accuracy: 1e-6)
        XCTAssertEqual(s.otExtC!, 75.0, accuracy: 1e-6)
        XCTAssertEqual(s.otMosC!, 100.0, accuracy: 1e-6)
        XCTAssertEqual(s.displayBrightness, 9)
        XCTAssertEqual(s.standbyBrightness, 3)
        XCTAssertEqual(s.standbyTimeS, 60)
        XCTAssertEqual(s.timerH, 0)
        XCTAssertEqual(s.timerM, 0)
    }

    func testParseLive() {
        guard case .live(let r) = HIDProtocol.parse(live) else { return XCTFail() }
        XCTAssertEqual(r.voltage, 0)
        XCTAssertNil(r.resistance)
        XCTAssertEqual(r.capacityMAh, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r.cpuC!, 30.0, accuracy: 1e-9)
        XCTAssertEqual(r.mosC!, 32.84, accuracy: 1e-9)
        XCTAssertNil(r.extC, "status 0x20 = probe absent")
        XCTAssertEqual(r.fanRPM, 0)
        XCTAssertFalse(r.loadOn)
        var on = live
        on[52] = 1
        on[60] = 0xA0
        guard case .live(let r2) = HIDProtocol.parse(on) else { return XCTFail() }
        XCTAssertTrue(r2.loadOn)
    }

    func testRejectsOtherFrames() {
        XCTAssertNil(HIDProtocol.parse([0x55, 0x05, 0x01, 0x05, 0, 0, 0, 0, 0xEE, 0xFF]))
        XCTAssertEqual(HIDProtocol.parse(Self.bytes("aa0501250100000000eeff")), .other(0x25))
    }

    func testESPHomeRequests() {
        let r = ESPHomeProtocol.request(for: .setpoint(1.5))!
        XCTAssertEqual(r.path, "/number/Set%20value/set")
        XCTAssertEqual(r.query.first?.0, "value")
        XCTAssertEqual(r.query.first?.1, "1.500")
        XCTAssertEqual(ESPHomeProtocol.request(for: .load(false))?.path, "/switch/Load%20enabled/turn_off")
        XCTAssertEqual(ESPHomeProtocol.request(for: .mode(.cv))?.query.first?.1, "CV")
        XCTAssertEqual(ESPHomeProtocol.request(for: .zeroData)?.path, "/button/Reset%20statistics/press")
        XCTAssertNil(ESPHomeProtocol.request(for: .opp(185)))
    }

    func testESPHomeEvents() {
        var r = Readings(), s = DeviceSettings()
        let events = [
            #"{"id":"sensor/Voltage","value":12.34,"state":"12.34 V"}"#,
            #"{"id":"sensor/Current","value":2,"state":"2.000 A"}"#,
            #"{"id":"sensor/MOSFET Temperature","value":33.4,"state":"33.4 °C"}"#,
            #"{"id":"switch/Load enabled","value":true,"state":"ON"}"#,
            #"{"id":"select/Mode","value":"CP","state":"CP"}"#,
            #"{"id":"number/Discharge cutoff voltage","value":3.2,"state":"3.20 V"}"#,
            #"{"id":"sensor-cpu_temperature","value":29,"state":"29.0 °C"}"#,
            // As this unit's ESP sends them (ESPHome 2026.11, 2026-12-13): number values are text.
            #"{"id":"number/Set value","domain":"number","name":"Set value","icon":"mdi:tune-variant","entity_category":0,"value":"1.00","state":"1.00","min_value":"0.00","max_value":"25.00","step":"0.01","mode":1}"#,
            #"{"id":"number/Temp limit MOSFET","domain":"number","name":"Temp limit MOSFET","icon":"","entity_category":0,"value":"100","state":"100 °C","min_value":"0","max_value":"120","step":"1","mode":1,"uom":"°C"}"#,
        ]
        for e in events {
            let (k, v) = ESPHomeProtocol.parseState(e.data(using: .utf8)!)!
            XCTAssertTrue(ESPHomeProtocol.apply(k, v, to: &r, &s), k)
        }
        XCTAssertEqual(r.voltage, 12.34)
        XCTAssertEqual(r.resistance!, 6.17, accuracy: 1e-9)
        XCTAssertEqual(r.mosC, 33.4)
        XCTAssertEqual(r.cpuC, 29)
        XCTAssertTrue(r.loadOn)
        XCTAssertEqual(s.mode, .cp)
        XCTAssertEqual(s.cutoffV, 3.2)
        XCTAssertEqual(s.setpoint, 1.0)
        XCTAssertEqual(s.otMosC, 100)
    }

    func testSSEParser() {
        var p = ESPHomeProtocol.SSEParser()
        XCTAssertNil(p.feed("retry: 30000"))
        XCTAssertNil(p.feed("event: state"))
        let got = p.feed("data: {\"id\":\"sensor/Power\"}")
        XCTAssertEqual(got?.event, "state")
        XCTAssertEqual(got?.data, "{\"id\":\"sensor/Power\"}")
    }

    func testCVStartWatcher() {
        let t0 = Date(timeIntervalSince1970: 1000)
        func r(_ on: Bool, _ a: Double) -> Readings {
            var x = Readings()
            x.loadOn = on
            x.current = a
            return x
        }
        // As on 2026-12-13 without Go on: off (command not yet seen), on at 0 A, then off by itself.
        var w = CVStartWatcher()
        w.start(at: t0)
        XCTAssertNil(w.update(r(false, 0), at: t0.addingTimeInterval(0.5)), "not on yet is not a cancel")
        XCTAssertNil(w.update(r(true, 0), at: t0.addingTimeInterval(2)))
        XCTAssertEqual(w.update(r(false, 0), at: t0.addingTimeInterval(7.7)), .cancelled)
        XCTAssertFalse(w.active)
        // With Go on pressed: current flows.
        w.start(at: t0)
        XCTAssertNil(w.update(r(true, 0), at: t0.addingTimeInterval(1)))
        XCTAssertEqual(w.update(r(true, 1.008), at: t0.addingTimeInterval(4)), .running)
        // Go on pressed with the input below the set point: on, no current, past the window.
        w.start(at: t0)
        XCTAssertNil(w.update(r(true, 0), at: t0.addingTimeInterval(5)))
        XCTAssertEqual(w.update(r(true, 0), at: t0.addingTimeInterval(16)), .timedOut)
        XCTAssertNil(w.update(r(false, 0), at: t0.addingTimeInterval(17)), "idle after an outcome")
    }

    func testCSVAndDecimate() {
        var r = Readings()
        r.voltage = 12
        let samples = (0..<1000).map { i -> Sample in
            r.current = Double(i % 10)
            return Sample(id: i, time: Date(timeIntervalSince1970: 0), t: Double(i), r: r)
        }
        XCTAssertTrue(CSVExport.text(Array(samples[0..<2])).hasPrefix(CSVExport.header + "\n"))
        let d = decimate(samples[...], maxPoints: 100) { $0.current }
        XCTAssertLessThanOrEqual(d.count, 100)
        XCTAssertEqual(d.map(\.1).max(), 9)
        XCTAssertEqual(d.map(\.1).min(), 0)
    }
}

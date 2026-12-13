import DL24Core
import Foundation
import IOKit.hid

/// USB HID link. All I/O runs on its own thread and run loop; the UI only queues commands.
/// It polls the live block (0x05) every tick and the settings block (0x03) every fifth tick and
/// after every write. It sends nothing else unless the user asks: no mode or output on connect.
final class HIDTransport: NSObject, Transport, @unchecked Sendable {
    var onEvent: ((TransportEvent) -> Void)?
    private let interval: TimeInterval

    private let lock = NSLock()
    private var queued: [[UInt8]] = []
    private var stopRequested = false
    private var runLoop: CFRunLoop?

    // Only touched on the HID thread.
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: HIDProtocol.reportSize)
    private var tick = 0
    private var settingsDue = true
    private var lastReply = Date.distantPast
    private var reportedStale = false
    private var lastIdleAt = Date.distantPast

    init(interval: TimeInterval = 0.2) {
        self.interval = max(0.1, interval)
    }

    deinit { buffer.deallocate() }

    func supports(_ kind: CommandKind) -> Bool { HIDProtocol.supports(kind) }

    func start() {
        let t = Thread { [self] in threadMain() }
        t.name = "DL24 USB"
        t.qualityOfService = .userInitiated
        t.start()
    }

    func stop() {
        lock.lock()
        stopRequested = true
        let rl = runLoop
        lock.unlock()
        if let rl { CFRunLoopStop(rl) }
    }

    func send(_ command: LoadCommand) {
        guard let frames = HIDProtocol.frames(for: command) else { return }
        lock.lock()
        queued.append(contentsOf: frames)
        lock.unlock()
    }

    private func emit(_ e: TransportEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(e) }
    }

    private func threadMain() {
        let rl = CFRunLoopGetCurrent()!
        lock.lock()
        runLoop = rl
        let stopEarly = stopRequested
        lock.unlock()
        if stopEarly { return }

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDVendorIDKey: HIDProtocol.vendorID, kIOHIDProductIDKey: HIDProtocol.productID]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, dev in
            Unmanaged<HIDTransport>.fromOpaque(ctx!).takeUnretainedValue().attached(dev)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, dev in
            Unmanaged<HIDTransport>.fromOpaque(ctx!).takeUnretainedValue().removed(dev)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(mgr, rl, CFRunLoopMode.defaultMode.rawValue)
        let rc = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr
        if rc != kIOReturnSuccess {
            emit(.status(connected: false, name: nil, message: String(format: "USB: could not open HID (0x%08x)", rc)))
        } else {
            emit(.status(connected: false, name: nil, message: "USB: waiting for the load (0483:5750)"))
        }

        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + interval, interval, 0, 0
        ) { [weak self] _ in self?.poll() }
        CFRunLoopAddTimer(rl, timer, .defaultMode)

        while true {
            lock.lock()
            let stopNow = stopRequested
            lock.unlock()
            if stopNow { break }
            CFRunLoopRunInMode(.defaultMode, 0.5, false)
        }

        // Drain writes queued just before stopping (the app's "load off" on quit).
        flushQueued()
        CFRunLoopTimerInvalidate(timer)
        if let device { IOHIDDeviceRegisterInputReportCallback(device, buffer, HIDProtocol.reportSize, nil, nil) }
        IOHIDManagerUnscheduleFromRunLoop(mgr, rl, CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        device = nil
        manager = nil
        lock.lock()
        runLoop = nil
        lock.unlock()
        emit(.status(connected: false, name: nil, message: "USB: closed"))
    }

    private func attached(_ dev: IOHIDDevice) {
        guard device == nil else { return }
        device = dev
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(dev, buffer, HIDProtocol.reportSize, { ctx, result, _, _, _, report, length in
            guard result == kIOReturnSuccess else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: Int(length)))
            Unmanaged<HIDTransport>.fromOpaque(ctx!).takeUnretainedValue().received(bytes)
        }, ctx)
        let name = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String ?? "ATORCH load"
        settingsDue = true
        lastReply = Date()
        reportedStale = false
        wakeUp()
        emit(.status(connected: true, name: name, message: "USB: \(name)"))
    }

    /// SET_IDLE(0): without it the load does not answer after a power cycle on macOS.
    private func wakeUp() {
        let rc = USBIdle.setIdleZero(vendorID: HIDProtocol.vendorID, productID: HIDProtocol.productID)
        lastIdleAt = Date()
        if rc != kIOReturnSuccess {
            emit(.error(String(format: "USB: SET_IDLE failed (0x%08x); if the load stays silent, replug it", rc)))
        }
    }

    private func removed(_ dev: IOHIDDevice) {
        guard let d = device, CFEqual(d, dev) else { return }
        device = nil
        emit(.status(connected: false, name: nil, message: "USB: load unplugged, waiting for it"))
    }

    private func received(_ bytes: [UInt8]) {
        guard let reply = HIDProtocol.parse(bytes) else { return }
        lastReply = Date()
        if reportedStale, let dev = device {
            reportedStale = false
            let name = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String ?? "ATORCH load"
            emit(.status(connected: true, name: name, message: "USB: \(name)"))
        }
        switch reply {
        case .live(let r): emit(.readings(r))
        case .settings(let s): emit(.settings(s))
        case .other: break
        }
    }

    private func write(_ frame: [UInt8]) {
        guard let dev = device else { return }
        let rc = frame.withUnsafeBufferPointer { p in
            IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, p.baseAddress!, p.count)
        }
        if rc != kIOReturnSuccess {
            emit(.error(String(format: "USB write failed (0x%08x)", rc)))
        }
    }

    private func flushQueued() {
        lock.lock()
        let frames = queued
        queued.removeAll()
        lock.unlock()
        for (i, f) in frames.enumerated() {
            if i > 0 { usleep(30_000) }
            write(f)
        }
        if !frames.isEmpty { settingsDue = true }
    }

    private func poll() {
        guard device != nil else { return }
        lock.lock()
        let hasWrites = !queued.isEmpty
        lock.unlock()
        if hasWrites {
            flushQueued()
            return
        }
        tick += 1
        if settingsDue || tick % 5 == 0 {
            settingsDue = false
            write(HIDProtocol.frame(HIDProtocol.readSettings))
        } else {
            write(HIDProtocol.frame(HIDProtocol.readLive))
        }
        let silent = Date().timeIntervalSince(lastReply)
        if silent > 1.5, Date().timeIntervalSince(lastIdleAt) > 5 {
            wakeUp()
        }
        if silent > 3, !reportedStale {
            reportedStale = true
            emit(.status(connected: false, name: nil, message: "USB: the load does not answer"))
        }
    }
}

import Foundation
import IOKit
import IOKit.usb
import IOKit.usb.IOUSBLib

/// Sends the HID class request SET_IDLE(0) to the load's interface 0 on the default control pipe.
/// After a power cycle the load answers no request until it gets one; Windows sends it
/// while enumerating, macOS does not (seen 2026-12-13 on a DL24P with BW150 1.1.0).
/// It changes no setting of the load. Uses IOUSBLib's device interface, which can make control
/// requests without opening (seizing) the device, so the HID driver keeps it.
enum USBIdle {
    // The IOUSBLib UUID macros are not imported into Swift.
    private static let deviceUserClientTypeID = CFUUIDGetConstantUUIDWithBytes(nil,
        0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4, 0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)
    private static let plugInInterfaceID = CFUUIDGetConstantUUIDWithBytes(nil,
        0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4, 0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F)
    private static let deviceInterfaceID = CFUUIDGetConstantUUIDWithBytes(nil,
        0x5C, 0x81, 0x87, 0xD0, 0x9E, 0xF3, 0x11, 0xD4, 0x8B, 0x45, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)

    /// Returns an IOReturn: kIOReturnSuccess, or why it failed.
    static func findService(vendorID: Int, productID: Int) -> io_service_t {
        for cls in ["IOUSBHostDevice", kIOUSBDeviceClassName] {
            guard let matching = IOServiceMatching(cls) as NSMutableDictionary? else { continue }
            matching[kUSBVendorID] = vendorID
            matching[kUSBProductID] = productID
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == kIOReturnSuccess else { continue }
            let service = IOIteratorNext(iter)
            IOObjectRelease(iter)
            if service != 0 { return service }
        }
        return 0
    }

    static func setIdleZero(vendorID: Int, productID: Int, interface: UInt16 = 0) -> IOReturn {
        let service = findService(vendorID: vendorID, productID: productID)
        guard service != 0 else { return kIOReturnNotFound }
        defer { IOObjectRelease(service) }
        var rc: IOReturn

        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        rc = IOCreatePlugInInterfaceForService(service, deviceUserClientTypeID, plugInInterfaceID, &plugIn, &score)
        guard rc == kIOReturnSuccess, let plugIn, let plug = plugIn.pointee?.pointee else {
            return rc == kIOReturnSuccess ? kIOReturnError : rc
        }
        defer { _ = plug.Release(plugIn) }

        var raw: LPVOID?
        let hr = withUnsafeMutablePointer(to: &raw) {
            plug.QueryInterface(plugIn, CFUUIDGetUUIDBytes(deviceInterfaceID), $0)
        }
        guard hr == S_OK, let raw else { return kIOReturnError }
        let dev = raw.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface>?.self)
        guard let iface = dev.pointee?.pointee else { return kIOReturnError }
        defer { _ = iface.Release(dev) }

        // bmRequestType 0x21: host to device, class, interface. bRequest 0x0A: SET_IDLE.
        var req = IOUSBDevRequest(bmRequestType: 0x21, bRequest: 0x0A, wValue: 0, wIndex: interface,
                                  wLength: 0, pData: nil, wLenDone: 0)
        return iface.DeviceRequest(dev, &req)
    }
}

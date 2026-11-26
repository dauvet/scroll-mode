import AppKit
import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

/// Resolves IOKit HID senderIDs and process IDs into stable, human-readable device identities,
/// and discovers connected pointing devices via IOHIDManager.
public final class DeviceResolver: @unchecked Sendable {
    public init() {}

    /// Enumerates currently connected pointing devices (mice & trackpads) from IOHIDManager.
    public func discoverConnectedDevices() -> [ResolvedDeviceMetadata] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Any]] = [
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse
            ],
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Pointer
            ]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        guard let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        var results: [ResolvedDeviceMetadata] = []
        var seenKeys = Set<String>()

        for device in deviceSet {
            guard let metadata = metadata(from: device) else { continue }
            if seenKeys.insert(metadata.key).inserted {
                results.append(metadata)
            }
        }
        return results
    }

    /// Resolves metadata for a specific hardware `senderID` (IORegistryEntryID) or source PID.
    public func resolveSource(
        senderID: UInt64?,
        sourcePID: pid_t,
        isContinuous: Bool
    ) -> ResolvedDeviceMetadata {
        if let senderID, senderID != 0, let hidMeta = resolveIOService(senderID: senderID, isContinuous: isContinuous) {
            return hidMeta
        }

        if sourcePID > 0 {
            let appInfo = processInfo(pid: sourcePID)
            let key = "app:\(appInfo.bundleID ?? appInfo.name)"
            return ResolvedDeviceMetadata(
                key: key,
                name: appInfo.name,
                kind: .app,
                isContinuous: isContinuous
            )
        }

        if isContinuous {
            return ResolvedDeviceMetadata(
                key: "fallback:trackpad",
                name: "Built-in / Continuous Scroll",
                kind: .trackpad,
                isContinuous: true
            )
        }

        return ResolvedDeviceMetadata(
            key: "fallback:mouse",
            name: "Standard Mouse",
            kind: .mouse,
            isContinuous: false
        )
    }

    private func metadata(from device: IOHIDDevice) -> ResolvedDeviceMetadata? {
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let manufacturer = (IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String
        let vendorID = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int
        let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
        let builtIn = (IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? Bool) ?? false

        // Skip internal virtual/keyboard-only nodes without product/vendor info unless built-in trackpad.
        guard product != nil || vendorID != nil else {
            return nil
        }

        let resolvedName = buildDisplayName(product: product, manufacturer: manufacturer, builtIn: builtIn)
        let isTrackpad = isLikelyTrackpad(name: resolvedName, transport: transport, builtIn: builtIn, vendorID: vendorID)

        // Filter out Apple virtual or non-trackpad internal synthetic HID interfaces if clearly not pointing
        let lower = resolvedName.lowercased()
        if lower.contains("headset") || lower.contains("keyboard") && !lower.contains("trackpad") {
            return nil
        }

        let key = makeStableKey(
            vendorID: vendorID,
            productID: productID,
            transport: transport,
            product: resolvedName,
            kind: isTrackpad ? .trackpad : .mouse
        )

        return ResolvedDeviceMetadata(
            key: key,
            name: resolvedName,
            kind: isTrackpad ? .trackpad : .mouse,
            isContinuous: isTrackpad,
            vendorID: vendorID,
            productID: productID,
            transport: transport
        )
    }

    private func resolveIOService(senderID: UInt64, isContinuous: Bool) -> ResolvedDeviceMetadata? {
        guard let matching = IORegistryEntryIDMatching(senderID) else {
            return nil
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        // Walk up to 4 parent nodes because the HIDEvent sender is often a child driver service
        // (e.g., AppleMultitouchDevice or IOHIDEventService) while Product/VendorID live on the parent IOHIDDevice.
        var current: io_registry_entry_t = service
        IOObjectRetain(current)

        var product: String?
        var manufacturer: String?
        var transport: String?
        var vendorID: Int?
        var productID: Int?
        var builtIn = false

        for _ in 0..<5 {
            var unmanagedProps: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(current, &unmanagedProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = unmanagedProps?.takeRetainedValue() as? [String: Any] {
                if product == nil, let p = dict[kIOHIDProductKey as String] as? String {
                    product = p.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if manufacturer == nil, let m = dict[kIOHIDManufacturerKey as String] as? String {
                    manufacturer = m.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if transport == nil, let t = dict[kIOHIDTransportKey as String] as? String {
                    transport = t
                }
                if vendorID == nil, let v = dict[kIOHIDVendorIDKey as String] as? Int {
                    vendorID = v
                }
                if productID == nil, let pid = dict[kIOHIDProductIDKey as String] as? Int {
                    productID = pid
                }
                if !builtIn, let b = dict[kIOHIDBuiltInKey as String] as? Bool {
                    builtIn = b
                }
            }

            if product != nil && vendorID != nil {
                IOObjectRelease(current)
                break
            }

            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if kr != KERN_SUCCESS || parent == IO_OBJECT_NULL {
                break
            }
            current = parent
        }

        let name = buildDisplayName(product: product, manufacturer: manufacturer, builtIn: builtIn)
        let isTrackpadDevice = isContinuous || isLikelyTrackpad(
            name: name,
            transport: transport,
            builtIn: builtIn,
            vendorID: vendorID
        )
        let kind: DeviceKind = isTrackpadDevice ? .trackpad : .mouse
        let key = makeStableKey(
            vendorID: vendorID,
            productID: productID,
            transport: transport,
            product: name,
            kind: kind
        )

        return ResolvedDeviceMetadata(
            key: key,
            name: name,
            kind: kind,
            isContinuous: isContinuous || isTrackpadDevice,
            vendorID: vendorID,
            productID: productID,
            transport: transport
        )
    }

    private func buildDisplayName(product: String?, manufacturer: String?, builtIn: Bool) -> String {
        if let product, !product.isEmpty {
            return product
        }
        if builtIn {
            return "Apple Internal Trackpad"
        }
        if let manufacturer, !manufacturer.isEmpty {
            return "\(manufacturer) Mouse"
        }
        return "External Mouse"
    }

    private func isLikelyTrackpad(name: String, transport: String?, builtIn: Bool, vendorID: Int?) -> Bool {
        let lower = name.lowercased()
        if lower.contains("trackpad") || lower.contains("magic mouse") {
            return true
        }
        if builtIn && (vendorID == 0x05ac || lower.contains("apple")) {
            return true
        }
        if transport?.lowercased() == "spi" && builtIn {
            return true
        }
        return false
    }

    private func makeStableKey(
        vendorID: Int?,
        productID: Int?,
        transport: String?,
        product: String,
        kind: DeviceKind
    ) -> String {
        let v = vendorID.map { String(format: "%04x", $0) } ?? "0000"
        let p = productID.map { String(format: "%04x", $0) } ?? "0000"
        let t = (transport ?? "unknown").lowercased()
        return "hid:\(kind.rawValue):\(v):\(p):\(t):\(product.lowercased())"
    }

    private func processInfo(pid: pid_t) -> (name: String, bundleID: String?) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            let name = app.localizedName ?? app.executableURL?.lastPathComponent ?? "PID \(pid)"
            return (name, app.bundleIdentifier)
        }
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        if len > 0 {
            let path = String(decoding: pathBuffer.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let execName = URL(fileURLWithPath: path).lastPathComponent
            return (execName, nil)
        }
        return ("App (\(pid))", nil)
    }
}

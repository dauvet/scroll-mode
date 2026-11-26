import CoreGraphics
import Foundation

/// Accesses the hardware sender ID and raw scroll deltas attached to a CGEvent.
/// Uses dlopen/dlsym once at initialization so hot-path lookups perform zero allocations.
public final class HIDEventBridge: @unchecked Sendable {
    public static let shared = HIDEventBridge()

    private typealias CGEventCopyIOHIDEventFn = @convention(c) (CGEvent) -> UnsafeMutableRawPointer?
    private typealias IOHIDEventGetSenderIDFn = @convention(c) (UnsafeMutableRawPointer) -> UInt64
    private typealias IOHIDEventGetFloatValueFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double
    private typealias IOHIDEventSetFloatValueFn = @convention(c) (UnsafeMutableRawPointer, UInt32, Double) -> Void

    // IOHIDEventFieldBase(kIOHIDEventTypeScroll) and the following Y field.
    private static let scrollX: UInt32 = 6 << 16
    private static let scrollY = scrollX + 1

    private let copyIOHIDEvent: CGEventCopyIOHIDEventFn?
    private let getSenderID: IOHIDEventGetSenderIDFn?
    private let getFloatValue: IOHIDEventGetFloatValueFn?
    private let setFloatValue: IOHIDEventSetFloatValueFn?

    public var isAvailable: Bool {
        copyIOHIDEvent != nil && getSenderID != nil
    }

    private init() {
        var loadedCopy: CGEventCopyIOHIDEventFn?
        if let cgHandle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY) {
            if let sym = dlsym(cgHandle, "CGEventCopyIOHIDEvent") {
                loadedCopy = unsafeBitCast(sym, to: CGEventCopyIOHIDEventFn.self)
            }
        }

        var loadedSender: IOHIDEventGetSenderIDFn?
        var loadedGetter: IOHIDEventGetFloatValueFn?
        var loadedSetter: IOHIDEventSetFloatValueFn?
        if let ioHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) {
            if let sym = dlsym(ioHandle, "IOHIDEventGetSenderID") {
                loadedSender = unsafeBitCast(sym, to: IOHIDEventGetSenderIDFn.self)
            }
            if let sym = dlsym(ioHandle, "IOHIDEventGetFloatValue") {
                loadedGetter = unsafeBitCast(sym, to: IOHIDEventGetFloatValueFn.self)
            }
            if let sym = dlsym(ioHandle, "IOHIDEventSetFloatValue") {
                loadedSetter = unsafeBitCast(sym, to: IOHIDEventSetFloatValueFn.self)
            }
        }

        self.copyIOHIDEvent = loadedCopy
        self.getSenderID = loadedSender
        self.getFloatValue = loadedGetter
        self.setFloatValue = loadedSetter
    }

    /// Extracts the hardware IORegistry senderID attached to a CGEvent, if present.
    @inline(__always)
    public func senderID(for event: CGEvent) -> UInt64? {
        guard let copyIOHIDEvent, let getSenderID else {
            return nil
        }
        guard let hidEventRef = copyIOHIDEvent(event) else {
            return nil
        }
        defer {
            // CGEventCopyIOHIDEvent returns a retained CF-compatible object (+1).
            Unmanaged<AnyObject>.fromOpaque(hidEventRef).release()
        }
        let id = getSenderID(hidEventRef)
        return id == 0 ? nil : id
    }

    func reverseRawScrollDeltas(for event: CGEvent, vertical: Bool, horizontal: Bool) {
        guard let getFloatValue, let setFloatValue, let hidEvent = copyIOHIDEvent?(event) else { return }
        defer { Unmanaged<AnyObject>.fromOpaque(hidEvent).release() }
        if vertical {
            setFloatValue(hidEvent, Self.scrollY, -getFloatValue(hidEvent, Self.scrollY))
        }
        if horizontal {
            setFloatValue(hidEvent, Self.scrollX, -getFloatValue(hidEvent, Self.scrollX))
        }
    }
}

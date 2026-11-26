import CoreGraphics
import Foundation
import Testing
@testable import ScrollModeCore

struct ScrollGestureTests {
    @Test("Reversing a vertical swipe updates the raw HID delta used by momentum")
    func reverseRawHIDDelta() throws {
        typealias CreateScrollEvent = @convention(c) (
            CFAllocator?, UInt64, Double, Double, Double, UInt32
        ) -> UnsafeMutableRawPointer?
        typealias GetFloatValue = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double
        typealias CreateData = @convention(c) (CFAllocator?, UnsafeMutableRawPointer) -> Unmanaged<CFData>?
        typealias CopyHIDEvent = @convention(c) (CGEvent) -> UnsafeMutableRawPointer?

        let library = try #require(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY))
        defer { dlclose(library) }
        let create = unsafeBitCast(
            try #require(dlsym(library, "IOHIDEventCreateScrollEvent")), to: CreateScrollEvent.self
        )
        let read = unsafeBitCast(
            try #require(dlsym(library, "IOHIDEventGetFloatValue")), to: GetFloatValue.self
        )
        let serialize = unsafeBitCast(
            try #require(dlsym(library, "IOHIDEventCreateData")), to: CreateData.self
        )
        let coreGraphics = try #require(dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY))
        defer { dlclose(coreGraphics) }
        let copyHIDEvent = unsafeBitCast(
            try #require(dlsym(coreGraphics, "CGEventCopyIOHIDEvent")), to: CopyHIDEvent.self
        )

        let quartzEvent = try scrollEvent(.pixel, delta: 12, phase: .began, timestamp: 1)
        let hidEvent = try #require(create(nil, quartzEvent.timestamp, -2.0, 12.5, 0, 0))
        defer { Unmanaged<AnyObject>.fromOpaque(hidEvent).release() }
        let payload = try #require(serialize(nil, hidEvent)).takeRetainedValue() as Data
        var envelope = try #require(quartzEvent.data) as Data
        // A serialized CGEvent stores its HID payload as a length-prefixed field (type 0x10, ID 0x6d).
        let size = UInt16(payload.count)
        envelope.append(contentsOf: [UInt8(size >> 8), UInt8(truncatingIfNeeded: size), 0x10, 0x6d])
        envelope.append(payload)
        let event = try #require(CGEvent(withDataAllocator: nil, data: envelope as CFData))

        let engine = ScrollTapEngine()
        let trackpad = DeviceProfile(
            id: "fallback:trackpad", name: "Trackpad", kind: .trackpad, isContinuous: true,
            mode: .natural, reverseHorizontal: false
        )
        engine.updateConfiguration(isEnabled: true, profiles: [trackpad])
        engine.processScrollEvent(event, senderID: nil, sourcePID: 0)

        let updatedHIDEvent = try #require(copyHIDEvent(event))
        defer { Unmanaged<AnyObject>.fromOpaque(updatedHIDEvent).release() }
        let scrollX: UInt32 = 6 << 16
        let scrollY = scrollX + 1
        #expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -12)
        #expect(read(updatedHIDEvent, scrollX) == -2.0)
        #expect(read(updatedHIDEvent, scrollY) == -12.5)
    }

    @Test("Momentum keeps the Natural direction when its event loses the trackpad metadata")
    func momentumInheritsTrackpadDirection() throws {
        let engine = ScrollTapEngine()
        let trackpad = DeviceProfile(
            id: "fallback:trackpad",
            name: "Trackpad",
            kind: .trackpad,
            isContinuous: true,
            mode: .natural
        )
        let mouse = DeviceProfile(
            id: "fallback:mouse",
            name: "Mouse",
            kind: .mouse,
            isContinuous: false,
            stepSizeEnabled: true,
            stepSize: 5
        )
        engine.updateConfiguration(isEnabled: true, profiles: [trackpad, mouse])

        let swipe = try scrollEvent(.pixel, delta: 12, phase: .began, timestamp: 10_000_000)
        let handLift = try scrollEvent(.pixel, delta: 0, phase: .ended, timestamp: 20_000_000)
        let momentumStart = try scrollEvent(.line, delta: 8, momentum: .begin, timestamp: 30_000_000)
        let momentumUpdate = try scrollEvent(.line, delta: 4, momentum: .continuous, timestamp: 40_000_000)
        let momentumEnd = try scrollEvent(.line, delta: 0, momentum: .end, timestamp: 50_000_000)
        for event in [swipe, handLift, momentumStart, momentumUpdate, momentumEnd] {
            engine.processScrollEvent(event, senderID: nil, sourcePID: 0)
        }

        #expect(swipe.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -12)
        #expect(handLift.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 0)
        #expect(momentumStart.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -8)
        #expect(momentumUpdate.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -4)
        #expect(momentumEnd.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 0)

        let wheel = try scrollEvent(.line, delta: 2, timestamp: 60_000_000)
        engine.processScrollEvent(wheel, senderID: nil, sourcePID: 0)
        #expect(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 5)
    }

    @Test("The first moving event supplies the direction flag through finger lift and momentum")
    func momentumInheritsInversionFlag() {
        var gesture = ScrollGestureDirection()
        let rule = ResolvedRule(deviceKey: "trackpad", mode: .natural, stepSizeEnabled: false, stepSize: 3)
        let systemClassic = ScrollGestureDirection.Direction(rule: rule, isInvertedFromDevice: false)
        let systemNatural = ScrollGestureDirection.Direction(rule: rule, isInvertedFromDevice: true)

        _ = gesture.direction(for: .began, momentumPhase: nil, timestamp: 0, hasMovement: false, current: systemClassic)
        let swipe = gesture.direction(
            for: .changed, momentumPhase: nil, timestamp: 1, hasMovement: true, current: systemNatural
        )
        let handLift = gesture.direction(
            for: .ended, momentumPhase: nil, timestamp: 2, hasMovement: false, current: systemClassic
        )
        let momentum = gesture.direction(
            for: nil, momentumPhase: .begin, timestamp: 3, hasMovement: true, current: systemClassic
        )
        let nextSwipe = gesture.direction(
            for: .began, momentumPhase: nil, timestamp: 4, hasMovement: true, current: systemClassic
        )

        #expect(swipe.isInvertedFromDevice)
        #expect(handLift.isInvertedFromDevice)
        #expect(momentum.isInvertedFromDevice)
        #expect(!nextSwipe.isInvertedFromDevice)
    }

    private func scrollEvent(
        _ units: CGScrollEventUnit,
        delta: Int32,
        phase: CGScrollPhase? = nil,
        momentum: CGMomentumScrollPhase? = nil,
        timestamp: CGEventTimestamp
    ) throws -> CGEvent {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0
        ))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum?.rawValue ?? 0))
        event.timestamp = timestamp
        return event
    }
}

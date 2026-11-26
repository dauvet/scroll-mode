import CoreGraphics
import Foundation
import os

/// High-performance CGEventTap engine running on a dedicated user-interactive thread.
/// Uses an unfair-lock-protected lookup table so scroll event processing performs zero heap allocations
/// and never blocks on UI or IOKit calls on the hot path.
public final class ScrollTapEngine: @unchecked Sendable {
    private static let isDirectionInvertedField = CGEventField(rawValue: 137)!

    private struct CacheEntry: Sendable {
        let deviceKey: String
        let rule: ResolvedRule
    }

    private struct EngineState: Sendable {
        var isEnabled: Bool = true
        var rulesByKey: [String: ResolvedRule] = [:]
        var senderCache: [UInt64: CacheEntry] = [:]
        var pidCache: [pid_t: CacheEntry] = [:]
        var pendingSenderLookups: Set<UInt64> = []
        var pendingPIDLookups: Set<pid_t> = []
        var lastActivityPing: [String: CFAbsoluteTime] = [:]
        var gestureDirection = ScrollGestureDirection()
        var tapRunning: Bool = false
    }

    private let state = OSAllocatedUnfairLock(initialState: EngineState())
    private let resolver: DeviceResolver
    private let resolveQueue = DispatchQueue(label: "com.scrollmode.device-resolver", qos: .utility)

    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public var onDeviceDiscovered: (@Sendable (ResolvedDeviceMetadata) -> Void)?
    public var onDeviceActivity: (@Sendable (String) -> Void)?
    public var onTapStatusChanged: (@Sendable (Bool) -> Void)?

    public init(resolver: DeviceResolver = DeviceResolver()) {
        self.resolver = resolver
    }

    deinit {
        stop()
    }

    public var isTapActive: Bool {
        state.withLock { $0.tapRunning }
    }

    public func updateConfiguration(isEnabled: Bool, profiles: [DeviceProfile]) {
        state.withLock { s in
            s.isEnabled = isEnabled
            if !isEnabled {
                s.gestureDirection = ScrollGestureDirection()
            }
            var newMap: [String: ResolvedRule] = [:]
            newMap.reserveCapacity(profiles.count)
            for profile in profiles {
                newMap[profile.id] = profile.resolvedRule
            }
            s.rulesByKey = newMap

            // Refresh existing cached rules in place so senderIDs remain hot.
            for (senderID, entry) in s.senderCache {
                if let updated = newMap[entry.deviceKey] {
                    s.senderCache[senderID] = CacheEntry(deviceKey: entry.deviceKey, rule: updated)
                }
            }
            for (pid, entry) in s.pidCache {
                if let updated = newMap[entry.deviceKey] {
                    s.pidCache[pid] = CacheEntry(deviceKey: entry.deviceKey, rule: updated)
                }
            }
        }

        if let port = tapPort {
            CGEvent.tapEnable(tap: port, enable: isEnabled)
        }
    }

    /// Starts the dedicated event tap thread if not already running.
    @discardableResult
    public func start() -> Bool {
        if tapThread != nil {
            if let port = tapPort {
                let enabled = state.withLock { $0.isEnabled }
                CGEvent.tapEnable(tap: port, enable: enabled)
            }
            return isTapActive
        }

        let readySemaphore = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            self?.runTapLoop(readySemaphore: readySemaphore)
        }
        thread.name = "com.scrollmode.eventtap"
        thread.qualityOfService = .userInteractive
        self.tapThread = thread
        thread.start()

        _ = readySemaphore.wait(timeout: .now() + 2.0)
        return isTapActive
    }

    public func stop() {
        if let port = tapPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = runLoopSource, let rl = tapRunLoop {
            CFRunLoopRemoveSource(rl, source, .commonModes)
        }
        if let rl = tapRunLoop {
            CFRunLoopStop(rl)
        }
        tapPort = nil
        runLoopSource = nil
        tapRunLoop = nil
        tapThread = nil

        state.withLock { s in
            s.tapRunning = false
            s.gestureDirection = ScrollGestureDirection()
        }
        onTapStatusChanged?(false)
    }

    private func runTapLoop(readySemaphore: DispatchSemaphore) {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let engine = Unmanaged<ScrollTapEngine>.fromOpaque(userInfo).takeUnretainedValue()
                return engine.handleTapEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            state.withLock { $0.tapRunning = false }
            onTapStatusChanged?(false)
            readySemaphore.signal()
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let rl = CFRunLoopGetCurrent()

        self.tapPort = port
        self.runLoopSource = source
        self.tapRunLoop = rl

        CFRunLoopAddSource(rl, source, .commonModes)
        let initiallyEnabled = state.withLock { s -> Bool in
            s.tapRunning = true
            return s.isEnabled
        }
        CGEvent.tapEnable(tap: port, enable: initiallyEnabled)
        onTapStatusChanged?(true)
        readySemaphore.signal()

        CFRunLoopRun()
    }

    @inline(__always)
    private func handleTapEvent(
        proxy _: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let shouldBeEnabled = state.withLock { s in
                s.gestureDirection = ScrollGestureDirection()
                return s.isEnabled
            }
            if let port = tapPort {
                if shouldBeEnabled {
                    CGEvent.tapEnable(tap: port, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .scrollWheel else {
            return Unmanaged.passUnretained(event)
        }

        processScrollEvent(
            event,
            senderID: HIDEventBridge.shared.senderID(for: event),
            sourcePID: pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        )
        return Unmanaged.passUnretained(event)
    }

    func processScrollEvent(_ event: CGEvent, senderID: UInt64?, sourcePID: pid_t) {
        let phase = CGScrollPhase(rawValue: UInt32(truncatingIfNeeded:
            event.getIntegerValueField(.scrollWheelEventScrollPhase)
        ))
        let momentumPhase = CGMomentumScrollPhase(rawValue: UInt32(truncatingIfNeeded:
            event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        ))
        let hasMomentum = momentumPhase == .begin || momentumPhase == .continuous || momentumPhase == .end
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0

        let lookup = lookupOrScheduleResolution(
            senderID: senderID,
            sourcePID: sourcePID,
            isContinuous: isContinuous
        )

        guard lookup.isEnabled else {
            return
        }

        if let pingKey = lookup.activityPingKey {
            onDeviceActivity?(pingKey)
        }

        if lookup.needsAsyncSenderResolve, let senderID {
            resolveQueue.async { [weak self] in
                self?.resolveAndCache(senderID: senderID, sourcePID: sourcePID, isContinuous: isContinuous)
            }
        } else if lookup.needsAsyncPIDResolve {
            resolveQueue.async { [weak self] in
                self?.resolveAndCache(senderID: nil, sourcePID: sourcePID, isContinuous: isContinuous)
            }
        }

        let sample = ScrollEventSample(
            deltaAxis1: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            fixedPtDeltaAxis1: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            pointDeltaAxis1: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            deltaAxis2: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            fixedPtDeltaAxis2: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
            pointDeltaAxis2: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
            isContinuous: isContinuous || hasMomentum,
            isDirectionInvertedFromDevice: event.getIntegerValueField(Self.isDirectionInvertedField) != 0
        )

        let current = ScrollGestureDirection.Direction(
            rule: lookup.rule,
            isInvertedFromDevice: sample.isDirectionInvertedFromDevice
        )
        var direction = current
        if isContinuous || hasMomentum {
            let timestamp = event.timestamp
            direction = state.withLock { s in
                guard s.isEnabled else {
                    return .init(rule: .passthrough, isInvertedFromDevice: current.isInvertedFromDevice)
                }
                return s.gestureDirection.direction(
                    for: phase,
                    momentumPhase: momentumPhase,
                    timestamp: timestamp,
                    hasMovement: sample.hasMovement,
                    current: current
                )
            }
        }
        let invertDirection = ScrollMath.shouldInvertDirection(
            mode: direction.rule.mode,
            isDirectionInvertedFromDevice: direction.isInvertedFromDevice
        )
        let result = ScrollMath.transform(sample: sample, rule: direction.rule, invertDirection: invertDirection)
        if result.modified {
            // Write order matters on macOS CoreGraphics: Delta -> FixedPt -> PointDelta.
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: result.deltaAxis1)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: result.fixedPtDeltaAxis1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: result.pointDeltaAxis1)

            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: result.deltaAxis2)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: result.fixedPtDeltaAxis2)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: result.pointDeltaAxis2)

            if sample.isContinuous && invertDirection {
                // WebKit can generate momentum from the raw HID delta and the original system direction flag.
                HIDEventBridge.shared.reverseRawScrollDeltas(
                    for: event,
                    vertical: direction.rule.reverseVertical,
                    horizontal: direction.rule.reverseHorizontal
                )
            }
        }
    }

    private struct LookupResult {
        let isEnabled: Bool
        let rule: ResolvedRule
        let activityPingKey: String?
        let needsAsyncSenderResolve: Bool
        let needsAsyncPIDResolve: Bool
    }

    @inline(__always)
    private func lookupOrScheduleResolution(
        senderID: UInt64?,
        sourcePID: pid_t,
        isContinuous: Bool
    ) -> LookupResult {
        state.withLock { s in
            guard s.isEnabled else {
                return LookupResult(
                    isEnabled: false,
                    rule: .passthrough,
                    activityPingKey: nil,
                    needsAsyncSenderResolve: false,
                    needsAsyncPIDResolve: false
                )
            }

            let now = CFAbsoluteTimeGetCurrent()

            if let senderID, let cached = s.senderCache[senderID] {
                let ping = checkAndRecordActivity(&s, key: cached.deviceKey, now: now)
                return LookupResult(
                    isEnabled: true,
                    rule: cached.rule,
                    activityPingKey: ping,
                    needsAsyncSenderResolve: false,
                    needsAsyncPIDResolve: false
                )
            }

            if senderID == nil, sourcePID > 0, let cached = s.pidCache[sourcePID] {
                let ping = checkAndRecordActivity(&s, key: cached.deviceKey, now: now)
                return LookupResult(
                    isEnabled: true,
                    rule: cached.rule,
                    activityPingKey: ping,
                    needsAsyncSenderResolve: false,
                    needsAsyncPIDResolve: false
                )
            }

            var needsSender = false
            var needsPID = false
            if let senderID {
                if !s.pendingSenderLookups.contains(senderID) {
                    s.pendingSenderLookups.insert(senderID)
                    needsSender = true
                }
            } else if sourcePID > 0 {
                if !s.pendingPIDLookups.contains(sourcePID) {
                    s.pendingPIDLookups.insert(sourcePID)
                    needsPID = true
                }
            }

            let fallbackKey = isContinuous ? "fallback:trackpad" : "fallback:mouse"
            let fallbackRule = s.rulesByKey[fallbackKey] ?? .passthrough
            return LookupResult(
                isEnabled: true,
                rule: fallbackRule,
                activityPingKey: nil,
                needsAsyncSenderResolve: needsSender,
                needsAsyncPIDResolve: needsPID
            )
        }
    }

    @inline(__always)
    private func checkAndRecordActivity(_ s: inout EngineState, key: String, now: CFAbsoluteTime) -> String? {
        let last = s.lastActivityPing[key] ?? 0
        if now - last >= 0.45 {
            s.lastActivityPing[key] = now
            return key
        }
        return nil
    }

    private func resolveAndCache(senderID: UInt64?, sourcePID: pid_t, isContinuous: Bool) {
        let metadata = resolver.resolveSource(
            senderID: senderID,
            sourcePID: sourcePID,
            isContinuous: isContinuous
        )

        state.withLock { s in
            let rule = s.rulesByKey[metadata.key] ?? ResolvedRule(
                deviceKey: metadata.key,
                mode: .unchanged,
                stepSizeEnabled: false,
                stepSize: 3
            )
            let entry = CacheEntry(deviceKey: metadata.key, rule: rule)
            if let senderID {
                s.senderCache[senderID] = entry
                s.pendingSenderLookups.remove(senderID)
            } else if sourcePID > 0 {
                s.pidCache[sourcePID] = entry
                s.pendingPIDLookups.remove(sourcePID)
            }
        }

        onDeviceDiscovered?(metadata)
        onDeviceActivity?(metadata.key)
    }
}

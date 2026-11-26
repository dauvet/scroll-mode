import Foundation
import Testing
@testable import ScrollModeCore

@Suite("ScrollMath & Store Tests")
struct ScrollModeTests {
    @Test("Unchanged mode leaves deltas unmodified regardless of system inversion")
    func unchangedPassthrough() {
        let sample = ScrollEventSample(
            deltaAxis1: -2,
            fixedPtDeltaAxis1: -2.5,
            pointDeltaAxis1: -25,
            deltaAxis2: 1,
            fixedPtDeltaAxis2: 1.25,
            pointDeltaAxis2: 12,
            isContinuous: true,
            isDirectionInvertedFromDevice: true
        )
        let rule = ResolvedRule(deviceKey: "trackpad", mode: .unchanged, stepSizeEnabled: false, stepSize: 3)
        let result = ScrollMath.transform(sample: sample, rule: rule)

        #expect(result.modified == false)
        #expect(result.deltaAxis1 == -2)
        #expect(result.fixedPtDeltaAxis1 == -2.5)
        #expect(result.pointDeltaAxis1 == -25)
        #expect(result.deltaAxis2 == 1)
    }

    @Test("Classic mode inverts when system Natural scrolling is active, preserves when system is Classic")
    func classicModeBehavior() {
        let naturalSample = ScrollEventSample(
            deltaAxis1: 1,
            fixedPtDeltaAxis1: 1.5,
            pointDeltaAxis1: 15,
            deltaAxis2: -1,
            fixedPtDeltaAxis2: -0.5,
            pointDeltaAxis2: -5,
            isContinuous: true,
            isDirectionInvertedFromDevice: true
        )
        let rule = ResolvedRule(deviceKey: "mouse", mode: .classic, stepSizeEnabled: false, stepSize: 3)
        let inverted = ScrollMath.transform(sample: naturalSample, rule: rule)

        #expect(inverted.modified == true)
        #expect(inverted.deltaAxis1 == -1)
        #expect(inverted.fixedPtDeltaAxis1 == -1.5)
        #expect(inverted.pointDeltaAxis1 == -15)
        #expect(inverted.deltaAxis2 == 1)
        #expect(inverted.fixedPtDeltaAxis2 == 0.5)
        #expect(inverted.pointDeltaAxis2 == 5)

        let alreadyClassic = ScrollEventSample(
            deltaAxis1: 1,
            fixedPtDeltaAxis1: 1.5,
            pointDeltaAxis1: 15,
            deltaAxis2: 0,
            fixedPtDeltaAxis2: 0,
            pointDeltaAxis2: 0,
            isContinuous: true,
            isDirectionInvertedFromDevice: false
        )
        let kept = ScrollMath.transform(sample: alreadyClassic, rule: rule)
        #expect(kept.modified == false)
    }

    @Test("Natural mode inverts only when system Natural scrolling is off")
    func naturalModeBehavior() {
        let classicSample = ScrollEventSample(
            deltaAxis1: 3,
            fixedPtDeltaAxis1: 3.0,
            pointDeltaAxis1: 30,
            deltaAxis2: 0,
            fixedPtDeltaAxis2: 0,
            pointDeltaAxis2: 0,
            isContinuous: true,
            isDirectionInvertedFromDevice: false
        )
        let rule = ResolvedRule(deviceKey: "trackpad", mode: .natural, stepSizeEnabled: false, stepSize: 3)
        let result = ScrollMath.transform(sample: classicSample, rule: rule)

        #expect(result.modified == true)
        #expect(result.deltaAxis1 == -3)
        #expect(result.fixedPtDeltaAxis1 == -3.0)
        #expect(result.pointDeltaAxis1 == -30)
    }

    @Test("Discrete step size overrides wheel magnitude and respects direction")
    func discreteStepSizeOverride() {
        let discreteWheel = ScrollEventSample(
            deltaAxis1: 1,
            fixedPtDeltaAxis1: 0.4,
            pointDeltaAxis1: 4,
            deltaAxis2: 0,
            fixedPtDeltaAxis2: 0,
            pointDeltaAxis2: 0,
            isContinuous: false,
            isDirectionInvertedFromDevice: true
        )
        let rule = ResolvedRule(deviceKey: "wheel", mode: .classic, stepSizeEnabled: true, stepSize: 5)
        let result = ScrollMath.transform(sample: discreteWheel, rule: rule)

        #expect(result.modified == true)
        #expect(result.deltaAxis1 == -5)
        #expect(result.fixedPtDeltaAxis1 == -5.0)
        #expect(result.pointDeltaAxis1 == -50)
        #expect(result.deltaAxis2 == 0)
    }

    @Test("Continuous device ignores stepSizeEnabled")
    func continuousIgnoresStepSize() {
        let profile = DeviceProfile(
            id: "tp",
            name: "Trackpad",
            kind: .trackpad,
            isContinuous: true,
            mode: .natural,
            stepSizeEnabled: true,
            stepSize: 7
        )
        #expect(profile.resolvedRule.stepSizeEnabled == false)
    }

    @Test("Axis flags allow vertical-only reversal")
    func verticalOnlyReversal() {
        let sample = ScrollEventSample(
            deltaAxis1: 2,
            fixedPtDeltaAxis1: 2.0,
            pointDeltaAxis1: 20,
            deltaAxis2: 1,
            fixedPtDeltaAxis2: 1.0,
            pointDeltaAxis2: 10,
            isContinuous: true,
            isDirectionInvertedFromDevice: true
        )
        let rule = ResolvedRule(
            deviceKey: "mouse",
            mode: .classic,
            stepSizeEnabled: false,
            stepSize: 3,
            reverseVertical: true,
            reverseHorizontal: false
        )
        let result = ScrollMath.transform(sample: sample, rule: rule)

        #expect(result.modified == true)
        #expect(result.deltaAxis1 == -2)
        #expect(result.deltaAxis2 == 1)
        #expect(result.pointDeltaAxis2 == 10)
    }

    @Test("PreferencesStore round-trips preferences")
    func preferencesPersistence() {
        let suiteName = "com.scrollmode.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PreferencesStore(defaults: defaults)
        let device = DeviceProfile(
            id: "hid:mouse:046d:c077:usb:logitech",
            name: "Logitech Mouse",
            customName: "Desk Mouse",
            kind: .mouse,
            isContinuous: false,
            mode: .classic,
            stepSizeEnabled: true,
            stepSize: 4
        )
        let prefs = AppPreferences(isEnabled: true, showInMenuBar: false, devices: [device])
        store.save(prefs)

        let loaded = store.load()
        #expect(loaded == prefs)
    }

    @Test("HIDEventBridge resolves CoreGraphics & IOKit symbols")
    func hidBridgeAvailable() {
        #expect(HIDEventBridge.shared.isAvailable == true)
    }
}

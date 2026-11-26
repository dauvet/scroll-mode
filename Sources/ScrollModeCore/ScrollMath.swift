import Foundation

/// Snapshot of a scroll wheel CGEvent's relevant delta and metadata fields.
public struct ScrollEventSample: Sendable, Equatable {
    public let deltaAxis1: Int64
    public let fixedPtDeltaAxis1: Double
    public let pointDeltaAxis1: Int64
    public let deltaAxis2: Int64
    public let fixedPtDeltaAxis2: Double
    public let pointDeltaAxis2: Int64
    public let isContinuous: Bool
    public let isDirectionInvertedFromDevice: Bool

    var hasMovement: Bool {
        deltaAxis1 != 0 || fixedPtDeltaAxis1 != 0 || pointDeltaAxis1 != 0 ||
            deltaAxis2 != 0 || fixedPtDeltaAxis2 != 0 || pointDeltaAxis2 != 0
    }

    public init(
        deltaAxis1: Int64,
        fixedPtDeltaAxis1: Double,
        pointDeltaAxis1: Int64,
        deltaAxis2: Int64,
        fixedPtDeltaAxis2: Double,
        pointDeltaAxis2: Int64,
        isContinuous: Bool,
        isDirectionInvertedFromDevice: Bool
    ) {
        self.deltaAxis1 = deltaAxis1
        self.fixedPtDeltaAxis1 = fixedPtDeltaAxis1
        self.pointDeltaAxis1 = pointDeltaAxis1
        self.deltaAxis2 = deltaAxis2
        self.fixedPtDeltaAxis2 = fixedPtDeltaAxis2
        self.pointDeltaAxis2 = pointDeltaAxis2
        self.isContinuous = isContinuous
        self.isDirectionInvertedFromDevice = isDirectionInvertedFromDevice
    }
}

/// Transformed deltas produced by `ScrollMath`.
public struct ScrollEventResult: Sendable, Equatable {
    public let modified: Bool
    public let deltaAxis1: Int64
    public let fixedPtDeltaAxis1: Double
    public let pointDeltaAxis1: Int64
    public let deltaAxis2: Int64
    public let fixedPtDeltaAxis2: Double
    public let pointDeltaAxis2: Int64
}

/// Pure, allocation-free scroll delta transformation logic.
public enum ScrollMath {
    private static let discretePointsPerLine: Int64 = 10

    @inline(__always)
    public static func shouldInvertDirection(
        mode: ScrollDirectionMode,
        isDirectionInvertedFromDevice: Bool
    ) -> Bool {
        switch mode {
        case .unchanged:
            return false
        case .natural:
            return !isDirectionInvertedFromDevice
        case .classic:
            return isDirectionInvertedFromDevice
        }
    }

    @inline(__always)
    public static func transform(sample: ScrollEventSample, rule: ResolvedRule) -> ScrollEventResult {
        let invertDirection = shouldInvertDirection(
            mode: rule.mode,
            isDirectionInvertedFromDevice: sample.isDirectionInvertedFromDevice
        )
        return transform(sample: sample, rule: rule, invertDirection: invertDirection)
    }

    @inline(__always)
    static func transform(
        sample: ScrollEventSample,
        rule: ResolvedRule,
        invertDirection: Bool
    ) -> ScrollEventResult {
        let invertAxis1 = invertDirection && rule.reverseVertical
        let invertAxis2 = invertDirection && rule.reverseHorizontal

        if !sample.isContinuous && rule.stepSizeEnabled {
            let step = Int64(min(max(rule.stepSize, 1), 20))

            let (d1, f1, p1) = applyDiscreteStep(
                delta: sample.deltaAxis1,
                fixedPt: sample.fixedPtDeltaAxis1,
                point: sample.pointDeltaAxis1,
                step: step,
                invert: invertAxis1
            )
            let (d2, f2, p2) = applyDiscreteStep(
                delta: sample.deltaAxis2,
                fixedPt: sample.fixedPtDeltaAxis2,
                point: sample.pointDeltaAxis2,
                step: step,
                invert: invertAxis2
            )

            return ScrollEventResult(
                modified: true,
                deltaAxis1: d1,
                fixedPtDeltaAxis1: f1,
                pointDeltaAxis1: p1,
                deltaAxis2: d2,
                fixedPtDeltaAxis2: f2,
                pointDeltaAxis2: p2
            )
        }

        if !invertAxis1 && !invertAxis2 {
            return ScrollEventResult(
                modified: false,
                deltaAxis1: sample.deltaAxis1,
                fixedPtDeltaAxis1: sample.fixedPtDeltaAxis1,
                pointDeltaAxis1: sample.pointDeltaAxis1,
                deltaAxis2: sample.deltaAxis2,
                fixedPtDeltaAxis2: sample.fixedPtDeltaAxis2,
                pointDeltaAxis2: sample.pointDeltaAxis2
            )
        }

        return ScrollEventResult(
            modified: true,
            deltaAxis1: invertAxis1 ? -sample.deltaAxis1 : sample.deltaAxis1,
            fixedPtDeltaAxis1: invertAxis1 ? negateZeroSafe(sample.fixedPtDeltaAxis1) : sample.fixedPtDeltaAxis1,
            pointDeltaAxis1: invertAxis1 ? -sample.pointDeltaAxis1 : sample.pointDeltaAxis1,
            deltaAxis2: invertAxis2 ? -sample.deltaAxis2 : sample.deltaAxis2,
            fixedPtDeltaAxis2: invertAxis2 ? negateZeroSafe(sample.fixedPtDeltaAxis2) : sample.fixedPtDeltaAxis2,
            pointDeltaAxis2: invertAxis2 ? -sample.pointDeltaAxis2 : sample.pointDeltaAxis2
        )
    }

    @inline(__always)
    private static func applyDiscreteStep(
        delta: Int64,
        fixedPt: Double,
        point: Int64,
        step: Int64,
        invert: Bool
    ) -> (Int64, Double, Int64) {
        let sign: Int64
        if delta != 0 {
            sign = delta > 0 ? 1 : -1
        } else if fixedPt != 0 {
            sign = fixedPt > 0 ? 1 : -1
        } else if point != 0 {
            sign = point > 0 ? 1 : -1
        } else {
            return (0, 0.0, 0)
        }

        let finalSign = invert ? -sign : sign
        let newDelta = finalSign * step
        return (newDelta, Double(newDelta), newDelta * discretePointsPerLine)
    }

    @inline(__always)
    private static func negateZeroSafe(_ value: Double) -> Double {
        value == 0 ? 0.0 : -value
    }
}

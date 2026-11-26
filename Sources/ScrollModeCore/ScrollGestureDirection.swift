import CoreGraphics

/// Keeps the direction decision stable from the first moving event through momentum.
struct ScrollGestureDirection: Sendable {
    struct Direction: Sendable {
        let rule: ResolvedRule
        let isInvertedFromDevice: Bool
    }

    private var direct: (direction: Direction, timestamp: CGEventTimestamp)?
    private var momentum: Direction?

    mutating func direction(
        for phase: CGScrollPhase?,
        momentumPhase: CGMomentumScrollPhase?,
        timestamp: CGEventTimestamp,
        hasMovement: Bool,
        current: Direction
    ) -> Direction {
        switch momentumPhase {
        case .begin, .continuous:
            let ongoing = momentumPhase == .continuous ? momentum : nil
            let inherited = ongoing ?? recentDirectDirection(at: timestamp) ?? current
            momentum = inherited
            direct = nil
            return inherited
        case .end:
            let inherited = momentum ?? current
            momentum = nil
            return inherited
        default:
            break
        }

        switch phase {
        case .began:
            direct = nil
            momentum = nil
        case .cancelled:
            let inherited = direct?.direction ?? current
            direct = nil
            return inherited
        case .changed, .ended:
            break
        default:
            return current
        }

        let inherited = direct?.direction ?? current
        if direct != nil || hasMovement {
            direct = (inherited, timestamp)
        }
        return inherited
    }

    private func recentDirectDirection(at timestamp: CGEventTimestamp) -> Direction? {
        // A momentum stream may start just after the physical gesture ends.
        // Drop an old decision if the tap missed the transition between gestures.
        guard let direct, timestamp >= direct.timestamp,
              timestamp - direct.timestamp <= 1_000_000_000 else {
            return nil
        }
        return direct.direction
    }
}

import CoreGraphics
import Foundation

// MARK: - Apple Photos-Grade Analytical Spring & Rubber-Band Viewport Physics (120Hz ProMotion Ready)

/// Pure 1D analytical damped harmonic oscillator matching Apple's first-party Photos / SwiftUI spring curve.
/// Supports mid-flight retargeting with continuous velocity preservation (zero hitching when interrupted).
public struct AppleSpring1D: Equatable, Sendable {
    public var value: CGFloat
    public var target: CGFloat
    public var velocity: CGFloat
    /// Natural response time in seconds (Apple Photos zoom/bounce ≈ 0.30–0.36s).
    public var response: CGFloat
    /// Damping ratio: 1.0 = critically damped, 0.86–0.92 = subtle crisp Apple tactile feel.
    public var dampingRatio: CGFloat

    public init(
        value: CGFloat,
        target: CGFloat? = nil,
        velocity: CGFloat = 0,
        response: CGFloat = 0.32,
        dampingRatio: CGFloat = 0.88
    ) {
        self.value = value
        self.target = target ?? value
        self.velocity = velocity
        self.response = max(response, 0.05)
        self.dampingRatio = min(max(dampingRatio, 0.3), 1.5)
    }

    public var isSettled: Bool {
        abs(value - target) < 0.0008 && abs(velocity) < 0.002
    }

    /// Advances the spring by `dt` seconds using an exact closed-form analytical solution
    /// (unconditionally stable at 60Hz, 120Hz ProMotion, or variable frame times).
    public mutating func step(dt rawDt: CGFloat) {
        let dt = min(max(rawDt, 0.0001), 0.05)
        let x0 = value - target
        let v0 = velocity

        let omega0 = (2.0 * CGFloat.pi) / response
        let zeta = dampingRatio

        let x: CGFloat
        let v: CGFloat

        if zeta < 0.9999 {
            // Underdamped (classic Apple spring with imperceptible velvet settle)
            let omegaD = omega0 * sqrt(max(1.0 - zeta * zeta, 0.0001))
            let decay = exp(-zeta * omega0 * dt)
            let c1 = x0
            let c2 = (v0 + zeta * omega0 * x0) / omegaD
            let cosT = cos(omegaD * dt)
            let sinT = sin(omegaD * dt)
            x = decay * (c1 * cosT + c2 * sinT)
            v = decay * (
                (c2 * omegaD - c1 * zeta * omega0) * cosT
                - (c1 * omegaD + c2 * zeta * omega0) * sinT
            )
        } else {
            // Critically damped (zero overshoot)
            let decay = exp(-omega0 * dt)
            let c1 = x0
            let c2 = v0 + omega0 * x0
            x = decay * (c1 + c2 * dt)
            v = decay * (c2 - omega0 * (c1 + c2 * dt))
        }

        value = target + x
        velocity = v

        if isSettled {
            value = target
            velocity = 0
        }
    }

    public mutating func snapToTarget() {
        value = target
        velocity = 0
    }
}

/// Unified Apple Photos rubber-band damping, elastic zoom limits, and inertial pan decay utilities.
public enum AppleSpringViewportPhysics {
    /// Standard Apple UIScrollView / Photos rubber-band coefficient (`c = 0.55`).
    public static let rubberBandCoefficient: CGFloat = 0.55

    /// Applies Apple's asymptotic rubber-band resistance when `offset` exceeds `[minVal, maxVal]`.
    public static func rubberBandClamp(
        value: CGFloat,
        min minVal: CGFloat,
        max maxVal: CGFloat,
        dimension: CGFloat
    ) -> CGFloat {
        let dim = max(dimension, 60.0)
        if value < minVal {
            let overscroll = minVal - value
            let damped = (1.0 - (1.0 / ((overscroll * rubberBandCoefficient / dim) + 1.0))) * dim
            return minVal - damped
        }
        if value > maxVal {
            let overscroll = value - maxVal
            let damped = (1.0 - (1.0 / ((overscroll * rubberBandCoefficient / dim) + 1.0))) * dim
            return maxVal + damped
        }
        return value
    }

    /// Computes elastic zoom resistance in log-space so pinching below `minZoom` (down to ~0.68x)
    /// or above `maxZoom` feels tactile and softly resists before springing back on finger release.
    public static func rubberBandZoom(
        rawZoom: CGFloat,
        minZoom: CGFloat,
        maxZoom: CGFloat
    ) -> CGFloat {
        let safeRaw = max(rawZoom, 0.05)
        if safeRaw < minZoom {
            let logOver = log(minZoom / safeRaw)
            let maxLogSpan: CGFloat = 0.42 // ~0.66x visual floor at infinite pinch
            let damped = (1.0 - (1.0 / ((logOver * 0.65 / maxLogSpan) + 1.0))) * maxLogSpan
            return minZoom * exp(-damped)
        }
        if safeRaw > maxZoom {
            let logOver = log(safeRaw / maxZoom)
            let maxLogSpan: CGFloat = 0.35 // ~1.42x elastic stretch above max zoom
            let damped = (1.0 - (1.0 / ((logOver * 0.65 / maxLogSpan) + 1.0))) * maxLogSpan
            return maxZoom * exp(damped)
        }
        return safeRaw
    }

    /// Exponential velocity decay for post-drag inertial pan glide (Apple normal scroll deceleration).
    /// Returns updated velocity after `dt` seconds.
    public static func decayVelocity(_ velocity: CGPoint, dt: CGFloat, decelerationPerSecond: CGFloat = 6.2) -> CGPoint {
        let factor = exp(-decelerationPerSecond * min(max(dt, 0.0001), 0.05))
        let next = CGPoint(x: velocity.x * factor, y: velocity.y * factor)
        if hypot(next.x, next.y) < 12.0 {
            return .zero
        }
        return next
    }
}

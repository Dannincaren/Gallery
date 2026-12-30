import Foundation

/// Fallback when macOS location assistance is disabled. Count complete
/// reversals, not accumulated distance or events from a high-rate mouse.
public struct PointerShake {
    private static let minimumStroke = 160.0
    private static let maximumStrokeTime = 0.21
    private static let gestureWindow = 0.48
    private static let minimumTravel = 570.0
    private typealias Sample = (x: Double, y: Double, time: Double)
    private var extreme: Sample?
    private var direction: (x: Double, y: Double)?
    private var midpoint: Sample?
    private var previousPeak: Sample?
    private var earlierPeak: Sample?
    private var lastSample = -Double.infinity
    private var triggered = -Double.infinity
    public init() {}
    public mutating func reset() { self = PointerShake() }

    private mutating func begin(at point: Sample?) {
        extreme = point
        direction = nil
        midpoint = nil
        previousPeak = nil
        earlierPeak = nil
    }

    /// Clicks and drags break a candidate without cutting off a visible pulse.
    public mutating func interrupt() { begin(at: nil) }

    public mutating func observe(x: Double, y: Double, at time: Double) {
        guard x.isFinite, y.isFinite, time.isFinite, time > lastSample else { return }
        lastSample = time
        guard time - triggered >= 0.65 else { return }
        let point = (x, y, time)
        guard let peak = extreme, time - peak.time <= Self.maximumStrokeTime else {
            begin(at: point)
            return
        }
        let dx = x - peak.x, dy = y - peak.y
        guard let axis = direction else {
            // The first sample may be near the middle of a deliberate swing.
            let distance = hypot(dx, dy)
            if distance >= Self.minimumStroke / 2 {
                direction = (dx / distance, dy / distance)
                extreme = point
            }
            return
        }
        let along = dx * axis.x + dy * axis.y
        let across = abs(dx * axis.y - dy * axis.x)
        // Check the return path, not just its endpoints. Circles can reach
        // opposite extremes quickly but veer sideways as they round each end.
        if across > max(32, abs(along) * 0.42) {
            begin(at: point)
            return
        }
        if along > 0 { extreme = point; midpoint = nil; return }
        if midpoint == nil, along <= -Self.minimumStroke / 2 { midpoint = point }
        guard along <= -Self.minimumStroke else { return }
        // A shallow loop can reach both ends inside the corridor. Its midpoint
        // still bows away from the straight line joining the two ends.
        if let mid = midpoint,
           abs((mid.x - peak.x) * dy - (mid.y - peak.y) * dx) > 0.11 * (dx * dx + dy * dy) {
            begin(at: point)
            return
        }
        // Two returns can be ordinary target correction. Verify the last
        // three strokes span a sustained, broad gesture before enlarging.
        if let a = earlierPeak, let b = previousPeak,
           time - a.time <= Self.gestureWindow {
            // The final stroke may still be moving. Do not discard it at
            // the first 160-point sample on a high-rate device.
            let completed = hypot(b.x - a.x, b.y - a.y) + hypot(peak.x - b.x, peak.y - b.y)
            guard completed - along >= Self.minimumTravel else { return }
            triggered = time
            begin(at: nil)
            return
        }
        midpoint = nil
        earlierPeak = previousPeak
        previousPeak = peak
        let length = hypot(dx, dy)
        direction = (dx / length, dy / length)
        extreme = point
    }
    public func scale(at time: Double) -> Double {
        let elapsed = time - triggered
        guard elapsed >= 0, elapsed < 0.65 else { return 1 }
        if elapsed < 0.08 { let t = elapsed / 0.08; return 2 - pow(1 - t, 3) }
        if elapsed > 0.4 { let t = (elapsed - 0.4) / 0.25; return 2 - t * t * (3 - 2 * t) }
        return 2
    }
    public func nextDeadline(at time: Double) -> Double? {
        let elapsed = time - triggered
        guard elapsed >= 0, elapsed < 0.65 else { return nil }
        if elapsed >= 0.08 && elapsed < 0.4 { return triggered + 0.4 }
        return min(triggered + 0.65, time + 1.0 / 60)
    }
}

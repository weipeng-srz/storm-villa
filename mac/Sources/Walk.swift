import Foundation

// Deterministic walk for capture and input regression. Start with a fresh
// Player on the terrace. This drives the same axes and look deltas as
// live control. Never write a camera pose or skip the collision solver.
final class Walk {
    static let duration: Float = 56
    private var time = 0.0
    var elapsed: Float { Float(time) }
    var finished: Bool { elapsed >= Self.duration }

    private struct Key {
        let time: Double, value: SIMD2<Double>
        init(_ t: Double, _ a: Double, _ b: Double) { time = t; value = SIMD2(a, b) }
    }

    // World-space walking targets in metres. Stay on the stone side of
    // the diagonal pool edge and line up with both flights and the doors.
    private static let path = [
        Key(13, 5.59, 14.03),
        Key(15, 4.59, 14.03),
        Key(20, 4.59, 8.52),
        Key(22, 4.59, 8.52),
        Key(30.5, 8.95, -0.58),
        Key(34, 5.54, -1.92),
        Key(38.5, 5.54, -5.90),
        Key(42.4, 9.075, -8.10),
        Key(48, 9.075, -14.26)
    ]

    // Head and feet move independently. Pause to examine the pool and
    // wait for the entry to close while looking back through the glazing.
    private static let gaze = [
        Key(10, asin(0.37), 0),
        Key(13, 0, -0.125),
        Key(15, 0, -0.175),
        Key(19.7, 0.85, -0.48),
        Key(22, 1.06, -0.51),
        Key(26.5, 0.82, -0.35),
        Key(30.5, 0.28, -0.10),
        Key(33.6, 0.08, 0.10),
        Key(37.7, -0.14, 0.01),
        Key(40.2, -0.65, 0.02),
        Key(42.4, -0.05, 0),
        Key(47.5, 0.03, -0.012),
        Key(53, 2.69, -0.024)
    ]

    private func sample(_ keys: [Key], _ t: Double, walking: Bool) -> SIMD2<Double> {
        if t <= keys[0].time { return keys[0].value }
        for i in 1..<keys.count where t <= keys[i].time {
            let a = keys[i-1], b = keys[i], d = b.time - a.time
            let u = (t - a.time) / d
            let k: Double
            if walking {
                // Integrated trapezoid. Ease off before a turn and cruise
                // at an even pace between turns.
                let r = min(0.5, 0.4 / d)
                if u < r { k = u * u / (2 * r * (1 - r)) }
                else if u > 1 - r { k = 1 - (1 - u) * (1 - u) / (2 * r * (1 - r)) }
                else { k = (u - r * 0.5) / (1 - r) }
            } else {
                k = u * u * (3 - 2 * u)
            }
            return a.value + (b.value - a.value) * k
        }
        return keys[keys.count-1].value
    }

    func advance(_ p: Player, _ dt: Float) {
        let delta = max(0, Double(dt)), start = time
        time = min(Double(Self.duration), time + delta)
        var input = Inputs()
        if delta > 0 && time > 10.00001 {
            let aim = sample(Self.gaze, time, walking: false)
            let c = cos(aim.x), s = sin(aim.x)
            let movement = sample(Self.path, time, walking: true) - sample(Self.path, start, walking: true)
            let stick = movement / (delta * Navigation.walkSpeed)
            input.x = Float(c * stick.x - s * stick.y)
            input.z = Float(s * stick.x + c * stick.y)
            input.pan = (Float(aim.x) - p.state.yaw) / p.state.zoom
            input.tilt = (Float(aim.y) - p.state.pitch) / p.state.zoom
        }
        p.input = input
        p.advance(Float(delta))
    }
}

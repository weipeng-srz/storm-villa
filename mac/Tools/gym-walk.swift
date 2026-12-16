// swiftc -O -module-cache-path .mac-build/modules mac/Sources/{Navigation,Player,World}.swift mac/Tools/gym-walk.swift -o .mac-build/gym-walk
// .mac-build/gym-walk mac/Resources
// .mac-build/gym-walk .mac-build/scenery --check-mesh
import Foundation

// Exercise ordinary input and acceleration all the way from the foot of
// the stair to the new room, without teleports or a test-only collision API.
private final class Walker {
    let sim: Navigation
    let hz: Int, fast: Bool
    var state = PlayerState()
    var count = 0
    var metres: Float = 0
    var dt: Float { 1 / Float(hz) }
    var speed: Float { fast ? 4.3 : 1.50 }
    var x: Float { state.position.x }
    var z: Float { state.position.z }

    init(_ root: URL, _ hz: Int, _ fast: Bool) throws {
        sim = try Navigation(at: root)
        self.hz = hz
        self.fast = fast
        sim.action("snap", 17)
        state = sim.advance(0, Inputs())
    }

    private func require(_ condition: Bool, _ reason: String) throws {
        if !condition {
            throw Failure("\(reason), \(hz) Hz, fast=\(fast), frame \(count), \(state.position), floor \(state.floor)")
        }
    }

    private func frame(_ input: Inputs) throws {
        let start = state.position
        state = sim.advance(dt, input)
        let distance = hypot(state.position.x - start.x, state.position.z - start.z)
        try require(distance <= speed * dt + 0.00001, "Discontinuous movement")
        try require(abs(state.position.y - start.y) < 0.19, "Vertical discontinuity")
        try require(!state.touring, "Unexpected camera transition")
        if state.floor == 1 && z >= 18.78 {
            try require(state.place == 19 && state.air.y == 1 && state.air.z == 1, "Wrong shelter")
        }
        metres += distance
        count += 1
    }

    private func release() throws {
        for _ in 0..<(hz / 2) { try frame(Inputs()) }
    }

    private func walk(_ endX: Float, _ endZ: Float) throws {
        // A released key coasts by the integral of the velocity decay.
        let stopAt = speed * (1 / 21.4 + dt * 0.5)
        let limit = count + (2 + Int(hypot(x - endX, z - endZ) / speed)) * hz
        while hypot(x - endX, z - endZ) > stopAt && count < limit {
            let heading = atan2(x - endX, z - endZ)
            try frame(Inputs(z: -1, pan: heading - state.yaw, fast: fast))
        }
        try release()
        try require(hypot(x - endX, z - endZ) < 0.10, "Unable to reach (\(endX), \(endZ))")
    }

    private func push(_ dx: Float, _ dz: Float, seconds: Float = 1.4) throws {
        let heading = atan2(-dx, -dz)
        for _ in 0..<Int(Float(hz) * seconds * (fast ? 1 : 1.5)) {
            try frame(Inputs(z: -1, pan: heading - state.yaw, fast: fast))
        }
        try release()
    }

    func test() throws {
        try walk(19.65, -19.10)
        try require(state.floor == 1, "Climb")
        try walk(22.62, -19.10)
        try walk(22.62, 17.92)
        // Both sides of the upper door are narrower than the hall itself.
        try walk(22.024, 17.92)
        try push(0, 1)
        try require(z < 18.58, "Left reveal")
        try walk(22.62, 17.92)
        try walk(23.265, 17.92)
        try push(0, 1)
        try require(z < 18.58, "Right reveal")
        try walk(22.62, 17.92)
        try walk(22.62, 20.04)
        try require(state.place == 19 && abs(state.position.y - 6.14) < 0.012, "Gym floor")
        try walk(21.32, 20.92)
        try push(-1, 0)
        try require(x >= 20.379 && x < 20.45, "Free weights")
        try walk(21.32, 22.40)
        try push(1, 0)
        try require(x > 22.32 && x <= 22.391, "Cable machine")
        try walk(21.32, 23.56)
        try push(-1, 0)
        try require(x >= 18.949 && x < 19.02, "Treadmill")
        try walk(20.47, 23.57)
        try push(0, 1)
        try require(z > 25.74 && z <= 25.811, "South glass")
        try walk(20.48, 24.82)
        try push(-1, 0, seconds: 2.5)
        try require(x >= 15.874 && x < 15.94, "West glass")
        try walk(20.48, 24.82)
        try walk(21.69, 22.24)
        try push(0, -1, seconds: 1.9)
        try require(z >= 18.989 && z < 19.06, "Studio partition")
        try walk(22.62, 19.38)
        try walk(22.62, 14.835)
        try walk(21.31, 14.835)
        try require(state.place == 16 && state.floor == 1, "Studio access")
        try walk(22.62, 14.835)
        try walk(22.62, -19.10)
        try walk(19.65, -19.10)
        try walk(19.65, -12.16)
        try require(state.floor == 0, "Descent")
        try walk(22.62, -12.16)
        try walk(22.62, 17.92)
        try push(0, 1)
        try require(z <= 18.361 && state.floor == 0 && state.place == 17, "Ground-floor end wall")
        print("Gym walk", hz, "Hz", fast ? "running" : "walking", count, "frames", Int(metres), "m")
    }
}

@main enum GymCheck {
    // Independently intersect the baked world-space triangles with short
    // (+Z) probes, including glass. This catches an intact end panel even
    // if the navigation-only test above can pass straight through it.
    static func mesh(_ folder: URL) throws {
        let world = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("scene.json")))
        guard world.locations.count == 20 else { throw Failure("Missing gym in baked scene") }
        let vertices = try Data(contentsOf: folder.appendingPathComponent("vertices.dat"), options: .mappedIfSafe)
        let triangles = try Data(contentsOf: folder.appendingPathComponent("triangles.dat"), options: .mappedIfSafe)
        let probes = (0...12).flatMap { i in
            (0...11).map { j in SIMD2<Float>(21.98 + 1.36 * Float(i) / 12, 4.54 + 2.29 * Float(j) / 11) }
        }
        let controls: [SIMD2<Float>] = [[22.62, 2.66], [21.8, 6.14], [23.46, 6.14], [22.62, 7.18]]
        // Sample the full walkable volume across the courtyard, including
        // clear materials so that lingering glass also fails the test.
        let court = (0...25).flatMap { i in
            (0...8).map { j in SIMD2<Float>(1.53 + 0.2 * Float(i), 1.06 + 0.2 * Float(j)) }
        }
        var blocked = Set<SIMD2<Float>>()

        try vertices.withUnsafeBytes { storage in
            try triangles.withUnsafeBytes { index in
                func point(_ i: Int) -> Vec3 {
                    let base = Int(index.load(fromByteOffset: i * 4, as: UInt32.self)) * world.stride
                    return Vec3(storage.load(fromByteOffset: base, as: Float.self),
                                storage.load(fromByteOffset: base + 4, as: Float.self),
                                storage.load(fromByteOffset: base + 8, as: Float.self))
                }
                func check(_ label: String, x: ClosedRange<Float>, z: ClosedRange<Float>,
                           probes: [SIMD2<Float>], controls: [SIMD2<Float>] = []) throws {
                    for batch in world.groups where batch.hi[0] >= x.lowerBound && batch.lo[0] <= x.upperBound
                        && batch.hi[2] >= z.lowerBound && batch.lo[2] <= z.upperBound {
                        for i in stride(from: batch.first, to: batch.first + batch.count, by: 3) {
                            let a = point(i), b = point(i + 1), c = point(i + 2)
                            if max(a.z, b.z, c.z) < z.lowerBound || min(a.z, b.z, c.z) > z.upperBound
                                || max(a.x, b.x, c.x) < x.lowerBound || min(a.x, b.x, c.x) > x.upperBound { continue }
                            let u = b - a, v = c - a, det = u.x * v.y - v.x * u.y
                            if abs(det) < 1e-8 { continue }
                            func hit(_ p: SIMD2<Float>) -> Bool {
                                let x = p.x - a.x, y = p.y - a.y
                                let t = (x * v.y - y * v.x) / det, s = (u.x * y - u.y * x) / det
                                let depth = a.z + t * u.z + s * v.z
                                return t >= 0 && s >= 0 && t + s <= 1 && z.contains(depth)
                            }
                            if let p = probes.first(where: hit) { throw Failure("Blocked \(label) at \(p) by \(batch.name)") }
                            for p in controls where hit(p) { blocked.insert(p) }
                        }
                    }
                }
                try check("gym entry", x: 21.79...23.47, z: 18.43...18.91, probes: probes, controls: controls)
                try check("rain court", x: 1.48...6.58, z: -10.18 ... -6.86, probes: court)
            }
        }
        guard blocked.count == controls.count else { throw Failure("Missing jamb, lintel or lower wall at \(Set(controls).subtracting(blocked))") }
        print("Baked entry", probes.count, "clear probes and", blocked.count, "blocked controls,", court.count, "clear court probes")
    }

    static func main() {
        do {
            let path = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "mac/Resources"
            let root = URL(fileURLWithPath: path)
            for hz in [24, 60, 144] {
                for fast in [false, true] { try Walker(root, hz, fast).test() }
            }
            if CommandLine.arguments.contains("--check-mesh") { try mesh(root) }
        } catch {
            print("Gym check failed:", error)
            exit(1)
        }
    }
}

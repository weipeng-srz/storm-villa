// From storm-villa:
// swiftc -O -module-cache-path .mac-build/modules mac/Sources/{Navigation,Rest,Player,World,Forest,ForestPanels,AssetCatalog}.swift mac/Tools/navigation-check.swift -o .mac-build/navigation-check
// .mac-build/navigation-check mac/Resources
// node mac/Tools/export-paths.mjs --trace | .mac-build/navigation-check mac/Resources --compare
// Repeat with -D WALK_CHECK and mac/Sources/Walk.swift to test the capture route as well.
import Foundation

@main enum NavigationCheck {
    private struct Record: Decodable {
        let name, key: String?
        let value: Double?
        let ok, end: Bool?
        let input, state: [Float]?
    }

    private static func unpack(_ s: PlayerState) -> [Float] {
        [s.position.x, s.position.y, s.position.z, s.yaw, s.pitch, s.roll, s.zoom,
         Float(s.place), s.entry.x, s.entry.y, s.air.y, s.air.z,
         Float(s.events), s.pace, s.touring ? 1 : 0, Float(s.floor)]
    }

    private static func compare(_ root: URL) throws {
        let decoder = JSONDecoder(), sim = try Navigation(at: root)
        var section = "", commands = 0, frames = 0, events = 0, groups = 0, failed = 0
        var worst: Float = 0
        var finished = false, visited = Set<Int>()
        let names = ["u","y","v","yaw","pitch","roll","zoom","point","door","entry",
                     "indoors","shelter","events","pace","touring","floor"]
        while let line = readLine() {
            let row = try decoder.decode(Record.self, from: Data(line.utf8))
            if row.end == true { finished = true; break }
            if let name = row.name {
                section = name
                groups += 1
            } else if let key = row.key, let expected = row.ok {
                let success = sim.action(key, row.value ?? 0)
                guard success == expected else {
                    throw Failure("\(section) \(key) returned \(success), expected \(expected)")
                }
                commands += 1
            } else if let input = row.input, input.count == 7, let expected = row.state, expected.count == names.count {
                let stick = Inputs(x: input[1], z: input[2], pan: input[4], tilt: input[5], fast: input[3] != 0)
                let state = sim.advance(input[0], stick, headBob: input[6] != 0)
                let actual = unpack(state)
                events |= state.events
                visited.insert(state.place)
                frames += 1
                for i in names.indices {
                    let error = abs(actual[i] - expected[i])
                    worst = max(worst, error)
                    let discrete = i == 7 || i == 12 || i >= 14
                    if !error.isFinite || error > (discrete ? 0 : 0.00001) {
                        if failed < 8 {
                            print(section, "frame", frames, names[i], "expected", expected[i], "found", actual[i])
                        }
                        failed += 1
                    }
                }
            } else { throw Failure("Malformed trace near \(section)") }
        }
        guard finished, groups >= 34, frames >= 26_000, commands >= 167, visited == Set(0..<20) else { throw Failure("Incomplete trace") }
        guard events == 115 else { throw Failure("Incomplete event coverage \(events)") }
        guard failed == 0 else { throw Failure("\(failed) differing fields. Maximum error \(worst)") }
        print("Compared", frames, "frames ×", names.count, "fields and", commands, "actions across", groups,
              "scenarios. Peak absolute error", worst, "event mask", events)
    }

    private static func court(_ sim: Navigation, _ hz: Int) throws {
        let dt = 1 / Float(hz)
        var state = PlayerState()
        func start(_ id: Int) {
            sim.action("snap", id)
            state = sim.advance(0, Inputs())
            state = sim.advance(0, Inputs(pan: -state.yaw))
        }
        func walk(_ input: Inputs, until done: () -> Bool = { false }) throws {
            for _ in 0..<(4 * hz) {
                let last = state.position
                state = sim.advance(dt, input)
                let delta = hypot(last.x - state.position.x, last.z - state.position.z)
                guard delta <= dt * (input.fast ? 4.3 : 1.5) + 0.00001,
                      state.floor == 0, abs(state.position.y - 2.66) < 0.006,
                      state.events & 12 == 0 else { throw Failure("Court discontinuity at \(hz) Hz") }
                if done() { break }
            }
            sim.action("stop")
        }
        start(18)
        try walk(Inputs(z: -1)) { state.position.z <= -8.55 }
        try walk(Inputs(x: -1, fast: true))
        guard (0.57...0.62).contains(state.position.x), abs(state.position.z + 8.55) < 0.10 else {
            throw Failure("West crossing at \(hz) Hz: \(state.position)")
        }
        try walk(Inputs(x: 1, fast: true))
        guard (14.85...14.9).contains(state.position.x) else { throw Failure("East crossing at \(hz) Hz") }
        start(3)
        try walk(Inputs(x: -1)) { state.position.x <= 4.03 }
        try walk(Inputs(z: -1))
        guard (-10.48 ... -10.44).contains(state.position.z), abs(state.position.x - 4.03) < 0.10 else {
            throw Failure("North crossing at \(hz) Hz: \(state.position)")
        }
        try walk(Inputs(z: 1))
        guard (-5.39 ... -5.35).contains(state.position.z) else { throw Failure("South crossing at \(hz) Hz") }
    }

    // Verify comfort settings independently of the reference stream. Their
    // only effects may be camera height and roll, never footsteps or travel.
    private static func gait(_ root: URL) throws {
        var endpoints = [Float](), peak: Float = 0
        for hz in [12, 24, 60, 144] {
            let on = try Navigation(at: root), off = try Navigation(at: root)
            let dt = 1 / Float(hz)
            for sim in [on, off] { sim.action("snap", 18) }
            var a = on.advance(0, Inputs()), b = off.advance(0, Inputs(), headBob: false)
            for i in 0..<(4 * hz) {
                let input = Inputs(x: -1, pan: i == 0 ? -a.yaw : 0)
                let last = b.position
                a = on.advance(dt, input)
                b = off.advance(dt, input, headBob: false)
                peak = max(peak, abs(a.position.y - b.position.y))
                guard b.position.y == 2.66, b.roll == 0, abs(a.roll) < 0.0004,
                      a.position.x == b.position.x, a.position.z == b.position.z,
                      a.events == b.events, a.pace == b.pace else { throw Failure("Head motion changed travel") }
                if i >= hz && abs((last.x - b.position.x) / dt - 1.50) > 0.0002 {
                    throw Failure("Wrong walking speed at \(hz) Hz")
                }
            }
            endpoints.append(b.position.x)
            on.action("snap", 17)
            a = on.advance(0, Inputs(), headBob: false)
            for _ in 0..<(5 * hz) {
                let last = a.position.y
                a = on.advance(dt, Inputs(z: -1), headBob: false)
                guard a.position.y >= last, a.position.y - last <= 1.0 * dt else {
                    throw Failure("Interior stair jump at \(hz) Hz")
                }
            }
            guard a.floor == 1 && abs(a.position.y - 6.14) < 0.001 else { throw Failure("Landing height") }
        }
        let spread = endpoints.max()! - endpoints.min()!
        guard spread < 0.00001, peak > 0.002, peak < 0.0033 else { throw Failure("Inconsistent gait") }
        print("Walking 1.50 m/s, peak head motion", peak * 1000, "mm, endpoint spread", spread * 1000, "mm")
    }

    private static func comfort(_ root: URL) throws {
        let sim = try Navigation(at: root)
        for hz in [12, 60, 144] {
            let dt = 1 / Float(hz)
            for speed: Float in [0.5, 1.5, 3] {
                sim.action("snap", 18)
                var s = sim.advance(0, Inputs())
                s = sim.advance(0, Inputs(pan: -s.yaw))
                for _ in 0..<(2 * hz) {
                    let last = s.position
                    s = sim.advance(dt, Inputs(x: -1), speed: speed, motion: 0, inertia: 1)
                    guard s.position.y == 2.66, s.roll == 0,
                          last.x - s.position.x <= speed * dt + 0.00001 else { throw Failure("Speed or bob limit") }
                }
                // Exact integral of target velocity under the acceleration filter.
                let rate: Float = 12.8 / 2.15
                let end = 10.46 - speed * (2 - (1 - exp(-2 * rate)) / rate)
                guard abs(s.position.x - end) < 0.00001 else { throw Failure("Speed control at \(hz) Hz") }
            }
            sim.action("snap", 0)
            let yaw = sim.advance(0, Inputs()).yaw
            var s = sim.advance(dt, Inputs(pan: 0.9), inertia: 1)
            guard s.yaw > yaw, s.yaw < yaw + 0.9 else { throw Failure("No look inertia") }
            for _ in 0..<hz { s = sim.advance(dt, Inputs(), inertia: 1) }
            guard abs(s.yaw - yaw - 0.9) < 0.00002 else { throw Failure("Lost mouse input") }

            sim.action("snap", 5)
            let start = sim.advance(0, Inputs())
            guard sim.action("rest") else { throw Failure("Missing sofa") }
            _ = sim.advance(0.45, Inputs())
            _ = sim.advance(dt, Inputs(x: 1))
            s = sim.advance(0.6, Inputs())
            guard !s.seated, s.position == start.position else { throw Failure("Cannot cancel sitting") }
            _ = sim.advance(0, Inputs(tilt: -1))
            sim.action("rest")
            s = sim.advance(3, Inputs())
            guard s.seated, abs(s.pitch + 0.12) < 0.00001 else { throw Failure("Seated horizon") }
            for _ in 0..<(3 * hz) { s = sim.advance(dt, Inputs(x: 1)) }
            guard !s.seated, s.position.x > start.position.x + 0.6 else { throw Failure("WASD failed to rise") }
            sim.action("snap", 5)
            sim.action("rest")
            let look = sim.advance(0.25, Inputs(pan: 0.3, tilt: -0.36))
            s = sim.advance(3, Inputs())
            guard s.yaw == look.yaw, s.pitch == look.pitch else { throw Failure("Seat overrode free look") }
            sim.action("tour")
            s = sim.advance(dt, Inputs())
            guard !s.seated, s.touring, !sim.canRest, !sim.action("rest") else { throw Failure("Stale rest in tour") }
        }
        let low = try Navigation(at: root), high = try Navigation(at: root)
        for nav in [low, high] { nav.action("snap", 17) }
        var gravityGap: Float = 0, bob: Float = 0
        for _ in 0..<300 {
            let input = Inputs(z: -1)
            let a = low.advance(1/60, input, motion: 0, gravity: 4)
            let b = high.advance(1/60, input, motion: 0, gravity: 18)
            gravityGap = max(gravityGap, b.position.y - a.position.y)
            guard a.position.z == b.position.z, a.floor == b.floor, a.events == b.events else {
                throw Failure("Gravity altered stair contact")
            }
        }
        for nav in [low, high] { nav.action("snap", 18) }
        for _ in 0..<90 {
            let a = low.advance(1/60, Inputs(z: -1), motion: 0.5)
            let b = high.advance(1/60, Inputs(z: -1), motion: 2)
            bob = max(bob, abs(b.position.y - 2.66))
            guard abs(b.roll - 4 * a.roll) < 0.000001 else { throw Failure("Head motion scale") }
        }
        guard (0.02...0.06).contains(gravityGap), (0.006...0.007).contains(bob) else {
            throw Failure("Stair or head motion outside comfort range")
        }
        print("Comfort controls at 12/60/144 Hz, gravity response", gravityGap, "m, high bob", bob * 1000, "mm")
    }

    // Walk from each room's existing viewpoint with regular analogue input.
    // Intermediate points route around the island, tea tables and gym kit.
    private static func seats(_ root: URL) throws {
        let via: [Int: [SIMD2<Float>]] = [
            1: [[5.79, 20.23], [2.30, 20.23]],
            3: [[10.96, -13.24]],
            4: [[9, -15.16], [15.10, -15.15]],
            6: [[1.30, -14.94], [1.30, -12.58]],
            7: [[5.56, -13], [4.92, -12.74]],
            10: [[11.79, -14.90], [11.79, -12.71]],
            20: [[19.16, 13.09]],
            21: [[20.19, -7.61], [20.19, -9.595], [17.5, -9.595]],
            27: [[21.33, 20.14], [21.33, 24.68]]
        ]
        let sim = try Navigation(at: root)
        guard !sim.canRest, !sim.action("rest") else { throw Failure("Sat on the terrace without a seat") }
        let player = try Player(at: root)
        player.action("snap", 5)
        player.advance(0)
        guard player.canRest, player.action("rest") else { throw Failure("Sofa unavailable in live controls") }
        player.advance(3)
        guard player.state.seated, player.state.position.y < 5 else { throw Failure("Live seat state") }
        player.action("next", 1)
        player.advance(0)
        guard !player.state.seated, player.state.place == 6 else { throw Failure("Stale seat after travel") }
        var eyes = [Vec3]()
        for (n, seat) in RestSeat.seats.enumerated() {
            sim.action("snap", seat.place)
            var s = sim.advance(0, Inputs())
            // At viewpoint 6 the sofa is already within reach.
            if n != 0 {
                s = sim.advance(0, Inputs(pan: -s.yaw))
                for goal in (via[n] ?? []) + [SIMD2<Float>(seat.aisle)] {
                    var remaining = Float.infinity
                    for _ in 0..<450 {
                        let d = goal - SIMD2(s.position.x, s.position.z)
                        remaining = hypot(d.x, d.y)
                        if remaining < 0.007 { break }
                        let stick = d / max(remaining, 0.39)
                        s = sim.advance(1/60, Inputs(x: stick.x, z: stick.y))
                    }
                    guard remaining < 0.007 else { throw Failure("Seat \(n) unreachable near \(goal) from \(s.position)") }
                    sim.action("stop")
                }
            }
            s = sim.advance(0.5, Inputs())
            let start = s
            guard sim.canRest, sim.action("rest") else { throw Failure("Seat \(n) not detected at \(start.position)") }
            func settle() throws {
                for _ in 0..<162 {
                    let last = s.position
                    s = sim.advance(1/60, Inputs())
                    guard hypot(last.x - s.position.x, last.z - s.position.z) <= 1.51/60,
                          abs(last.y - s.position.y) < 1.01/60, s.floor == start.floor,
                          s.place == seat.place, s.events & 67 == 0, s.air.y == 1,
                          s.roll == 0, s.pace == 0 else { throw Failure("Seat \(n) discontinuity at \(s.position)") }
                }
            }
            try settle()
            let p = s.position
            eyes.append(p)
            guard s.seated, abs(p.x - Float(seat.cushion.x)) < 0.001, abs(p.z - Float(seat.cushion.y)) < 0.001,
                  abs(p.y - start.position.y + 0.96 - Float(seat.height)) < 0.001,
                  cos(s.yaw - Float(seat.yaw)) > 0.99999 else {
                throw Failure("Wrong seat \(n) at \(p), yaw \(s.yaw)")
            }
            let yaw = s.yaw, pitch = s.pitch
            s = sim.advance(1/60, Inputs(pan: 0.73, tilt: -0.23))
            s = sim.advance(10, Inputs())
            guard s.position == p, s.seated, s.events == 0,
                  abs(s.yaw - yaw - 0.73) < 0.00001, abs(s.pitch - pitch + 0.23) < 0.00001,
                  sim.action("rest") else { throw Failure("Rest/look failed for \(n)") }
            try settle()
            guard !s.seated, s.position == start.position, abs(s.yaw - yaw - 0.73) < 0.00001 else {
                throw Failure("Seat \(n) did not return to \(start.position)")
            }
        }
        try upholstery(root, eyes: eyes)
        print("Walked to", RestSeat.seats.count, "seats, checked seated height, look, 10 s hold and return")
    }

    // Check the actual installed geometry, including lived-in props.
    // The first surface below each eye must be a cushion, not a bag or sill.
    private static func upholstery(_ root: URL, eyes: [Vec3]) throws {
        let scene = root.appendingPathComponent("scene.json")
        guard FileManager.default.fileExists(atPath: scene.path) else { return }
        let world = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: scene))
        let vertices = try Data(contentsOf: root.appendingPathComponent("vertices.dat"), options: .alwaysMapped)
        let indices = try Data(contentsOf: root.appendingPathComponent("triangles.dat"), options: .alwaysMapped)
        guard world.stride == 48, vertices.count == world.nv * world.stride, indices.count == world.ni * 4 else {
            throw Failure("Unexpected seating mesh layout")
        }
        var worst: Float = 0
        try vertices.withUnsafeBytes { storage in
            try indices.withUnsafeBytes { index in
                func point(_ i: Int) -> Vec3 {
                    let offset = Int(index.load(fromByteOffset: i * 4, as: UInt32.self)) * world.stride
                    return Vec3(storage.load(fromByteOffset: offset, as: Float.self),
                                storage.load(fromByteOffset: offset + 4, as: Float.self),
                                storage.load(fromByteOffset: offset + 8, as: Float.self))
                }
                for eye in eyes {
                    var top = -Float.infinity
                    for g in world.groups where g.lo[0] <= eye.x && g.hi[0] >= eye.x
                        && g.lo[2] <= eye.z && g.hi[2] >= eye.z && g.hi[1] >= eye.y - 0.8 && g.lo[1] <= eye.y + 0.2 {
                        for i in stride(from: g.first, to: g.first + g.count, by: 3) {
                            let a = point(i), b = point(i+1), c = point(i+2)
                            if max(a.x,b.x,c.x) < eye.x || min(a.x,b.x,c.x) > eye.x ||
                                max(a.z,b.z,c.z) < eye.z || min(a.z,b.z,c.z) > eye.z { continue }
                            let u = b - a, v = c - a, d = eye - a, det = u.x*v.z - v.x*u.z
                            if abs(det) < 1e-8 { continue }
                            let t = (d.x*v.z - d.z*v.x)/det, s = (u.x*d.z - u.z*d.x)/det
                            let y = a.y + t*u.y + s*v.y
                            if t >= 0 && s >= 0 && t+s <= 1 && y < eye.y + 0.2 { top = max(top, y) }
                        }
                    }
                    worst = max(worst, abs(eye.y - 0.74 - top))
                    guard worst < 0.01 else { throw Failure("Seat misalignment under \(eye), surface y=\(top)") }
                }
            }
        }
        print("Checked", eyes.count, "baked seats, largest height error", worst * 1000, "mm")
    }

    // Each architectural pane is a single axis-aligned rectangle. Use the
    // exported dimensions, including the 36 mm offset of moving panes.
    private static func glazing(_ root: URL) throws {
        let file = root.appendingPathComponent("scene.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let world = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: file))
        let panes = world.groups.filter { $0.family == 11 }
        guard panes.count >= 19, panes.filter({ $0.rig != 0 }).count == 4 else {
            throw Failure("Missing architectural glass")
        }
        let sim = try Navigation(at: root)
        var nearest: Float = 100, hits = 0, crossings = Set<Int>()
        for id in 0..<20 {
            for direction in 0..<16 {
                sim.action("snap", id)
                var s = sim.advance(0, Inputs())
                let yaw = Float(direction) * .pi / 8
                for i in 0..<60 {
                    let old = s.position
                    s = sim.advance(1 / 24, Inputs(z: -1, pan: i == 0 ? yaw - s.yaw : 0, fast: true))
                    let p = s.position
                    for pane in panes where p.y >= pane.lo[1] && p.y <= pane.hi[1] {
                        var offset: Float = 0
                        if pane.rig != 0 {
                            let deck = pane.lo[2] > 0
                            let center: Float = deck ? 6.2 : 9.075
                            let side: Float = (pane.lo[0] + pane.hi[0]) * 0.5 < center ? -1 : 1
                            offset = side * (pane.hi[0] - pane.lo[0]) * (deck ? s.entry.x : s.entry.y)
                            if (old.z - pane.lo[2]) * (p.z - pane.lo[2]) < 0 && abs(p.x - center) < 1.05 {
                                crossings.insert(deck ? 0 : 1)
                            }
                        }
                        let dx = max(0, pane.lo[0] + offset - p.x, p.x - pane.hi[0] - offset)
                        let dz = max(0, pane.lo[2] - p.z, p.z - pane.hi[2])
                        let gap = hypot(dx, dz)
                        nearest = min(nearest, gap)
                        if gap < 0.32 { hits += 1 }
                        guard gap > 0.199 else { throw Failure("Glass clearance \(gap) at \(p) near \(pane.name)") }
                    }
                }
            }
        }
        guard hits > 100, crossings.count == 2 else { throw Failure("Glass test did not reach both doorways") }
        print("320 sprint approaches,", panes.count, "panes, both open doors crossed, minimum clearance", nearest, "m")
    }

    #if WALK_CHECK
    private static func rehearsal(_ root: URL) throws {
        for hz in [12, 24, 30, 60, 120, 144] {
            let script = Walk(), p = try Player(at: root), dt = 1 / Float(hz)
            let home = p.state
            var events = 0, crossed = false, sheltered = false, side: Float = 0
            var closest: Float = 100, vertical: Float = 0
            for i in 1...(Int(Walk.duration) * hz) {
                let last = p.state.position
                script.advance(p, dt)
                let s = p.state, q = s.position
                let t = Float(i) * dt
                let distance = hypot(q.x - last.x, q.z - last.z)
                events |= s.events
                vertical = max(vertical, abs(q.y - last.y) / dt)
                guard distance <= 1.5 * dt + 0.00001, !s.touring, s.floor == 0 else {
                    throw Failure("Non-walking displacement at \(t) s: \(q)")
                }
                if i <= 10 * hz {
                    guard q == home.position, s.yaw == home.yaw, s.pitch == home.pitch, s.roll == 0 else {
                        throw Failure("Camera moved during hold")
                    }
                }
                if i == 15 * hz { side = home.position.x - q.x }
                if q.z >= 0 && q.z <= 8.76 { closest = min(closest, q.x + 0.49 * q.z - 8.25) }
                if q.z < -10.1 && q.z > -10.7 && s.air.z > 0.1 && s.air.y == 0 { sheltered = true }
                if abs(q.z + 11.352) < 0.245 {
                    crossed = true
                    guard abs(q.x - 9.075) + 0.215 <= s.entry.y * 1.025 else {
                        throw Failure("Crossed sliding glass at \(t) s")
                    }
                }
            }
            let s = p.state
            print("Rehearsal", hz, "Hz, side", side, "pool margin", closest, "vertical m/s", vertical,
                  "end", s.position, "events", events)
            guard script.finished, abs(side - 1) < 0.025, closest > 0.22, closest < 0.6,
                  vertical < 1.12, sheltered, crossed, events == 49, s.place == 6,
                  s.position.z < -14, s.air.y == 1, s.entry.y == 0, abs(s.yaw - 2.69) < 0.00001
            else { throw Failure("Incomplete \(hz) Hz rehearsal") }
        }
    }
    #endif

    private static func smoke(_ root: URL) throws {
        let sim = try Navigation(at: root)
        var state = sim.advance(0, Inputs())
        func frames(_ count: Int, _ input: Inputs = Inputs()) {
            for _ in 0..<count { state = sim.advance(1 / 60, input) }
        }
        for id in 0..<20 {
            guard sim.action("snap", id) else { throw Failure("Cannot select \(id)") }
            state = sim.advance(0, Inputs())
            guard state.place == id, state.position.y > 0, unpack(state).allSatisfy(\.isFinite) else {
                throw Failure("Invalid destination \(id)")
            }
            if id == 18 {
                guard state.floor == 0, state.position == Vec3(10.46, 2.66, -6.65),
                      state.air.y == 0, state.air.z == 0 else { throw Failure("Garden viewpoint") }
            }
        }
        for (step, target) in [(1, 0), (-1, 19), (-1, 18), (1, 19)] {
            sim.action("next", step)
            frames(1)
            guard state.place == target else {
                throw Failure("Location wrap failed at \(target)")
            }
        }
        guard state.floor == 1, state.air.y == 1, state.air.z == 1 else { throw Failure("Gym enclosure") }
        sim.action("goto", 18)
        let lens: [Float] = [0, 1, 0, 1, 1, 0, 1, 1, 1]
        guard !sim.action("ride"), !sim.action("door", 0),
              !sim.action("tripod", lens), !sim.action("photo", lens) else { throw Failure("Retired action") }
        frames(180)
        guard state.place == 18 && state.position == Vec3(10.46, 2.66, -6.65) else {
            throw Failure("Garden position changed at rest")
        }
        for hz in [24, 60, 144] { try court(sim, hz) }
        sim.action("snap", 17)
        frames(314, Inputs(z: -1))
        guard state.floor == 1 else { throw Failure("Upper landing") }
        frames(306, Inputs(z: 1))
        guard state.floor == 0 else { throw Failure("Lower landing") }
        sim.action("tour")
        var visited = Set<Int>(), splashes = 0
        for _ in 0..<2465 {
            state = sim.advance(1 / 30, Inputs())
            visited.insert(state.place)
            if state.events & 64 != 0 { splashes += 1 }
        }
        guard !state.touring, visited == Set(0...5), splashes > 0 else { throw Failure("Incomplete tour") }
        print("Native route: 20 viewpoints, location wrap, 12 court crossings, both landings, 82 s tour,", splashes, "splashes")
    }

    static func main() {
        do {
            let path = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "mac/Resources"
            let root = URL(fileURLWithPath: path)
            try smoke(root)
            try gait(root)
            try comfort(root)
            try seats(root)
            try glazing(root)
            #if WALK_CHECK
            try rehearsal(root)
            #endif
            if CommandLine.arguments.contains("--compare") { try compare(root) }
        } catch {
            print("Navigation check failed:", error)
            exit(1)
        }
    }
}

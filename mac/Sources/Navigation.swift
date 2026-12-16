import Foundation

// Accumulate displacements, hinge angles and timing in Double. A rounded
// input snapshot is sufficient for rendering but not for choosing a stair
// tread or the exact frame when a foot touches the water.
private struct Route: Decodable {
    struct Point: Decodable {
        let u, v, yaw, pitch: Double
        let floor: Int
    }
    struct Obstacle: Decodable {
        let level: Int
        let left, right, back, front: Double

        func touches(_ x: Double, _ z: Double, radius: Double) -> Bool {
            let dx = max(left - x, x - right, 0)
            let dz = max(back - z, z - front, 0)
            return radius == 0 ? dx == 0 && dz == 0 : dx * dx + dz * dz < radius * radius
        }
    }
    struct Flight: Decodable { let start, end, n, rise: Double }
    struct Stair: Decodable { let left, right, bottom, top, n: Double }
    struct Gym: Decodable {
        let left, right, back, front, openingLeft, openingRight: Double

        func fits(_ x: Double, _ z: Double, from hallEnd: Double) -> Bool {
            let radius = 0.21
            guard x >= left + radius, x <= right - radius, z <= front - radius else { return false }
            if z >= back + radius { return true }
            // A round footprint passes through the reveal but cannot cut
            // through either jamb when approaching or leaving diagonally.
            let dx = max(0, min(x - openingLeft, openingRight - x))
            let dz = max(0, hallEnd - z, z - back)
            let longitudinal = z < hallEnd ? 0.22 : radius
            return dx * dx / (radius * radius) + dz * dz / (longitudinal * longitudinal) >= 1
        }
    }
    struct Plan: Decodable {
        let stair: Stair
        let halls: [Double]
        let jamb, sill, entryHalf, pier, spine, east, north, south, base, rise: Double
        let gym: Gym
        let solids, lounge: [Obstacle]
    }
    struct Stop: Decodable {
        let t, u, v, yaw, pitch: Double
        var pose: SIMD4<Double> { SIMD4(u, v, yaw, pitch) }
    }

    let version: Int
    let places: [Point]
    let eye, bank, edge, poolLength, threshold, doorway: Double
    let upper, lower: Flight
    let plan: Plan
    let course: [Stop]
}

private func bounded(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { max(lo, min(hi, x)) }
private func eased(_ x: Double) -> Double {
    let t = bounded(x)
    return t * t * (3 - 2 * t)
}

private struct CameraPose {
    var u, y, v, yaw, pitch: Double
    var floor: Int
    var zoom = 1.0, roll = 0.0

    init(_ point: Route.Point, y: Double) {
        self.u = point.u
        self.y = y
        self.v = point.v
        self.yaw = point.yaw
        self.pitch = point.pitch
        self.floor = point.floor
    }
}

private struct SlidingDoor {
    var opening = false
    var travel = 0.0

    mutating func tick(_ camera: CameraPose, _ dt: Double, _ jamb: Double,
                       _ sill: Double, _ events: inout Int) -> Double {
        // Use separate approach and departure distances to avoid chattering.
        let near = camera.floor == 0 && abs(camera.u - jamb) < (opening ? 2.22 : 1.6)
            && abs(camera.v - sill) < (opening ? 2.27 : 1.8)
        if near != opening {
            opening = near
            events |= opening ? 16 : 32
        }
        travel = bounded(travel + dt * (opening ? 1.8 : -1.13))
        return eased(travel)
    }
}

private struct Gait {
    var vx = 0.0, vz = 0.0, amplitude = 0.0, phase = 0.0
    var floorY = 0.0, support = 0.0, step = 0.0, wash = 0.0
    mutating func stop() { vx = 0; vz = 0; amplitude = 0 }
}

private struct WalkingOptions {
    let speed, motion, inertia, supportRate: Double

    init(_ headBob: Bool, _ speed: Float, _ motion: Float, _ inertia: Float, _ gravity: Float) {
        self.speed = speed.isFinite ? bounded(Double(speed), 0.5, 3) : Navigation.walkSpeed
        self.motion = headBob ? (motion.isFinite ? bounded(Double(motion), 0, 2) : 1) : 0
        self.inertia = inertia.isFinite ? bounded(Double(inertia)) : 0
        // Ground contact remains kinematic. The time to settle a given
        // vertical distance scales as sqrt(2h/g), including on the stairs.
        let earth = Double(Float(9.81))
        let g = gravity.isFinite ? bounded(Double(gravity), 4, 18) : earth
        supportRate = 18 * sqrt(g / earth)
    }
}

final class Navigation {
    static let walkSpeed = 1.50
    private let route: Route
    private var viewer: CameraPose
    private var point = 0
    private var tour: Double?
    private var leg = 0
    private var zoom = 1.0, footPace = 0.0
    private var events = 0
    private var main = SlidingDoor(), deck = SlidingDoor()
    private var gait = Gait()
    private var rest: Rest?
    private var pendingLook = SIMD2<Double>.zero
    private let garden = 18, gym = 19

    init(at url: URL) throws {
        let data = try Data(contentsOf: url.appendingPathComponent("route.json"))
        let path = try JSONDecoder().decode(Route.self, from: data)
        guard path.version == 3, path.places.count == 20, path.course.count >= 2,
              path.plan.halls.count == 5, path.plan.stair.n > 0, path.lower.n > 0, path.upper.n > 0,
              path.plan.stair.bottom > path.plan.stair.top, path.upper.end > path.upper.start,
              path.lower.end > path.lower.start,
              zip(path.course, path.course.dropFirst()).allSatisfy({ $0.t < $1.t }) else {
            throw Failure("Invalid route.json")
        }
        let room = path.plan.gym, spawn = path.places[gym]
        guard room.back >= path.plan.south, room.front > room.back,
              room.openingLeft >= path.plan.spine, room.openingRight <= path.plan.east,
              room.openingRight - room.openingLeft > 0.42,
              spawn.floor == 1, spawn.v >= room.back, room.fits(spawn.u, spawn.v, from: path.plan.south),
              !path.plan.solids.contains(where: { $0.level == 1 && $0.touches(spawn.u, spawn.v, radius: 0.2) })
        else { throw Failure("Invalid gym or obstructed entrance in route.json") }
        route = path
        viewer = CameraPose(path.places[0], y: path.eye + path.upper.rise)
        let courtyard = path.places[garden]
        guard courtyard.floor == 0, courtyard.v < path.lower.start,
              accessible(courtyard.u, courtyard.v) else { throw Failure("Invalid garden viewpoint") }
        resetWalk()
    }

    private func resetWalk() {
        rest = nil
        let feet = viewer.y - route.eye
        gait = Gait(floorY: feet, support: feet)
        viewer.roll = 0
    }

    private func reset(_ id: Int) {
        tour = nil
        pendingLook = .zero
        let count = route.places.count
        point = ((id % count) + count) % count
        let p = route.places[point]
        viewer = CameraPose(p, y: route.eye + ground(p.u, p.v, p.floor))
        zoom = 1
        resetWalk()
    }

    var canRest: Bool { rest != nil || nearbySeat() != nil }

    private func nearbySeat() -> RestSeat? {
        guard tour == nil else { return nil }
        let origin = SIMD2(viewer.u, viewer.v)
        let door = eased(deck.travel), entry = eased(main.travel)
        var nearest: RestSeat?, best = Double.infinity
        for seat in RestSeat.seats where seat.place == point {
            let delta = seat.aisle - origin, centre = seat.cushion - origin
            let distance = hypot(delta.x, delta.y), reach = hypot(centre.x, centre.y)
            guard distance <= 1.22, reach <= 1.97 else { continue }
            let score = distance + 0.35 * reach
            guard score < best else { continue }
            // The same radius, wall and sliding-pane tests as normal walking.
            // Chairs on the far side of a coffee table are not reachable.
            let count = max(1, Int(ceil(distance / 0.05)))
            guard (1...count).allSatisfy({ i in
                let p = origin + delta * (Double(i) / Double(count))
                return accessible(p.x, p.y, door, viewer.floor, entry)
                    && place(p.x, p.y, viewer.floor) == point
            }) else { continue }
            nearest = seat
            best = score
        }
        return nearest
    }

    @discardableResult func action(_ key: String, _ value: Any = 0) -> Bool {
        let number = (value as? NSNumber)?.doubleValue ?? 0
        guard number.isFinite else { return false }
        switch key {
        case "goto", "snap", "next":
            guard let index = Int(exactly: number) else { return false }
            reset(key == "next" ? point + index % route.places.count : index)
        case "tour":
            if tour == nil {
                reset(5)
                leg = 0
                tour = 0
            } else { tour = nil }
        case "stop":
            tour = nil
            gait.stop()
            pendingLook = .zero
        case "rest":
            if rest != nil {
                rest?.rise()
            } else {
                guard let seat = nearbySeat() else { return false }
                let floor = ground(viewer.u, viewer.v, viewer.floor)
                rest = Rest(seat, from: SIMD3(viewer.u, viewer.y, viewer.v), ground: floor,
                            yaw: viewer.yaw, pitch: viewer.pitch)
                gait.stop()
                pendingLook = .zero
                footPace = 0
            }
        case "zoom":
            zoom = bounded(zoom * exp(number * 0.004), 0.48, 1.26)
        default:
            return false
        }
        return true
    }

    func advance(_ dt: Float, _ input: Inputs, headBob: Bool = true, speed: Float = 1.5,
                 motion: Float = 1, inertia: Float = 0, gravity: Float = 9.81) -> PlayerState {
        let x = Double(input.x), z = Double(input.z), pan = Double(input.pan), tilt = Double(input.tilt)
        let elapsed = dt.isFinite ? Double(max(0, dt)) : 0
        let options = WalkingOptions(headBob, speed, motion, inertia, gravity)
        if x != 0 || z != 0 || abs(pan) + abs(tilt) > 0.00002 { tour = nil }
        if x != 0 || z != 0 { rest?.rise() }
        if pan != 0 || tilt != 0 { rest?.look() }
        // Integrate mouse deltas, preserving total rotation regardless of
        // frame rate. Zero inertia has the original immediate response.
        pendingLook += SIMD2(pan, tilt) * viewer.zoom
        let fraction = options.inertia == 0 ? 1 : -expm1(-elapsed / (0.087 * options.inertia))
        let turn = pendingLook * fraction
        pendingLook -= turn
        viewer.yaw += turn.x
        viewer.pitch = bounded(viewer.pitch + turn.y, -1.495, 1.464)
        if viewer.pitch == -1.495 || viewer.pitch == 1.464 { pendingLook.y = 0 }
        viewer.zoom += (zoom - viewer.zoom) * (1 - exp(-elapsed * 17))
        var entry = 0.0, door = 0.0
        let steps = max(1, Int(ceil(elapsed * 90)))
        let delta = elapsed / Double(steps)
        for _ in 0..<steps {
            entry = main.tick(viewer, delta, route.plan.jamb, route.plan.sill, &events)
            door = deck.tick(viewer, delta, route.doorway, route.threshold, &events)
            if let pose = rest?.advance(delta) {
                viewer.u = pose.eye.x
                viewer.v = pose.eye.z
                viewer.y = pose.eye.y
                viewer.yaw += pose.yawDelta
                viewer.pitch += pose.pitchDelta
                viewer.roll = 0
                if rest?.returned == true {
                    viewer.y = route.eye + ground(viewer.u, viewer.v, viewer.floor)
                    resetWalk()
                }
                continue
            }
            let guide = tour.map { guidedPose($0 + delta) }
            if let time = tour { tour = time + delta }
            tickWalk(delta, x, z, input.fast, door, entry, guide, options)
            if let time = tour, time >= route.course.last!.t { tour = nil }
        }
        let air = enclosure(viewer.u, viewer.v)
        var state = PlayerState()
        state.position = Vec3(Float(viewer.u), Float(viewer.y), Float(viewer.v))
        state.yaw = Float(viewer.yaw)
        state.pitch = Float(viewer.pitch)
        state.roll = Float(viewer.roll)
        state.zoom = Float(viewer.zoom)
        state.floor = viewer.floor
        state.place = point
        state.entry = Vec4(Float(door), Float(entry), 0, 0)
        state.air = Vec4(0, Float(air.indoors), Float(air.shelter), 0)
        state.events = events
        state.pace = Float(footPace)
        state.touring = tour != nil
        state.seated = rest != nil
        events = 0
        return state
    }
}

// MARK: - Ground, footsteps and route interpolation
private extension Navigation {
    func insidePlan(_ u: Double, _ v: Double) -> Bool {
        v < route.plan.sill || u >= route.plan.pier
    }

    func inPool(_ u: Double, _ v: Double) -> Bool {
        let lane = u + route.bank * v
        return v >= 0 && v <= route.poolLength && lane >= 0 && lane <= route.edge
    }

    func ground(_ u: Double, _ v: Double, _ level: Int = 0) -> Double {
        let plan = route.plan, stair = plan.stair
        if insidePlan(u, v) {
            if u > stair.left && u < stair.right && v < stair.bottom && v > stair.top {
                let progress = (stair.bottom - v) / (stair.bottom - stair.top)
                return plan.base + ceil(progress * stair.n) * plan.rise / stair.n
            }
            return plan.base + plan.rise * Double(level)
        }
        if inPool(u, v) {
            let margin = min(route.edge - (u + route.bank * v), route.poolLength - v, v)
            return -min(1.14, 0.19 * (1 + floor(margin / 0.325)))
        }
        let upper = route.upper, lower = route.lower
        if v > upper.start {
            let progress = bounded((v - upper.start) / (upper.end - upper.start))
            return upper.rise / upper.n * ceil(progress * upper.n)
        }
        if v < lower.end {
            let progress = bounded((lower.end - v) / (lower.end - lower.start))
            return lower.rise / lower.n * ceil(progress * lower.n)
        }
        return 0
    }

    // Join the tread centres with a straight slope. Across the first and
    // last tread blend the slope into the flat landing with zero end speed.
    // Collision still uses ground() and the actual height of every riser.
    func stairHeight(_ progress: Double, _ n: Double, _ rise: Double) -> Double {
        let t = bounded(progress * n + 0.5, -0.5, n + 0.5)
        if t < 0.5 { return 0.5 * (t + 0.5) * (t + 0.5) * rise / n }
        if t > n - 0.5 {
            let d = n + 0.5 - t
            return rise - 0.5 * d * d * rise / n
        }
        return t * rise / n
    }

    func stance(_ u: Double, _ v: Double, _ level: Int) -> Double {
        if insidePlan(u, v) {
            let stair = route.plan.stair
            if u > stair.left && u < stair.right && v > stair.top && (v < stair.bottom || level == 0) {
                let progress = (stair.bottom - v) / (stair.bottom - stair.top)
                return route.plan.base + stairHeight(progress, stair.n, route.plan.rise)
            }
        } else if v >= -0.1 && v <= route.poolLength + 0.1 {
            // Feather the waterline and the 19 cm submerged steps over the
            // width of a foot. Water events still use the exact boundary.
            let margin = min(route.edge - (u + route.bank * v), route.poolLength - v, v)
            let tread = bounded(floor((margin + 0.1) / 0.325), 0, 6)
            let depth = 0.19 * min(6, tread + eased((margin - 0.325 * tread + 0.1) / 0.2))
            if v <= route.poolLength { return -depth }
            let s = route.upper
            return stairHeight((v - s.start) / (s.end - s.start), s.n, s.rise) - depth
        } else if v > route.poolLength && v < route.upper.end {
            let s = route.upper
            return stairHeight((v - s.start) / (s.end - s.start), s.n, s.rise)
        } else if v < 0 && v > route.lower.start {
            let s = route.lower
            return stairHeight((s.end - v) / (s.end - s.start), s.n, s.rise)
        }
        return ground(u, v, level)
    }

    func enclosure(_ u: Double, _ v: Double) -> (indoors: Double, shelter: Double) {
        let indoor = max(bounded(0.5 + (v - route.threshold) * 1.48),
                         bounded(0.5 + (route.plan.sill - v) * 1.68),
                         bounded(0.5 + (u - route.plan.pier) * 1.8))
        let overhang = bounded((v - 16.79) * 1.76)
        let court = bounded((-v - 9.87) * 1.55)
        let eave = bounded((u - 14.34) * 1.73)
        return (indoor, max(indoor, court * 0.69, eave * 0.62, overhang * (0.8 + 0.2 * indoor)))
    }

    func bay(_ z: Double) -> Int {
        min(3, max(0, (route.plan.halls.firstIndex(where: { $0 > z }) ?? -1) - 1))
    }

    func place(_ u: Double, _ v: Double, _ level: Int) -> Int {
        if insidePlan(u, v) {
            let plan = route.plan
            if level == 1, v >= plan.gym.back { return gym }
            if u < plan.pier { return level != 0 ? 8 : (u < 6.215 ? 7 : 6) }
            if v < plan.sill || u > plan.spine { return 17 }
            return 9 + 4 * level + bay(v)
        }
        if v >= route.threshold { return 5 }
        if v >= route.upper.start { return 0 }
        if v < route.lower.end { return 3 }
        if inPool(u, v) { return 1 }
        return u > 8.35 ? 4 : 2
    }

    // A monotone cubic tangent gives zero velocity at a turnaround and
    // prevents the guide from overshooting a stairwell or sliding door.
    func slope(_ i: Int, _ axis: Int) -> Double {
        let course = route.course
        guard i > 0 && i < course.count - 1 else { return 0 }
        let l = course[i - 1], m = course[i], r = course[i + 1]
        let a = (m.pose[axis] - l.pose[axis]) / (m.t - l.t)
        let b = (r.pose[axis] - m.pose[axis]) / (r.t - m.t)
        return a * b > 0 ? 2 * a * b / (a + b) : 0
    }

    func guidedPose(_ t: Double) -> SIMD4<Double> {
        let course = route.course, time = bounded(t, 0, route.course.last!.t)
        while leg < course.count - 2 && course[leg + 1].t < time { leg += 1 }
        let l = course[leg], r = course[leg + 1]
        let duration = r.t - l.t, f = (time - l.t) / duration
        var result = SIMD4<Double>.zero
        for axis in 0..<4 {
            let linear = l.pose[axis] + (r.pose[axis] - l.pose[axis]) * f * f * (3 - 2 * f)
            let tangent = (1 - f) * slope(leg, axis) - f * slope(leg + 1, axis)
            result[axis] = linear + duration * f * (1 - f) * tangent
        }
        return result
    }

    func tickWalk(_ dt: Double, _ x: Double, _ z: Double, _ fast: Bool,
                  _ door: Double, _ entry: Double, _ guide: SIMD4<Double>?, _ options: WalkingOptions) {
        let u = viewer.u, v = viewer.v
        let wasWet = inPool(u, v)
        let speed = (fast ? 4.30 : options.speed) * (wasWet ? 0.62 : 1) / max(1, hypot(x, z))
        let c = cos(viewer.yaw), s = sin(viewer.yaw)
        let targetX = (c * x + s * z) * speed, targetZ = (c * z - s * x) * speed
        let rate = (x != 0 || z != 0 ? 12.8 : 21.4) / (1 + 1.15 * options.inertia)
        let weight = -expm1(-dt * rate)
        let ax = (targetX - gait.vx) * weight, az = (targetZ - gait.vz) * weight
        gait.vx += ax
        gait.vz += az
        if let guide {
            move(guide.x - u, guide.y - v, door, entry)
            viewer.yaw = guide.z
            viewer.pitch = guide.w
        } else if abs(gait.vx) + abs(gait.vz) > 0.003 {
            // Integrate the velocity over the substep so acceleration and
            // stopping distance are independent of the display refresh rate.
            move(targetX * dt - ax / rate, targetZ * dt - az / rate, door, entry)
        }

        let distance = hypot(viewer.u - u, viewer.v - v)
        let wet = inPool(viewer.u, viewer.v)
        let pace = dt > 0 ? distance / dt : 0
        gait.step += distance
        gait.wash = wet ? gait.wash + distance : 0
        let stride = wet ? 0.615 : (pace > 2.72 ? 0.97 : 0.74)
        if gait.step >= stride {
            gait.step.formTruncatingRemainder(dividingBy: stride)
            footPace = pace
            events |= wet ? 2 : 1
        }
        if wet && (gait.wash > 0.37 || !wasWet) {
            gait.wash.formTruncatingRemainder(dividingBy: 0.37)
            events |= 64
        }
        gait.phase += Double.pi * distance / stride
        let target = min(1.22, pace / 1.9) * (guide == nil ? 1 : 0.47) * (wet ? 0.52 : 1)
        gait.amplitude = options.motion > 0
            ? gait.amplitude + (target * options.motion - gait.amplitude) * (1 - exp(-dt * 9.4)) : 0
        let offset = -0.004 * cos(gait.phase * 2) * gait.amplitude
        let floorHeight = stance(viewer.u, viewer.v, viewer.floor)
        if dt > 0 {
            // Exact response to the changing support height on this small
            // segment, with the same time constant on either side of a step.
            let k = dt * options.supportRate, blend = -expm1(-k)
            gait.floorY += (gait.support - gait.floorY) * blend
                + (floorHeight - gait.support) * (1 - blend / k)
            gait.support = floorHeight
        }
        viewer.y = route.eye + gait.floorY + offset
        viewer.roll = 0.0004 * sin(gait.phase) * gait.amplitude
        if distance > 0 { point = place(viewer.u, viewer.v, viewer.floor) }
    }
}

// MARK: - Collision and landings
private extension Navigation {
    func fitsHouse(_ x: Double, _ z: Double, _ level: Int, _ entry: Double) -> Bool {
        let p = route.plan, stair = p.stair
        let upstairs = level != 0
        if z > p.south - 0.22 {
            guard upstairs, p.gym.fits(x, z, from: p.south) else { return false }
            return !p.solids.contains { $0.level == level && $0.touches(x, z, radius: 0.2) }
        }
        if z < p.north + 0.224 || x > p.east - 0.21 || x < (upstairs ? 6.526 : 0.767) {
            return false
        }
        if x < p.pier && z > p.sill - 0.26 && (upstairs || abs(x - p.jamb) + 0.215 > entry * p.entryHalf) {
            return false
        }
        if z < p.sill {
            if (abs(x - p.pier) < 0.31 || (!upstairs && abs(x - 6.215) < 0.365)) && abs(z + 15.85) > 0.782 {
                return false
            }
            if x > p.pier && z > p.sill - 0.297 && x < p.spine + 0.285 { return false }
            if z > stair.top - 0.204 && z < stair.bottom + 0.204 {
                if abs(x - stair.left) < 0.253 || abs(x - stair.right) < 0.253 { return false }
                if x > stair.left && x < stair.right && !upstairs && z < stair.top - 0.001 { return false }
            }
            if upstairs && z >= stair.bottom && z < stair.bottom + 0.238
                && x > stair.left - 0.23 && x < stair.right + 0.23 { return false }
            if !upstairs && z < stair.top && z > stair.top - 0.26
                && x > stair.left - 0.22 && x < stair.right + 0.22 { return false }
        } else {
            if x < p.pier + 0.224 { return false }
            if x < p.spine + 0.278 {
                let i = bay(z), back = p.halls[i], front = p.halls[i + 1]
                if z < back + 0.304 || z > front - 0.304 { return false }
                if x > p.spine - 0.26 && abs(z - (back + front) * 0.5) > 0.668 { return false }
            }
        }
        return !p.solids.contains { $0.level == level && $0.touches(x, z, radius: 0.2) }
    }

    func fitsLounge(_ x: Double, _ z: Double) -> Bool {
        let a = x - 11.805, b = z - 20.301
        if a * a + b * b < 0.425 * 0.425 { return false }
        let dx = max(8.35 - x, x - 11.135, 0), dz = max(20.81 - z, z - 23.11, 0)
        if dx * dx + dz * dz <= 0.2 * 0.2 { return false }
        return !route.plan.lounge.contains { $0.touches(x, z, radius: 0) }
    }

    func accessible(_ u: Double, _ v: Double, _ door: Double = 1, _ level: Int = 0,
                    _ entry: Double = 1) -> Bool {
        if insidePlan(u, v) { return fitsHouse(u, v, level, entry) }
        if level != 0 || v > 25.42 { return false }
        if abs(v - route.threshold) < 0.25 && abs(u - route.doorway) + 0.22 > door * 1.25 { return false }
        if v >= route.threshold { return u > 0.65 && u < 12 && fitsLounge(u, v) }
        if v < -10.48 {
            let gap = abs(u - route.plan.jamb)
            if gap > 0.805 || (v < route.plan.sill + 0.245 && gap + 0.215 > entry * route.plan.entryHalf) {
                return false
            }
        }
        if u > 14.9 { return false }
        if v >= route.upper.end { return u > 0.65 && u < 12 }
        if v >= route.upper.start { return u > 2.12 && u < 8.50 }
        if v > route.poolLength { return u > 0.4 && u < 12.9 }
        if v >= 0 { return u + route.bank * v > 0.29 && u < 12.9 }
        if v > route.lower.end { return u > 0.17 && !(u < 3.85 && v < -2.22) }
        if v > route.lower.start { return u > 4.27 && u < 6.83 }
        // The rain court is a continuous paved surface up to its planter
        // and the narrowing at the head of the outdoor stair.
        return u >= 0.57 && (v <= -5.35 || (u >= 4.27 && u <= 6.83))
    }

    func attempt(_ u: Double, _ v: Double, _ door: Double, _ entry: Double) {
        let stair = route.plan.stair
        var level = viewer.floor
        if viewer.u > stair.left && viewer.u < stair.right && u > stair.left && u < stair.right
            && viewer.v > stair.top && viewer.v < stair.bottom {
            if v <= stair.top { level = 1 }
            if v >= stair.bottom { level = 0 }
        }
        guard accessible(u, v, door, level, entry),
              abs(ground(u, v, level) - ground(viewer.u, viewer.v, viewer.floor)) < 0.27 else { return }
        viewer.floor = level
        viewer.u = u
        viewer.v = v
    }

    func move(_ du: Double, _ dv: Double, _ door: Double, _ entry: Double) {
        // Axis-separated substeps slide along walls and never jump a tread.
        let steps = Int(ceil(hypot(du, dv) / 0.07))
        for _ in 0..<steps {
            if du != 0 { attempt(viewer.u + du / Double(steps), viewer.v, door, entry) }
            if dv != 0 { attempt(viewer.u, viewer.v + dv / Double(steps), door, entry) }
        }
    }
}

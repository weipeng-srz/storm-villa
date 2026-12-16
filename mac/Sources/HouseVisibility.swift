import Foundation
import simd

// 023 — main-view room filter.
//
// The raster camera pass draws a room only when it is the camera's own room
// or is reached from it through an opening whose rectangle is visible in the
// view frustum. The ray-traced lighting path keeps the complete scene (the
// acceleration structures are untouched), so glass transmission and mirror
// reflections are judged separately and never depend on this table. Mirrors
// mac/Scene/plan.js: visibleRooms().
//
// The test is conservative: it may keep a room that is hidden behind another
// wall, but it never drops a room with a visible opening, so furniture cannot
// pop in while the view moves. Both sliding doors are glazed leaves and count
// as always see-through; their travel values remain for the optical shaders,
// and a half-open (or closed) leaf therefore never hides the room behind it.
//
// The room/opening table is written by bake.mjs from plan.js housePlan() and
// decoded through Manifest.house; older scene files without it fall back to
// drawing every batch. CAPE_ROOM_CULL=1 opts in while the A/B is validated;
// CAPE_NO_ROOM_CULL=1 is the kill switch once culling is the default.

struct HouseRoom: Decodable {
    let index: Int
    let id: String
    let name: String?
    let place: Int?
    let floor: Int?
    let cells: [[Double]]
}

struct HouseOpening: Decodable {
    let id: String
    let a, b: String
    let axis: String
    let at, lo, hi: Double
    let y: [Double]
    let kind: String
    let state: String?
}

struct HouseDoor: Decodable {
    let id: String
    let state: String
    let axis: String
    let at, center, half, leaf: Double
    let y: [Double]
    let glazing: Bool
}

struct HousePlan: Decodable {
    let rooms: [HouseRoom]
    let openings: [HouseOpening]
    let doors: [HouseDoor]
}

final class HouseVisibility {
    private struct Cell {
        let lo, hi: SIMD3<Double>
    }

    private struct Portal {
        let a, b: Int
        let axis: Int           // 0: plane x = at (lo..hi on z); 1: plane z = at (lo..hi on x)
        let at, lo, hi: Double
        let y0, y1: Double
        let key: String         // "door"/"entry" for an opaque door, "" when always open
        let always: Bool
    }

    private let rooms: [[Cell]]
    private let portals: [Portal]
    private let groupRoom: [Int]
    private let roomCount: Int
    private let outdoor: Int
    private let enabled: Bool
    private var shownRooms: [Bool]

    private static let sample = [0.06, 0.28, 0.5, 0.72, 0.94]
    // Samples may sit 12 cm outside the opening rect so a narrow sliver of a
    // wide glazing span at the view edge still admits the room. The wall
    // beside the opening is never visible, so the slack only over-includes.
    private static let sampleMargin = 0.12
    private static let gateMargin = 0.12
    private static let crossingMargin = 0.5
    private static let gateLimit = 5

    init(_ plan: HousePlan?, groupRooms: [Int]) {
        groupRoom = groupRooms
        let env = ProcessInfo.processInfo.environment
        // Staged rollout: culling is opt-in (CAPE_ROOM_CULL=1) while the A/B is
        // validated; CAPE_NO_ROOM_CULL=1 is the kill switch for the final
        // default-on form. Flip `cull` to `env["CAPE_NO_ROOM_CULL"] != "1"`
        // once the screenshots, smoke and performance A/B are signed off.
        let cull = env["CAPE_ROOM_CULL"] == "1" && env["CAPE_NO_ROOM_CULL"] != "1"
        guard let plan, cull, !plan.rooms.isEmpty else {
            rooms = []; portals = []; roomCount = 0; outdoor = 0; enabled = false
            shownRooms = []
            return
        }
        enabled = true
        var cells = [[Cell]]()
        var map = [String: Int]()
        for (i, room) in plan.rooms.enumerated() {
            map[room.id] = i
            cells.append(room.cells.compactMap { c in
                c.count == 6 ? Cell(lo: SIMD3(c[0], c[1], c[2]), hi: SIMD3(c[3], c[4], c[5])) : nil
            })
        }
        rooms = cells
        roomCount = plan.rooms.count
        outdoor = map["outdoor"] ?? 0
        portals = plan.openings.compactMap { o in
            guard let a = map[o.a], let b = map[o.b], o.y.count == 2, o.a != o.b else { return nil }
            let opaque = o.kind == "door"
            return Portal(a: a, b: b, axis: o.axis == "u" ? 0 : 1, at: o.at, lo: o.lo, hi: o.hi,
                          y0: o.y[0], y1: o.y[1],
                          key: opaque ? (o.state ?? "") : "", always: !opaque)
        }
        shownRooms = Array(repeating: true, count: roomCount)
    }

    /// A batch is drawn when it carries no room (-1), the table is absent, or
    /// its room is in the current visible set.
    @inline(__always)
    func groupVisible(_ group: Int) -> Bool {
        guard enabled, group >= 0, group < groupRoom.count else { return true }
        let room = groupRoom[group]
        guard room >= 0 else { return true }
        return room < shownRooms.count ? shownRooms[room] : true
    }

    /// Recompute the visible room set from the camera eye and projection.
    /// Returns true when the set changed, so Visibility can re-run the frustum
    /// test even if the projection matrix happened to be unchanged.
    @discardableResult
    func prepare(_ f: FrameData) -> Bool {
        guard enabled else { return false }
        let eye = SIMD3<Double>(Double(f.eye.x), Double(f.eye.y), Double(f.eye.z))
        let planes = Self.planes(f.viewProj)
        let home = room(at: eye)
        var seen: Set<Int> = [home]
        var expanded = Set<String>()
        var uses: [Int: Int] = [:]
        var queue: [(room: Int, gates: [Int])] = [(home, [])]
        var head = 0
        while head < queue.count && expanded.count < 256 {
            let item = queue[head]
            head += 1
            let signature = "\(item.room)|" + item.gates.map(String.init).joined(separator: ">")
            if expanded.contains(signature) { continue }
            expanded.insert(signature)
            for (index, portal) in portals.enumerated() {
                let other: Int
                if portal.a == item.room { other = portal.b }
                else if portal.b == item.room { other = portal.a }
                else { continue }
                if other == home { continue }
                if !open(portal, f) { continue }
                if !visible(portal, eye: eye, planes: planes, gates: item.gates) { continue }
                let gates = item.gates + [index]
                if gates.count > Self.gateLimit { continue }
                seen.insert(other)
                if (uses[other] ?? 0) >= 2 { continue }
                uses[other] = (uses[other] ?? 0) + 1
                queue.append((other, gates))
            }
        }
        var next = Array(repeating: false, count: roomCount)
        for room in seen where room < roomCount { next[room] = true }
        let changed = next != shownRooms
        shownRooms = next
        return changed
    }

    // MARK: - Geometry

    private func room(at p: SIMD3<Double>) -> Int {
        for (index, cells) in rooms.enumerated() {
            for c in cells where p.x >= c.lo.x && p.x < c.hi.x
                && p.y >= c.lo.y && p.y < c.hi.y && p.z >= c.lo.z && p.z < c.hi.z { return index }
        }
        return outdoor
    }

    private func open(_ portal: Portal, _ f: FrameData) -> Bool {
        if portal.always { return true }
        switch portal.key {
        case "door": return f.door.x > 0
        case "entry": return f.door.y > 0
        default: return true
        }
    }

    // World-space clip planes from the same reversed-Z, off-axis projection the
    // raster pass uses. Inside means every plane dot (p, 1) is >= 0; the `w`
    // plane is the eye plane, matching the camera-pass near relaxation.
    private static func planes(_ projection: Mat4) -> [SIMD4<Double>] {
        let m = projection.transpose
        let x = SIMD4<Double>(Double(m.columns.0.x), Double(m.columns.0.y), Double(m.columns.0.z), Double(m.columns.0.w))
        let y = SIMD4<Double>(Double(m.columns.1.x), Double(m.columns.1.y), Double(m.columns.1.z), Double(m.columns.1.w))
        let z = SIMD4<Double>(Double(m.columns.2.x), Double(m.columns.2.y), Double(m.columns.2.z), Double(m.columns.2.w))
        let w = SIMD4<Double>(Double(m.columns.3.x), Double(m.columns.3.y), Double(m.columns.3.z), Double(m.columns.3.w))
        return [w, w + x, w - x, w + y, w - y, z]
    }

    private func point(_ o: Portal, _ fx: Double, _ fy: Double) -> SIMD3<Double> {
        let lo = o.lo - Self.sampleMargin, hi = o.hi + Self.sampleMargin
        let y0 = o.y0 - Self.sampleMargin, y1 = o.y1 + Self.sampleMargin
        if o.axis == 0 { return SIMD3(o.at, y0 + (y1 - y0) * fy, lo + (hi - lo) * fx) }
        return SIMD3(lo + (hi - lo) * fx, y0 + (y1 - y0) * fy, o.at)
    }

    private func inRect(_ o: Portal, _ p: SIMD3<Double>, _ margin: Double) -> Bool {
        if o.axis == 0 {
            return p.z >= o.lo - margin && p.z <= o.hi + margin
                && p.y >= o.y0 - margin && p.y <= o.y1 + margin
        }
        return p.x >= o.lo - margin && p.x <= o.hi + margin
            && p.y >= o.y0 - margin && p.y <= o.y1 + margin
    }

    // A sightline to a far opening must pass through every earlier opening on
    // the path. Axis-aligned planes make this a plane crossing plus a rect test.
    private func crosses(_ eye: SIMD3<Double>, _ target: SIMD3<Double>, _ gate: Portal, _ margin: Double) -> Bool {
        if gate.axis == 0 {
            let d = target.x - eye.x
            if abs(d) < 1e-9 { return abs(eye.x - gate.at) <= 2 * margin && inRect(gate, eye, margin) }
            let t = (gate.at - eye.x) / d
            if t < -1e-6 || t > 1 + 1e-6 { return false }
            return inRect(gate, SIMD3(gate.at, eye.y + t * (target.y - eye.y), eye.z + t * (target.z - eye.z)), margin)
        }
        let d = target.z - eye.z
        if abs(d) < 1e-9 { return abs(eye.z - gate.at) <= 2 * margin && inRect(gate, eye, margin) }
        let t = (gate.at - eye.z) / d
        if t < -1e-6 || t > 1 + 1e-6 { return false }
        return inRect(gate, SIMD3(eye.x + t * (target.x - eye.x), eye.y + t * (target.y - eye.y), gate.at), margin)
    }

    private func visible(_ o: Portal, eye: SIMD3<Double>, planes: [SIMD4<Double>], gates: [Int]) -> Bool {
        // Standing in or just beside the opening: always open to the far room.
        // A wide glazing span can cross the eye plane while its centre is
        // behind the eye, so each sample is classified by its own clip planes.
        if abs((o.axis == 0 ? eye.x : eye.z) - o.at) <= Self.crossingMargin && inRect(o, eye, Self.gateMargin) {
            return true
        }
        for fx in Self.sample {
            for fy in Self.sample {
                let p = point(o, fx, fy)
                let p4 = SIMD4<Double>(p.x, p.y, p.z, 1)
                if !planes.allSatisfy({ simd_dot($0, p4) >= 0 }) { continue }
                var blocked = false
                for gate in gates where !crosses(eye, p, portals[gate], Self.gateMargin) {
                    blocked = true
                    break
                }
                if !blocked { return true }
            }
        }
        return false
    }
}

// Geometry acceptance for the baked scene.
//
// Two independent layers:
//   1. Sliding-door probes — a grid of rays across both door pairs in the
//      closed, open and returned states. The old check only shot six rays
//      at the meeting stile and accepted "miss or >2.4 m"; this version
//      measures the seam gap, the clear opening width, the pass-through
//      depth into the room and the moved leaves, and requires the opaque
//      tree's pane regions to stay clear (transparent panes are not in the
//      opaque acceleration structure).
//   2. Coplanar / near-surface audit — CPU scan over the static opaque
//      families (paving, masonry, interior, stone, posts; 0,1,2,3,10).
//      Reports overlapping coplanar triangles, near-coplanar parallel
//      layers (0.2–2 mm), fabric seams, cross-group conflicts and
//      back-to-back contact faces, with room + material attribution.
//      This mirrors mac/Tools/coplanar-check.mjs (same defaults and class
//      names) so check.sh and offline bake scans agree.
//
// Exit codes:
//   0  door assertions pass and coplanar budgets are satisfied
//   1  a door / closure / pass-through / return assertion failed
//   2  usage, resource or GPU / Metal setup error
//   3  --strict or --budget-* coplanar criterion exceeded
//
// Usage: geometry-check <resources> [options]
//   --no-coplanar            skip the CPU coplanar audit
//   --strict                 fail unless every gated coplanar class is zero
//   --budget-critical N      fail when critical > N (also -major-cross,
//                            -major-self, -seam, -near-cross)
//   --budget-critical-area M2  fail when critical overlap area > M2
//   --top N                  individual coplanar warnings (default 12)
//   --pairs N                clusters printed per class (default 8)
//   --gap-mm / --coplanar-mm / --seam-mm / --min-area-cm2 / --self-major-cm2 / --angle-deg
//   --quiet                  one result line per layer
//   --help

import Foundation
import Metal
import simd
import Darwin

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------
enum GeometryError: Error, CustomStringConvertible {
    case usage(String)
    case load(String)
    var description: String {
        switch self {
        case .usage(let m): return m
        case .load(let m): return m
        }
    }
}

struct GeometryOptions {
    var resources: String = ""
    var scanCoplanar = true
    var strict = false
    var top = 12
    var pairs = 8
    var quiet = false
    var gapMm = 2.0
    var coplanarMm = 0.2
    var seamMm = 0.02
    var minAreaCm2 = 1.0
    var selfMajorCm2 = 50.0
    var angleDeg = 0.75
    var families: Set<UInt8> = [0, 1, 2, 3, 10]
    var budgets: [Int: Int] = [:]
    var budgetCriticalArea: Double? = nil
}

let geometryUsage = """
Usage: geometry-check <resources> [options]

  <resources>               baked resource directory (scene.json, vertices.dat, …)
  --no-coplanar             skip the CPU coplanar / near-surface audit
  --strict                  fail (exit 3) unless every gated coplanar class is zero
  --budget-<class> N        exit 3 when class count > N; class ∈ critical,
                            major-cross, major-self, seam, near-cross
  --budget-critical-area M2 exit 3 when critical overlap area > M2
  --top N                   individual coplanar warnings (default 12)
  --pairs N                 clusters printed per class (default 8)
  --gap-mm N                near-coplanar maximum gap (default 2)
  --coplanar-mm N           exact-coplanar threshold (default 0.2)
  --seam-mm N               fabric seam threshold (default 0.02)
  --min-area-cm2 N          minimum triangle and overlap area (default 1)
  --self-major-cm2 N        same-group coplanar diff-material major threshold (default 50)
  --angle-deg N             maximum normal deviation (default 0.75)
  --quiet                   summary/result lines only
  --help                    this text

Exit codes: 0 pass, 1 door/closure/pass-through/return failure,
            2 usage/load/GPU error, 3 coplanar budget failure.
"""

func geometryParseOptions(_ argv: [String]) throws -> GeometryOptions {
    var opts = GeometryOptions()
    var positionals: [String] = []
    var i = 1
    func value(_ flag: String) throws -> String {
        i += 1
        guard i < argv.count else { throw GeometryError.usage("\(flag) needs a value") }
        return argv[i]
    }
    func number(_ flag: String) throws -> Double {
        let text = try value(flag)
        guard let n = Double(text), n.isFinite, n >= 0 else { throw GeometryError.usage("\(flag) expects a non-negative number, got \(text)") }
        return n
    }
    while i < argv.count {
        let a = argv[i]
        switch a {
        case "--help", "-h": throw GeometryError.usage(geometryUsage)
        case "--no-coplanar": opts.scanCoplanar = false
        case "--strict": opts.strict = true
        case "--quiet": opts.quiet = true
        case "--top": opts.top = max(0, Int(try number(a)))
        case "--pairs": opts.pairs = max(0, Int(try number(a)))
        case "--gap-mm": opts.gapMm = try number(a)
        case "--coplanar-mm": opts.coplanarMm = try number(a)
        case "--seam-mm": opts.seamMm = try number(a)
        case "--min-area-cm2": opts.minAreaCm2 = try number(a)
        case "--self-major-cm2": opts.selfMajorCm2 = try number(a)
        case "--angle-deg": opts.angleDeg = try number(a)
        case "--budget-critical": opts.budgets[GeometryAudit.C_CRITICAL] = Int(try number(a))
        case "--budget-major-cross": opts.budgets[GeometryAudit.C_MAJOR_CROSS] = Int(try number(a))
        case "--budget-major-self": opts.budgets[GeometryAudit.C_MAJOR_SELF] = Int(try number(a))
        case "--budget-seam": opts.budgets[GeometryAudit.C_SEAM] = Int(try number(a))
        case "--budget-near-cross": opts.budgets[GeometryAudit.C_NEAR_CROSS] = Int(try number(a))
        case "--budget-critical-area": opts.budgetCriticalArea = try number(a)
        case "--families":
            let text = try value(a)
            var set = Set<UInt8>()
            for part in text.split(separator: ",") { if let n = UInt8(part) { set.insert(n) } }
            guard !set.isEmpty else { throw GeometryError.usage("--families expects a comma-separated list") }
            opts.families = set
        default:
            if a.hasPrefix("--") { throw GeometryError.usage("Unknown option \(a)") }
            positionals.append(a)
        }
        i += 1
    }
    if positionals.count > 1 { throw GeometryError.usage("Unexpected argument \(positionals[1])") }
    if let first = positionals.first { opts.resources = first }
    else if let env = ProcessInfo.processInfo.environment["CAPE_RESOURCES"], !env.isEmpty { opts.resources = env }
    else { throw GeometryError.usage("Missing <resources> (and $CAPE_RESOURCES is unset)") }
    return opts
}

// ---------------------------------------------------------------------------
// Sliding-door probe
// ---------------------------------------------------------------------------
struct GeometryRay {
    var ox, oy, oz, dx, dy, dz, maxD: Float
}

struct DoorCheckResult {
    var failures: [String] = []
    var lines: [String] = []
}

enum DoorProbe {
    static let bandLo: Float = 1.90
    static let bandHi: Float = 2.45
    static let terraceX: Float = 6.20
    static let courtX: Float = 9.075
    static let terraceOriginZ: Float = 16.40
    static let courtOriginZ: Float = -9.11

    static func band(_ v: Float) -> Bool { v >= bandLo && v <= bandHi }
    static func clear(_ v: Float, _ depth: Float) -> Bool { v == -1 || v >= depth }

    static func buildRays() -> (rays: [GeometryRay], ranges: [String: Range<Int>]) {
        var rays: [GeometryRay] = []
        var ranges: [String: Range<Int>] = [:]
        func add(_ x: Float, _ y: Float, _ z: Float, _ dx: Float, _ dy: Float, _ dz: Float, _ maxD: Float = 18) {
            rays.append(GeometryRay(ox: x, oy: y, oz: z, dx: dx, dy: dy, dz: dz, maxD: maxD))
        }
        func group(_ name: String, _ body: () -> Void) {
            let start = rays.count
            body()
            ranges[name] = start..<rays.count
        }
        let tz = terraceOriginZ, cz = courtOriginZ

        // --- terrace door (x 4.95–7.45, y 3.733–7.079, plane z≈18.62) ---
        group("t.meet") {
            for x in [Float(6.18), 6.22] {
                for y in [Float(3.85), 4.20, 4.60, 5.00, 5.40, 5.80, 6.20, 6.60, 6.95] { add(x, y, tz, 0, 0, 1) }
            }
        }
        group("t.rail") {
            for x in [Float(5.05), 5.35, 5.65, 5.95, 6.35, 6.65, 6.95, 7.25] { add(x, 3.746, tz, 0, 0, 1) }
        }
        group("t.seam") {
            for k in 0...80 { add(6.16 + Float(k) * 0.001, 5.21, tz, 0, 0, 1) }
        }
        group("t.glass") {
            for x in [Float(5.20), 5.50, 5.80, 6.90, 7.10, 7.30] {
                for y in [Float(4.50), 5.21, 6.20] { add(x, y, tz, 0, 0, 1) }
            }
        }
        group("t.jamb") {
            for x in [Float(4.97), 7.43] {
                for y in [Float(4.00), 4.50, 5.21, 6.00, 6.80] { add(x, y, tz, 0, 0, 1) }
            }
        }
        group("t.clear") {
            for y in [Float(4.00), 4.50, 5.21, 6.00, 6.80] {
                for k in 0...121 { add(4.99 + Float(k) * 0.02, y, tz, 0, 0, 1) }
            }
        }
        group("t.leaf") {
            for x in [Float(3.719), 8.681] {
                for y in [Float(4.20), 5.21, 6.50] { add(x, y, tz, 0, 0, 1) }
            }
        }

        // --- court door (x 8.05–10.10, y 0.969–3.906, plane z≈-11.31) ---
        group("c.meet") {
            for x in [Float(9.055), 9.095] {
                for y in [Float(1.10), 1.45, 1.80, 2.12, 2.50, 2.90, 3.20, 3.50] { add(x, y, cz, 0, 0, -1) }
            }
        }
        group("c.railBottom") {
            for x in [Float(8.15), 8.45, 8.75, 9.00, 9.20, 9.50, 9.80, 10.00] { add(x, 0.982, cz, 0, 0, -1) }
        }
        group("c.railTop") {
            for x in [Float(8.15), 8.45, 8.75, 9.00, 9.20, 9.50, 9.80, 10.00] { add(x, 3.893, cz, 0, 0, -1) }
        }
        group("c.seam") {
            for k in 0...80 { add(9.035 + Float(k) * 0.001, 2.12, cz, 0, 0, -1) }
        }
        group("c.glass") {
            for x in [Float(8.40), 8.80, 9.40, 9.90] {
                for y in [Float(1.60), 2.12, 2.70] { add(x, y, cz, 0, 0, -1) }
            }
        }
        group("c.jamb") {
            for x in [Float(8.03), 10.13] {
                for y in [Float(1.10), 1.60, 2.12, 2.70, 3.40] { add(x, y, cz, 0, 0, -1) }
            }
        }
        group("c.clear") {
            // 8.07..10.07: x=10.09 is the open leaf/jamb boundary, checked by c.jamb.
            for y in [Float(1.10), 1.60, 2.12, 2.70, 3.40] {
                for k in 0...100 { add(8.07 + Float(k) * 0.02, y, cz, 0, 0, -1) }
            }
        }
        group("c.leaf") {
            for x in [Float(7.046), 11.104] {
                for y in [Float(1.20), 2.12, 3.20] { add(x, y, cz, 0, 0, -1) }
            }
        }
        return (rays, ranges)
    }

    static let kernelSource = """
    #include <metal_stdlib>
    #include <metal_raytracing>
    using namespace metal;
    using namespace raytracing;

    kernel void probe(instance_acceleration_structure tree [[buffer(0)]],
                      device const float *rays [[buffer(1)]],
                      device float *dst [[buffer(2)]],
                      uint tid [[thread_position_in_grid]]) {
        const device float *r = rays + tid * 8;
        ray rr;
        rr.origin = float3(r[0], r[1], r[2]);
        rr.direction = float3(r[3], r[4], r[5]);
        rr.min_distance = 0.001f;
        rr.max_distance = r[6];
        intersector<triangle_data, instancing> tracer;
        tracer.assume_geometry_type(geometry_type::triangle);
        auto hit = tracer.intersect(rr, tree, 0xff);
        dst[tid] = hit.type == intersection_type::none ? -1.f : hit.distance;
    }
    """

    static func cast(_ world: World, _ gpu: MTLDevice, _ pipeline: MTLComputePipelineState,
                     _ rayBuffer: MTLBuffer, _ rays: [GeometryRay]) throws -> [[Float]] {
        var all: [[Float]] = []
        for n in 0...2 {
            let draw = try checked(world.queue.makeCommandBuffer(), "Door probe command buffer")
            let cfg = world.rigs(Vec4(repeating: n == 1 ? 1 : 0))
            try world.updateTrees(draw, cfg, n)
            let output = try checked(gpu.makeBuffer(length: rays.count * MemoryLayout<Float>.stride, options: .storageModeShared), "Door probe output")
            let encoder = try checked(draw.makeComputeCommandEncoder(), "Door probe encoder")
            encoder.setComputePipelineState(pipeline)
            encoder.setAccelerationStructure(world.acceleration, bufferIndex: 0)
            for geometry in world.geometries { encoder.useResource(geometry, usage: .read) }
            encoder.setBuffer(rayBuffer, offset: 0, index: 1)
            encoder.setBuffer(output, offset: 0, index: 2)
            let threads = MTLSize(width: rays.count, height: 1, depth: 1)
            encoder.dispatchThreads(threads, threadsPerThreadgroup: MTLSize(width: min(64, rays.count), height: 1, depth: 1))
            encoder.endEncoding()
            draw.commit()
            draw.waitUntilCompleted()
            if let error = draw.error { throw GeometryError.load("Door probe failed: \(error)") }
            let pointer = output.contents().assumingMemoryBound(to: Float.self)
            all.append(Array(UnsafeBufferPointer(start: pointer, count: rays.count)))
        }
        return all
    }

    // Measure the gap between the two meeting stiles of a closed door.
    // The scan is 80 mm wide at 1 mm spacing: stiles must cover everything
    // except a central gap of at most 10 mm.
    static func seamGap(_ closed: [Float], range: Range<Int>, x0: Float, step: Float,
                        center: Float) -> (gap: Float, ok: Bool, detail: String) {
        let values = Array(closed[range])
        let edgeL = x0, edgeR = x0 + Float(values.count - 1) * step
        var runs: [(Float, Float)] = []
        var start: Int? = nil
        for (k, v) in values.enumerated() {
            let open = !band(v)
            if open && start == nil { start = k }
            if !open, let s = start {
                runs.append((x0 + Float(s) * step, x0 + Float(k - 1) * step + step))
                start = nil
            }
        }
        if let s = start { runs.append((x0 + Float(s) * step, x0 + Float(values.count - 1) * step + step)) }
        var ok = true
        var detail: [String] = []
        // Open runs may only sit in the middle of the scan; an edge run means
        // the stile does not reach the scanned seam region.
        let midRuns = runs.filter { $0.1 >= center - 0.03 && $0.0 <= center + 0.03 }
        let badRuns = runs.filter { $0.0 <= edgeL + 0.011 || $0.1 >= edgeR - 0.011 }
        if midRuns.count > 1 {
            ok = false
            detail.append("expected at most one seam gap near x=\(String(format: "%.3f", center)), found \(midRuns.count)")
        }
        if !badRuns.isEmpty {
            ok = false
            detail.append("stile coverage gap at scan edge \(badRuns.map { String(format: "%.3f-%.3f", $0.0, $0.1) }.joined(separator: ","))")
        }
        // Gap = distance between the innermost band hits on either side of the
        // centre. This is limited by the 1 mm scan pitch but not by whole
        // open samples, and it also covers overlapping (0 mm) stiles.
        var leftHit: Float? = nil, rightHit: Float? = nil
        var leftCount = 0, rightCount = 0
        for (k, v) in values.enumerated() where band(v) {
            let x = x0 + Float(k) * step
            if x <= center { leftHit = max(leftHit ?? -Float.infinity, x); if x <= center - 0.015 { leftCount += 1 } }
            if x >= center { rightHit = min(rightHit ?? Float.infinity, x); if x >= center + 0.015 { rightCount += 1 } }
        }
        var gap: Float = 0
        if let l = leftHit, let r = rightHit {
            gap = max(0, r - l)
        } else {
            ok = false
            detail.append("meeting stiles not found on both sides of the seam")
        }
        if gap > 0.010 {
            ok = false
            detail.append(String(format: "seam gap %.1f mm > 10 mm", gap * 1000))
        }
        if leftCount < 2 || rightCount < 2 {
            ok = false
            detail.append("meeting stiles missing (left \(leftCount) hits, right \(rightCount) hits in band)")
        }
        return (gap, ok, ok ? "seam gap \(String(format: "%.1f", gap * 1000)) mm" : detail.joined(separator: "; "))
    }

    static func check(_ world: World, _ gpu: MTLDevice, _ opts: GeometryOptions) throws -> DoorCheckResult {
        var result = DoorCheckResult()
        let (rays, ranges) = buildRays()
        let function = try gpu.makeLibrary(source: kernelSource, options: nil).makeFunction(name: "probe")!
        let pipeline = try gpu.makeComputePipelineState(function: function)
        var raw = [Float]()
        raw.reserveCapacity(rays.count * 8)
        for r in rays {
            raw.append(r.ox); raw.append(r.oy); raw.append(r.oz)
            raw.append(r.dx); raw.append(r.dy); raw.append(r.dz)
            raw.append(r.maxD); raw.append(0)
        }
        let rayBuffer = try checked(gpu.makeBuffer(bytes: raw, length: raw.count * MemoryLayout<Float>.stride, options: .storageModeShared), "Door probe rays")

        let all = try cast(world, gpu, pipeline, rayBuffer, rays)
        let closed = all[0], open = all[1], returned = all[2]

        func slice(_ values: [Float], _ name: String) -> [Float] {
            guard let range = ranges[name] else { return [] }
            return Array(values[range])
        }
        func fail(_ message: String) {
            if result.failures.count < 40 { result.failures.append(message) }
        }
        func failSamples(_ name: String, _ state: String, _ values: [Float], _ range: Range<Int>, _ predicate: (Float) -> Bool, _ expectation: String) {
            let bad = values.enumerated().filter { !predicate($0.element) }
            if !bad.isEmpty {
                let sample = bad.prefix(4).map { "ray \(range.lowerBound + $0.offset) t=\(String(format: "%.3f", $0.element))" }.joined(separator: ", ")
                fail("\(name) [\(state)]: \(bad.count)/\(values.count) rays violate \(expectation) (\(sample))")
            }
        }

        // Validate every probe result.
        for (state, values) in [("closed", closed), ("open", open), ("returned", returned)] {
            for (i, v) in values.enumerated() where !(v.isFinite && (v == -1 || (v > 0.01 && v <= 18.01))) {
                fail("ray \(i) [\(state)] invalid intersection \(v)")
                break
            }
        }

        // ---- closed state ---------------------------------------------------
        let tMeetC = slice(closed, "t.meet"), tRailC = slice(closed, "t.rail")
        let cMeetC = slice(closed, "c.meet"), cRailBC = slice(closed, "c.railBottom"), cRailTC = slice(closed, "c.railTop")
        let tJambC = slice(closed, "t.jamb"), cJambC = slice(closed, "c.jamb")
        let tGlassC = slice(closed, "t.glass"), cGlassC = slice(closed, "c.glass")
        let tLeafC = slice(closed, "t.leaf"), cLeafC = slice(closed, "c.leaf")

        failSamples("terrace.meet", "closed", tMeetC, ranges["t.meet"]!, { DoorProbe.band($0) }, "meeting stile hit in 1.90–2.45 m")
        failSamples("terrace.rail", "closed", tRailC, ranges["t.rail"]!, { DoorProbe.band($0) }, "bottom rail hit in 1.90–2.45 m")
        failSamples("court.meet", "closed", cMeetC, ranges["c.meet"]!, { DoorProbe.band($0) }, "meeting stile hit in 1.90–2.45 m")
        failSamples("court.railBottom", "closed", cRailBC, ranges["c.railBottom"]!, { DoorProbe.band($0) }, "bottom rail hit in 1.90–2.45 m")
        failSamples("court.railTop", "closed", cRailTC, ranges["c.railTop"]!, { DoorProbe.band($0) }, "top rail hit in 1.90–2.45 m")
        failSamples("terrace.jamb", "closed", tJambC, ranges["t.jamb"]!, { DoorProbe.band($0) }, "fixed jamb hit in 1.90–2.45 m")
        failSamples("court.jamb", "closed", cJambC, ranges["c.jamb"]!, { DoorProbe.band($0) }, "fixed jamb hit in 1.90–2.45 m")
        // Transparent panes are excluded from the opaque tree: closed rays
        // through glass must reach well beyond the door, never stop on it.
        failSamples("terrace.glass", "closed", tGlassC, ranges["t.glass"]!, { DoorProbe.clear($0, 6.0) }, "clear pane (hit -1 or ≥6.0 m)")
        failSamples("court.glass", "closed", cGlassC, ranges["c.glass"]!, { DoorProbe.clear($0, 8.0) }, "clear pane (hit -1 or ≥8.0 m)")
        // The leaves' open positions must be empty while closed.
        failSamples("terrace.leaf", "closed", tLeafC, ranges["t.leaf"]!, { !DoorProbe.band($0) }, "open-leaf position clear")
        failSamples("court.leaf", "closed", cLeafC, ranges["c.leaf"]!, { !DoorProbe.band($0) }, "open-leaf position clear")
        let tSeam = seamGap(closed, range: ranges["t.seam"]!, x0: 6.16, step: 0.001, center: terraceX)
        let cSeam = seamGap(closed, range: ranges["c.seam"]!, x0: 9.035, step: 0.001, center: courtX)
        if !tSeam.ok { fail("terrace.seam [closed]: \(tSeam.detail)") }
        if !cSeam.ok { fail("court.seam [closed]: \(cSeam.detail)") }

        // ---- open state -----------------------------------------------------
        let tClear = slice(open, "t.clear"), cClear = slice(open, "c.clear")
        let tLeafO = slice(open, "t.leaf"), cLeafO = slice(open, "c.leaf")
        let tJambO = slice(open, "t.jamb"), cJambO = slice(open, "c.jamb")
        let tSeamO = slice(open, "t.seam"), cSeamO = slice(open, "c.seam")

        failSamples("terrace.clear", "open", tClear, ranges["t.clear"]!, { DoorProbe.clear($0, 6.0) }, "pass-through (-1 or ≥6.0 m)")
        failSamples("court.clear", "open", cClear, ranges["c.clear"]!, { DoorProbe.clear($0, 8.0) }, "pass-through (-1 or ≥8.0 m)")
        failSamples("terrace.leaf", "open", tLeafO, ranges["t.leaf"]!, { DoorProbe.band($0) }, "moved leaf hit in 1.90–2.45 m")
        failSamples("court.leaf", "open", cLeafO, ranges["c.leaf"]!, { DoorProbe.band($0) }, "moved leaf hit in 1.90–2.45 m")
        failSamples("terrace.jamb", "open", tJambO, ranges["t.jamb"]!, { DoorProbe.band($0) }, "fixed jamb hit in 1.90–2.45 m")
        failSamples("court.jamb", "open", cJambO, ranges["c.jamb"]!, { DoorProbe.band($0) }, "fixed jamb hit in 1.90–2.45 m")
        failSamples("terrace.seam", "open", tSeamO, ranges["t.seam"]!, { !DoorProbe.band($0) }, "seam clear when open")
        failSamples("court.seam", "open", cSeamO, ranges["c.seam"]!, { !DoorProbe.band($0) }, "seam clear when open")

        // Measure the free opening width from the clear grid: widest run of
        // pass-through rays. Both boundaries are additionally pinned by jamb.
        // The clear grid is rows (y) × columns (x). Find the longest run of
        // pass-through rays within any row; the jambs pin the outer bounds.
        func opening(_ values: [Float], columns: Int, x0: Float, step: Float, depth: Float) -> (width: Float, first: Float, last: Float, minHit: Float, hits: Int, misses: Int) {
            var bestStart = -1, bestLen = 0
            var minHit: Float = .infinity, hits = 0, misses = 0
            let rows = values.count / columns
            for row in 0..<rows {
                var curStart = -1, curLen = 0
                for k in 0..<columns {
                    let v = values[row * columns + k]
                    if v == -1 { misses += 1 } else { hits += 1; minHit = min(minHit, v) }
                    if DoorProbe.clear(v, depth) {
                        if curStart < 0 { curStart = k }
                        curLen += 1
                        if curLen > bestLen { bestLen = curLen; bestStart = curStart }
                    } else { curStart = -1; curLen = 0 }
                }
            }
            guard bestStart >= 0, bestLen > 0 else { return (0, 0, 0, minHit, hits, misses) }
            let first = x0 + Float(bestStart) * step
            let last = x0 + Float(bestStart + bestLen - 1) * step
            return (last - first + step, first, last, minHit, hits, misses)
        }
        let tOpen = opening(tClear, columns: 122, x0: 4.99, step: 0.02, depth: 6.0)
        let cOpen = opening(cClear, columns: 101, x0: 8.07, step: 0.02, depth: 8.0)
        let tCenter = (tOpen.first + tOpen.last) * 0.5, cCenter = (cOpen.first + cOpen.last) * 0.5
        if tOpen.width < 2.35 || tOpen.width > 2.50 {
            fail(String(format: "terrace.clear [open]: clear width %.3f m outside 2.35–2.50 m", tOpen.width))
        }
        if abs(tCenter - terraceX) > 0.05 {
            fail(String(format: "terrace.clear [open]: opening centre %.3f m outside 6.20±0.05", tCenter))
        }
        if cOpen.width < 1.95 || cOpen.width > 2.10 {
            fail(String(format: "court.clear [open]: clear width %.3f m outside 1.95–2.10 m", cOpen.width))
        }
        if abs(cCenter - courtX) > 0.05 {
            fail(String(format: "court.clear [open]: opening centre %.3f m outside 9.075±0.05", cCenter))
        }

        // ---- returned state -------------------------------------------------
        var mismatch = 0
        for (a, b) in zip(closed, returned) where abs(a - b) > 1e-4 { mismatch += 1 }
        if mismatch > 0 { fail("return [closed after open]: \(mismatch)/\(closed.count) rays differ from the closed state") }

        result.lines.append(String(
            format: "  terrace: closed meet=%.2f–%.2f m rail=%.2f–%.2f m; %@; open clear %.2f m [%.2f..%.2f] depth≥%.2f m (%d hits/%d misses); moved-leaf %d/%d; return exact",
            tMeetC.min() ?? 0, tMeetC.max() ?? 0, tRailC.min() ?? 0, tRailC.max() ?? 0, tSeam.detail,
            tOpen.width, tOpen.first, tOpen.last, tOpen.minHit == .infinity ? 0 : tOpen.minHit,
            tOpen.hits, tOpen.misses,
            tLeafO.filter { DoorProbe.band($0) }.count, tLeafO.count))
        result.lines.append(String(
            format: "  court: closed meet=%.2f–%.2f m rail=%.2f–%.2f m; %@; open clear %.2f m [%.2f..%.2f] depth≥%.2f m (%d hits/%d misses); moved-leaf %d/%d; return exact",
            cMeetC.min() ?? 0, cMeetC.max() ?? 0, cRailBC.min() ?? 0, cRailBC.max() ?? 0, cSeam.detail,
            cOpen.width, cOpen.first, cOpen.last, cOpen.minHit == .infinity ? 0 : cOpen.minHit,
            cOpen.hits, cOpen.misses,
            cLeafO.filter { DoorProbe.band($0) }.count, cLeafO.count))
        result.lines.append(String(
            format: "  probes: %d rays × {closed, open, returned}; opaque tree excludes the transparent panes (glass rays reach ≥6.0 m / ≥8.0 m)",
            rays.count))
        return result
    }
}

// ---------------------------------------------------------------------------
// Coplanar / near-surface audit (mirrors mac/Tools/coplanar-check.mjs)
// ---------------------------------------------------------------------------
enum GeometryAudit {
    static let C_CRITICAL = 0, C_SEAM = 1, C_MAJOR_CROSS = 2, C_MAJOR_SELF = 3, C_NEAR_CROSS = 4
    static let C_OPPOSED_CROSS = 5, C_MINOR_SELF = 6, C_NEAR_SELF = 7, C_OPPOSED_SELF = 8
    static let C_NEAR_OPPOSED_CROSS = 9, C_NEAR_OPPOSED_SELF = 10, C_DUPLICATE = 11

    static let classNames = ["critical", "seam", "major-cross", "major-self", "near-cross", "opposed-cross", "minor-self", "near-self", "opposed-self", "near-opposed-cross", "near-opposed-self", "duplicate-self"]
    static let classNotes = [
        "cross-group, same-facing, coplanar, different material",
        "cloth/silk layers <2 mm apart (fabric seam)",
        "cross-group, same-facing, coplanar, same material",
        "same-group, same-facing, coplanar, different material, large",
        "cross-group, same-facing, 0.2-2 mm apart",
        "cross-group, back-to-back, same plane",
        "same-group, same-facing, coplanar, different material, small",
        "same-group, same-facing, 0.2-2 mm apart",
        "same-group, back-to-back, same plane",
        "cross-group, back-to-back, 0.2-2 mm apart (layered interface)",
        "same-group, back-to-back, 0.2-2 mm apart (thin sheet / layer)",
        "same-group, same-facing, coplanar, same material",
    ]
    static let gatedClasses: Set<Int> = [C_CRITICAL, C_SEAM, C_MAJOR_CROSS, C_MAJOR_SELF, C_NEAR_CROSS]
    static let clusterClasses = [C_CRITICAL, C_SEAM, C_MAJOR_CROSS, C_MAJOR_SELF, C_NEAR_CROSS, C_OPPOSED_CROSS]
    static let clothKinds: Set<UInt16> = [2, 10]
    static let familyNames: [UInt8: String] = [0: "paving", 1: "masonry", 2: "interior", 3: "stone", 4: "foliage", 5: "forest", 8: "pool", 9: "ocean", 10: "post", 11: "glass"]
    static let kindNames = ["wood", "rock", "cloth", "stone", "metal", "porcelain", "lit", "art", "leaf", "floor", "silk", "tea", "paper", "rug", "shade", "diffuser", "cove"]
    static let masonryStyle = ["rock", "frame", "teak", "light", "pier", "casing", "reveal", "louver", "coping", "brass", "nosing", "cap", "cleft", "spill"]

    struct Tri {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>
        var n: SIMD3<Float>
        var d: Float
        var lo: SIMD3<Float>
        var hi: SIMD3<Float>
        var area: Float
        var group: Int32
        var tri: Int32
        var style: UInt16
        var tint: UInt32
        var family: UInt8
        var side: Int8
    }

    struct Finding {
        var cls: Int
        var area: Float
        var gap: Float
        var x, y, z: Float
        var o1, o2: Int32
        var sameGroup: Bool
        var sameFacing: Bool
        var sameMat: Bool
        var cloth: Bool
    }

    struct ClassStat {
        var n = 0
        var area = 0.0
        var maxArea: Float = 0
        var maxGap: Float = 0
    }

    struct PairStat {
        var n = 0
        var area = 0.0
        var maxArea: Float = 0
        var maxGap: Float = 0
        var sample = -1
    }

    static func round3(_ v: Float) -> Float { (v * 1000).rounded() / 1000 }

    static func roomOf(_ x: Float, _ y: Float, _ z: Float) -> String {
        if y < 0.86 { return x < 0 && z < 18.7 ? "崖壁/基础" : "室外/基础" }
        if z > 18.6 {
            if x > 14.9 && y >= 3.9 { return "海景健身房" }
            if x > 12.3 { return "雨庭/东侧露台" }
            return y >= 3.5 ? "听雨客厅" : "观景露台"
        }
        if x > 23.45 { return "Gallery 东侧外墙" }
        if z < -11.345 {
            if y >= 4.33 { return x < 15.9 ? "临海主卧" : ((x > 18.3 && x < 21.2) ? "天井楼梯" : "西北庭院/连廊") }
            if x < 6.215 { return "茗香茶室" }
            if x < 15.665 { return "雨庭会客厅" }
            if x > 18.3 && x < 21.2 { return "天井楼梯" }
            return "西北庭院/连廊"
        }
        if x > 21.73 { return "天井楼梯" }
        if x >= 15.655 {
            let rows = y >= 4.33 ? ["衣帽间", "影音室", "花园客卧", "海风画室"] : ["岛台厨房", "海景餐厅", "藏书室", "雨庭浴室"]
            let row = z < -3.87 ? 0 : z < 3.61 ? 1 : z < 11.09 ? 2 : 3
            return rows[row]
        }
        if y >= 4.33 && x >= 0.5 { return "上层露台" }
        return z > 8.9 ? "观景露台/阶梯" : "露台/雨庭"
    }

    static func materialOf(family: UInt8, style: UInt16, tint: UInt32) -> String {
        let r = (tint >> 16) & 0xff, g = (tint >> 8) & 0xff, b = tint & 0xff
        let tinted = !(r == 255 && g == 255 && b == 255)
        var base: String
        if family == 1 { base = "masonry/" + (Int(style) < masonryStyle.count ? masonryStyle[Int(style)] : "style\(style)") }
        else if family == 2 { base = Int(style) < kindNames.count ? kindNames[Int(style)] : "kind\(style)" }
        else { base = familyNames[family] ?? "family\(family)" }
        return tinted ? base + "#" + String(format: "%02x%02x%02x", r, g, b) : base
    }

    static func pairKey(_ g1: String, _ g2: String) -> String { g1 <= g2 ? "\(g1) || \(g2)" : "\(g2) || \(g1)" }

    static func project(_ t: Tri, _ axis: Int, _ i: Int) -> SIMD2<Float> {
        let p = i == 0 ? t.a : (i == 1 ? t.b : t.c)
        switch axis {
        case 0: return SIMD2(p.z, p.y)
        case 1: return SIMD2(p.x, p.z)
        default: return SIMD2(p.x, p.y)
        }
    }

    static func signedArea(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
        (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
    }

    struct Overlap { var area: Float; var u: Float; var v: Float }

    static func overlap(_ t1: Tri, _ t2: Tri, _ axis: Int) -> Overlap? {
        var p1 = (project(t1, axis, 0), project(t1, axis, 1), project(t1, axis, 2))
        var p2 = (project(t2, axis, 0), project(t2, axis, 1), project(t2, axis, 2))
        if signedArea(p1.0, p1.1, p1.2) < 0 { let t = p1.1; p1.1 = p1.2; p1.2 = t }
        if signedArea(p2.0, p2.1, p2.2) < 0 { let t = p2.1; p2.1 = p2.2; p2.2 = t }
        var poly: [SIMD2<Float>] = [p1.0, p1.1, p1.2]
        var next: [SIMD2<Float>] = []
        let clipPts = [p2.0, p2.1, p2.2]
        for e in 0..<3 {
            let p = clipPts[e], q = clipPts[(e + 1) % 3]
            let ex = q.x - p.x, ey = q.y - p.y
            next.removeAll(keepingCapacity: true)
            let count = poly.count
            if count == 0 { return nil }
            for k in 0..<count {
                let cur = poly[k]
                let prev = poly[(k + count - 1) % count]
                let curIn = ex * (cur.y - p.y) - ey * (cur.x - p.x) >= -1e-6
                let prevIn = ex * (prev.y - p.y) - ey * (prev.x - p.x) >= -1e-6
                if curIn != prevIn {
                    let dx = cur.x - prev.x, dy = cur.y - prev.y
                    let denom = ex * dy - ey * dx
                    if abs(denom) > 1e-12 {
                        let tt = ((prev.x - p.x) * ey - (prev.y - p.y) * ex) / denom
                        next.append(SIMD2(prev.x + tt * dx, prev.y + tt * dy))
                    }
                }
                if curIn { next.append(cur) }
            }
            swap(&poly, &next)
            if poly.isEmpty { return nil }
        }
        let count = poly.count
        if count < 3 { return nil }
        var area: Float = 0, cu: Float = 0, cv: Float = 0
        for k in 0..<count {
            let u = poly[k], v = poly[(k + 1) % count]
            area += u.x * v.y - v.x * u.y
            cu += u.x; cv += u.y
        }
        area = abs(area) * 0.5
        if area < 1e-9 { return nil }
        return Overlap(area: area, u: cu / Float(count), v: cv / Float(count))
    }

    // Local plane gap at the overlap centroid (same maths as the JS tool).
    static func localGap(_ info: Overlap, _ t1: Tri, _ t2: Tri, _ axis: Int) -> Float {
        let n1 = t1.n, n2 = t2.n
        var x: Float, y: Float, z: Float
        switch axis {
        case 0:
            z = info.u; y = info.v
            x = (t1.d - n1.y * y - n1.z * z) / n1.x
        case 1:
            x = info.u; z = info.v
            y = (t1.d - n1.x * x - n1.z * z) / n1.y
        default:
            x = info.u; y = info.v
            z = (t1.d - n1.x * x - n1.y * y) / n1.z
        }
        let dx = x - t2.a.x, dy = y - t2.a.y, dz = z - t2.a.z
        return abs(n2.x * dx + n2.y * dy + n2.z * dz)
    }

    static func run(world: World, options opts: GeometryOptions) -> Int32 {
        let started = Date()
        let scene = world.config
        let vertexStride = 48
        // Group vertex offsets (groups are emitted in vertex order by bake.mjs).
        var selected: [(group: Batch, voff: Int, sceneIndex: Int)] = []
        var cursor = 0
        for (sceneIndex, g) in scene.groups.enumerated() {
            if opts.families.contains(UInt8(g.family)) { selected.append((g, cursor, sceneIndex)) }
            cursor += g.base
        }
        guard cursor == scene.nv else {
            print("coplanar audit: FAIL — vertex layout mismatch (\(cursor) != \(scene.nv))")
            return 3
        }
        let minTriArea = Float(opts.minAreaCm2 * 1e-4)
        let minOverlap = Float(opts.minAreaCm2 * 1e-4)
        let gapMax = Float(opts.gapMm / 1000)
        let coplanarMax = Float(opts.coplanarMm / 1000)
        let seamMax = Float(opts.seamMm / 1000)
        let selfMajor = Float(opts.selfMajorCm2 * 1e-4)
        let cosAngle = Float(cos(opts.angleDeg * Double.pi / 180))
        let dSlack = Float(0.35)
        let invCell = Float(1.0 / 0.5)
        let cellOffset = 1024

        let nv = UnsafeRawPointer(world.vertices.contents())
        let ni = world.indices.contents().bindMemory(to: UInt32.self, capacity: scene.ni)
        func vf(_ index: Int, _ byteOffset: Int) -> Float {
            UnsafeRawPointer(nv).load(fromByteOffset: index * vertexStride + byteOffset, as: Float.self)
        }
        func vu16(_ index: Int, _ byteOffset: Int) -> UInt16 {
            UnsafeRawPointer(nv).load(fromByteOffset: index * vertexStride + byteOffset, as: UInt16.self)
        }
        func vu8(_ index: Int, _ byteOffset: Int) -> UInt8 {
            UnsafeRawPointer(nv).load(fromByteOffset: index * vertexStride + byteOffset, as: UInt8.self)
        }

        var tris: [Tri] = []
        var familyTriangles = 0
        var skippedTiny = 0
        var skippedBad = 0
        for item in selected {
            let g = item.group, voff = item.voff, sceneIndex = item.sceneIndex
            familyTriangles += g.count / 3
            guard g.first >= 0, g.first + g.count <= scene.ni, g.base >= 0, voff + g.base <= scene.nv else { continue }
            for k in stride(from: 0, to: g.count, by: 3) {
                let ia = Int(ni[g.first + k]) - voff
                let ib = Int(ni[g.first + k + 1]) - voff
                let ic = Int(ni[g.first + k + 2]) - voff
                guard ia >= 0, ia < g.base, ib >= 0, ib < g.base, ic >= 0, ic < g.base else { skippedBad += 1; continue }
                let va = voff + ia, vb = voff + ib, vc = voff + ic
                let a = SIMD3<Float>(vf(va, 0), vf(va, 4), vf(va, 8))
                let b = SIMD3<Float>(vf(vb, 0), vf(vb, 4), vf(vb, 8))
                let c = SIMD3<Float>(vf(vc, 0), vf(vc, 4), vf(vc, 8))
                let e1 = b - a, e2 = c - a
                let cross = SIMD3<Float>(e1.y * e2.z - e1.z * e2.y, e1.z * e2.x - e1.x * e2.z, e1.x * e2.y - e1.y * e2.x)
                let len = simd_length(cross)
                let area = len * 0.5
                if !area.isFinite || area < minTriArea { skippedTiny += 1; continue }
                var n = cross / len
                var side: Int8 = 1
                let ax = abs(n.x), ay = abs(n.y), az = abs(n.z)
                if ax >= ay && ax >= az { if n.x < 0 { n = -n; side = -1 } }
                else if ay >= az { if n.y < 0 { n = -n; side = -1 } }
                else if n.z < 0 { n = -n; side = -1 }
                let d = simd_dot(n, a)
                let lo = simd_min(simd_min(a, b), c)
                let hi = simd_max(simd_max(a, b), c)
                let style = vu16(va, 14)
                let tint = UInt32(vu8(va, 32)) << 16 | UInt32(vu8(va, 33)) << 8 | UInt32(vu8(va, 34))
                tris.append(Tri(a: a, b: b, c: c, n: n, d: d, lo: lo, hi: hi, area: area,
                                group: Int32(sceneIndex), tri: Int32(k / 3), style: style, tint: tint,
                                family: UInt8(g.family), side: side))
            }
        }
        let t = tris.count

        // ---- spatial hash ---------------------------------------------------
        var cells = [Int64: [Int32]]()
        cells.reserveCapacity(40000)
        var ranges = [Int32](repeating: 0, count: t * 6)
        var inserts = 0
        for o in 0..<t {
            let tri = tris[o]
            let x0 = Int32(floor(tri.lo.x * invCell)), y0 = Int32(floor(tri.lo.y * invCell)), z0 = Int32(floor(tri.lo.z * invCell))
            let x1 = Int32(floor(tri.hi.x * invCell)), y1 = Int32(floor(tri.hi.y * invCell)), z1 = Int32(floor(tri.hi.z * invCell))
            ranges[o * 6] = x0; ranges[o * 6 + 1] = y0; ranges[o * 6 + 2] = z0
            ranges[o * 6 + 3] = x1; ranges[o * 6 + 4] = y1; ranges[o * 6 + 5] = z1
            if (Int(x1 - x0) + 1) * (Int(y1 - y0) + 1) * (Int(z1 - z0) + 1) > 100000 { continue }
            for ix in x0...x1 {
                for iy in y0...y1 {
                    for iz in z0...z1 {
                        let key = (Int64(ix + Int32(cellOffset)) << 42) | (Int64(iy + Int32(cellOffset)) << 21) | Int64(iz + Int32(cellOffset))
                        cells[key, default: []].append(Int32(o))
                        inserts += 1
                    }
                }
            }
        }
        func decode(_ key: Int64) -> (Int32, Int32, Int32) {
            let iz = Int32(key & 0x1fffff) - Int32(cellOffset)
            let iy = Int32((key >> 21) & 0x1fffff) - Int32(cellOffset)
            let ix = Int32((key >> 42) & 0x1fffff) - Int32(cellOffset)
            return (ix, iy, iz)
        }

        // ---- pair scan ------------------------------------------------------
        var findings: [Finding] = []
        var pairs = 0, planeHits = 0, overlapHits = 0
        let c0 = C_CRITICAL, cSeam = C_SEAM, cMajorCross = C_MAJOR_CROSS, cMajorSelf = C_MAJOR_SELF, cNearCross = C_NEAR_CROSS
        let cOppCross = C_OPPOSED_CROSS, cMinorSelf = C_MINOR_SELF, cNearSelf = C_NEAR_SELF, cOppSelf = C_OPPOSED_SELF
        let cNearOppCross = C_NEAR_OPPOSED_CROSS, cNearOppSelf = C_NEAR_OPPOSED_SELF, cDup = C_DUPLICATE
        for (key, list) in cells {
            let (kx, ky, kz) = decode(key)
            let count = list.count
            if count < 2 { continue }
            for ai in 0..<(count - 1) {
                let o1 = Int(list[ai])
                let t1 = tris[o1]
                let b1 = o1 * 6
                let n1x = t1.n.x, n1y = t1.n.y, n1z = t1.n.z
                let axAbs = abs(n1x), ayAbs = abs(n1y), azAbs = abs(n1z)
                let axis = axAbs >= ayAbs && axAbs >= azAbs ? 0 : (ayAbs >= azAbs ? 1 : 2)
                let u0 = axis == 0 ? 2 : 0
                let v0 = axis == 0 ? 1 : (axis == 1 ? 2 : 1)
                for bi in (ai + 1)..<count {
                    let o2 = Int(list[bi])
                    let b2 = o2 * 6
                    // Test each pair once, in the lexicographically smallest shared cell.
                    if max(ranges[b1], ranges[b2]) != kx || max(ranges[b1 + 1], ranges[b2 + 1]) != ky || max(ranges[b1 + 2], ranges[b2 + 2]) != kz { continue }
                    pairs += 1
                    let t2 = tris[o2]
                    let dot = simd_dot(t1.n, t2.n)
                    if dot < cosAngle { continue }
                    if abs(t1.d - t2.d) > gapMax + dSlack { continue }
                    // 2D projected AABB overlap.
                    let l1 = t1.lo, h1 = t1.hi, l2 = t2.lo, h2 = t2.hi
                    let u1lo: Float = u0 == 0 ? l1.x : (u0 == 1 ? l1.y : l1.z)
                    let u1hi: Float = u0 == 0 ? h1.x : (u0 == 1 ? h1.y : h1.z)
                    let u2lo: Float = u0 == 0 ? l2.x : (u0 == 1 ? l2.y : l2.z)
                    let u2hi: Float = u0 == 0 ? h2.x : (u0 == 1 ? h2.y : h2.z)
                    let v1lo: Float = v0 == 0 ? l1.x : (v0 == 1 ? l1.y : l1.z)
                    let v1hi: Float = v0 == 0 ? h1.x : (v0 == 1 ? h1.y : h1.z)
                    let v2lo: Float = v0 == 0 ? l2.x : (v0 == 1 ? l2.y : l2.z)
                    let v2hi: Float = v0 == 0 ? h2.x : (v0 == 1 ? h2.y : h2.z)
                    if u1lo > u2hi + 1e-6 || u2lo > u1hi + 1e-6 || v1lo > v2hi + 1e-6 || v2lo > v1hi + 1e-6 { continue }
                    planeHits += 1
                    guard let info = overlap(t1, t2, axis), info.area >= minOverlap else { continue }
                    let gap = localGap(info, t1, t2, axis)
                    if gap > gapMax { continue }
                    overlapHits += 1
                    let sameGroup = t1.group == t2.group
                    let sameFacing = t1.side == t2.side
                    let sameMat = t1.family == t2.family && t1.style == t2.style && t1.tint == t2.tint
                    let cloth = t1.family == 2 && t2.family == 2 && clothKinds.contains(t1.style) && clothKinds.contains(t2.style)
                    let coplanar = gap <= coplanarMax
                    let cls: Int
                    if !sameGroup && sameFacing && coplanar && !sameMat { cls = c0 }
                    else if sameFacing && cloth && (gap > seamMax || !sameMat) { cls = cSeam }
                    else if !sameGroup && sameFacing && coplanar { cls = cMajorCross }
                    else if !sameGroup && sameFacing { cls = cNearCross }
                    else if !sameGroup && !sameFacing { cls = coplanar ? cOppCross : cNearOppCross }
                    else if sameGroup && sameFacing && coplanar { cls = !sameMat ? (info.area >= selfMajor ? cMajorSelf : cMinorSelf) : cDup }
                    else if sameGroup && sameFacing { cls = cNearSelf }
                    else { cls = coplanar ? cOppSelf : cNearOppSelf }

                    var x: Float, y: Float, z: Float
                    switch axis {
                    case 0:
                        z = info.u; y = info.v
                        x = (t1.d - n1y * y - n1z * z) / n1x
                    case 1:
                        x = info.u; z = info.v
                        y = (t1.d - n1x * x - n1z * z) / n1y
                    default:
                        x = info.u; y = info.v
                        z = (t1.d - n1x * x - n1y * y) / n1z
                    }
                    findings.append(Finding(cls: cls, area: info.area, gap: gap, x: x, y: y, z: z,
                                            o1: Int32(o1), o2: Int32(o2), sameGroup: sameGroup,
                                            sameFacing: sameFacing, sameMat: sameMat, cloth: cloth))
                }
            }
        }
        let elapsed = Date().timeIntervalSince(started)

        // ---- summarise ------------------------------------------------------
        var classStats = [ClassStat](repeating: ClassStat(), count: classNames.count)
        var pairStats: [String: [Int: PairStat]] = [:]
        for (idx, f) in findings.enumerated() {
            classStats[f.cls].n += 1
            classStats[f.cls].area += Double(f.area)
            classStats[f.cls].maxArea = max(classStats[f.cls].maxArea, f.area)
            classStats[f.cls].maxGap = max(classStats[f.cls].maxGap, f.gap)
            let g1 = scene.groups[Int(tris[Int(f.o1)].group)].name
            let g2 = scene.groups[Int(tris[Int(f.o2)].group)].name
            let key = pairKey(g1, g2)
            var byClass = pairStats[key] ?? [:]
            var s = byClass[f.cls] ?? PairStat()
            s.n += 1; s.area += Double(f.area); s.maxArea = max(s.maxArea, f.area); s.maxGap = max(s.maxGap, f.gap)
            if s.sample < 0 || f.area > findings[s.sample].area { s.sample = idx }
            byClass[f.cls] = s
            pairStats[key] = byClass
        }

        func groupName(_ f: Finding, _ o: Int32) -> String {
            scene.groups[Int(tris[Int(o)].group)].name
        }
        func record(_ f: Finding) -> String {
            let g1 = groupName(f, f.o1), g2 = groupName(f, f.o2)
            let t1 = tris[Int(f.o1)], t2 = tris[Int(f.o2)]
            let m1 = materialOf(family: t1.family, style: t1.style, tint: t1.tint)
            let m2 = materialOf(family: t2.family, style: t2.style, tint: t2.tint)
            let axis = abs(t1.n.x) >= abs(t1.n.y) && abs(t1.n.x) >= abs(t1.n.z) ? "x" : (abs(t1.n.y) >= abs(t1.n.z) ? "y" : "z")
            return String(format: "area %.1f cm² gap %.3f mm @ (%.2f, %.2f, %.2f) plane %@=%.3f room=%@ | %@ [%@] tri %d | %@ [%@] tri %d",
                          f.area * 1e4, f.gap * 1000, f.x, f.y, f.z, axis, t1.d, roomOf(f.x, f.y, f.z),
                          g1, m1, f.o1, g2, m2, f.o2)
        }

        print("coplanar audit: \(selected.count) batches, \(familyTriangles) triangles in families [\(opts.families.sorted().map { String($0) }.joined(separator: ","))] → \(t) after \(opts.minAreaCm2) cm² filter" + (skippedBad > 0 ? ", \(skippedBad) bad indices" : ""))
        if !opts.quiet {
            print(String(format: "  coplanar ≤%.2f mm, near ≤%.2f mm, angle ≤%.2f°, overlap ≥%.2f cm², fabric seam >%.2f mm, major-self ≥%.0f cm²",
                         opts.coplanarMm, opts.gapMm, opts.angleDeg, opts.minAreaCm2, opts.seamMm, opts.selfMajorCm2))
            print("  grid: \(cells.count) cells, \(inserts) inserts; \(pairs) candidate pairs, \(planeHits) parallel/AABB candidates, \(overlapHits) overlapping; \(findings.count) findings; \(String(format: "%.2f", elapsed)) s")
            print("  class            count      area m²   max area cm²  max gap mm   meaning")
            for cls in 0..<classNames.count {
                let s = classStats[cls]
                print(String(format: "  %-16@ %6d  %10.3f  %11.1f  %10.3f   %@", classNames[cls] as NSString, s.n, s.area, s.maxArea * 1e4, s.maxGap * 1000, classNotes[cls]))
            }
            print("  clusters (gated classes, then contact planes):")
            for cls in clusterClasses {
                var clusters: [(String, PairStat)] = []
                for (key, byClass) in pairStats { if let s = byClass[cls], s.n > 0 { clusters.append((key, s)) } }
                if clusters.isEmpty { continue }
                clusters.sort { $0.1.area > $1.1.area }
                print("    [\(classNames[cls])]")
                for (key, s) in clusters.prefix(opts.pairs) {
                    let f = findings[s.sample]
                    print(String(format: "      %4d× %8.3f m² max %6.0f cm² gap %5.2f mm @ %.2f,%.2f,%.2f [%@]", s.n, s.area, s.maxArea * 1e4, s.maxGap * 1000, f.x, f.y, f.z, roomOf(f.x, f.y, f.z)))
                    print("           \(key)")
                }
                if clusters.count > opts.pairs { print("           … \(clusters.count - opts.pairs) more clusters") }
            }
            // Warnings: class priority, then overlap area.
            let sorted = findings.sorted {
                $0.cls != $1.cls ? $0.cls < $1.cls : $0.area > $1.area
            }
            print("  warnings (top \(min(opts.top, sorted.count)) by class priority, then area):")
            for (k, f) in sorted.prefix(opts.top).enumerated() {
                print("    W\(String(format: "%02d", k + 1)) \(classNames[f.cls]) — \(record(f))")
            }
            if sorted.isEmpty { print("    (none above thresholds)") }
        }

        // ---- budgets --------------------------------------------------------
        var failures: [String] = []
        if opts.strict {
            for cls in [C_CRITICAL, C_SEAM, C_MAJOR_CROSS, C_MAJOR_SELF, C_NEAR_CROSS] {
                if classStats[cls].n > 0 { failures.append("\(classNames[cls]): \(classStats[cls].n) > 0 (--strict)") }
            }
        }
        for (cls, budget) in opts.budgets.sorted(by: { $0.key < $1.key }) {
            if classStats[cls].n > budget { failures.append("\(classNames[cls]): \(classStats[cls].n) > budget \(budget)") }
        }
        if let areaBudget = opts.budgetCriticalArea, classStats[C_CRITICAL].area > areaBudget {
            failures.append(String(format: "critical area: %.3f m² > budget %.3f m²", classStats[C_CRITICAL].area, areaBudget))
        }
        let budgeted = opts.strict || !opts.budgets.isEmpty || opts.budgetCriticalArea != nil
        if failures.isEmpty {
            print(budgeted ? "coplanar audit: PASS — all configured budgets satisfied" : "coplanar audit: PASS (warning-only run; no --strict / --budget-* set)")
            return 0
        }
        for failure in failures { print("coplanar audit: FAIL — \(failure)") }
        return 3
    }
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------
@main
enum Verify {
    static func main() {
        let opts: GeometryOptions
        do {
            opts = try geometryParseOptions(CommandLine.arguments)
        } catch let error as GeometryError {
            if case .usage(let message) = error, message == geometryUsage {
                print(geometryUsage)
                exit(0)
            }
            if case .usage(let message) = error {
                FileHandle.standardError.write(Data(("geometry-check: " + message + "\n\n" + geometryUsage + "\n").utf8))
                exit(2)
            }
            FileHandle.standardError.write(Data("geometry-check: \(error)\n".utf8))
            exit(2)
        } catch {
            FileHandle.standardError.write(Data("geometry-check: \(error)\n".utf8))
            exit(2)
        }

        let resources = URL(fileURLWithPath: opts.resources)
        let gpu: MTLDevice
        let world: World
        do {
            gpu = try checked(MTLCreateSystemDefaultDevice(), "GPU")
            world = try World(gpu, path: resources)
        } catch {
            FileHandle.standardError.write(Data("geometry-check: cannot load \(resources.path): \(error)\n".utf8))
            exit(2)
        }

        if !opts.quiet {
            print("geometry-check: \(resources.path)")
            print("scene: \(world.config.nv) vertices, \(world.config.ni / 3) triangles, \(world.config.groups.count) batches")
            print("door checks:")
        }

        var doorResult = DoorCheckResult()
        do {
            doorResult = try DoorProbe.check(world, gpu, opts)
        } catch {
            FileHandle.standardError.write(Data("geometry-check: door probe setup failed: \(error)\n".utf8))
            exit(2)
        }
        if !opts.quiet {
            for line in doorResult.lines { print(line) }
        }
        if doorResult.failures.isEmpty {
            print("door checks: PASS")
        } else {
            print("door checks: FAIL (\(doorResult.failures.count) issue\(doorResult.failures.count == 1 ? "" : "s"))")
            for failure in doorResult.failures { print("  FAIL  \(failure)") }
        }

        var coplanarExit: Int32 = 0
        if opts.scanCoplanar {
            coplanarExit = GeometryAudit.run(world: world, options: opts)
        }

        if !doorResult.failures.isEmpty {
            print("Result: FAIL — \(doorResult.failures.count) door/pass-through assertion(s); exit 1")
            exit(1)
        }
        if coplanarExit != 0 {
            print("Result: FAIL — coplanar budget exceeded; exit \(coplanarExit)")
            exit(coplanarExit)
        }
        print("Result: PASS (exit 0)")
        exit(0)
    }
}

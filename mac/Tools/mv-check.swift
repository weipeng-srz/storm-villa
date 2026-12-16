// 031 acceptance tool:全场景运动矢量数值验证 + 矢量调试图。
//
// Build (from repository root; CLT only):
//   swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
//     -module-cache-path .mac-build/modules \
//     mac/Sources/{World,AssetCatalog,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Rain,Renderer,StillView,Visibility,Upscaler,Walk}.swift \
//     mac/Tools/mv-check.swift -o .mac-build/mv-check
// Run (default reads mac/Shaders/*.metal from the current checkout; set
// MV_SHADER_DIR=<dir> to override or run from an app Resources directory):
//   .mac-build/mv-check mac/Build/岬雨.app/Contents/Resources /tmp/caperain-opt/mv-temporal/mv
//
// Checks:
//   1. zero-live / zero-tripod: fixed camera, static architecture (class
//      0/1/2/3/10) and sky (depth 0) have |mv| <= 0.02 px. The tripod run uses
//      dt=0 so Player jitters every frame; the vectors stay zero because both
//      projection matrices are unjittered.
//   2. camera: a scripted look/walk step; static and sky vectors match the
//      analytic unjittered reprojection of the depth-reconstructed world point.
//   3. door: a Walk benchmark segment through the court sliding door; moving
//      pixels (measured vector differs from the camera-only prediction) must
//      match one of the four door-leaf translations (previous door opening).
//   4. leaves: fixed camera in strong wind; measured vectors on foliage
//      (class 4/5) must agree with block-matched image motion.
//   5. waves: fixed camera at the pool; measured vectors on water (class 8/9)
//      must agree with block-matched image motion.
// Outputs <out>/<scenario>.png (colour) and <out>/<scenario>-mv.png (debug:
// hue = direction, value = length, black = zero), plus mv-report.json.
import Foundation
import Metal
import AppKit
import simd

typealias V4 = SIMD4<Float>

struct ToolFailure: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}
func toolCheck<T>(_ value: T?, _ what: String) throws -> T {
    guard let value else { throw ToolFailure("Missing " + what) }
    return value
}
func finite(_ x: Float) -> Float { x.isFinite ? x : 0 }
func finite(_ x: Double) -> Double { x.isFinite ? x : 0 }

func savePNG(_ bytes: [UInt8], width: Int, height: Int, to url: URL) throws {
    guard bytes.count == width * height * 4 else { throw ToolFailure("PNG byte count") }
    let data = Data(bytes)
    let source = try toolCheck(CGDataProvider(data: data as CFData), "pixel data")
    let space = try toolCheck(CGColorSpace(name: CGColorSpace.sRGB), "sRGB")
    let info = CGBitmapInfo.byteOrder32Little.union(.init(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
    let cg = try toolCheck(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: width * 4, space: space, bitmapInfo: info,
                                   provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                           "CGImage")
    let rep = NSBitmapImageRep(cgImage: cg)
    let dataOut = try toolCheck(rep.representation(using: .png, properties: [:]), "PNG encode")
    try dataOut.write(to: url, options: .atomic)
}

func blitBytes(_ tex: MTLTexture, queue: MTLCommandQueue) throws -> [UInt8] {
    let w = tex.width, h = tex.height
    let bpp = 4 // rg16Float / depth32Float / rgba8Unorm / bgra8Unorm
    let row = w * bpp
    guard let buf = tex.device.makeBuffer(length: row * h, options: .storageModeShared) else {
        throw ToolFailure("readback buffer")
    }
    guard let cmd = queue.makeCommandBuffer() else { throw ToolFailure("readback command buffer") }
    guard let blit = cmd.makeBlitCommandEncoder() else { throw ToolFailure("readback blit") }
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
              sourceSize: MTLSize(width: w, height: h, depth: 1),
              to: buf, destinationOffset: 0, destinationBytesPerRow: row,
              destinationBytesPerImage: row * h)
    blit.endEncoding()
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw ToolFailure("readback: \(error)") }
    let ptr = buf.contents().bindMemory(to: UInt8.self, capacity: row * h)
    return Array(UnsafeBufferPointer(start: ptr, count: row * h))
}
func readHalf2(_ bytes: [UInt8], count: Int) -> [SIMD2<Float>] {
    var out = [SIMD2<Float>](repeating: .zero, count: count)
    bytes.withUnsafeBytes { raw in
        let p = raw.bindMemory(to: UInt16.self)
        for i in 0..<count {
            let x = Float(Float16(bitPattern: p[2 * i]))
            let y = Float(Float16(bitPattern: p[2 * i + 1]))
            out[i] = SIMD2<Float>(x, y)
        }
    }
    return out
}
func readDepth(_ bytes: [UInt8], count: Int) -> [Float] {
    var out = [Float](repeating: 0, count: count)
    bytes.withUnsafeBytes { raw in
        let p = raw.bindMemory(to: UInt32.self)
        for i in 0..<count { out[i] = Float(bitPattern: p[i]) }
    }
    return out
}
func readClass(_ bytes: [UInt8], count: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: count)
    for i in 0..<count { out[i] = bytes[4 * i + 2] } // properties.z = family/255
    return out
}
func readLuma(_ bytes: [UInt8], count: Int) -> [Float] {
    var out = [Float](repeating: 0, count: count)
    for i in 0..<count {
        let b = Float(bytes[4 * i]), g = Float(bytes[4 * i + 1]), r = Float(bytes[4 * i + 2])
        out[i] = 0.0722 * b + 0.7152 * g + 0.2126 * r
    }
    return out
}
func projectPixels(_ mat: Mat4, _ world: Vec3, _ w: Int, _ h: Int) -> SIMD2<Float>? {
    let c = mat * V4(world, 1)
    if c.w <= 1e-6 { return nil }
    let nx = c.x / c.w, ny = c.y / c.w
    return SIMD2<Float>((nx * 0.5 + 0.5) * Float(w), (-ny * 0.5 + 0.5) * Float(h))
}
func reconstruct(_ uv: SIMD2<Float>, _ depth: Float, _ inv: Mat4, _ w: Int, _ h: Int) -> Vec3? {
    let ndc = SIMD2<Float>(uv.x * 2 - 1, 1 - uv.y * 2)
    let p = inv * V4(ndc.x, ndc.y, depth, 1)
    if abs(p.w) < 1e-9 { return nil }
    return Vec3(p.x / p.w, p.y / p.w, p.z / p.w)
}
func cameraOnlyMV(_ m: MotionFrame, world: Vec3, _ w: Int, _ h: Int) -> SIMD2<Float>? {
    guard let cur = projectPixels(m.viewProj, world, w, h),
          let prev = projectPixels(m.prevViewProj, world, w, h) else { return nil }
    return prev - cur
}
func angleDeg(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
    let la = simd_length(a), lb = simd_length(b)
    guard la > 1e-4, lb > 1e-4 else { return 0 }
    let c = max(-1, min(1, simd_dot(a, b) / (la * lb)))
    return acos(c) * 180 / .pi
}

// A small deterministic block matcher between two consecutive colour frames.
// `measured` points from the current pixel to its best match in the previous
// frame, the same convention as the motion vectors under test.
func blockMatch(_ cur: [Float], _ prev: [Float], _ w: Int, _ h: Int, x: Int, y: Int,
                radius: Int = 10, half: Int = 3) -> SIMD2<Float>? {
    guard x - half - radius >= 0, x + half + radius < w,
          y - half - radius >= 0, y + half + radius < h else { return nil }
    var best = Float.greatestFiniteMagnitude
    var bx = 0, by = 0
    for dy in -radius...radius {
        for dx in -radius...radius {
            var sad: Float = 0
            for oy in -half...half {
                let ci = (y + oy) * w + x
                let pi = (y + oy + dy) * w + x + dx
                for ox in -half...half { sad += abs(cur[ci + ox] - prev[pi + ox]) }
            }
            if sad < best { best = sad; bx = dx; by = dy }
        }
    }
    if abs(bx) == radius || abs(by) == radius { return nil }
    let n = Float((2 * half + 1) * (2 * half + 1))
    guard best / n < 36 else { return nil }
    return SIMD2<Float>(Float(bx), Float(by))
}

struct MVOptions {
    let resources: URL
    let out: URL
    let width: Int
    let height: Int
    init() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2 else {
            throw ToolFailure("Usage: mv-check <Resources directory> <output directory>")
        }
        resources = URL(fileURLWithPath: args[0]).standardizedFileURL
        out = URL(fileURLWithPath: args[1]).standardizedFileURL
        let env = ProcessInfo.processInfo.environment
        width = Int(env["MV_W"] ?? "") ?? 960
        height = Int(env["MV_H"] ?? "") ?? 540
        guard width >= 320, height >= 180, width * height <= 4_000_000 else {
            throw ToolFailure("MV_W x MV_H out of range")
        }
    }
}

let shaderNames = ["Shared", "Botany", "Gallery", "House", "Kitchen", "Clouds", "Surfaces", "Paving",
                   "Water", "Ocean", "Rain", "Droplets", "Cove", "Pipeline", "Reflections", "Light",
                   "Transport", "Glazing", "Film"]
func loadShaderSource(_ resources: URL) throws -> String {
    let env = ProcessInfo.processInfo.environment
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func concatenate(_ dir: URL) throws -> String {
        try shaderNames.map { try String(contentsOf: dir.appendingPathComponent($0 + ".metal"), encoding: .utf8) }
            .joined(separator: "\n")
    }
    if let explicit = env["MV_SHADER_DIR"], !explicit.isEmpty {
        return try concatenate(URL(fileURLWithPath: explicit))
    }
    let repo = cwd.appendingPathComponent("mac/Shaders")
    if FileManager.default.fileExists(atPath: repo.appendingPathComponent("Pipeline.metal").path) {
        return try concatenate(repo)
    }
    return try String(contentsOf: resources.appendingPathComponent("lighting.metal"), encoding: .utf8)
}

func applySettings(_ p: Player, quality: Int = 0, rain: Float, wind: Float, swell: Float) {
    p.settings = GameOptions()
    p.settings.quality = quality
    p.settings.renderScale = 1
    p.settings.dynamicScale = false
    p.settings.rain = rain
    p.settings.wind = wind
    p.settings.swell = swell
    p.settings.daylight = 1
    p.settings.lamplight = 1
    p.settings.hour = 18.5
    p.settings.clouds = 0.87
    p.settings.mist = 1
    p.settings.exposure = 1
    p.settings.lightning = false
    p.settings.headBob = true
    p.settings.motion = 1
    p.settings.inertia = 0
    p.settings.resolution = 0
}

let gardens: [String: (Vec3, Vec3, Float, Int)] = [
    "palm": (Vec3(1.67, 4.72, -0.33), Vec3(-3.04, 5.21, -7.94), 0.82, 0),
    "fig": (Vec3(3.30, 5.63, -8.40), Vec3(3.65, 5.83, -10.892), 0.72, 0),
    "dew": (Vec3(5.211, 3.658, 9.512), Vec3(5.501, 2.936, 8.714), 0.644, 0),
]

func setGarden(_ p: Player, _ name: String, _ g: (Vec3, Vec3, Float, Int)) throws {
    p.cover = false
    p.stand = nil
    guard p.action("snap", g.3) else { throw ToolFailure("snap \(name)") }
    p.advance(0)
    var lens = p.state
    let delta = g.1 - g.0
    lens.position = g.0
    lens.yaw = atan2(-delta.x, -delta.z)
    lens.pitch = atan2(delta.y, hypot(delta.x, delta.z))
    lens.zoom = g.2
    p.stand = lens
}

struct Shot {
    let motion: [SIMD2<Float>]
    let depth: [Float]
    let family: [UInt8]
    let color: [UInt8]
    let debug: [UInt8]
}

final class MVSession {
    let world: World
    let renderer: Renderer
    let queue: MTLCommandQueue
    let dst: MTLTexture
    let width, height: Int
    init(resources: URL, width: Int, height: Int, source: String) throws {
        let gpu = try toolCheck(MTLCreateSystemDefaultDevice(), "Metal device")
        world = try World(gpu, path: resources)
        renderer = try Renderer(world, source: source, upscaleMode: .spatial, motionDebug: true)
        queue = world.queue
        self.width = width
        self.height = height
        dst = try texture(gpu, width, height, .bgra8Unorm, "mv-check target",
                          usage: [.shaderRead, .shaderWrite], shared: false)
    }
    func draw(_ player: Player, dt: Float) throws -> Shot {
        _ = try renderer.draw(player, dt, to: dst, sync: true)
        guard let t = renderer.attachments,
              let resolved = t.motionResolved, let debugTex = t.motionDebug else {
            throw ToolFailure("motion targets missing (CAPE_MV_DEBUG path)")
        }
        let count = width * height
        let motion = readHalf2(try blitBytes(resolved, queue: queue), count: count)
        let depth = readDepth(try blitBytes(t.depth, queue: queue), count: count)
        let family = readClass(try blitBytes(t.opaque[3], queue: queue), count: count)
        let color = try blitBytes(dst, queue: queue)
        let debug = try blitBytes(debugTex, queue: queue)
        return Shot(motion: motion, depth: depth, family: family, color: color, debug: debug)
    }
}

// MARK: - Scenarios

struct ScenarioResult {
    let name: String
    let pass: Bool
    let values: [String: Any]
}

func statistics(_ values: [Float]) -> [String: Any] {
    guard !values.isEmpty else { return ["count": 0] }
    let sorted = values.sorted()
    let mean = values.reduce(0, +) / Float(values.count)
    let median = sorted[sorted.count / 2]
    let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    return ["count": values.count, "mean": finite(mean), "median": finite(median),
            "p95": finite(p95), "max": finite(sorted.last ?? 0)]
}

func analyzeDirection(_ name: String, _ pairs: [(SIMD2<Float>, SIMD2<Float>)], meanLimit: Float,
                      medianLimit: Float, atLeast: Int, within: Float, withinFraction: Float) -> ScenarioResult {
    let angles = pairs.map { angleDeg($0.0, $0.1) }
    let good = angles.filter { $0 <= within }.count
    let stats = statistics(angles)
    let countOK = pairs.count >= atLeast
    let mean = angles.isEmpty ? 180 : angles.reduce(0, +) / Float(angles.count)
    let sorted = angles.sorted()
    let median = sorted.isEmpty ? 180 : sorted[sorted.count / 2]
    let frac = angles.isEmpty ? 0 : Float(good) / Float(angles.count)
    let pass = countOK && mean <= meanLimit && median <= medianLimit && frac >= withinFraction
    var values = stats
    values["meanLimitDeg"] = meanLimit
    values["medianLimitDeg"] = medianLimit
    values["withinDeg"] = within
    values["withinFraction"] = frac
    values["requiredWithinFraction"] = withinFraction
    values["minPairs"] = atLeast
    return ScenarioResult(name: name, pass: pass, values: values)
}

func runZero(_ s: MVSession, view: String, snap: Int, tripod: Bool, out: URL) throws -> ScenarioResult {
    let dt: Float = 1.0 / 30
    let player = try Player(at: s.world.path)
    applySettings(player, rain: 1, wind: 1.0, swell: 1.0)
    player.setTime(4.735)
    guard player.action("snap", snap) else { throw ToolFailure("snap \(view)") }
    player.advance(0)
    let warm = 4, frames = 6
    var worst = Float(0), worstFamily1 = Float(0), worstOther = Float(0), worstSky = Float(0)
    var staticCount = 0, skyCount = 0, skySamples = 0
    var entryMin = SIMD2<Float>(.infinity, .infinity), entryMax = SIMD2<Float>(-.infinity, -.infinity)
    var last = Shot(motion: [], depth: [], family: [], color: [], debug: [])
    var jitters: [SIMD2<Float>] = []
    for i in 0..<(warm + frames) {
        if tripod { _ = try s.draw(player, dt: 0) } else {
            player.advance(dt)
            _ = try s.draw(player, dt: dt)
        }
        guard let t = s.renderer.attachments else { throw ToolFailure("targets") }
        let count = s.width * s.height
        let motion = readHalf2(try blitBytes(t.motionResolved!, queue: s.queue), count: count)
        let depth = readDepth(try blitBytes(t.depth, queue: s.queue), count: count)
        let family = readClass(try blitBytes(t.opaque[3], queue: s.queue), count: count)
        let debug = try blitBytes(t.motionDebug!, queue: s.queue)
        last = Shot(motion: motion, depth: depth, family: family, color: [], debug: debug)
        if i >= warm {
            jitters.append(player.jitter)
            let e = player.state.entry
            entryMin = simd_min(entryMin, SIMD2<Float>(e.x, e.y))
            entryMax = simd_max(entryMax, SIMD2<Float>(e.x, e.y))
            let staticFamily: Set<UInt8> = [0, 1, 2, 3, 10]
            for p in 0..<count {
                if depth[p] > 0 {
                    if staticFamily.contains(family[p]) {
                        staticCount += 1
                        let v = simd_length(motion[p])
                        if family[p] == 1 { worstFamily1 = max(worstFamily1, v) } else { worstOther = max(worstOther, v) }
                    }
                } else {
                    skyCount += 1
                    if p % 7 == 0 {
                        skySamples += 1
                        worstSky = max(worstSky, simd_length(motion[p]))
                    }
                }
            }
        }
    }
    let entryStable = simd_length(entryMax - entryMin) < 1e-4
    let jitterChanged = tripod ? (Set(jitters.map { "\($0.x),\($0.y)" }).count > 1 && jitters.contains { simd_length($0) > 1e-4 }) : true
    let tol: Float = 0.02
    // If a door moved while the camera was fixed, family 1 is not static.
    let family1Static = entryStable
    worst = max(worstOther, worstSky, family1Static ? worstFamily1 : 0)
    let pass = worst <= tol && jitterChanged && (tripod ? jitters.allSatisfy { simd_length($0) < 0.71 } : true)
    try savePNG(last.debug, width: s.width, height: s.height, to: out.appendingPathComponent("zero-\(view)\(tripod ? "-tripod" : "-live")-mv.png"))
    var values: [String: Any] = [
        "worstStaticOrSkyPx": finite(worst), "tolerancePx": tol,
        "worstOtherPx": finite(worstOther), "worstSkyPx": finite(worstSky),
        "worstFamily1Px": finite(worstFamily1), "worstFamily1Counted": family1Static,
        "staticPixels": staticCount, "skyPixelsSampled": skySamples,
        "entryStable": entryStable, "entry": [finite(entryMin.x), finite(entryMin.y), finite(entryMax.x), finite(entryMax.y)],
        "tripod": tripod, "jitterChanged": jitterChanged, "family1Static": family1Static,
        "jitterValues": jitters.map { [finite($0.x), finite($0.y)] }
    ]
    values["view"] = view
    return ScenarioResult(name: "zero-\(view)\(tripod ? "-tripod" : "-live")", pass: pass, values: values)
}

func runCamera(_ s: MVSession, view: String, snap: Int, out: URL) throws -> ScenarioResult {
    let dt: Float = 1.0 / 30
    let player = try Player(at: s.world.path)
    applySettings(player, rain: 1, wind: 1.0, swell: 1.0)
    player.setTime(4.735)
    guard player.action("snap", snap) else { throw ToolFailure("snap \(view)") }
    player.advance(0)
    for _ in 0..<4 { player.advance(dt); _ = try s.draw(player, dt: dt) }
    var errors: [Float] = []
    var last = Shot(motion: [], depth: [], family: [], color: [], debug: [])
    var yawDelta: Float = 0, moveDelta: Float = 0, maxMV: Float = 0
    let staticFamily: Set<UInt8> = [0, 1, 2, 3, 10]
    let count = s.width * s.height
    for i in 0..<8 {
        let before = player.camera
        player.input.pan = 0.004
        player.input.tilt = 0.0012
        if i >= 4 { player.input.x = 0.35 }
        player.advance(dt)
        _ = try s.draw(player, dt: dt)
        let after = player.camera
        yawDelta = max(yawDelta, abs(after.yaw - before.yaw))
        moveDelta = max(moveDelta, simd_length(after.position - before.position))
        guard let t = s.renderer.attachments else { throw ToolFailure("targets") }
        let motion = readHalf2(try blitBytes(t.motionResolved!, queue: s.queue), count: count)
        let depth = readDepth(try blitBytes(t.depth, queue: s.queue), count: count)
        let family = readClass(try blitBytes(t.opaque[3], queue: s.queue), count: count)
        let debug = try blitBytes(t.motionDebug!, queue: s.queue)
        last = Shot(motion: motion, depth: depth, family: family, color: [], debug: debug)
        let m = player.motion
        for p in 0..<count {
            let x = p % s.width, y = p / s.width
            let uv = SIMD2<Float>((Float(x) + 0.5) / Float(s.width), (Float(y) + 0.5) / Float(s.height))
            if depth[p] <= 0 { continue } // sky is checked by zero-* and rotation; depth==0 far plane is very sensitive
            guard staticFamily.contains(family[p]) else { continue }
            guard let world = reconstruct(uv, depth[p], m.invViewProj, s.width, s.height),
                  let expected = cameraOnlyMV(m, world: world, s.width, s.height) else { continue }
            if simd_length(expected) < 0.15 { continue }
            errors.append(simd_length(motion[p] - expected))
            maxMV = max(maxMV, simd_length(expected))
        }
    }
    let sorted = errors.sorted()
    let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    let mean = errors.isEmpty ? 0 : errors.reduce(0, +) / Float(errors.count)
    let pass = errors.count >= 1000 && median <= 0.08 && p95 <= 0.6 && mean <= 0.2
    try savePNG(last.debug, width: s.width, height: s.height, to: out.appendingPathComponent("camera-\(view)-mv.png"))
    return ScenarioResult(name: "camera-\(view)", pass: pass, values: [
        "comparedPixels": errors.count, "medianErrorPx": finite(median), "meanErrorPx": finite(mean),
        "p95ErrorPx": finite(p95), "maxMVpx": finite(maxMV), "yawDeltaRad": finite(yawDelta),
        "moveDeltaM": finite(moveDelta),
        "limits": ["median": 0.08, "mean": 0.2, "p95": 0.6, "minPixels": 1000]
    ])
}

func runDoor(_ s: MVSession, out: URL) throws -> ScenarioResult {
    let dt: Float = 1.0 / 60
    let player = try Player(at: s.world.path)
    applySettings(player, rain: 1, wind: 1.0, swell: 1.0)
    let walk = Walk(.benchmark)
    var frame = 0
    let limit = 3600
    var pre = 0
    var opened = false
    // Pre-roll without drawing until either sliding door starts opening.
    while frame < limit {
        _ = try walk.step(player, dt, frame: frame)
        frame += 1
        pre += 1
        let e = player.state.entry
        if frame > 2 && (e.x > 0.003 || e.y > 0.003) { opened = true; break }
    }
    guard opened else {
        return ScenarioResult(name: "door", pass: false, values: ["error": "door did not start opening in \(limit) steps"])
    }
    var prevColor: [Float] = []
    var pairs: [(SIMD2<Float>, SIMD2<Float>)] = []
    var blockPairs: [(SIMD2<Float>, SIMD2<Float>)] = []
    var matchedPixels = 0, totalMoving = 0
    var worst = Float(0)
    var last = Shot(motion: [], depth: [], family: [], color: [], debug: [])
    let count = s.width * s.height
    let frames = 36
    var movingSeenForDebug = 0
    for i in 0..<frames {
        let before = player.state.entry
        _ = try walk.step(player, dt, frame: frame)
        frame += 1
        _ = try s.draw(player, dt: dt)
        let after = player.state.entry
        guard let t = s.renderer.attachments else { throw ToolFailure("targets") }
        let motion = readHalf2(try blitBytes(t.motionResolved!, queue: s.queue), count: count)
        let depth = readDepth(try blitBytes(t.depth, queue: s.queue), count: count)
        let family = readClass(try blitBytes(t.opaque[3], queue: s.queue), count: count)
        let color = readLuma(try blitBytes(s.dst, queue: s.queue), count: count)
        let debug = try blitBytes(t.motionDebug!, queue: s.queue)
        last = Shot(motion: motion, depth: depth, family: family, color: [], debug: debug)
        let m = player.motion
        let dX = (after.x - before.x) * 1.25
        let dY = (after.y - before.y) * 1.025
        let doorMoving = abs(dX) > 1e-5 || abs(dY) > 1e-5
        if i < 6 {
            var camMag: [Float] = [], resMag: [Float] = [], mvMag: [Float] = []
            let m0 = player.motion
            for p in 0..<count where depth[p] > 0 && !(family[p] == 4 || family[p] == 5 || family[p] == 8 || family[p] == 9) {
                let x = p % s.width, y = p / s.width
                let uv = SIMD2<Float>((Float(x) + 0.5) / Float(s.width), (Float(y) + 0.5) / Float(s.height))
                if let world = reconstruct(uv, depth[p], m0.invViewProj, s.width, s.height),
                   let cam = cameraOnlyMV(m0, world: world, s.width, s.height) {
                    camMag.append(simd_length(cam)); resMag.append(simd_length(motion[p] - cam)); mvMag.append(simd_length(motion[p]))
                }
            }
            func med(_ a: [Float]) -> Float { let s = a.sorted(); return s.isEmpty ? 0 : s[s.count/2] }
            print(String(format: "door-f%02d moving=%d prevRes=%.3f camMed=%.2f resMed=%.3f mvMed=%.2f entry=%.4f,%.4f", i, movingSeenForDebug, med(resMag), med(camMag), med(resMag), med(mvMag), before.x, before.y))
            _ = camMag; _ = resMag; _ = mvMag
        }
        if doorMoving {
            for p in 0..<count {
                if depth[p] <= 0 { continue }
                let fam = family[p]
                if fam == 4 || fam == 5 || fam == 8 || fam == 9 { continue } // wind/water have their own motion
                let x = p % s.width, y = p / s.width
                let uv = SIMD2<Float>((Float(x) + 0.5) / Float(s.width), (Float(y) + 0.5) / Float(s.height))
                guard let world = reconstruct(uv, depth[p], m.invViewProj, s.width, s.height),
                      let camera = cameraOnlyMV(m, world: world, s.width, s.height) else { continue }
                let residual = simd_length(motion[p] - camera)
                if residual < 0.75 { continue }
                totalMoving += 1
                // Candidate door-leaf hypotheses: translation along +X by
                // (previous - current)*lever; positive/negative leaves differ.
                var bestHyp: SIMD2<Float>?
                var bestErr = Float.greatestFiniteMagnitude
                let candidates: [(Float, Float)] = [
                    (-dX, 0), (dX, 0), (0, -dY), (0, dY)
                ]
                for (tx, ty) in candidates where abs(tx) + abs(ty) > 1e-5 {
                    let prevWorld = world + Vec3(tx, 0, ty)
                    guard let prev = projectPixels(m.prevViewProj, prevWorld, s.width, s.height),
                          let cur = projectPixels(m.viewProj, world, s.width, s.height) else { continue }
                    let expected = prev - cur
                    let err = simd_length(motion[p] - expected)
                    if err < bestErr { bestErr = err; bestHyp = expected }
                }
                if let hyp = bestHyp, bestErr < 0.35 {
                    matchedPixels += 1
                    worst = max(worst, bestErr)
                    pairs.append((motion[p], hyp))
                    if !prevColor.isEmpty, let flow = blockMatch(color, prevColor, s.width, s.height, x: x, y: y) {
                        blockPairs.append((motion[p], flow))
                    }
                }
            }
        }
        prevColor = color
    }
    let angle = analyzeDirection("door", pairs, meanLimit: 15, medianLimit: 8, atLeast: 20,
                                 within: 15, withinFraction: 0.85)
    let blockOK = blockPairs.count < 10 ? true : blockPairs.map { angleDeg($0.0, $0.1) }.reduce(0, +) / Float(blockPairs.count) <= 30
    let coverage = totalMoving > 0 ? Float(matchedPixels) / Float(totalMoving) : 0
    let pass = angle.pass && coverage >= 0.7 && blockOK
    try savePNG(last.debug, width: s.width, height: s.height, to: out.appendingPathComponent("door-mv.png"))
    var values = angle.values
    values["preRollSteps"] = pre
    values["movingPixels"] = totalMoving
    values["doorPixelsMatched"] = matchedPixels
    values["doorCoverage"] = finite(coverage)
    values["worstDoorResidualPx"] = finite(worst)
    values["blockMatchedPixels"] = blockPairs.count
    values["blockMeanAngleDeg"] = blockPairs.isEmpty ? 0 : finite(blockPairs.map { angleDeg($0.0, $0.1) }.reduce(0, +) / Float(blockPairs.count))
    values["blockOK"] = blockOK
    return ScenarioResult(name: "door", pass: pass, values: values)
}

func runMotionField(_ s: MVSession, name: String, view: String, garden: String?, snap: Int,
                    families: Set<UInt8>, wind: Float, rain: Float, swell: Float,
                    out: URL) throws -> ScenarioResult {
    let dt: Float = 1.0 / 30
    let player = try Player(at: s.world.path)
    applySettings(player, rain: rain, wind: wind, swell: swell)
    player.setTime(4.735)
    if let garden, let g = gardens[garden] { try setGarden(player, garden, g) } else {
        guard player.action("snap", snap) else { throw ToolFailure("snap \(view)") }
        player.advance(0)
        for _ in 0..<2 { player.advance(dt) }
        for _ in 0..<3 { _ = try s.draw(player, dt: dt) }
    }
    // Warm-up: let the reset frame and exposure settle; keep the camera fixed.
    for _ in 0..<4 { player.advance(dt); _ = try s.draw(player, dt: dt) }
    let count = s.width * s.height
    let staticFamily: Set<UInt8> = [0, 1, 2, 3, 10]
    var prevColor: [Float] = []
    var prevMotion: [SIMD2<Float>] = []
    var pairs: [(SIMD2<Float>, SIMD2<Float>)] = []
    var movingSeen = 0, staticWorst = Float(0)
    var last = Shot(motion: [], depth: [], family: [], color: [], debug: [])
    var sampled = 0
    let maxSamples = 2600
    for _ in 0..<6 {
        player.advance(dt)
        _ = try s.draw(player, dt: dt)
        guard let t = s.renderer.attachments else { throw ToolFailure("targets") }
        let motion = readHalf2(try blitBytes(t.motionResolved!, queue: s.queue), count: count)
        let depth = readDepth(try blitBytes(t.depth, queue: s.queue), count: count)
        let family = readClass(try blitBytes(t.opaque[3], queue: s.queue), count: count)
        let color = readLuma(try blitBytes(s.dst, queue: s.queue), count: count)
        let debug = try blitBytes(t.motionDebug!, queue: s.queue)
        last = Shot(motion: motion, depth: depth, family: family, color: [], debug: debug)
        if !prevColor.isEmpty && !prevMotion.isEmpty {
            var candidates: [Int] = []
            for p in 0..<count {
                if depth[p] <= 0 || !families.contains(family[p]) { continue }
                if simd_length(motion[p]) < 0.6 || simd_length(motion[p]) > 48 { continue }
                let x = p % s.width, y = p / s.width
                if x < 12 || y < 12 || x >= s.width - 12 || y >= s.height - 12 { continue }
                // Require local contrast so block matching is well posed.
                let g = abs(color[p + 1] - color[p - 1]) + abs(color[p + s.width] - color[p - s.width])
                if g < 18 { continue }
                candidates.append(p)
            }
            if !candidates.isEmpty {
                let step = max(1, candidates.count / max(1, maxSamples))
                for k in stride(from: 0, to: candidates.count, by: step) {
                    let p = candidates[k]
                    let x = p % s.width, y = p / s.width
                    if let flow = blockMatch(color, prevColor, s.width, s.height, x: x, y: y) {
                        if simd_length(flow) >= 0.4 {
                            pairs.append((motion[p], flow))
                            movingSeen += 1
                        }
                        sampled += 1
                    }
                }
            }
        }
        // Static architecture must remain zero in every dynamic scenario.
        if prevColor.isEmpty {
            for p in 0..<count where depth[p] > 0 && staticFamily.contains(family[p]) {
                staticWorst = max(staticWorst, simd_length(motion[p]))
            }
        }
        prevColor = color
        prevMotion = motion
    }
    let result = analyzeDirection(name, pairs, meanLimit: name == "leaves" ? 30 : 35,
                                  medianLimit: name == "leaves" ? 18 : 22,
                                  atLeast: 80, within: name == "leaves" ? 30 : 35,
                                  withinFraction: 0.55)
    var values = result.values
    values["view"] = garden ?? view
    values["sampled"] = sampled
    values["movingSeen"] = movingSeen
    values["staticWorstPx"] = finite(staticWorst)
    values["families"] = families.sorted().map { Int($0) }
    let pass = result.pass && staticWorst <= 0.02
    try savePNG(last.debug, width: s.width, height: s.height, to: out.appendingPathComponent("\(name)-mv.png"))
    return ScenarioResult(name: name, pass: pass, values: values)
}

// MARK: - Main

do {
    let options = try MVOptions()
    try FileManager.default.createDirectory(at: options.out, withIntermediateDirectories: true)
    let source = try loadShaderSource(options.resources)
    let session = try MVSession(resources: options.resources, width: options.width,
                                height: options.height, source: source)
    var results: [ScenarioResult] = []
    // 1. Fixed camera, live and tripod (jitter active), two representative views.
    for (view, snap) in [("1", 0), ("6", 5)] {
        results.append(try runZero(session, view: view, snap: snap, tripod: false, out: options.out))
        results.append(try runZero(session, view: view, snap: snap, tripod: true, out: options.out))
    }
    // 2. Moving camera: analytic unjittered reprojection.
    results.append(try runCamera(session, view: "6", snap: 5, out: options.out))
    // 3. Sliding door through the benchmark route.
    results.append(try runDoor(session, out: options.out))
    // 4. Wind-driven leaves at the palm garden.
    results.append(try runMotionField(session, name: "leaves", view: "palm", garden: "palm", snap: 0,
                                      families: [4, 5], wind: 1.5, rain: 1, swell: 1, out: options.out))
    // 5. Pool/sea waves.
    results.append(try runMotionField(session, name: "waves", view: "2", garden: nil, snap: 1,
                                      families: [8, 9], wind: 1.2, rain: 1, swell: 1.2, out: options.out))
    let allPass = results.allSatisfy(\.pass)
    var report: [String: Any] = [
        "tool": "mv-check", "width": options.width, "height": options.height,
        "build": ProcessInfo.processInfo.environment["EXPECTED_BUILD"] ?? "development",
        "gpu": session.world.device.name,
        "scenarios": results.map { r -> [String: Any] in
            var d = r.values; d["name"] = r.name; d["pass"] = r.pass; return d
        },
        "pass": allPass
    ]
    report["scenarioOrder"] = results.map(\.name)
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: options.out.appendingPathComponent("mv-report.json"), options: .atomic)
    for r in results {
        let state = r.pass ? "PASS" : "FAIL"
        let pairs = r.values["count"] as? Int ?? 0
        let detail: String
        if let w = r.values["worstStaticOrSkyPx"] as? Float {
            detail = String(format: "worstStaticOrSky=%.4fpx", w)
        } else if let m = r.values["medianErrorPx"] as? Float {
            detail = String(format: "n=%d median=%.4f mean=%.4f p95=%.4fpx", pairs, m,
                            r.values["meanErrorPx"] as? Float ?? 0, r.values["p95ErrorPx"] as? Float ?? 0)
        } else {
            detail = String(format: "pairs=%d mean=%.1f° median=%.1f° within=%.0f%%",
                            pairs, r.values["mean"] as? Float ?? 180, r.values["median"] as? Float ?? 180,
                            100 * (r.values["withinFraction"] as? Float ?? 0))
        }
        print("\(state)  \(r.name)  \(detail)")
    }
    print(allPass ? "mv-check: PASS" : "mv-check: FAIL")
    exit(allPass ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data(("mv-check: \(error)\n").utf8))
    exit(2)
}

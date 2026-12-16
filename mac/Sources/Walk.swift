import Foundation
import CryptoKit

// Shared metadata for measurement outputs. A measurement is only comparable
// with another when the build, scene, dimensions, quality and feature switches
// match; measurement tools write this context beside their own reports.
enum MeasureMeta {
    static let schema = 1
    // Scene inputs that define what was rendered, independent of source code.
    // Paths are relative to the app bundle's Contents directory, matching
    // build.json's resource manifest.
    static let scenePaths = [
        "Resources/scene.json", "Resources/vertices.dat", "Resources/triangles.dat",
        "Resources/route.json", "Resources/lighting.metal", "Resources/room-bounds.json"
    ]

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func fileSHA256(_ url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func created() -> String { ISO8601DateFormatter().string(from: Date()) }

    // Read build.json without requiring a full Stamp decoder. Returns nil for
    // development builds that carry no manifest.
    static func stamp(_ resources: URL) -> [String: Any]? {
        let url = resources.appendingPathComponent("build.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["id"] is String else { return nil }
        return object
    }

    static func buildID(_ resources: URL) -> String {
        stamp(resources)?["id"] as? String ?? "development"
    }

    // The canonical scene fingerprint is SHA-256 over sorted
    // "path=sha256\n" lines of the scene files present. Hashes come from the
    // signed build manifest when available, otherwise from the files on disk.
    // fingerprint.mjs computes the same value.
    static func scene(_ resources: URL, stamp: [String: Any]? = nil) -> [String: Any] {
        let manifest = stamp ?? self.stamp(resources)
        let declared = manifest?["resources"] as? [String: String]
        var files = [String: String]()
        var basis = "files"
        if let declared, scenePaths.contains(where: { declared[$0] != nil }) {
            for path in scenePaths { if let hash = declared[path] { files[path] = hash } }
            basis = "build.json"
        } else {
            for path in scenePaths {
                let name = String(path.dropFirst("Resources/".count))
                if let hash = try? fileSHA256(resources.appendingPathComponent(name)) { files[path] = hash }
            }
        }
        guard !files.isEmpty else {
            return ["fingerprint": NSNull(), "basis": "unavailable", "files": [String: String](),
                    "algorithm": "sha256(sorted 'path=fileSHA256\\n')"]
        }
        let lines = files.keys.sorted().map { "\($0)=\(files[$0]!)\n" }.joined()
        return ["fingerprint": sha256(Data(lines.utf8)), "basis": basis, "files": files,
                "algorithm": "sha256(sorted 'path=fileSHA256\\n')"]
    }

    static func host(_ gpu: String) -> [String: Any] {
        let p = ProcessInfo.processInfo
        return ["gpu": gpu, "os": p.operatingSystemVersionString, "logicalCPUs": p.processorCount,
                "activeCPUs": p.activeProcessorCount, "memoryBytes": p.physicalMemory]
    }

    static func write(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    // Feature switches that change rendering or culling. Recorded for every
    // measurement so reports cannot be merged across different switches.
    static let featureFlags = ["CAPE_NO_STILL", "CAPE_NO_FINE_LEAVES", "CAPE_NO_ROOM_CACHE",
                               "CAPE_NO_BOUNCE_CACHE", "CAPE_NO_LAMP_CACHE"]
    static func features(_ extra: [String] = []) -> [String: Any] {
        let env = ProcessInfo.processInfo.environment
        var out = [String: Any]()
        for flag in featureFlags + extra { out[flag] = env[flag] ?? NSNull() }
        return out
    }
}

// Deterministic walk for capture and input regression. Start with a fresh
// Player on the terrace. This drives the same axes and look deltas as
// live control. Never write a camera pose or skip the collision solver.
// The default "movie" script is the 56 second capture route consumed by
// walk-movie, walk-audio and the navigation rehearsal. The "benchmark"
// script extends the same path with a pool dip (wet steps and wake), a sofa
// sit/stand and the stair climb into the upper bedroom so the continuous
// acceptance route covers every interaction.
final class Walk {
    enum Script: String {
        case movie, benchmark
        init?(_ raw: String) {
            switch raw.lowercased() {
            case "movie", "walk": self = .movie
            case "benchmark", "bench": self = .benchmark
            default: return nil
            }
        }
    }

    struct Segment {
        let name: String
        let start: Float
        let end: Float
    }

    struct Action {
        let time: Float
        let kind: String
    }

    struct Checkpoint {
        let frame: Int
        let name: String
    }

    static let duration: Float = 56
    static let benchmarkDuration: Float = 90.2

    static let movieSegments: [Segment] = [
        Segment(name: "terrace", start: 0, end: 15),
        Segment(name: "pool-edge", start: 15, end: 22),
        Segment(name: "pool-walk", start: 22, end: 34),
        Segment(name: "rain-court", start: 34, end: 42.4),
        Segment(name: "living-room", start: 42.4, end: 56)
    ]

    // Boundaries follow the simulated place/door/seat transitions of the
    // benchmark script (see tests/walk-route checks in walk-bench output).
    static let benchmarkSegments: [Segment] = [
        Segment(name: "terrace", start: 0, end: 15),
        Segment(name: "pool-edge", start: 15, end: 22),
        Segment(name: "water-touch", start: 22, end: 26),
        Segment(name: "pool-walk", start: 26, end: 39.4),
        Segment(name: "rain-court", start: 39.4, end: 49.5),
        Segment(name: "living-room", start: 49.5, end: 56),
        Segment(name: "court-seat", start: 56, end: 65.2),
        Segment(name: "stairs-hall", start: 65.2, end: 76.2),
        Segment(name: "stairs-climb", start: 76.2, end: 82.4),
        Segment(name: "upstairs", start: 82.4, end: 90.2)
    ]

    // "rest" toggles the seat. The route holds the standing pose in the aisle
    // from 60.0 s, sits at 60.4 s, holds, stands at 63.2 s and resumes moving
    // at 65.2 s after the rise animation has returned to the aisle.
    static let benchmarkActions: [Action] = [
        Action(time: 60.4, kind: "sit"),
        Action(time: 63.2, kind: "stand")
    ]
    static let benchmarkLookBack: ClosedRange<Float> = 55.6...58.2

    // Named still frames saved by walk-movie. walk-audio verifies the `png`
    // column against the same table so the two tools cannot drift.
    static let movieCheckpointTimes: [(Double, String)] = [
        (0, "terrace"), (10, "still"), (15, "sidestep"), (18, "approach"),
        (21, "pool-down"), (26, "pool-edge"), (34, "steps"), (38, "landing"),
        (44.8, "eaves"), (46.5, "threshold"), (54, "inside")
    ]
    static let benchmarkCheckpointTimes: [(Double, String)] = [
        (0, "terrace"), (22, "water-dip"), (48, "court-door"), (56, "look-back"),
        (60.4, "court-seat"), (76.2, "stairs"), (82.4, "upstairs"), (87.8, "bedroom")
    ]
    static func checkpoints(_ script: Script, fps: Int) -> [Checkpoint] {
        let times = script == .benchmark ? benchmarkCheckpointTimes : movieCheckpointTimes
        return times.map { Checkpoint(frame: Int(($0.0 * Double(fps)).rounded()), name: $0.1) }
    }
    // While seated the script sends no input, so Rest owns the camera and the
    // seat alignment/look gesture is not cancelled by pan input.
    private static let benchmarkPauseStart: Float = 60.2
    private static let benchmarkPauseEnd: Float = 65.2

    private var time = 0.0
    private var sitFired = false, standFired = false
    let script: Script
    var routeDuration: Float { script == .benchmark ? Self.benchmarkDuration : Self.duration }
    var elapsed: Float { Float(time) }
    var finished: Bool { elapsed >= routeDuration }

    init(_ script: Script = .movie) {
        self.script = script
    }

    static func duration(for script: Script) -> Float {
        script == .benchmark ? benchmarkDuration : duration
    }

    func segments() -> [Segment] { script == .benchmark ? Self.benchmarkSegments : Self.movieSegments }

    func segment(at seconds: Float) -> Segment? {
        let list = segments()
        return list.first(where: { seconds < $0.end }) ?? list.last
    }

    private struct Key {
        let time: Double, value: SIMD2<Double>
        init(_ t: Double, _ a: Double, _ b: Double) { time = t; value = SIMD2(a, b) }
    }

    // World-space walking targets in metres. Stay on the stone side of
    // the diagonal pool edge and line up with both flights and the doors.
    private static let moviePath = [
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
    private static let movieGaze = [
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

    // Benchmark extension. The first 22 seconds match the movie route.
    // 22-26 s steps into the shallow pool edge and back out (wet steps and
    // wake). The old pool/court path then continues shifted by four seconds.
    // At 56 s the look-back ends, the walker turns to the court sofa at
    // (9.23, -17.06), sits (Rest owns the camera), stands, walks through the
    // entrance door at (15.665, -15.85), climbs the stair flight and enters
    // the upper bedroom through the landing door at (15.665, -15.85).
    private static let benchmarkPath = [
        Key(13, 5.59, 14.03),
        Key(15, 4.59, 14.03),
        Key(20, 4.59, 8.52),
        Key(22, 4.59, 8.52),
        Key(22.5, 4.50, 8.44),
        Key(23.2, 4.05, 8.30),
        Key(24.7, 4.05, 7.35),
        Key(26.0, 4.59, 8.52),
        Key(34.5, 8.95, -0.58),
        Key(38.0, 5.54, -1.92),
        Key(42.5, 5.54, -5.90),
        Key(46.4, 9.075, -8.10),
        Key(52.0, 9.075, -14.26),
        Key(56.0, 9.075, -14.26),
        Key(60.0, 9.23, -17.06),
        Key(65.2, 9.23, -17.06),
        Key(70.8, 16.2, -15.85),
        Key(71.6, 16.5, -15.60),
        Key(74.4, 17.4, -12.55),
        Key(76.2, 19.7, -12.35),
        Key(82.4, 19.7, -19.10),
        Key(84.6, 17.0, -19.15),
        Key(87.2, 16.4, -16.00),
        Key(88.2, 15.2, -15.85),
        Key(89.6, 14.3, -14.70),
        Key(90.2, 14.3, -14.70)
    ]

    private static let benchmarkGaze = [
        Key(10, asin(0.37), 0),
        Key(13, 0, -0.125),
        Key(15, 0, -0.175),
        Key(19.7, 0.85, -0.48),
        Key(22, 1.06, -0.51),
        Key(23.2, 1.00, -0.62),
        Key(24.7, 0.85, -0.72),
        Key(26.0, 0.80, -0.50),
        Key(30.5, 0.82, -0.35),
        Key(34.5, 0.28, -0.10),
        Key(37.6, 0.08, 0.10),
        Key(41.7, -0.14, 0.01),
        Key(44.2, -0.65, 0.02),
        Key(46.4, -0.05, 0),
        Key(51.5, 0.03, -0.012),
        Key(56.0, 2.69, -0.024),
        Key(57.2, 2.69, -0.024),
        Key(58.8, 0, -0.08),
        Key(60.2, 0, -0.08),
        Key(65.2, -1.849, -0.08),
        Key(66.6, -1.756, -0.05),
        Key(69.2, -2.856, -0.02),
        Key(71.0, -1.77, 0.05),
        Key(72.0, 0, 0.12),
        Key(76.2, 0, 0.05),
        Key(78.4, 1.57, 0.0),
        Key(82.4, 1.57, 0.0),
        Key(84.6, 2.95, 0.0),
        Key(87.2, 2.95, 0.0),
        Key(88.2, 1.75, 0.0),
        Key(89.6, 2.425, 0.0),
        Key(90.2, 2.425, 0.0)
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

    private func paused(_ t: Double) -> Bool {
        script == .benchmark && t >= Double(Self.benchmarkPauseStart) && t < Double(Self.benchmarkPauseEnd)
    }

    func advance(_ p: Player, _ dt: Float) {
        let delta = max(0, Double(dt)), start = time
        time = min(Double(routeDuration), time + delta)
        var input = Inputs()
        if delta > 0 && time > 10.00001 && !paused(time) {
            let path = script == .benchmark ? Self.benchmarkPath : Self.moviePath
            let gaze = script == .benchmark ? Self.benchmarkGaze : Self.movieGaze
            let aim = sample(gaze, time, walking: false)
            let c = cos(aim.x), s = sin(aim.x)
            let movement = sample(path, time, walking: true) - sample(path, start, walking: true)
            let stick = movement / (delta * Navigation.walkSpeed)
            input.x = Float(c * stick.x - s * stick.y)
            input.z = Float(s * stick.x + c * stick.y)
            input.pan = (Float(aim.x) - p.state.yaw) / p.state.zoom
            input.tilt = (Float(aim.y) - p.state.pitch) / p.state.zoom
        }
        p.input = input
        p.advance(Float(delta))
    }

    // One deterministic frame. `frame == 0` is the untouched starting pose.
    // Benchmark routes fire their scripted rest toggles here and verify that
    // the seat was actually reached; the movie route has no actions.
    @discardableResult
    func step(_ p: Player, _ dt: Float, frame: Int) throws -> [String] {
        if frame > 0 { advance(p, dt) }
        guard script == .benchmark else { return [] }
        var fired = [String]()
        let t = elapsed
        let sit = Self.benchmarkActions[0].time, stand = Self.benchmarkActions[1].time
        if !sitFired {
            if t >= sit {
                if p.action("rest") { sitFired = true; fired.append("sit") }
                else if t > sit + 0.6 { throw Failure("Benchmark seat not reachable at \(t)s") }
            }
        } else if !standFired {
            if t >= stand {
                if p.state.seated {
                    guard p.action("rest") else { throw Failure("Benchmark stand failed at \(t)s") }
                    standFired = true; fired.append("stand")
                } else if t > stand + 0.4 { throw Failure("Benchmark never seated before stand at \(t)s") }
            }
        }
        return fired
    }
}

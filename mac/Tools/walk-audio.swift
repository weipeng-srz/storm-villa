// CPU only. Use the same resources, navigation sources and fps as walk-movie.
// swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path .mac-build/modules mac/Sources/{World,AssetCatalog,Forest,ForestPanels,Rest,Navigation,Player,Walk,Sound}.swift mac/Tools/walk-audio.swift -o .mac-build/walk-audio
// .mac-build/walk-audio mac/Resources .mac-build/walk.wav --fps 30
// Add --camera walkCamera/camera.csv to reject any mismatched video frame.
// --width/--height must match the movie when it is not 16:9 (the vertical FOV
// is reconstructed from the same projection formula as walk-movie).
// --route benchmark (or ROUTE=benchmark) replays the extended acceptance
// route. The default movie route is unchanged.
import Foundation
import simd

private struct CameraTrace {
    // Every column walk-movie writes is required and checked. The old 20-column
    // CSV only had 17 of its columns compared; entry_x/floor/pace are read by
    // Sound and zoom/vfov_rad/png close the remaining gaps.
    static let required = ["frame","pts_s","walk_s","simulation_s","wind_phase",
        "x_m","y_m","z_m","yaw_rad","pitch_rad","roll_rad","zoom","vfov_rad",
        "door","interior","cover","wetness","place","events","entry_x","floor","pace","png"]
    private let frames: [Substring]
    private let columns: [String:Int]
    private let width, height: Int
    private let checkpoints: [Int:String]

    init(_ path: String, _ count: Int, _ width: Int, _ height: Int, _ checkpoints: [Int:String]) throws {
        let csv = try String(contentsOfFile:path,encoding:.utf8)
        let rows = csv.split(whereSeparator:\.isNewline)
        guard let header = rows.first, rows.count == count+1 else {
            throw Failure("Expected \(count) video records in \(path)")
        }
        frames = Array(rows.dropFirst())
        var columns = [String:Int]()
        for (index,key) in header.split(separator:",",omittingEmptySubsequences:false).enumerated() {
            guard columns.updateValue(index,forKey:String(key)) == nil else {
                throw Failure("Duplicate camera column \(key)")
            }
        }
        for key in Self.required where columns[key] == nil {
            throw Failure("Camera CSV is missing column \(key) in \(path)")
        }
        self.columns = columns
        self.width = width
        self.height = height
        self.checkpoints = checkpoints
    }

    func verify(_ frame: Int, _ fps: Int, _ walk: Walk, _ player: Player) throws {
        let fields = frames[frame].split(separator:",",omittingEmptySubsequences:false)
        guard fields.count == columns.count else {
            throw Failure("Camera row \(frame) has \(fields.count) fields, expected \(columns.count)")
        }
        func check(_ key: String, _ value: Double, _ tolerance: Double = 0.00002) throws {
            guard let i = columns[key], i < fields.count, let n = Double(fields[i]),
                  abs(n-value) <= tolerance else {
                throw Failure("Camera mismatch at frame \(frame), \(key) expected \(value)")
            }
        }
        let c = player.camera
        try check("frame",Double(frame),0)
        try check("pts_s",Double(frame)/Double(fps),0.0000001)
        try check("walk_s",Double(walk.elapsed))
        try check("simulation_s",Double(player.time))
        try check("wind_phase",Double(player.travel))
        try check("x_m",Double(c.position.x))
        try check("y_m",Double(c.position.y))
        try check("z_m",Double(c.position.z))
        try check("yaw_rad",Double(c.yaw))
        try check("pitch_rad",Double(c.pitch))
        try check("roll_rad",Double(c.roll))
        try check("zoom",Double(c.zoom))
        // Same projection reconstruction as walk-movie: the unshifted row
        // gives the actual vertical FOV including the terrace lens shift.
        let lens = c.matrix(width, height, .zero)
        let scale = simd_length(Vec3(lens[0].x, lens[1].x, lens[2].x))
        let vertical = 2 * atan(Float(height) / (Float(width) * scale))
        try check("vfov_rad",Double(vertical))
        try check("door",Double(c.entry.y))
        try check("interior",Double(c.air.y))
        try check("cover",Double(c.air.z))
        try check("wetness",Double(player.wetness))
        try check("place",Double(c.place+1),0)
        try check("events",Double(c.events),0)
        try check("entry_x",Double(c.entry.x))
        try check("floor",Double(c.floor),0)
        try check("pace",Double(c.pace))
        // The checkpoint PNG name must be exactly the walk-movie table entry
        // (empty on non-checkpoint frames).
        let expected = checkpoints[frame].map { String(format:"%05d-", frame) + $0 + ".png" } ?? ""
        let actual = String(fields[columns["png"]!])
        guard actual == expected else {
            throw Failure("Camera mismatch at frame \(frame), png expected '\(expected)' got '\(actual)'")
        }
    }
}

@main private enum WalkAudio {
    static func main() {
        do { try export() }
        catch { print("Walk audio failed:",error); exit(EXIT_FAILURE) }
    }

    private static func export() throws {
        var args = CommandLine.arguments.dropFirst()
        guard let root = args.popFirst(), let file = args.popFirst() else {
            throw Failure("walk-audio <resources> <out.wav> [--fps 30] [--width 1280] [--height 720] [--camera camera.csv] [--route movie|benchmark]")
        }
        let resources = URL(fileURLWithPath:root,isDirectory:true)
        let output = URL(fileURLWithPath:file)
        guard output.pathExtension.lowercased() == "wav" else { throw Failure("Expected a .wav path") }
        var fps = 30, camera: String?, width = 1280, height = 720
        var route = Walk.Script(ProcessInfo.processInfo.environment["ROUTE"] ?? "movie")
        while let flag = args.popFirst() {
            guard let value = args.popFirst() else { throw Failure("Missing value for \(flag)") }
            switch flag {
            case "--fps": fps = Int(value) ?? 0
            case "--camera": camera = value
            case "--width": width = Int(value) ?? 0
            case "--height": height = Int(value) ?? 0
            case "--route":
                guard let parsed = Walk.Script(value) else { throw Failure("Invalid route \(value)") }
                route = parsed
            default: throw Failure("Unknown argument \(flag)")
            }
        }
        guard (12...120).contains(fps) else { throw Failure("Expected 12...120 fps") }
        guard (64...4096).contains(width), (64...4096).contains(height),
              width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw Failure("Expected even --width/--height in 64...4096")
        }
        guard let route else { throw Failure("Invalid ROUTE") }
        if let expected = ProcessInfo.processInfo.environment["EXPECTED_BUILD"] {
            struct Build: Decodable { let id: String }
            let data = try Data(contentsOf:resources.appendingPathComponent("build.json"))
            let id = try JSONDecoder().decode(Build.self,from:data).id
            guard id == expected else { throw Failure("Expected \(expected), resource build is \(id)") }
        }
        let player = try Player(at:resources)
        if route == .benchmark {
            player.settings.lightning = true
            if let raw = ProcessInfo.processInfo.environment["LIGHTNING_RATE"], let rate = Float(raw), rate > 0 {
                player.settings.lightningRate = rate
            }
        }
        let walk = Walk(route), source = SoundSource()
        let rate = SoundSource.sampleRate, dt = 1/Float(fps)
        let count = Int((Walk.duration(for: route)*Float(fps)).rounded())
        var checkpointNames = [Int:String]()
        for checkpoint in Walk.checkpoints(route, fps: fps) { checkpointNames[checkpoint.frame] = checkpoint.name }
        let trace = try camera.map { try CameraTrace($0,count,width,height,checkpointNames) }
        let samples = count*rate/fps
        let capacity = (rate+fps-1)/fps
        var block = [Float](repeating:0,count:2*capacity)

        // Interleaved, signed PCM24. Only quantize at output. No additional
        // limiter, normalization, resampling or device connection.
        var audio = Data(capacity:44+6*samples)
        func ascii(_ s: String) { audio.append(contentsOf:s.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) {
            var v = value.littleEndian
            withUnsafeBytes(of:&v) { audio.append(contentsOf:$0) }
        }
        ascii("RIFF"); little(UInt32(36+6*samples)); ascii("WAVEfmt "); little(UInt32(16))
        little(UInt16(1)); little(UInt16(2)); little(UInt32(rate)); little(UInt32(6*rate))
        little(UInt16(6)); little(UInt16(24)); ascii("data"); little(UInt32(6*samples))
        var bytes = [UInt8](repeating:0,count:capacity*6)
        var peak: Float = 0, last = SIMD2<Float>.zero, delta: Float = 0
        var energy: Double = 0, events = 0
        for frame in 0..<count {
            // walk-movie presents the untouched pose at t=0. Each following
            // pose owns [pts, nextPTS) on the 48 kHz clock. Integer cumulative
            // times avoid drift when the video fps doesn't divide the rate.
            // step() also fires the benchmark route's scripted rest toggles.
            _ = try walk.step(player,dt,frame:frame)
            try trace?.verify(frame,fps,walk,player)
            let state = player.state
            events |= state.events
            source.update(state,player.mixed,frame == 0 ? 0 : dt,time:player.time)
            let n = (frame+1)*rate/fps-frame*rate/fps
            try block.withUnsafeMutableBufferPointer { samples in
                let left = samples.baseAddress!, right = left+capacity
                source.render(n,left,right)
                for j in 0..<n {
                    let x = SIMD2(left[j],right[j])
                    guard x.x.isFinite && x.y.isFinite && max(abs(x.x),abs(x.y)) < 1 else {
                        throw Failure("Invalid stereo sample at video frame \(frame)")
                    }
                    peak = max(peak,abs(x.x),abs(x.y))
                    delta = max(delta,abs(x.x-last.x),abs(x.y-last.y))
                    energy += Double(x.x*x.x+x.y*x.y)
                    last = x
                    for ch in 0..<2 {
                        let s = Int32((x[ch]*8_388_608).rounded())
                        let p = j*6 + ch*3
                        bytes[p] = UInt8(truncatingIfNeeded:s)
                        bytes[p+1] = UInt8(truncatingIfNeeded:s>>8)
                        bytes[p+2] = UInt8(truncatingIfNeeded:s>>16)
                    }
                }
            }
            audio.append(contentsOf:bytes.prefix(n*6))
            if state.events & 48 != 0 { print("Panel event",frame,Double(frame)/Double(fps),state.events) }
        }
        guard audio.count == 44+6*samples, events & 49 == 49, player.state.air.y == 1,
              peak > 0.0001, delta < 0.25 else { throw Failure("Incomplete or discontinuous walk") }
        try audio.write(to:output,options:.atomic)
        print("Stereo PCM24",rate,"Hz,",samples,"frames,",Double(samples)/Double(rate),"seconds")
        print(String(format:"RMS %.2f dBFS, peak %.2f dBFS, largest step %.5f",
                     10*log10(energy/Double(2*samples)),20*log10(peak),delta))
        if trace != nil { print("Matched",count,"camera records at",fps,"fps") }
    }
}

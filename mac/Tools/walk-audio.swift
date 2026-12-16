// CPU only. Use the same resources, navigation sources and fps as walk-movie.
// swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path .mac-build/modules mac/Sources/{World,AssetCatalog,Forest,ForestPanels,Rest,Navigation,Player,Walk,Sound}.swift mac/Tools/walk-audio.swift -o .mac-build/walk-audio
// .mac-build/walk-audio mac/Resources .mac-build/walk.wav --fps 30
// Add --camera walkCamera/camera.csv to reject any mismatched video frame.
// --route benchmark (or ROUTE=benchmark) replays the extended acceptance
// route. The default movie route is unchanged.
import Foundation

private struct CameraTrace {
    private let frames: [Substring]
    private let columns: [String:Int]

    init(_ path: String, _ count: Int) throws {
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
        self.columns = columns
    }

    func verify(_ frame: Int, _ fps: Int, _ walk: Walk, _ player: Player) throws {
        let fields = frames[frame].split(separator:",",omittingEmptySubsequences:false)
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
        try check("door",Double(c.entry.y))
        try check("interior",Double(c.air.y))
        try check("cover",Double(c.air.z))
        try check("wetness",Double(player.wetness))
        try check("place",Double(c.place+1),0)
        try check("events",Double(c.events),0)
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
            throw Failure("walk-audio <resources> <out.wav> [--fps 30] [--camera camera.csv]")
        }
        let resources = URL(fileURLWithPath:root,isDirectory:true)
        let output = URL(fileURLWithPath:file)
        guard output.pathExtension.lowercased() == "wav" else { throw Failure("Expected a .wav path") }
        var fps = 30, camera: String?
        var route = Walk.Script(ProcessInfo.processInfo.environment["ROUTE"] ?? "movie")
        while let flag = args.popFirst() {
            guard let value = args.popFirst() else { throw Failure("Missing value for \(flag)") }
            switch flag {
            case "--fps": fps = Int(value) ?? 0
            case "--camera": camera = value
            case "--route":
                guard let parsed = Walk.Script(value) else { throw Failure("Invalid route \(value)") }
                route = parsed
            default: throw Failure("Unknown argument \(flag)")
            }
        }
        guard (12...120).contains(fps) else { throw Failure("Expected 12...120 fps") }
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
        let trace = try camera.map { try CameraTrace($0,count) }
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

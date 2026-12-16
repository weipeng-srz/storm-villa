// Build at the repository root with the same Swift sources as the app.
// swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path .mac-build/modules mac/Sources/{World,Forest,ForestPanels,Player,Navigation,Walk,Renderer,Rain,Capture,Visibility,Upscaler}.swift mac/Tools/walk-movie.swift -o .mac-build/walk-movie
// app=mac/Build/岬雨.app
// EXPECTED_BUILD="$(node mac/Tools/fingerprint.mjs verify "$app")" W=1920 H=1080 FPS=30 LEVEL=2 .mac-build/walk-movie "$app/Contents/Resources" .mac-build/walk-output --wav .mac-build/perf-sound/preview-walk/CapeRain-walk-30Hz.wav
//
// Presentation timestamps follow the simulated walk, independent of the
// duration of the Metal commands, image readback, PNG writes and compression.
import Foundation
import Metal
import AVFoundation

private struct MovieOptions {
    let resources, folder: URL
    let wav: URL?
    let width, height, fps, quality: Int
    let build: String
    var count: Int { Int((Walk.duration * Float(fps)).rounded()) }
    var dt: Float { 1 / Float(fps) }
    func pts(_ index: Int) -> CMTime { CMTime(value: Int64(index), timescale: Int32(fps)) }

    init() throws {
        let env = ProcessInfo.processInfo.environment
        var args = CommandLine.arguments.dropFirst()
        guard let root = args.popFirst(), let destination = args.popFirst() else {
            throw Failure("walk-movie <app/Contents/Resources> <output> [--wav path] [--width W] [--height H] [--fps F] [--quality Q]")
        }
        resources = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        folder = URL(fileURLWithPath: destination, isDirectory: true).standardizedFileURL
        var values = env
        let flags = ["--wav":"WAV", "--width":"W", "--height":"H", "--fps":"FPS", "--quality":"LEVEL"]
        while let flag = args.popFirst() {
            guard let key = flags[flag], let value = args.popFirst() else { throw Failure("Invalid option \(flag)") }
            values[key] = value
        }
        wav = values["WAV"].map { URL(fileURLWithPath: $0).standardizedFileURL }
        func number(_ key: String, _ fallback: Int, _ bounds: ClosedRange<Int>) throws -> Int {
            guard let raw = values[key] else { return fallback }
            guard let n = Int(raw), bounds.contains(n) else { throw Failure("Invalid \(key) = \(raw)") }
            return n
        }
        width = try number("W", 1920, 64...4096)
        height = try number("H", 1080, 64...4096)
        guard width.isMultiple(of: 2), height.isMultiple(of: 2), width * height <= 4096 * 2160 else {
            throw Failure("H.264 needs even dimensions up to 4096 × 2160")
        }
        fps = try number("FPS", 30, 12...120)
        quality = try number("LEVEL", GameOptions().quality, 0...3)
        // The tool lives outside the app bundle. Read the manifest belonging
        // to the requested resources, never Bundle.main or the current app.
        struct Build: Decodable { let id: String }
        let data = try Data(contentsOf: resources.appendingPathComponent("build.json"))
        build = try JSONDecoder().decode(Build.self, from: data).id
        if let expected = env["EXPECTED_BUILD"], expected != build {
            throw Failure("Expected \(expected), resource build is \(build)")
        }
    }
}

// Preserve the sound renderer's original sample clock. Decode the walk WAV
// to PCM and pass its timestamps straight into the same MP4 writer as video.
private final class Soundtrack {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let input: AVAssetWriterInput
    var ended = false

    init(_ url: URL, duration: CMTime) async throws {
        let asset = AVURLAsset(url: url)
        let track = try checked(try await asset.loadTracks(withMediaType: .audio).first, "Missing WAV track")
        let format = try AVAudioFile(forReading: url).processingFormat
        let range = try await track.load(.timeRange)
        guard range.start == .zero, range.duration.seconds + 1 / format.sampleRate >= duration.seconds,
              (1...2).contains(format.channelCount) else {
            throw Failure("Expected a mono or stereo WAV covering \(duration.seconds) seconds")
        }
        reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("Cannot read PCM") }
        reader.add(output)
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount), AVEncoderBitRateKey: Int(format.channelCount) * 96000
        ])
        input.expectsMediaDataInRealTime = false
    }

    func supply() throws {
        while !ended, input.isReadyForMoreMediaData {
            guard let sample = output.copyNextSampleBuffer() else {
                guard reader.status == .completed else { throw reader.error ?? Failure("Incomplete WAV read") }
                input.markAsFinished()
                ended = true
                return
            }
            guard input.append(sample) else { throw Failure("Audio append failed at \(sample.presentationTimeStamp.seconds)s") }
        }
    }
}

private final class MovieWriter {
    let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adapter: AVAssetWriterInputPixelBufferAdaptor
    private let audio: Soundtrack?
    private let options: MovieOptions

    init(_ options: MovieOptions, at url: URL) async throws {
        self.options = options
        if let wav = options.wav {
            audio = try await Soundtrack(wav, duration: options.pts(options.count))
        } else {
            audio = nil
        }
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let rate = min(120_000_000, max(2_000_000, options.width * options.height * options.fps / 2))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: options.width, AVVideoHeightKey: options.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: rate, AVVideoExpectedSourceFrameRateKey: options.fps,
                AVVideoMaxKeyFrameIntervalKey: 2 * options.fps, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ]
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Failure("H.264 format unsupported") }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = false
        video.mediaTimeScale = CMTimeScale(options.fps * 1000)
        adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: options.width, kCVPixelBufferHeightKey as String: options.height
        ])
        guard writer.canAdd(video) else { throw Failure("Cannot attach H.264 encoder") }
        writer.add(video)
        if let audio {
            guard writer.canAdd(audio.input) else { throw Failure("Cannot attach AAC encoder") }
            writer.add(audio.input)
            guard audio.reader.startReading() else { throw audio.reader.error ?? Failure("Cannot read WAV") }
        }
        guard writer.startWriting() else { throw writer.error ?? Failure("Cannot start MP4") }
        writer.startSession(atSourceTime: .zero)
    }

    // Never skip a rendered frame under back pressure. Service both tracks
    // on this thread so the muxer need not queue the entire WAV in memory.
    private func wait(forVideo: Bool, at time: Double) throws {
        let deadline = DispatchTime.now() + .seconds(120)
        while true {
            guard writer.status == .writing else { throw writer.error ?? Failure("MP4 writer stopped") }
            // The interleaver decides how far ahead audio may run. A
            // fixed look-ahead can deadlock if it requests a larger chunk.
            try audio?.supply()
            if forVideo ? video.isReadyForMoreMediaData : audio?.ended != false { return }
            guard DispatchTime.now() < deadline else { throw Failure("Encoder timeout near \(time)s") }
            Thread.sleep(forTimeInterval: 0.001)
        }
    }

    func append(_ index: Int, fill: (UnsafeMutableRawPointer, Int) -> Void) throws {
        let pts = options.pts(index)
        try wait(forVideo: true, at: pts.seconds)
        let pool = try checked(adapter.pixelBufferPool, "Missing encoder pool")
        var image: CVPixelBuffer?
        let code = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &image)
        guard code == kCVReturnSuccess, let image else { throw Failure("Pixel buffer \(code)") }
        guard CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess else { throw Failure("Pixel buffer lock") }
        do {
            defer { CVPixelBufferUnlockBaseAddress(image, []) }
            let dst = try checked(CVPixelBufferGetBaseAddress(image), "Pixel buffer base")
            fill(dst, CVPixelBufferGetBytesPerRow(image))
        }
        guard adapter.append(image, withPresentationTime: pts) else { throw writer.error ?? Failure("Video frame \(index)") }
    }

    func finish() async throws {
        let end = options.pts(options.count)
        video.markAsFinished()
        try wait(forVideo: false, at: end.seconds)
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure("Incomplete MP4") }
        let file = AVURLAsset(url: writer.outputURL)
        let movie = try checked(try await file.loadTracks(withMediaType: .video).first, "Missing video stream")
        let duration = try await movie.load(.timeRange).duration.seconds
        guard abs(duration - end.seconds) < 0.5 / Double(options.fps) else { throw Failure("Wrong video duration \(duration)") }
        if audio != nil {
            let track = try checked(try await file.loadTracks(withMediaType: .audio).first, "Missing audio stream")
            let span = try await track.load(.timeRange)
            guard abs(span.start.seconds) < 0.025, abs(span.end.seconds - end.seconds) < 0.025 else {
                throw Failure("Incorrect AAC timing \(span)")
            }
        }
        // Scan compressed packets only. No extra render or encode is involved.
        let reader = try AVAssetReader(asset: file)
        let stream = AVAssetReaderTrackOutput(track: movie, outputSettings: nil)
        reader.add(stream)
        guard reader.startReading() else { throw reader.error ?? Failure("Readback failed") }
        var frame = 0
        while let sample = stream.copyNextSampleBuffer() {
            // AVFoundation can insert zero-sample format markers.
            if sample.numSamples == 0 { continue }
            guard sample.numSamples == 1, abs(sample.presentationTimeStamp.seconds - options.pts(frame).seconds) < 0.0005 else {
                throw Failure("Unexpected video timestamp at \(frame)")
            }
            frame += 1
        }
        guard reader.status == .completed, frame == options.count else { throw Failure("Read \(frame) of \(options.count) frames") }
    }
}


private struct WalkCapture {
    let options: MovieOptions
    let checkpoints: [Int: String]
    private let log: FileHandle
    private let region: MTLRegion

    init(_ options: MovieOptions) throws {
        self.options = options
        let times: [(Double,String)] = [
            (0, "terrace"), (10, "still"), (15, "sidestep"), (18, "approach"),
            (21, "pool-down"), (26, "pool-edge"), (34, "steps"), (38, "landing"),
            (44.8, "eaves"), (46.5, "threshold"), (54, "inside")
        ]
        checkpoints = Dictionary(uniqueKeysWithValues: times.map { t, name in
            let frame = Int((t * Double(options.fps)).rounded())
            return (frame, String(format: "%05d-", frame) + name + ".png")
        })
        region = MTLRegionMake2D(0, 0, options.width, options.height)
        let csv = options.folder.appendingPathComponent("camera.csv")
        let header = "frame,pts_s,walk_s,simulation_s,wind_phase,x_m,y_m,z_m,yaw_rad,pitch_rad,roll_rad,zoom,vfov_rad,door,interior,cover,wetness,place,events,png\n"
        try Data(header.utf8).write(to: csv, options: .withoutOverwriting)
        log = try FileHandle(forWritingTo: csv)
        try log.seekToEnd()
    }

    func run(_ writer: MovieWriter, _ player: Player, _ renderer: Renderer, _ target: MTLTexture) throws {
        let walk = Walk()
        defer { try? log.close() }
        for frame in 0..<options.count {
            try autoreleasepool {
                // Frame zero is the untouched starting pose. A positive
                // exposure step keeps Renderer on the live camera path
                // even for frame zero. Walk owns the sole simulation tick.
                if frame > 0 { walk.advance(player, options.dt) }
                _ = try renderer.draw(player, options.dt, to: target, sync: true)
                try writer.append(frame) { address, stride in
                    target.getBytes(address, bytesPerRow: stride, from: region, mipmapLevel: 0)
                }
                let name = checkpoints[frame] ?? ""
                if !name.isEmpty {
                    try saveFrame(target, to: options.folder.appendingPathComponent(name))
                    print("Frame", frame, "/", options.count, name)
                    fflush(stdout)
                }
                let c = player.camera
                let lens = c.matrix(options.width, options.height, .zero)
                // The unshifted horizontal row gives the actual vertical
                // FOV even with the terrace camera's asymmetric projection.
                let scale = simd_length(Vec3(lens[0].x, lens[1].x, lens[2].x))
                let vertical = 2 * atan(Float(options.height) / (Float(options.width) * scale))
                let fields = [walk.elapsed, player.time, player.travel, c.position.x, c.position.y, c.position.z,
                              c.yaw, c.pitch, c.roll, c.zoom, vertical, c.entry.y, c.air.y, c.air.z, player.wetness]
                guard fields.allSatisfy({ $0.isFinite }) else { throw Failure("Nonfinite camera at \(frame)") }
                let row = fields.map { String($0) }.joined(separator: ",")
                let line = "\(frame),\(options.pts(frame).seconds),\(row),\(c.place+1),\(c.events),\(name)\n"
                try log.write(contentsOf: Data(line.utf8))
            }
        }
    }

    func report(_ player: Player, _ renderer: Renderer) throws {
        let s = player.settings
        let frames = checkpoints.keys.sorted().map { i -> [String: Any] in
            ["index":i, "seconds":options.pts(i).seconds, "png":checkpoints[i]!]
        }
        var info: [String: Any] = [
            "build":options.build, "gpu":renderer.device.name, "movie":"CapeRain-walk.mp4",
            "width":options.width, "height":options.height, "quality":s.quality, "ui":false,
            "renderScale":s.renderScale, "headBob":s.headBob,
            "mode":"Offline fixed-step native render. Playback rate does not measure real-time FPS.",
            "frames":options.count, "durationSeconds":options.pts(options.count).seconds,
            "outputFramesPerSecond":options.fps, "simulationStepSeconds":Double(options.dt),
            "weather":["rain":s.rain, "wind":s.wind, "daylight":s.daylight, "lamplight":s.lamplight],
            "exposure":s.exposure, "lightning":s.lightning, "camera":"camera.csv", "checkpoints":frames
        ]
        if let wav = options.wav { info["soundtrack"] = wav.lastPathComponent }
        let data = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys,.prettyPrinted])
        try data.write(to: options.folder.appendingPathComponent("walk.json"), options: .atomic)
    }
}

@main private enum WalkMovie {
    static func main() async {
        do {
            let o = try MovieOptions()
            let files = FileManager.default
            try files.createDirectory(at: o.folder, withIntermediateDirectories: true)
            guard try files.contentsOfDirectory(atPath: o.folder.path).isEmpty else {
                throw Failure("Use an empty output folder to avoid mixing builds")
            }
            let player = try Player(at: o.resources)
            player.settings.quality = o.quality
            player.settings.renderScale = 1
            let device = try checked(MTLCreateSystemDefaultDevice(), "Metal unavailable")
            guard device.supportsRaytracing else { throw Failure("Metal ray tracing unavailable") }
            let shader = try String(contentsOf: o.resources.appendingPathComponent("lighting.metal"), encoding: .utf8)
            let world = try World(device, path: o.resources)
            let renderer = try Renderer(world, source: shader)
            let target = try texture(device, o.width, o.height, .bgra8Unorm, "Walk movie",
                                     usage: [.shaderRead, .shaderWrite], shared: true)
            print("Build \(o.build) · \(device.name) · \(o.width)×\(o.height) · quality \(o.quality)")
            print("离屏固定步长 1/\(o.fps) 秒，视频每秒 \(o.fps) 帧。播放帧率不代表实机性能。")
            let temporary = o.folder.appendingPathComponent("walk.partial.mp4")
            let writer = try await MovieWriter(o, at: temporary)
            let capture = try WalkCapture(o)
            do {
                try capture.run(writer, player, renderer, target)
                try await writer.finish()
                try capture.report(player, renderer)
                try files.moveItem(at: temporary, to: o.folder.appendingPathComponent("CapeRain-walk.mp4"))
            } catch {
                if writer.writer.status == .writing { writer.writer.cancelWriting() }
                throw error
            }
            print("Verified \(o.count) video frames, \(capture.checkpoints.count) PNGs, audio \(o.wav != nil)")
        } catch {
            print("Walk export failed:", error)
            exit(1)
        }
    }
}

// Run from storm-villa. Concatenate to access the file-private production
// renderer without exposing new public hooks or opening an audio device.
// mkdir -p .mac-build/perf-sound/modules
// cat mac/Sources/Sound.swift mac/Tools/sound-bench.swift > .mac-build/perf-sound/Bench.swift
// swiftc -target arm64-apple-macos14.0 -module-cache-path .mac-build/perf-sound/modules -swift-version 5 -O -whole-module-optimization mac/Sources/{World,Forest,ForestPanels,Navigation,Player}.swift .mac-build/perf-sound/Bench.swift -o .mac-build/perf-sound/bench
// .mac-build/perf-sound/bench mac/Resources 7 512
// Arguments are route directory, measured passes and callback frames.
// A frame size of 0 cycles through odd and partial blocks.
import CryptoKit
import Darwin

@main private enum SoundBench {
    private struct Slice {
        var frameCount: Int
        var cue: SoundCue?
    }

    private static let frames = Int(pcmRate)*30
    // Check individual paths before timing. A louder breaker or footfall
    // can mask a missing near-field source in the combined PCM level.
    private static func checkPaths() throws {
        let options = GameOptions()
        var listener = Listener()
        var p = PlayerState()
        p.yaw = 0
        func field(_ settings: GameOptions, _ clock: Float = 7) -> SoundScene {
            listener.parameters(p,settings,1/60,time:clock).scene
        }
        let terrace = field(options)
        p.position = Vec3(6.5,1.7,4.38)
        let edge = field(options)
        p.yaw = .pi
        let turned = field(options)
        guard edge.weather.w > 3*terrace.weather.w, edge.water.x < 0, turned.water.x > 0 else {
            throw Failure("Pool drops do not follow the sloped bank")
        }
        p.position = Vec3(6.2,5.4,17.66)
        p.air.z = 0.8
        let shelter = field(options)
        guard shelter.eave > 10*terrace.eave, shelter.weather.x < terrace.weather.x,
              shelter.weather.z < terrace.weather.z else { throw Failure("Eave paths") }
        var dry = options
        dry.rain = 0
        let canopy = field(dry)
        let later = field(dry,10)
        guard canopy.eave == 0, canopy.weather.w == 0,
              length(canopy.foliageEast) > 0, canopy.foliageEast != later.foliageEast,
              canopy.foliageWest == field(dry).foliageWest else {
            throw Failure("Dry wind or shared world time")
        }
        p.air.y = 1
        p.air.z = 1
        for index in 0...1 {
            p.position = index == 0 ? Vec3(6.2,5.4,19.65) : Vec3(9.075,2.66,-12.29)
            p.entry = .zero
            var prior = field(options)
            guard prior.roomTone > 0, prior.drops.z > 0, prior.eave == 0 else {
                throw Failure("Enclosed room paths")
            }
            for i in 1...100 {
                p.entry[index] = Float(i)/100
                let cue = listener.parameters(p,options,1/60,time:7)
                let next = cue.scene
                guard (cue.endStop.x > 0) == (i == 100) else {
                    throw Failure("Slide opening stop at step \(i)")
                }
                guard next.medium.x > prior.medium.x, next.medium.y > prior.medium.y,
                      next.medium.z < prior.medium.z, next.drops.z < prior.drops.z else {
                    throw Failure("Non-monotonic opening at panel \(index), step \(i)")
                }
                prior = next
            }
            // Reverse briefly in mid-travel and hold each endpoint.
            for (i,fraction) in [Float(1),0.7,0.82,0.1,0,0].enumerated() {
                p.entry[index] = fraction
                let cue = listener.parameters(p,options,1/60,time:7)
                guard (cue.endStop.x > 0) == (i == 4) else {
                    throw Failure("Unexpected stop after panel reversal")
                }
            }
        }
    }

    private static func schedule(_ scene: String,_ player: Player,_ block: Int) throws -> [Slice] {
        let place: Int
        switch scene {
        case "pool": place = 1
        case "court": place = 6
        case "gym": place = 19
        case "garden", "squall": place = 18
        default: place = 0
        }
        guard player.action("snap",place) else { throw Failure("Unknown benchmark location") }
        player.advance(0)
        var p = player.state
        var options = GameOptions()
        var listener = Listener()
        var plan = [Slice]()
        let sizes = block > 0 ? [block] : [1,127,128,129,256,511,513,735,800,1024]
        var pos = 0, next = 0, tick = 0
        while pos < frames {
            let n = min(frames-pos,sizes[plan.count % sizes.count])
            var cue: SoundCue?
            if pos >= next {
                let t = Float(pos)/pcmRate
                p.events = 0
                p.yaw = player.state.yaw + 1.7*sin(0.67*t)
                p.pace = 2.16
                switch scene {
                case "dry": options.rain = 0
                case "mute": options.muted = true
                case "pool":
                    if tick % 22 == 0 { p.events = 2 | 64 }
                case "court":
                    p.entry.y = max(0,sin(t*0.72))
                    if tick == 1 { p.events = 16 }
                    if tick == 250 { p.events = 32 }
                case "eave":
                    p.position = Vec3(6.2+sin(t*0.63),5.4,17.66)
                    p.air.z = 0.8
                case "gym":
                    p.position = Vec3(20.5+sin(0.86*t),6.14,22.4)
                    if tick % 22 == 0 { p.events = 1 }
                case "garden", "squall":
                    if scene == "squall" {
                        options.rain = 1.5
                        options.wind = 1.5
                        options.volume = 1
                        options.lightning = true
                        if tick == 1 { p.events = 128 }
                    }
                    if tick % 22 == 0 { p.events |= 1 }
                default:
                    if tick % 22 == 0 { p.events = 1 }
                }
                cue = listener.parameters(p,options,1/60,time:t)
                next += Int(pcmRate)/60
                tick += 1
            }
            plan.append(Slice(frameCount:n,cue:cue))
            pos += n
        }
        return plan
    }

    // Measure only the production mailbox and render work. Pre-touch the
    // capture buffers before timing and hash *every* output sample after.
    private static func run(_ plan: [Slice],_ pcm: inout [Float]) -> Double {
        let renderer = RainRender()
        return pcm.withUnsafeMutableBufferPointer { samples in
            let left = samples.baseAddress!, right = left + frames
            var offset = 0
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            for pull in plan {
                if let cue = pull.cue { renderer.submit(cue) }
                renderer.render(pull.frameCount,left + offset,right + offset)
                offset += pull.frameCount
            }
            let elapsed = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-start
            precondition(offset == frames)
            return Double(elapsed)*1e-6
        }
    }

    static func main() throws {
        let args = CommandLine.arguments
        let resources = URL(fileURLWithPath:args.count>1 ? args[1] : "mac/Resources")
        let rounds = args.count>2 ? Int(args[2]) ?? 0 : 7
        let block = args.count>3 ? Int(args[3]) ?? -1 : 512
        guard (1...101).contains(rounds), (0...4096).contains(block) else {
            throw Failure("Expected 1...101 passes and 0...4096 frames")
        }
        try checkPaths()
        let player = try Player(at:resources)
        let scenes = ["terrace","pool","eave","court","gym","garden","squall","dry","mute"]
        let plans = try scenes.map { try schedule($0,player,block) }
        var pcm = [Float](repeating:1,count:frames*2)
        var timings = [[Double]](repeating:[],count:plans.count)
        var digests = [String](repeating:"",count:plans.count)
        for pass in 0...rounds {
            for i in plans.indices {
                let index = (i + pass) % plans.count
                let ms = run(plans[index],&pcm)
                let digest = pcm.withUnsafeBytes { SHA256.hash(data:Data($0)) }
                    .map { String(format:"%02x",$0) }.joined()
                if pass == 0 {
                    guard pcm.allSatisfy({ $0.isFinite && abs($0)<1 }) else {
                        throw Failure("Invalid sample in "+scenes[index])
                    }
                    digests[index] = digest
                } else {
                    guard digests[index]==digest else { throw Failure("Unstable PCM in "+scenes[index]) }
                    timings[index].append(ms)
                }
            }
        }
        print("Stereo 48000 Hz, \(frames) frames per scene, callback \(block), CPU milliseconds")
        for i in plans.indices {
            let values = timings[i]
            let median = values.sorted()[rounds/2]
            let samples = values.map { String(format:"%.3f",$0) }.joined(separator:",")
            print(scenes[i],String(format:"%.3f",median),digests[i],samples)
        }
    }
}

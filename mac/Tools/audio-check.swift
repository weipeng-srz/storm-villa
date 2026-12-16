import AVFoundation
import Foundation
import simd

// Default checks include the AVAudioSourceNode and manual sample-rate
// conversion. --cpu pulls the same native mixer without creating an engine.
// Offline stand-in for a device that refuses to restart after a configuration
// change; used to exercise Sound's failure report and retry path.
private final class RecoveringEngine: AVAudioEngine {
    var rejectStart = false
    override func start() throws {
        if rejectStart { throw NSError(domain:"audio-check",code:1,userInfo:[NSLocalizedDescriptionKey:"device unavailable"]) }
        try super.start()
    }
}

private final class OfflineMixer {
    private let direct: SoundSource?
    private let engine: AVAudioEngine?
    private let sound: Sound?
    init(_ format: AVAudioFormat, _ frames: Int, cpu: Bool) throws {
        if cpu {
            guard format.sampleRate == Double(SoundSource.sampleRate) else {
                throw Failure("The direct mixer runs at its native sample rate")
            }
            direct = SoundSource()
            engine = nil
            sound = nil
        } else {
            let engine = AVAudioEngine()
            try engine.enableManualRenderingMode(.offline, format:format, maximumFrameCount:AVAudioFrameCount(frames))
            self.engine = engine
            sound = Sound(engine:engine)
            direct = nil
        }
    }
    func start() throws { try sound?.start() }
    func stop() { sound?.stop(); direct?.resetAfterStop() }
    func update(_ state: PlayerState, _ options: GameOptions, _ dt: Float, time: Float) {
        direct?.update(state,options,dt,time:time)
        sound?.update(state,options,dt,time:time)
    }
    func render(_ frames: Int, _ target: AVAudioPCMBuffer) throws -> AVAudioEngineManualRenderingStatus {
        if let engine { return try engine.renderOffline(AVAudioFrameCount(frames),to:target) }
        guard let direct, let data = target.floatChannelData, frames <= target.frameCapacity else {
            throw Failure("Invalid direct capture")
        }
        target.frameLength = AVAudioFrameCount(frames)
        direct.render(frames,data[0],data[1])
        return .success
    }
}

private struct Measurement {
    var left = 0.0, right = 0.0, high = 0.0, peak = 0.0, product = 0.0
    var largestStep = 0.0
    var count = 0
    var onset = -1
    var previous = SIMD2<Double>.zero
    private func db(_ n: Double) -> Double { 20*log10(max(1e-9,n)) }
    var rms: Double { db(sqrt((left+right)/Double(2*max(count,1)))) }
    var peakDB: Double { db(peak) }
    var treble: Double { db(sqrt(high/max(1e-12,left+right))) }
    var balance: Double { db(sqrt(left/max(1e-12,right))) }
    var coherence: Double { product/sqrt(max(1e-12,left*right)) }
    mutating func observe(_ buffer: AVAudioPCMBuffer) throws {
        guard let data = buffer.floatChannelData else { throw Failure("Missing stereo channels") }
        for i in 0..<Int(buffer.frameLength) {
            let x = Double(data[0][i]), y = Double(data[1][i])
            guard x.isFinite && y.isFinite else { throw Failure("Invalid PCM frame") }
            if onset < 0 && max(abs(x),abs(y)) > 0.00001 { onset = count }
            let a = x-previous.x, b = y-previous.y
            if count > 0 {
                high += a*a+b*b
                largestStep = max(largestStep,abs(a),abs(b))
            }
            previous = SIMD2<Double>(x,y)
            left += x*x
            right += y*y
            product += x*y
            peak = max(peak,abs(x),abs(y))
            count += 1
        }
    }
}

@main enum AudioCheck {
    static func main() {
        do {
            let cpu = CommandLine.arguments.contains("--cpu")
            let explicit = CommandLine.arguments.dropFirst().first(where: { $0 != "--cpu" })
            let resources = explicit.map { URL(fileURLWithPath:$0,isDirectory:true) }
                ?? URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Resources")
            // A source checkout's mac/Resources has no scene/route data, so
            // fail with the expected invocation instead of a decoder error.
            guard FileManager.default.fileExists(atPath:resources.appendingPathComponent("route.json").path) else {
                throw Failure("audio-check needs a resources directory containing route.json (got \(resources.path)). "
                    + "Pass the signed app's Contents/Resources, e.g. mac/Build/岬雨.app/Contents/Resources, "
                    + "or run `npm run check`.")
            }
            for rate in cpu ? [SoundSource.sampleRate] : [48_000,44_100,96_000] {
                try verify(rate,resources,cpu:cpu)
                if rate != 48_000 { try verifyConversion(Double(rate)) }
            }
            try verifyRouting(resources)
            try verifyRecovery()
            try verifyWorldInputs()
            try verifyFraming()
            print("Native stereo audio checks passed")
        }
        catch {
            print("Audio check failed:",error)
            exit(EXIT_FAILURE)
        }
    }
    // Fresh identical mixer seeds for each take isolate the faders from
    // changes in wave phase, foot placement and individual raindrops.
    // All category faders at zero except the ones a test turns on, so a
    // stem routed to the wrong fader shows up as silence or as leakage.
    private static func silentFaders(_ base: GameOptions = GameOptions()) -> GameOptions {
        var o = base
        o.oceanVolume = 0
        o.rainVolume = 0
        o.windVolume = 0
        o.roomVolume = 0
        o.stepVolume = 0
        o.thunderVolume = 0
        return o
    }

    // One 60 Hz world timeline rendered through the CPU mixer. Every tick
    // submits one snapshot and then pulls `tickFrames` samples, optionally
    // split into the given callback pattern. `keep` returns the interleaved
    // PCM for framing and auto-freeze comparisons; `segments` are tick ranges
    // observed independently; `whole` starts at `skipTicks`.
    private static func render(_ name: String, _ pose: PlayerState, _ options: GameOptions,
                               seconds: Float, skipTicks: Int = 0,
                               pattern: [Int] = [800],
                               frozen: ((Int) -> Bool?)? = nil,
                               wetness: ((Int) -> Float?)? = nil,
                               clock: ((Int) -> Float)? = nil,
                               segments: [(Int,Int)] = [],
                               keep: Bool = false,
                               animate: ((Int, inout PlayerState, inout GameOptions) -> Void)? = nil)
        throws -> (whole: Measurement, segments: [Measurement], pcm: [Float]) {
        guard !pattern.isEmpty, pattern.allSatisfy({ $0 > 0 }) else {
            throw Failure("Invalid callback pattern in " + name)
        }
        let rate = SoundSource.sampleRate, tickFrames = rate/60
        let ticks = Int((seconds*60).rounded())
        let source = SoundSource()
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2)!
        let target = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(tickFrames))!
        target.frameLength = AVAudioFrameCount(tickFrames)
        guard let data = target.floatChannelData else { throw Failure("No direct stereo PCM") }
        var state = pose, settings = options
        var whole = Measurement()
        var parts = [Measurement](repeating: Measurement(), count: segments.count)
        var pcm = [Float]()
        if keep { pcm = [Float](repeating: 0, count: ticks*tickFrames*2) }
        for tick in 0..<ticks {
            state.events = 0
            animate?(tick,&state,&settings)
            source.update(state,settings,1/60,time:clock?(tick) ?? Float(tick)/60,
                          wetness:wetness?(tick),frozen:frozen?(tick))
            var written = 0, step = 0
            while written < tickFrames {
                let n = min(tickFrames-written, pattern[step % pattern.count])
                step += 1
                source.render(n,data[0]+written,data[1]+written)
                written += n
            }
            for i in 0..<tickFrames {
                let x = Double(data[0][i]), y = Double(data[1][i])
                guard x.isFinite && y.isFinite else { throw Failure("Invalid PCM frame in " + name) }
                if keep {
                    pcm[(tick*tickFrames+i)*2] = data[0][i]
                    pcm[(tick*tickFrames+i)*2+1] = data[1][i]
                }
            }
            if tick >= skipTicks { try whole.observe(target) }
            for (i,range) in segments.enumerated() where tick >= range.0 && tick < range.1 {
                try parts[i].observe(target)
            }
        }
        return (whole, parts, pcm)
    }

    private static func maxDifference(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count else { return .infinity }
        var worst = 0.0
        for i in a.indices { worst = max(worst, abs(Double(a[i])-Double(b[i]))) }
        return worst
    }

    private static func spread(_ parts: [Measurement]) -> Double {
        let values = parts.map { $0.rms }
        return (values.max() ?? 0) - (values.min() ?? 0)
    }

    private static func verifyRouting(_ resources: URL) throws {
        let rate = SoundSource.sampleRate, block = rate/60
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2)!
        let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(block))!
        pcm.frameLength = AVAudioFrameCount(block)
        guard let data = pcm.floatChannelData else { throw Failure("No direct stereo PCM") }
        typealias Animation = (Int,inout PlayerState,inout GameOptions) -> Void
        func take(_ name: String, _ pose: PlayerState, _ settings: GameOptions,
                  seconds: Float = 3, skip: Float = 0.4,
                  _ animate: Animation? = nil) throws -> Measurement {
            let source = SoundSource()
            var state = pose, options = settings, result = Measurement()
            for tick in 0..<Int(60*seconds) {
                state.events = 0
                animate?(tick,&state,&options)
                source.update(state,options,1/60,time:Float(tick)/60)
                source.render(block,data[0],data[1])
                if tick >= Int(skip*60) { try result.observe(pcm) }
            }
            print(name,String(format:"RMS %.2f dBFS, L-R %.2f dB, peak %.2f dBFS",
                              result.rms,result.balance,result.peakDB))
            guard result.peak < 0.945 && result.largestStep < 0.25 else {
                throw Failure("Discontinuity or overload in "+name)
            }
            return result
        }
        var off = GameOptions()
        off.oceanVolume = 0
        off.rainVolume = 0
        off.windVolume = 0
        off.roomVolume = 0
        off.stepVolume = 0
        off.thunderVolume = 0
        off.lightning = true
        var deck = PlayerState()
        deck.yaw = 0
        var inside = deck
        inside.air = Vec4(0,1,1,0)
        inside.position = Vec3(6.2,5.4,23.6)
        inside.place = 5
        let silent = try take("Faders off",inside,off,seconds:5,skip:0) { tick,p,_ in
            if tick == 0 { p.events = 128 | 16 | 1 }
            if tick == 86 { p.events = 32 | 64 | 2 }
        }
        guard silent.peak == 0 else { throw Failure("Muted category leaked") }

        var rain = off
        rain.rainVolume = 1
        let outside = try take("Rain",deck,rain)
        let sheltered = try take("Rain indoors",inside,rain)
        rain.rainVolume = 0.5
        let half = try take("Rain half",deck,rain)
        guard outside.rms > -60, abs(half.rms-outside.rms+6.0206) < 0.03,
              sheltered.rms < outside.rms-4, sheltered.treble < outside.treble-3 else {
            throw Failure("Rain fader or window attenuation")
        }

        var sea = off
        sea.oceanVolume = 1
        sea.swell = 0
        let calm = try take("Calm surf",deck,sea)
        sea.swell = 2
        let rough = try take("Heavy surf",deck,sea)
        let distant = try take("Indoor surf",inside,sea)
        guard rough.rms > calm.rms+4, rough.rms > distant.rms+5 else {
            throw Failure("Swell or obstructed surf")
        }

        var wind = off
        wind.windVolume = 1
        wind.windAngle = 0
        let west = try take("Wind from west",deck,wind)
        wind.windAngle = 180
        let east = try take("Wind from east",deck,wind)
        guard west.balance > 2, east.balance < -2 else { throw Failure("World wind bearing") }
        var glass = inside
        // Stay near the west panes and away from the south end: after the gym
        // west overhang was corrected to 0.785 m (was 0.29 m) the pane
        // catchment at the old position was dominated by the south end, so
        // the windward difference needs a cleaner west-pane read.
        glass.position = Vec3(16.25,6.14,20.5)
        glass.place = 19
        glass.floor = 1
        rain.rainVolume = 1
        rain.windAngle = 0
        let wet = try take("Windward pane",glass,rain)
        rain.windAngle = 180
        let lee = try take("Leeward pane",glass,rain)
        guard wet.rms > lee.rms+1 else { throw Failure("Windward glazing did not collect more rain") }

        var room = off
        room.roomVolume = 1
        let quiet = try take("Room tone",inside,room)
        let motion = try take("Door only",inside,room) { tick,p,_ in
            if tick == 45 { p.events = 16 }
        }
        var shoe = off
        shoe.stepVolume = 1
        let step = try take("Steps only",deck,shoe) { tick,p,_ in
            if tick%27 == 0 { p.events = 1; p.pace = 1.5 }
        }
        guard quiet.rms > -84, quiet.rms < -51, motion.peakDB > quiet.peakDB+10, step.peakDB > -35 else {
            throw Failure("Room or footsteps fader")
        }
        // Fader grouping is intentional: doors (track and stop) and room tone
        // are on the room fader, footsteps and foam on the step fader, rain bed
        // plus every rain/drip grain (pane, rivulet, eave, pool) on the rain
        // fader. A stem routed to the wrong group must read as exact silence.
        let doorOnStep = try take("Door on step",inside,shoe) { tick,p,_ in
            if tick == 45 { p.events = 16 }
        }
        let stepOnRoom = try take("Step on room",deck,room) { tick,p,_ in
            if tick%27 == 0 { p.events = 1; p.pace = 1.5 }
        }
        let foamOnStep = try take("Foam on step",deck,shoe) { tick,p,_ in
            if tick == 45 { p.events = 64 }
        }
        let foamOnRoom = try take("Foam on room",deck,room) { tick,p,_ in
            if tick == 45 { p.events = 64 }
        }
        var eavePose = deck
        eavePose.position = Vec3(6.2,5.4,17.66)
        eavePose.air = Vec4(0,0,0.8,0)
        var eaveRain = off
        eaveRain.rainVolume = 1
        let eaveDrops = try take("Eave rain",eavePose,eaveRain)
        var nonRain = off
        nonRain.roomVolume = 1; nonRain.stepVolume = 1; nonRain.thunderVolume = 1
        nonRain.lightning = false
        let eaveNoRain = try take("Eave non-rain",eavePose,nonRain)
        guard doorOnStep.peak == 0, stepOnRoom.peak == 0, foamOnRoom.peak == 0,
              foamOnStep.peakDB > -45, eaveDrops.rms > -60, eaveNoRain.peak == 0 else {
            throw Failure("Fader grouping: doors/room, steps/foam, rain drops")
        }
        // Use the same rain impulse field on the same pose. Stop the
        // source, then compare only the late reverberation behind it.
        var tiled = inside
        tiled.place = 12
        var soft = tiled
        soft.place = 14
        let shut: Animation = { tick,_,o in if tick == 60 { o.rainVolume = 0 } }
        let hardTail = try take("Tiled decay",tiled,rain,seconds:1.6,skip:1.28,shut)
        let softTail = try take("Lined decay",soft,rain,seconds:1.6,skip:1.28,shut)
        guard hardTail.rms > softTail.rms+4 else { throw Failure("Room decay") }

        // A listener 34.3 metres closer to the same flash hears the roll
        // 100 ms earlier. A turn during propagation must reverse its pan.
        var thunder = off
        thunder.thunderVolume = 1
        var origin = deck
        origin.position = .zero
        var closer = origin
        closer.position = 34.3*Vec3(-0.8634021,0.0705215,-0.4995633)
        let flash: Animation = { tick,p,_ in if tick == 0 { p.events = 128 } }
        let first = try take("Thunder",origin,thunder,seconds:5,skip:0,flash)
        let second = try take("Thunder turned",closer,thunder,seconds:5,skip:0) { tick,p,o in
            flash(tick,&p,&o)
            if tick == 45 { p.yaw = .pi }
        }
        let silenced = try take("Faded before arrival",origin,thunder,seconds:5,skip:0) { tick,p,o in
            flash(tick,&p,&o)
            if tick == 60 { o.thunderVolume = 0 }
        }
        let arrival = Double(first.onset)/Double(rate)
        let difference = Double(first.onset-second.onset)/Double(rate)
        print(String(format:"Thunder arrival %.5f s, 34.3 m differential %.5f s",arrival,difference))
        guard arrival > 1.6, arrival < 3.6, second.onset > 0, abs(difference-0.1)<0.002,
              first.balance > 1, second.balance < -1, silenced.peakDB < -110 else {
            throw Failure("Thunder arrival, positioning or late mute")
        }

        // Verify the actual lightning event, not just the synthesizer's
        // response to a fabricated impulse. Hold the camera throughout.
        let player = try Player(at:resources), source = SoundSource()
        player.settings = thunder
        var firstFlash: Int?, result = Measurement()
        for frame in 0..<(20*60) {
            player.advance(1/60)
            let p = player.state
            if p.events & 128 != 0 && firstFlash == nil {
                guard p.air.x > 0 else { throw Failure("Expected a visible flash") }
                firstFlash = frame*block
            }
            source.update(p,player.mixed,1/60,time:player.time)
            source.render(block,data[0],data[1])
            try result.observe(pcm)
            if result.onset >= 0 { break }
        }
        guard let firstFlash else { throw Failure("No flash in live simulation") }
        let interval = Double(result.onset-firstFlash)/Double(rate)
        guard (1.6...3.7).contains(interval) else { throw Failure("Live lightning delay") }
        print(String(format:"Player flash to thunder %.5f s",interval))
    }

    // World inputs that the player owns: master volume, in-playback mute,
    // the pause/freeze of the storm, and surface wetness. All of them are
    // driven through the same 60 Hz timeline and CPU mixer as production.
    private static func verifyWorldInputs() throws {
        let rate = SoundSource.sampleRate, tickFrames = rate/60
        _ = tickFrames
        var off = silentFaders()
        off.volume = 1
        var terrace = PlayerState()
        terrace.position = Vec3(0.88,1.7,-0.48)
        terrace.yaw = 0
        terrace.pace = 2
        var lobby = PlayerState()
        lobby.position = Vec3(6.2,5.4,23.6)
        lobby.place = 5
        lobby.air = Vec4(0,1,1,0)
        var gymWest = PlayerState()
        gymWest.position = Vec3(16.22,6.14,22.78)
        gymWest.yaw = 0
        gymWest.place = 19; gymWest.floor = 1
        gymWest.air = Vec4(0,1,1,0)
        var eave = PlayerState()
        eave.position = Vec3(6.2,5.4,17.66)
        eave.air = Vec4(0,0,0.8,0)

        // --- Master fader: linear in amplitude, exact silence at zero.
        var rain = off
        rain.rainVolume = 1
        rain.wind = 0
        let full = try render("Master 100%",terrace,rain,seconds:2.4,skipTicks:24)
        guard full.whole.rms > -60, full.whole.peak < 0.945, full.whole.largestStep < 0.25 else {
            throw Failure("Master reference level")
        }
        for (volume, expected) in [(Float(0.5),-6.0206),(Float(0.1),-20.0)] {
            var o = rain; o.volume = volume
            let m = try render("Master \(volume)",terrace,o,seconds:2.4,skipTicks:24)
            let delta = m.whole.rms - full.whole.rms
            print(String(format:"Master %.1f: RMS %.2f dBFS, delta %.2f dB (expected %.2f)",volume,m.whole.rms,delta,expected))
            guard abs(delta-expected) < 0.06 else { throw Failure("Master fader is not linear") }
        }
        var zero = rain; zero.volume = 0
        let silent = try render("Master 0",terrace,zero,seconds:1.5,skipTicks:12)
        guard silent.whole.peak == 0 else { throw Failure("Master volume 0 leaked audio") }

        // --- Mute while playing: the master ramps down to exact silence and
        // back up without a step over the limiter budget.
        let muted = try render("Mute mid-playback",terrace,rain,seconds:2.4,
            segments:[(12,36),(48,84),(102,132)]) { tick,_,o in
                o.muted = tick >= 36 && tick < 96
            }
        let playing = muted.segments[0], silenced = muted.segments[1], resumed = muted.segments[2]
        print(String(format:"Mute mid-playback: on %.2f dBFS, muted peak %.2f dBFS, resumed %.2f dBFS, max step %.4f",
                      playing.rms,silenced.peakDB,resumed.rms,muted.whole.largestStep))
        guard playing.rms > -55, silenced.peak == 0, resumed.rms > -55,
              abs(resumed.rms-playing.rms) < 2, muted.whole.largestStep < 0.25 else {
            throw Failure("Mute during playback")
        }

        // --- Freeze (space: "暂停风雨与海浪"). The world clock stopping must
        // hold the surf envelope and stop new rain impacts, while the mix
        // still responds to position/faders and resumes where it stopped.
        var sea = off
        sea.oceanVolume = 1; sea.rain = 0; sea.wind = 0; sea.swell = 1
        let windowSet: [(Int,Int)] = [(12,36),(36,60),(60,84),(84,108),(108,132)]
        let surfRunning = try render("Surf running",terrace,sea,seconds:2.4,skipTicks:12,
            frozen:{ _ in false },segments:windowSet)
        let surfPaused = try render("Surf paused",terrace,sea,seconds:2.4,skipTicks:12,
            frozen:{ _ in true },segments:windowSet)
        let runningSpread = spread(surfRunning.segments), pausedSpread = spread(surfPaused.segments)
        print(String(format:"Surf 0.4 s window spread: running %.2f dB, paused %.2f dB",runningSpread,pausedSpread))
        guard runningSpread > 0.9, pausedSpread < 0.7 else { throw Failure("Paused surf still evolves") }

        let rainRunning = try render("Rain running",terrace,rain,seconds:2.4,skipTicks:12)
        let rainPaused = try render("Rain paused",terrace,rain,seconds:2.4,skipTicks:12,frozen:{ _ in true })
        print(String(format:"Rain running %.2f dBFS peak %.2f step %.4f; paused %.2f dBFS peak %.2f step %.4f",
                      rainRunning.whole.rms,rainRunning.whole.peakDB,rainRunning.whole.largestStep,
                      rainPaused.whole.rms,rainPaused.whole.peakDB,rainPaused.whole.largestStep))
        guard rainPaused.whole.rms < rainRunning.whole.rms-4,
              rainPaused.whole.peakDB < rainRunning.whole.peakDB-6,
              rainPaused.whole.largestStep < rainRunning.whole.largestStep*0.7 else {
            throw Failure("Paused rain still produces impacts")
        }
        let pausedResumed = try render("Rain pause/resume",terrace,rain,seconds:3,
            frozen:{ tick in tick >= 60 && tick < 120 },segments:[(12,54),(66,114),(126,174)])
        let before = pausedResumed.segments[0], held = pausedResumed.segments[1], after = pausedResumed.segments[2]
        print(String(format:"Pause/resume: before %.2f dBFS, paused %.2f dBFS, resumed %.2f dBFS",
                      before.rms,held.rms,after.rms))
        guard before.rms > -40, held.rms < before.rms-3.5, after.rms > held.rms+3.5 else {
            throw Failure("Pause/resume rain envelope")
        }
        // A frozen storm still obeys space: the same pause heard indoors is
        // quieter than under the open sky.
        let surfHeldOut = try render("Paused surf terrace",terrace,sea,seconds:2.4,skipTicks:36,frozen:{ _ in true })
        let surfHeldIn = try render("Paused surf lobby",lobby,sea,seconds:2.4,skipTicks:36,frozen:{ _ in true })
        guard surfHeldIn.whole.rms < surfHeldOut.whole.rms-4 else {
            throw Failure("Paused mix stopped responding to space")
        }
        // Without the Game patch the listener still sees the stopped clock
        // (Player.time holds while frozen) and must freeze on the same tick as
        // an explicit `frozen` flag, samples for samples.
        let explicitPause = try render("Pause explicit",terrace,rain,seconds:2.4,
            frozen:{ tick in tick >= 61 },clock:{ Float($0)/60 },keep:true)
        let autoPause = try render("Pause auto",terrace,rain,seconds:2.4,
            clock:{ Float(min($0,60))/60 },keep:true)
        let pauseDiff = maxDifference(explicitPause.pcm,autoPause.pcm)
        print(String(format:"Auto-frozen clock vs explicit pause: max sample diff %.9g",pauseDiff))
        guard pauseDiff == 0 else { throw Failure("Stopped world clock was not detected like frozen: Bool") }

        // --- Surface wetness drives the pane/rivulet/eave layers. With rain
        // off but the glass/roof still wet, drips continue; with both dry the
        // same scene is exact silence. Droplets.metal uses .78/.22 for flow
        // and .62/.38 for beads; sound-bench checks the exact ratios.
        var dryAir = off
        dryAir.rainVolume = 1; dryAir.rain = 0
        let eaveWet = try render("Eave wetness",eave,dryAir,seconds:2.4,skipTicks:24,wetness:{ _ in 1 })
        let eaveDry = try render("Eave dry",eave,dryAir,seconds:2.4,skipTicks:24,wetness:{ _ in 0 })
        let paneWet = try render("Pane wetness",gymWest,dryAir,seconds:2.4,skipTicks:24,wetness:{ _ in 1 })
        let paneDry = try render("Pane dry",gymWest,dryAir,seconds:2.4,skipTicks:24,wetness:{ _ in 0 })
        let paneDefault = try render("Pane default",gymWest,dryAir,seconds:2.4,skipTicks:24)
        print(String(format:"Wetness rain=0: pane %.2f dBFS, eave %.2f dBFS, dry peak %.2f dBFS",
                      paneWet.whole.rms,eaveWet.whole.rms,paneDry.whole.peakDB))
        guard eaveWet.whole.rms > -70, paneWet.whole.rms > -70,
              eaveDry.whole.peak == 0, paneDry.whole.peak == 0, paneDefault.whole.peak == 0 else {
            throw Failure("Wetness did not drive pane/eave drips")
        }
        let drying = try render("Wetness drying",gymWest,dryAir,seconds:3.2,
            wetness:{ tick in tick < 60 ? 1 : 0 },segments:[(12,54),(90,126),(150,186)])
        let wetDrying = drying.segments.map { $0.rms }
        print("Wetness drying windows:",wetDrying.map { String(format:"%.2f",$0) }.joined(separator:" "))
        guard wetDrying[0] > wetDrying[1]+2, wetDrying[1] > wetDrying[2]+4 else {
            throw Failure("Wetness did not dry out")
        }
        // During rain the surface film raises pane impacts; with wetness=nil
        // the fallback is min(1,rain), identical to wetness=1 at rain=1.
        var wetRain = off
        wetRain.rainVolume = 1; wetRain.rain = 1
        let surfaceWet = try render("Rain wet glass",gymWest,wetRain,seconds:2.4,skipTicks:24,
            wetness:{ _ in 1 },keep:true)
        let surfaceDry = try render("Rain dry glass",gymWest,wetRain,seconds:2.4,skipTicks:24,
            wetness:{ _ in 0 },keep:true)
        let fallback = try render("Rain default wetness",gymWest,wetRain,seconds:2.4,skipTicks:24,keep:true)
        print(String(format:"Rain on gym west: wet %.2f dBFS, dry %.2f dBFS",surfaceWet.whole.rms,surfaceDry.whole.rms))
        guard surfaceWet.whole.rms > surfaceDry.whole.rms+2 else {
            throw Failure("Dry glass did not reduce pane drops")
        }
        guard maxDifference(surfaceWet.pcm,fallback.pcm) == 0 else {
            throw Failure("Default wetness is not min(1, rain)")
        }
    }

    // Callback framing must not change the rendered samples. The rain-drop
    // RNG, hazard clocks, Bed breakers and scene smoothing all advance on the
    // fixed internal 128-sample tick; the 60 Hz world ticks are delivered at
    // the same sample positions in every plan, so only the pull sizes differ.
    // This is the 128-vs-511 regression: every plan must match `800` exactly.
    private static func verifyFraming() throws {
        let patterns: [(String,[Int])] = [
            ("800",[800]),
            ("128x6+32",[128,128,128,128,128,128,32]),
            ("511+289",[511,289]),
            ("1,127,128,129,256,159",[1,127,128,129,256,159]),
            ("100,200,300,200",[100,200,300,200]),
        ]
        var heavy = GameOptions()
        heavy.rain = 1.5; heavy.wind = 1.5; heavy.lightning = true; heavy.volume = 1
        var pose = PlayerState()
        pose.position = Vec3(0.88,1.7,-0.48)
        pose.pace = 2
        let timeline: (Int,inout PlayerState,inout GameOptions) -> Void = { tick,p,_ in
            p.yaw = 0.4*sinf(Float(tick)*0.05)
            var e = 0
            if tick == 0 { e |= 128 }
            if tick == 15 { e |= 16 }
            if tick == 40 { e |= 32 }
            if tick % 22 == 0 { e |= 1 }
            if tick == 50 { e |= 64 }
            if tick == 60 { e |= 2 | 1 }
            if tick % 37 == 0 { e |= 32 }
            p.events = e
        }
        var reference: [Float] = []
        for (name,pattern) in patterns {
            let r = try render("Framing "+name,pose,heavy,seconds:3,pattern:pattern,keep:true,animate:timeline)
            guard r.whole.peak < 0.945, r.whole.largestStep < 0.25 else {
                throw Failure("Framing render discontinuity in "+name)
            }
            if reference.isEmpty {
                reference = r.pcm
                print("Callback 800 reference: \(reference.count/2) samples")
            } else {
                let diff = maxDifference(reference,r.pcm)
                let label = "Callback " + name.padding(toLength:24,withPad:" ",startingAt:0)
                print(label + String(format:"vs 800: max sample diff %.9g",diff))
                guard diff == 0 else { throw Failure("Callback framing changed PCM ("+name+")") }
            }
        }
        // Same invariant while wetness and the frozen flag change mid-stream.
        var dry = silentFaders()
        dry.rainVolume = 1; dry.rain = 0; dry.volume = 1
        var glass = PlayerState()
        glass.position = Vec3(16.22,6.14,22.78)
        glass.yaw = 0
        glass.place = 19; glass.floor = 1
        glass.air = Vec4(0,1,1,0)
        let wetTimeline: (Int,inout PlayerState,inout GameOptions) -> Void = { tick,p,_ in
            if tick % 22 == 0 { p.events = 1 }
        }
        var wetReference: [Float] = []
        for (name,pattern) in patterns {
            let r = try render("Wet framing "+name,glass,dry,seconds:3,pattern:pattern,
                frozen:{ tick in tick >= 60 && tick < 120 },
                wetness:{ tick in tick < 90 ? 1 : 0 },keep:true,animate:wetTimeline)
            if wetReference.isEmpty { wetReference = r.pcm; continue }
            let diff = maxDifference(wetReference,r.pcm)
            guard diff == 0 else { throw Failure("Wetness/freeze framing changed PCM ("+name+")") }
        }
        print("Framing invariance (normal and wet/frozen timelines): all callback plans identical")
    }

    // Simulated output-device / sample-rate change: AVAudioEngine stops itself
    // and posts AVAudioEngineConfigurationChange. Sound must stop, reset through
    // the mailbox and restart; a failed restart must be reported to the caller
    // (Game's audioRunning) and a later retry must restore audio.
    private static func verifyRecovery() throws {
        let rate = 48_000, block = 256
        let engine = RecoveringEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2)!
        try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:AVAudioFrameCount(block))
        let sound = Sound(engine:engine)
        let target = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(block))!
        var states: [Sound.State] = []
        sound.onStateChange = { states.append($0) }
        try sound.start()
        guard sound.state == .running, sound.isRunning, states.isEmpty else {
            throw Failure("Recovery: initial start")
        }
        var p = PlayerState()
        p.position = Vec3(0.88,1.7,-0.48)
        var options = GameOptions()
        options.volume = 1; options.rain = 1.5; options.wind = 1.5; options.lightning = true
        var frames = 0
        for _ in 0..<4 {
            sound.update(p,options,1/60,time:Float(frames)/Float(rate))
            _ = try engine.renderOffline(AVAudioFrameCount(block),to:target)
            frames += block
        }
        // The engine posts this on an internal queue after stopping itself;
        // posting synchronously on the main thread exercises the same handler.
        NotificationCenter.default.post(name:.AVAudioEngineConfigurationChange,object:engine)
        guard sound.state == .running, engine.isRunning, states.isEmpty else {
            throw Failure("Recovery after configuration change: state \(sound.state), signals \(states)")
        }
        sound.update(p,options,1/60,time:Float(frames)/Float(rate))
        guard try engine.renderOffline(AVAudioFrameCount(block),to:target) == .success,
              target.frameLength == AVAudioFrameCount(block) else {
            throw Failure("Recovery render")
        }
        // Force the restart to fail: the caller must be told .unavailable.
        engine.rejectStart = true
        NotificationCenter.default.post(name:.AVAudioEngineConfigurationChange,object:engine)
        guard sound.state == .unavailable, !sound.isRunning, states == [.unavailable] else {
            throw Failure("Failed recovery was not reported: state \(sound.state), signals \(states)")
        }
        // Submitting while unavailable must not crash or claim running.
        sound.update(p,options,1/60,time:Float(frames)/Float(rate))
        guard states == [.unavailable] else { throw Failure("Unavailable state was not stable") }
        // Device returns: the next configuration change retries and reports.
        engine.rejectStart = false
        NotificationCenter.default.post(name:.AVAudioEngineConfigurationChange,object:engine)
        guard sound.state == .running, engine.isRunning, states == [.unavailable,.running] else {
            throw Failure("Retry did not restore audio: state \(sound.state), signals \(states)")
        }
        sound.update(p,options,1/60,time:Float(frames)/Float(rate))
        guard try engine.renderOffline(AVAudioFrameCount(block),to:target) == .success else {
            throw Failure("Recovered render failed")
        }
        sound.stop()
        guard sound.state == .stopped, !engine.isRunning else { throw Failure("Stop after recovery") }
        print("Device/sample-rate recovery: failed restart reported, retry restored audio")
    }

    // Simulate output devices running at different rates. The 511-frame
    // quantum also exercises non-aligned pulls through AVAudioMixerNode.
    private static func verifyConversion(_ rate: Double) throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate:rate, channels:2)!
        let block: AVAudioFrameCount = 511
        try engine.enableManualRenderingMode(.offline, format:format, maximumFrameCount:block)
        let sound = Sound(engine:engine)
        let target = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:block)!
        try sound.start()
        defer { sound.stop() }
        var p = PlayerState(), settings = GameOptions()
        p.position = Vec3(0.88,1.7,-0.48)
        settings.rain = 0
        settings.wind = 0
        let dt = Float(block)/Float(rate)
        for heading: Float in [0,.pi] {
            p.yaw = heading
            var result = Measurement()
            var attempts = 0, step = 0
            while step < Int(1.32/dt) {
                sound.update(p,settings,dt)
                let status = try engine.renderOffline(block,to:target)
                if status == .cannotDoInCurrentContext && attempts < 8 {
                    attempts += 1
                    continue
                }
                guard status == .success, target.frameLength == block else {
                    throw Failure("Mixer sample rate conversion failed")
                }
                if Float(step)*dt > 0.5 { try result.observe(target) }
                attempts = 0
                step += 1
            }
            print(String(format:"%g Hz mixer, heading %.2f  RMS %.1f  L-R %.1f", rate,heading,result.rms,result.balance))
            guard result.peak < 0.945, result.rms > -65, result.rms < -19,
                  heading == 0 ? result.balance > 2 : result.balance < -2 else {
                throw Failure("Sample rate conversion changed levels or direction")
            }
        }
    }
    private static func verify(_ rate: Int,_ resources: URL,cpu: Bool) throws {
        let block = rate/60
        let player = try Player(at:resources)
        func visit(_ place: Int) throws -> PlayerState {
            guard player.action("snap",place) else { throw Failure("Unable to visit location \(place)") }
            player.advance(0)
            guard player.state.place == place else { throw Failure("Incorrect location \(place)") }
            return player.state
        }
        let created = Date()
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2)!
        let sound = try OfflineMixer(format,block,cpu:cpu)
        let target = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(block))!
        try sound.start()
        try sound.start()
        defer { sound.stop() }
        let began = Date()
        print(rate,"Hz native sound setup (ms)",Int(began.timeIntervalSince(created)*1000))
        print("Scene         RMS      Peak     L-R   Treble  Stereo   MaxΔ")
        var rendered = 0
        var continuous = Measurement()
        @discardableResult func capture(
            _ name: String, _ first: PlayerState, _ settings: GameOptions,
            _ seconds: Float = 2.1, skip: Float = 0.65, clock: Player? = nil,
            _ animate: ((Int,inout PlayerState)->Void)? = nil
        ) throws -> Measurement {
            var result = Measurement()
            var p = first
            var attempts = 0
            var step = 0
            while step < Int(seconds*60) {
                p.events = 0
                animate?(step,&p)
                sound.update(p,clock?.mixed ?? settings,1/60,time:clock?.time ?? Float(rendered+block)/Float(rate))
                var status = try sound.render(block,target)
                while status == .cannotDoInCurrentContext && attempts<8 {
                    attempts += 1
                    status = try sound.render(block,target)
                }
                guard status == .success, target.frameLength == block else {
                    throw Failure("Manual render failed in "+name)
                }
                attempts = 0
                // Include transitions, warm-up and both sides of every
                // buffer boundary in the independent continuity check.
                try continuous.observe(target)
                if step >= Int(skip*60) { try result.observe(target) }
                rendered += block
                step += 1
            }
            guard result.peak < 0.945, result.count > 0 else { throw Failure("Headroom or empty PCM in "+name) }
            let table = String(format:"%7.1f %8.1f %7.1f %8.1f %7.2f %7.3f",result.rms,result.peakDB,
                               result.balance,result.treble,result.coherence,result.largestStep)
            print(name.padding(toLength:13,withPad:" ",startingAt:0)+table)
            return result
        }
        func require(_ condition: Bool,_ message: String) throws {
            if !condition { throw Failure(message) }
        }
        let home = try visit(0)
        var cliff = home
        cliff.position = Vec3(0.88,1.7,-0.48)
        cliff.yaw = 0
        var dry = GameOptions()
        dry.rain = 0
        dry.wind = 0
        let normal = GameOptions()
        var heavy = normal
        heavy.rain = 1.5
        heavy.wind = 1.5
        heavy.lightning = true
        heavy.volume = 1
        let terrace = try capture("terrace",home,normal)
        let shore = try capture("cliff",cliff,dry)
        cliff.yaw = .pi
        let behind = try capture("turned",cliff,dry)
        var pool = cliff
        pool.position = Vec3(1.51,0.69,4.38)
        pool.pace = 1.6
        let water = try capture("pool",pool,normal,2.1,skip:0.5) { i,p in
            if i % 21 == 0 { p.events = 2 | 64 }
        }
        var court = try visit(6)
        let closed = try capture("courtClosed",court,normal)
        court.entry.y = 1
        let open = try capture("courtOpen",court,normal)
        court.floor = 1
        court.position.y = 6.14
        let suite = try capture("master",court,normal)
        let garden = try visit(18)
        try require(garden.floor==0 && garden.air.y==0 && garden.air.z==0,"Open garden")
        let outside = try capture("orchids",garden,normal,3.6)
        let still = try capture("orchidsDry",garden,dry,3.6)
        let quiet = try capture("dryTerrace",home,dry)
        let steps = try capture("stone",home,dry,2.7,skip:0.39) { i,p in
            p.pace = 2.18
            if i%22==0 { p.events = 1 }
        }
        // Output-colour regression: the whole-mix one-pole (0.584 ≈ 7.2 kHz)
        // is intentional (see `outputSmoothing`). Removing it lifts the
        // stone-footstep treble from about -13.1 dB to -10.4 dB; assert both
        // the documented corner and the expected treble band at 48 kHz so a
        // silent removal or coefficient drift fails here.
        print(String(format:"Output one-pole: %.0f Hz (-3 dB), stone treble %.2f dB at %d Hz",
                      SoundSource.outputCornerHz,steps.treble,rate))
        try require((6_800.0...7_600.0).contains(SoundSource.outputCornerHz),"Output filter corner changed")
        if rate == 48_000 {
            try require(steps.treble > -15.5 && steps.treble < -11.5,"Output treble outside low-pass band")
        }
        court.floor = 0
        court.position.y = 2.66
        let slide = try capture("glassDoors",court,dry,2.28,skip:0.39) { i,p in
            if i==28 { p.events = 16 }
            if i==83 { p.events = 32 }
        }
        let gym = try visit(19)
        try require(gym.floor==1 && gym.air.y==1 && gym.air.z==1,"Gym enclosure")
        let enclosed = try capture("gym",gym,normal,3.2)
        var west = gym
        west.position = Vec3(16.22,6.14,22.78)
        west.yaw = 0
        let pane = try capture("gymWest",west,normal,3.2)
        west.yaw = .pi
        let reverse = try capture("gymWestTurn",west,normal,3.2)
        var south = gym
        south.position = Vec3(20.61,6.14,25.38)
        south.yaw = .pi/2
        let end = try capture("gymSouth",south,normal,3.2)
        south.yaw = -.pi/2
        let opposite = try capture("gymSouthTurn",south,normal,3.2)
        // Same gait just across the edge of the tiles, away from equipment.
        func walk(_ name: String,_ x: Float,_ z: Float) throws -> Measurement {
            var here = gym
            here.position = Vec3(x,6.14,z)
            here.pace = 2.16
            return try capture(name,here,dry,4.2,skip:0.69) { i,p in
                if i%23==0 { p.events = 1 }
            }
        }
        let tile = try walk("limestone",20.56,22.38)
        let mat = try walk("rubber",20.04,22.38)
        let border = try walk("windowStrip",20.04,24.91)
        let wind: GameOptions = {
            var wind = dry
            wind.wind = 1.5
            return wind
        }()
        var exposed = home
        exposed.yaw = 0
        let breeze = try capture("wind",exposed,wind,5.1)
        exposed.yaw = .pi
        let retreat = try capture("windTurn",exposed,wind,5.1)
        let thunder = try capture("storm",home,heavy,6.8,skip:1.51) { i,p in
            p.pace = 3.3
            if i==1 { p.events = 128 }
            if i>210 && i%17==0 { p.events = 1 }
        }
        var mute = normal
        mute.muted = true
        let muted = try capture("mute",home,mute,1,skip:0.55)
        sound.stop()
        sound.stop()
        try sound.start()
        let resumed = try capture("resume",home,normal,1.54,skip:0.51)
        // Follow the entire route including the moving seal, sheltered
        // strip, open terrace, pool entry, crossing and return to the steps.
        try require(player.action("tour"),"Unable to start the walking tour")
        var routeEvents = 0, indoor = false, outdoor = false, covered = false
        let crossing = try capture("walkOutside",home,normal,82.2,skip:0) { _,state in
            player.advance(1/60)
            state = player.state
            routeEvents |= state.events
            if state.air.y == 1 { indoor = true }
            if state.air.y == 0 && state.air.z > 0.5 { covered = true }
            if state.air.z == 0 { outdoor = true }
        }
        try require(indoor && covered && outdoor && routeEvents & 115 == 115
                    && crossing.peakDB > -30 && !player.state.touring,"Tour crossings")
        // Interrupt a loud scene while a delayed event is still queued.
        try capture("beforeStop",home,heavy,0.5,skip:0) { i,p in
            if i==0 { p.events=128 }
        }
        sound.stop()
        try sound.start()
        let clean = try capture("afterStop",gym,dry,3.3,skip:0)
        try require(clean.peakDB < -35,"Previous storm leaked across engine restart")
        try require(clean.rms > -80,"Missing quiet interior")

        // Isolate the opening independently of navigation and footfalls.
        // Equal locations and exposure allow a direct level comparison.
        var lounge = try visit(5)
        lounge.position = Vec3(6.2,5.4,19.65)
        lounge.yaw = 0
        lounge.entry.x = 0
        let sealed = try capture("deckClosed",lounge,normal,6)
        lounge.entry.x = 0.5
        let partial = try capture("deckHalf",lounge,normal,6)
        lounge.entry.x = 1
        let wide = try capture("deckOpen",lounge,normal,6)
        try require(partial.rms > sealed.rms+2 && wide.rms > partial.rms+1
                    && wide.treble > sealed.treble+3,"Lounge transmission")
        var porch = home
        porch.position = Vec3(6.2,5.4,17.66)
        porch.air.z = 0.8
        let sheltered = try capture("underEave",porch,normal,6)
        let fixed = try capture("still10s",home,normal,10)
        try require(sheltered.rms < fixed.rms-1 && sheltered.treble < fixed.treble-1,
                    "Roof isolation")
        let pan = try capture("turnStep",home,normal,8,skip:0) { i,state in
            state.yaw = home.yaw+Float(i)*(.pi/480)
            state.position.x = home.position.x+min(1,Float(i)/120)
        }
        try require(pan.rms > -50 && pan.largestStep < 0.12,"Turn and sidestep")

        // Walk back under the overhang into the lounge with live door,
        // footstep and enclosure values provided by Navigation.
        let start = try visit(0)
        player.input.pan = -start.yaw
        player.input.z = 1
        var entering = 0
        let arrival = try capture("returnInside",start,normal,6.8,skip:0) { _,state in
            player.advance(1/60)
            state = player.state
            entering |= state.events
        }
        try require(entering & 17 == 17 && player.state.air.y==1 && arrival.peakDB > -32,
                    "Return through sliding door")
        #if WALK_CHECK
        // Include Walk.swift and -D WALK_CHECK for the same continuous
        // first-person path used for visual inspection, with its own clock.
        let traveller = try Player(at:resources), walk = Walk()
        var signals = 0, underRoof = false, crossedDoor = false
        let measured = try capture("walk56s",traveller.state,traveller.settings,
                                   Walk.duration,skip:0,clock:traveller) { _,state in
            walk.advance(traveller,1/60)
            state = traveller.state
            signals |= state.events
            if state.air.y == 0 && state.air.z > 0.5 { underRoof = true }
            if state.entry.y > 0.95 && state.air.y > 0.9 { crossedDoor = true }
        }
        try require(walk.finished && underRoof && crossedDoor && signals & 49 == 49
                    && traveller.state.air.y == 1 && traveller.state.entry.y == 0
                    && measured.largestStep < 0.15 && measured.peakDB > -32,"Walk rehearsal")
        #endif
        print(String(format:"All frames peak %.2f dBFS, largest step %.4f",continuous.peakDB,continuous.largestStep))
        try require(continuous.peak<0.96 && continuous.largestStep<0.25,"Transition spike or clipping")
        print("Rendered",Double(rendered)/Double(rate),"seconds in",Date().timeIntervalSince(began),"seconds")
        try require(terrace.rms > -43 && terrace.rms < -19 && terrace.coherence<0.95,"Terrace")
        try require(shore.balance>3 && behind.balance < -3,"Turning by sea")
        try require(water.rms>terrace.rms+3 && steps.rms>quiet.rms+3 && steps.peakDB > -24,"Footsteps")
        try require(open.rms>closed.rms+2 && open.treble>suite.treble+2,"Court transmission")
        try require(outside.rms>still.rms+3 && outside.treble>closed.treble+3,"Garden rain")
        try require(slide.peakDB > -30,"Sliding doors")
        try require(enclosed.rms<terrace.rms-4 && enclosed.treble<terrace.treble-4,"Gym isolation")
        try require(pane.rms>enclosed.rms+1 && end.rms>enclosed.rms+1,"Gym pane distance")
        try require(pane.balance>1 && reverse.balance < -1,"West window direction")
        try require(end.balance>1 && opposite.balance < -1,"South window direction")
        try require(min(tile.peakDB,border.peakDB)>mat.peakDB+2 && min(tile.treble,border.treble)>mat.treble+5,"Gym surfaces")
        try require(breeze.balance>2 && retreat.balance < -2,"Wind direction")
        try require(thunder.peakDB>terrace.peakDB+6,"Thunder")
        try require(muted.rms < -105 && resumed.rms > -54,"Mute / resume")
        sound.stop()
    }
}

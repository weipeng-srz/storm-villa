import AVFoundation
import Foundation
import simd

// Default checks include the AVAudioSourceNode and manual sample-rate
// conversion. --cpu pulls the same native mixer without creating an engine.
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
            let resources = CommandLine.arguments.dropFirst().first(where: { $0 != "--cpu" }).map { URL(fileURLWithPath:$0) }
                ?? URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Resources")
            for rate in cpu ? [SoundSource.sampleRate] : [48_000,44_100,96_000] {
                try verify(rate,resources,cpu:cpu)
                if rate != 48_000 { try verifyConversion(Double(rate)) }
            }
            try verifyRouting(resources)
            print("Native stereo audio checks passed")
        }
        catch {
            print("Audio check failed:",error)
            exit(EXIT_FAILURE)
        }
    }
    // Fresh identical mixer seeds for each take isolate the faders from
    // changes in wave phase, foot placement and individual raindrops.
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
        glass.position = Vec3(16.25,6.14,22.5)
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

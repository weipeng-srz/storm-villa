import AVFoundation
import Dispatch
import simd
import os

// Engine-local stereo PCM. The mixer performs any necessary conversion to
// the actual output device. No input unit, audio session or volume changes.
private typealias Stereo = SIMD2<Float>
private let pcmRate: Float = 48_000
private let blockSize = 128
private let pi2 = Float.pi * 2
// Whole-mix one-pole low-pass applied before the DC blocker and limiter.
// a = 1 - exp(-2*pi*fc/48000) = 0.584 puts the -3 dB corner at about 7.2 kHz
// (-4.5 dB at 10 kHz, -6.4 dB at 15 kHz). Every impact band in ImpactBank
// stops at 6.4 kHz; this filter is the intentional output colour that takes
// the edge off the grain attacks and the soft-knee limiter without dulling
// the rain hiss. It is not a side effect: `SoundSource.outputCornerHz` and
// audio-check assert the corner, so changing it needs a listening pass.
private let outputSmoothing: Float = 0.584

@inline(__always) private func clampSound(_ x: Float, _ upper: Float = 1) -> Float {
    min(upper, max(0, x))
}
@inline(__always) private func proximity(_ distance: Float, _ radius: Float) -> Float {
    let q = distance / radius
    return 1 / (1 + q*q)
}
@inline(__always) private func coefficient(_ hz: Float) -> Float {
    1 - expf(-pi2 * hz / pcmRate)
}
@inline(__always) private func imageGain(_ volume: Float, _ pan: Float) -> Stereo {
    let p = min(1, max(-1, pan))
    return Stereo(sqrtf(0.5 - 0.5*p), sqrtf(0.5 + 0.5*p)) * volume
}

// No system RNG or allocations on the render thread. Keep a separate stream
// for each band of the soundscape, so changing rain never restarts the surf.
private struct RandomStream {
    var seed: UInt32
    @inline(__always) mutating func unit() -> Float {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        return Float(seed >> 8) * (1 / 16_777_216)
    }
    @inline(__always) mutating func bipolar() -> Float { 2*unit() - 1 }
    mutating func between(_ a: Float, _ b: Float) -> Float { a + unit()*(b-a) }
}

private enum Timbre: Int, CaseIterable {
    case stone, pool, leaf, runoff, window
    case heel, softSole, footWash, foam, slide, thunder
    case limestone, rubber, rivulet, eave, slideStop
    var takes: Int {
        switch self {
        case .thunder, .slide, .slideStop: return 2
        default: return 5
        }
    }
    var duration: Float {
        switch self {
        case .stone, .leaf, .pool, .runoff: return 0.075
        case .window: return 0.108
        case .heel, .softSole, .limestone, .rubber: return 0.338
        case .rivulet: return 0.273
        case .eave: return 0.317
        case .footWash: return 0.836
        case .foam: return 0.457
        case .slide: return 0.884
        case .slideStop: return 0.187
        case .thunder: return 6.72
        }
    }
}

// A compact library of individual impacts synthesized once on the control
// thread. Long ambient textures are generated continuously in the DSP below.
// Broadband pressure, panel bending and air-bubble chirps decay independently.
private final class ImpactBank {
    private var random = RandomStream(seed: 0x2631ccba)
    private var offsets = [Int]()
    private var current = 0
    private var stop = 0
    private(set) var pcm = [Float]()

    init() {
        var count = 0
        for sound in Timbre.allCases {
            offsets.append(count)
            count += sound.takes * (Int(sound.duration * pcmRate) + 1)
        }
        pcm = [Float](repeating: 0, count: count)
        for timbre in Timbre.allCases {
            // Stable synthesis seeds keep the established takes when the
            // sample library is edited or reordered.
            switch timbre {
            case .heel: random.seed = 0x3b92da8b
            case .slide: random.seed = 0xe115b57d
            case .thunder: random.seed = 0xefc80c07
            default: break
            }
            for _ in 0..<timbre.takes {
                stop = current + Int(timbre.duration * pcmRate)
                synthesize(timbre)
                // Keep a zero guard after the end for fractional-rate reads.
                let fade = min(240, (stop-current)/12)
                for i in 0..<fade { pcm[stop-1-i] *= Float(i)/Float(fade) }
                var peak: Float = 0.0001
                for j in current..<stop { peak = max(peak, abs(pcm[j])) }
                let scale = 0.88 / peak
                for j in current..<stop { pcm[j] *= scale }
                current = stop + 1
            }
        }
    }
    func region(_ sound: Timbre, take: Int) -> (Int, Int) {
        let n = Int(sound.duration * pcmRate)
        return (offsets[sound.rawValue] + take*(n+1), n)
    }
    private func noise(_ start: Float, _ volume: Float, _ low: Float, _ high: Float,
                       _ attack: Float, _ decay: Float) {
        let first = current + Int(start*pcmRate)
        let n = min(stop-first, Int((attack + 6*decay)*pcmRate))
        guard n > 0 else { return }
        let a = coefficient(high), b = coefficient(low)
        let fall = expf(-1/(decay*pcmRate))
        let rise = max(1, Int(attack*pcmRate))
        var body: Float = 0, bass: Float = 0, env: Float = 0
        for i in 0..<n {
            body += a*(random.bipolar()-body)
            bass += b*(body-bass)
            env = i < rise ? volume*Float(i)/Float(rise) : env*fall
            pcm[first+i] += env*(body-bass)
        }
    }
    private func mode(_ start: Float, _ volume: Float, _ hz: Float,
                      _ bend: Float, _ decay: Float) {
        let first = current + Int(start*pcmRate)
        let n = min(stop-first, Int(6*decay*pcmRate))
        guard n > 0 else { return }
        let fall = expf(-1/(decay*pcmRate))
        let step = hz*pi2/pcmRate
        var phase: Float = 0, env: Float = 1
        for i in 0..<n {
            phase += step*(1+bend*(1-env))
            pcm[first+i] += sinf(phase)*volume*env*min(1, Float(i)/21)
            env *= fall
        }
    }
    private func droplet(_ t: Float, _ gain: Float, _ h: Float) {
        let decay = random.between(0.0022, 0.0087)
        noise(t,gain,0.33*h,2.8*h,0.00038,decay)
        mode(t+0.0013,gain*random.between(0.12,0.45),h,random.between(0.09,0.33),decay)
    }
    private func synthesize(_ sound: Timbre) {
        switch sound {
        case .stone:
            noise(0,0.76,782,6410,0.00038,0.0052)
            noise(0.0007,0.98,241,1182,0.0005,0.012)
            for _ in 0..<3 {
                noise(random.between(0.01,0.038),0.17,1510,4150,0.0006,0.0027)
            }
            if random.unit() > 0.46 { mode(0.002,0.17,random.between(766,1741),0.218,0.005) }
        case .pool, .runoff:
            let tone = sound == .pool ? random.between(841,2132) : random.between(486,1178)
            droplet(0,1,tone)
            droplet(random.between(0.013,0.044),0.27,1.59*tone)
        case .leaf:
            noise(0,1,381,1940,0.0009,0.0064)
            noise(0.002,0.39,863,3027,0.002,0.011)
            mode(0,0.07,random.between(721,1431),-0.255,0.0047)
        case .window:
            let body: Float = 307, edge: Float = 756, top: Float = 1477, duration: Float = 0.0143
            let fall = duration*random.between(0.63,1.27)
            noise(0,0.93,edge*0.49,top*1.91,0.0003,0.0038)
            noise(0.0006,0.73,body*0.59,edge,0.0007,fall*0.73)
            mode(0,random.between(0.126,0.28),body*random.between(0.9,1.14),-0.055,fall)
            mode(0.0005,0.079,edge*random.between(0.76,1.18),-0.108,fall*0.54)
            mode(0.0012,0.046,top*random.between(0.81,1.46),-0.045,fall*0.34)
        case .rivulet:
            // Heavier beads run down a pane and shed a few smaller drops.
            let base = random.between(307,532)
            var t: Float = 0
            for j in 0..<3 {
                let gain = 1/(1+Float(j))
                noise(t,0.77*gain,156,1140,0.002,0.014)
                mode(t+0.002,0.16*gain,base*random.between(0.9,1.18),-0.12,0.013)
                t += random.between(0.034,0.087)
            }
        case .eave:
            // A short train from a low spot in the roof edge. Match the
            // staggered releases in hydroAtlas.eaveSites, not a steady tap.
            var t: Float = 0
            let pitch = random.between(514,913)
            for j in 0..<(3+Int(3*random.unit())) {
                let gain = random.between(0.68,1)/(1+0.31*Float(j))
                droplet(t,gain,pitch*random.between(0.84,1.34))
                noise(t,0.63*gain,122,794,0.0017,0.017)
                t += random.between(0.032,0.046)
            }
        case .limestone:
            let toe = random.between(0.083,0.127)
            // Short, dry contact on the exposed limestone border.
            noise(0,0.85,52,489,0.002,0.026)
            noise(0.001,0.32,467,2670,0.0017,0.011)
            mode(0.002,0.096,random.between(97,126),-0.23,0.034)
            mode(0.004,0.047,random.between(429,547),-0.064,0.018)
            noise(toe,0.55,89,647,0.004,0.024)
            noise(toe,0.124,405,1730,0.0018,0.012)
            noise(toe+0.016,0.067,811,2310,0.017,0.026)
        case .rubber:
            // A compressible tile takes the edge off both heel and toe.
            let toe = random.between(0.085,0.136)
            noise(0,0.87,39,192,0.011,0.028)
            mode(0.005,0.083,random.between(81,98),-0.28,0.023)
            noise(0.012,0.11,159,488,0.013,0.021)
            noise(toe,0.43,49,205,0.009,0.021)
            noise(toe+0.013,0.037,362,923,0.019,0.022)
            var cushion: Float = 0
            let damping = coefficient(886)
            for i in current..<stop {
                cushion += (pcm[i]-cushion)*damping
                pcm[i] = cushion
            }
        case .heel, .softSole, .footWash:
            let toe = random.between(0.076,0.137)
            noise(0,0.89,38,241,0.005,0.044)
            mode(0,0.108,random.between(78,111),-0.44,0.036)
            if sound == .footWash {
                noise(0.008,1.17,115,643,0.068,0.115)
                noise(0.042,0.41,541,2940,0.043,0.091)
                noise(0.12,0.135,846,4892,0.05,0.128)
                for _ in 0..<54 {
                    let t = random.unit()
                    droplet(0.026 + 0.49*t*t,0.15*(1-t)*random.unit(),random.between(342,1823))
                }
            } else {
                noise(0,0.37,262,1241,0.003,0.021)
                noise(toe,0.47,94,360,0.005,0.026)
                noise(toe+0.022,0.087,1154,2791,0.024,0.029)
                if sound == .heel {
                    noise(0.012,0.134,614,3951,0.025,0.038)
                    for _ in 0..<16 { droplet(random.unit()*0.127,0.056*random.unit(),random.between(1314,3243)) }
                } else {
                    mode(0.005,0.051,random.between(148,182),-0.14,0.028)
                }
            }
        case .foam:
            noise(0,0.82,207,1540,0.012,0.071)
            for _ in 0..<31 {
                let t = random.unit()
                droplet(t*t*0.329,random.unit()*0.174,random.between(479,1533))
            }
        case .slide:
            noise(0,0.68,132,598,0.009,0.051)
            noise(0.03,0.343,241,726,0.214,0.164)
            noise(0.066,0.082,762,2447,0.166,0.115)
        case .slideStop:
            noise(0,0.886,91,354,0.007,0.03)
            mode(0.009,0.127,163,-0.23,0.037)
        case .thunder:
            noise(0,1.471,43,182,0.058,0.428)
            noise(0.013,0.268,131,839,0.043,0.139)
            for k in 0..<13 {
                let t = Float(k)*0.33 + random.unit()*0.263
                noise(t,1.84*expf(-t*0.478),36,random.between(77,178),random.between(0.035,0.232),0.87)
            }
        }
    }
}

// Category faders act on playing samples, including a peal which was
// scheduled before a gain or heading change. They never reseed the weather.
private struct Levels {
    var ocean: Float = 0, rain: Float = 0, wind: Float = 0
    var room: Float = 0, step: Float = 0, thunder: Float = 0
    mutating func approach(_ b: Levels, _ f: Float) {
        ocean += (b.ocean-ocean)*f
        rain += (b.rain-rain)*f
        wind += (b.wind-wind)*f
        room += (b.room-room)*f
        step += (b.step-step)*f
        thunder += (b.thunder-thunder)*f
    }
}

// Every impact except airborne wind uses this routing. Wind and the
// continuous parts of ocean, rain and room tone are mixed by Bed.
private enum Stem { case rain, water, room, step, thunder, thunderEcho }

// All vectors here are values. The game thread computes propagation paths.
// The audio thread receives a single snapshot and interpolates independently
// of frame rate. Azimuth is relative to the player's actual viewing vector.
private struct SoundScene {
    var levels = Levels()
    var thunder = Stereo.zero, thunderEcho = Stereo.zero
    var medium = Vec3(0,1,0)     // exterior transmission, cutoff, room tail
    var weather = Vec4.zero       // rain, wind, stone, pool
    var drops = Vec4.zero         // leaves, eave runoff, window beads, roof beads
    var paneRun: Float = 0        // pane rivulets (flow-weighted like Droplets supply)
    var endRun: Float = 0         // gym south pane rivulets
    var listener = Stereo.zero    // window and leaf pan
    var windAxis = Stereo.zero    // windward and crosswind projections
    var foliageWest = Stereo.zero, foliageEast = Stereo.zero
    var eave: Float = 0, roomTone: Float = 0
    var breeze: Float = 1
    var frozen = false            // world clock paused: hold weather envelopes
    var endPane = Stereo.zero     // gym south glazing, pan
    var glassReturn = Stereo.zero // first wall reflection
    var throughWall: Float = 0
    var water = Vec4.zero         // pool, overhang, weir pan, weir amplitude
    var wave0 = Stereo.zero, wave1 = Stereo.zero, wave2 = Stereo.zero
    var bleed = Stereo.zero
    var contactTone: Float = 0.65
    var tailTone: Float = 0.171
    var volume: Float = 0

    mutating func approach(_ b: SoundScene, _ f: Float) {
        if volume == 0 { levels = b.levels }
        else { levels.approach(b.levels,min(1,f*2.6)) }
        thunder += (b.thunder-thunder)*f
        thunderEcho += (b.thunderEcho-thunderEcho)*f
        tailTone += (b.tailTone-tailTone)*f
        medium += (b.medium - medium)*f
        weather += (b.weather - weather)*f
        drops += (b.drops - drops)*f
        paneRun += (b.paneRun - paneRun)*f
        endRun += (b.endRun - endRun)*f
        listener += (b.listener - listener)*f
        windAxis += (b.windAxis - windAxis)*f
        foliageWest += (b.foliageWest-foliageWest)*f
        foliageEast += (b.foliageEast-foliageEast)*f
        eave += (b.eave-eave)*f
        roomTone += (b.roomTone-roomTone)*f
        breeze += (b.breeze-breeze)*f
        frozen = b.frozen
        endPane += (b.endPane - endPane)*f
        glassReturn += (b.glassReturn - glassReturn)*f
        throughWall += (b.throughWall - throughWall)*f
        water += (b.water - water)*f
        wave0 += (b.wave0 - wave0)*f
        wave1 += (b.wave1 - wave1)*f
        wave2 += (b.wave2 - wave2)*f
        bleed += (b.bleed - bleed)*f
        contactTone += (b.contactTone-contactTone)*f
        volume = b.volume
    }
}

private struct SoundCue {
    var scene = SoundScene()
    var step = Vec3.zero         // strength, pitch, depth
    var tread: Timbre = .heel
    var panel = Stereo.zero      // range, pan
    var endStop = Stereo.zero    // level, pan at the actual travel limit
    var strikeDistance: Float = 0
    var events = 0
}

private struct Listener {
    var seconds: Float = 0
    var previousEntry = Stereo.zero
    // Last world clock passed by the caller. The soundscape follows the
    // world's pause when the caller does not pass an explicit `frozen` flag:
    // a clock that did not advance while real time did is treated as paused.
    var previousTime: Float?
    // The cloud flash in Clouds.metal is centred on breakDirection. The
    // renderer has an angular source but no depth. Use a deterministic
    // offshore range per flash, fixed in the world while the sound travels.
    var strike = Vec3.zero
    mutating func parameters(_ p: PlayerState, _ settings: GameOptions, _ dt: Float,
                             time: Float? = nil, wetness: Float? = nil,
                             frozen: Bool? = nil) -> SoundCue {
        // The player pauses the storm by freezing the world clock (Player.frozen):
        // time, wetness, travel and lightning all stop while movement and framing
        // keep running. Listener gust phases and Bed's breakers/squalls must stop
        // together, so both read this one flag. An explicit `frozen` wins; without
        // it a clock that stopped advancing is treated as paused.
        let stopped: Bool
        if let frozen { stopped = frozen }
        else if let time, let prior = previousTime { stopped = time == prior && dt > 0 }
        else { stopped = false }
        if stopped {
            // Hold the world clock. Adopt the caller's clock only on the first
            // sample after a reset; a seek (time changed) is not a pause.
            if let time, previousTime == nil { seconds = time }
        } else {
            seconds = time ?? (seconds + max(0,dt))
        }
        previousTime = time
        var cue = SoundCue()
        let loc = Stereo(p.position.x,p.position.z)
        let side = Stereo(cosf(p.yaw),-sinf(p.yaw))
        let ahead = Stereo(side.y,-side.x)
        let u = loc.x, v = loc.y
        func direction(_ source: Stereo, _ width: Float) -> Float {
            let d = source - loc
            return dot(d,side) / sqrtf(dot(d,d)+width*width)
        }
        func waves(_ source: Stereo, _ volume: Float) -> Stereo {
            let d = source - loc
            let front = 1 + 0.175*min(0,dot(d,ahead)/max(1,length(d)))
            return imageGain(volume*front,direction(source,11)*0.79)
        }
        let rain = powf(clampSound(settings.rain,1.5),0.81)
        // Surface wetness comes from Player. Without it, use the steady-state
        // value (rain clamped to 0...1) so offline tools and older callers keep
        // their existing balance. Droplets.metal blends rain and wetness as
        // .78/.22 for flow and .62/.38 for still beads; both collapse to `rain`
        // at steady state, so this only changes the sound while surfaces are
        // wetter or drier than the current rain.
        let surface = clampSound(wetness ?? settings.rain)
        let flow = 0.78*rain + 0.22*surface
        let film = 0.62*rain + 0.38*surface
        let wind = clampSound(settings.wind,1.5)
        let alongWind = settings.direction
        let swell = clampSound(settings.swell,2)
        cue.scene.levels = Levels(ocean:clampSound(settings.oceanVolume,2),
                                  rain:clampSound(settings.rainVolume,2),
                                  wind:clampSound(settings.windVolume,2),
                                  room:clampSound(settings.roomVolume,2),
                                  step:clampSound(settings.stepVolume,2),
                                  thunder:settings.lightning ? clampSound(settings.thunderVolume,2) : 0)
        let inside = clampSound(p.air.y)
        let cover = max(clampSound(p.air.z),inside)
        let porch = max(0,cover-inside)
        let wing = u > 15.665 && v >= -11.352
        let court = v < -11.352
        let gym = p.place == 19
        // Match the walkable tile inset in Models/Gym.js, including the
        // uncovered strip between its long edge and the window seat.
        let onMat = gym && (15.829...20.291).contains(u) && (18.841...24.725).contains(v)
        let hall = !gym && ((court && u > 15.665) || (wing && u > 21.73))
        let meeting = Stereo(9.075,-11.352), deck = Stereo(6.2,18.6)
        let opening = abs(v-meeting.y)<abs(v-deck.y) ? meeting : deck
        let glass = wing ? Stereo(15.665,v) : Stereo(min(u,court ? 15.665 : 12),opening.y)
        // Only the panes that actually open have a direct path. The area
        // follows the sliding glass, with extra attenuation off the jamb.
        let aperture = opening == meeting ? p.entry.y : p.entry.x
        let gap = clampSound(aperture)*(opening == meeting ? 1.025 : 1.25)
        let path = proximity(distance(loc,opening),opening == meeting ? 4.2 : 4.9)
        let reveal = proximity(max(0,abs(u-opening.x)-gap),2.36)
        let door = p.floor == 0 && u<15.665 ? clampSound(aperture)*path*reveal : 0
        let closed = inside*(1-0.77*door)
        let bath = p.place==12, theatre = p.place==14
        let soft = p.place==8 || p.place==11 || p.place==13 || p.place==15
        let west = proximity(distance(loc,glass),gym ? 3.45 : 5.18) * (hall ? 0.13 : 1)
        let south = gym ? proximity(v-26.02,3.33) : 0
        let window = max(west,south)
        let decay: Float = gym ? 0.216 : hall ? 0.405 : bath ? 0.51 : theatre ? 0.123 : soft ? 0.185 : 0.279
        // A hall behind a partition loses more direct energy than a room
        // with an uninterrupted sightline to the glass. Foam and high wind
        // fall away before the pressure of the breakers.
        let partition: Float = hall ? 1 : theatre ? 0.81 : soft ? 0.23 : 0
        let cutoff = 10240 - 4490*porch - (9670 - window*737 + 170*partition)*closed
        let loss = 1 - 0.31*porch - (0.852 - 0.142*window + 0.061*partition)*closed
        cue.scene.medium = Vec3(loss,coefficient(max(451,cutoff)),decay*inside*(1-0.31*door)+0.118*porch)
        cue.scene.throughWall = 0.124*closed + 0.049*porch
        cue.scene.roomTone = inside*(0.0064+0.016*decay)*(1-0.32*door)
        // Reflections decay faster at high frequencies in fabric-lined
        // rooms. The brighter returns of the tiled bath survive longer.
        let damping: Float = bath ? 0.36 : theatre ? 0.067 : soft ? 0.099 : gym ? 0.143 : 0.219
        cue.scene.tailTone = 0.171 + (damping-0.171)*closed
        // A pane or a roof transmits drops through the laminate. Their
        // attack survives but much less of the high-frequency spray does.
        cue.scene.contactTone = coefficient(8360-(6430-547*window)*closed-1180*porch)
        let mouth = direction(opening,1.12)
        let bias = inside*door*mouth*0.402
        cue.scene.bleed = Stereo(max(0,bias),max(0,-bias))

        // Project onto the sloping bank and each end of the actual basin.
        // A long edge remains close even when its centre is far away.
        let lane = u+0.49*v
        let edge = clampSound(lane,8.25)
        let along = clampSound(v-0.49*(lane-edge)/(1+0.49*0.49),8.76)
        let wet = Stereo(clampSound(u+0.49*along,8.25)-0.49*along,along)
        let poolDistance = length(Vec3(u-wet.x,v-wet.y,max(0,p.position.y-1.7)))
        let pool = proximity(poolDistance,3.82)
        let poolSource = wet*0.69 + Stereo(2.05,4.32)*0.31
        let sea = proximity(max(0,u),15)
        let right = proximity(abs(13.8-u),4.17), left = proximity(abs(u+1.9),5.67)
        let energy = 0.24 + 0.76*sqrtf(swell)
        let oceanPath = 1 - closed*(0.20+0.28*partition+0.11*(1-window))
        let reach = (0.646 + 0.389*sea)*(0.851 + 0.16*wind)*energy*oceanPath
        let turf = (1-0.72*pool)*(1-0.71*cover-0.21*porch)
        cue.scene.weather = Vec4(rain*(1-0.54*porch),wind,rain*turf,rain*(0.042+1.087*pool))
        // Derive distance and pan from the same finite roof lips used by
        // hydroAtlas.eaveSites (097): the upper court eave runs at z = -9.564
        // for x >= 4.06 while the lower court eave stays at -10.026, the wing
        // eave runs at x = 14.93 up to the gym corner, and the gym south eave
        // sits at z = 26.165. Weight the bearings through the corners instead
        // of jumping walls.
        let deckLip = Stereo(min(11.92,max(0.46,u)),17.151)
        let courtLip = Stereo(min(14.70,max(0.27,u)),u < 4.06 ? -10.026 : -9.564)
        let wingLip = Stereo(14.93,min(25.95,max(-9.95,v)))
        let gymLip = Stereo(min(23.45,max(15.55,u)),26.165)
        let a = proximity(distance(loc,deckLip),1.62)
        let b = proximity(distance(loc,courtLip),1.62)
        let c = proximity(distance(loc,wingLip),1.62)
        let d = proximity(distance(loc,gymLip),1.62)
        let drip = max(a,b,c,d)
        let eaveWeight = a*a+b*b+c*c+d*d
        let eavePan = (a*a*direction(deckLip,0.72) + b*b*direction(courtLip,0.72)
                     + c*c*direction(wingLip,0.72) + d*d*direction(gymLip,0.72))/eaveWeight
        // Water falling just outside the roof is not filtered by the roof.
        // The direct path closes continuously as the glass slides shut.
        // Eaves keep dripping while the roof is wet, not only while rain falls.
        cue.scene.eave = flow*drip*drip*(0.21+0.79*porch+0.54*inside*door)*(1-closed)
        let weirZ = clampSound(v,8.76)
        let lip = (0.64+0.36*rain)*sea*clampSound(1-abs(v-4.38)/14.1)
        let windward = 0.706 + 0.318*wind
        // West-facing windows catch the prevailing rain. The south end
        // of the gym has its own short overhang and an independent clock.
        let glassPan = direction(glass,0.68)
        let endPan = direction(Stereo(u,26.02),0.68)
        // Integrate Droplets.metal's paneExposure over the visible glass.
        // Heights are measured down from the soffit, so bobbing the camera
        // cannot pump the rain intensity on a stationary pane.
        func paneLoad(_ overhang: Float, _ incidence: Float) -> Float {
            func smooth(_ t0: Float) -> Float {
                let t = clampSound(t0)
                return t*t*(3-2*t)
            }
            let fine = (0.132 + wind*(0.18+0.423*incidence))/overhang
            let direct = (0.325*incidence*wind)/overhang
            func exposure(_ gap: Float) -> Float {
                let mist = smooth((fine*gap-0.05)/1.12)
                let drops = smooth((direct*gap-0.32)/0.73)
                return 0.046 + mist*(0.25+0.41*incidence) + 0.47*drops
            }
            let wet = (exposure(0.37)+4*exposure(1.52)+exposure(2.67))/6
            return wet*(0.43+0.57*wind)
        }
        // West glazing in the wing, including the gym, sits at x = 15.665 while
        // the eave board spans 14.94...15.665 and the shaded roof line used by
        // Rain.metal/hydroAtlas is x = 14.88: 0.725...0.785 m of overhang. Keep
        // 0.785 so sound and glass exposure match the rain shadow; the gym
        // previously used 0.29 m, overstating its pane catchment by ~1.9x.
        let overhang: Float = wing ? 0.785 : !court ? 1.42 : p.floor > 0 ? 1.76 : 1.29
        let incidence = wing ? alongWind.x : court ? -alongWind.y : alongWind.y
        let catchment = paneLoad(overhang,max(0,incidence))
        // Rain that hits the glass initially runs as rivulets; after the rain
        // stops the film stays on the pane as beads and slow runs. Mirror
        // Droplets.metal's supply/film weights so the sound follows the same
        // wetness state as the visible drops.
        let paneBase = inside*west*catchment*(1-0.64*door)
        let endBase = inside*south*paneLoad(0.145,max(0,-alongWind.y))
        let panes = film*paneBase
        cue.scene.paneRun = flow*paneBase
        cue.scene.endPane = Stereo(film*endBase,endPan)
        cue.scene.endRun = flow*endBase
        cue.scene.glassReturn = imageGain(0.157*west*closed,glassPan*0.82)
            + imageGain(0.146*south*closed,endPan*0.82)
        let foliage = rain*windward*(0.336+0.487*left+0.523*right)
        let roof = film*(inside*(p.floor>0 || v>=18.6 || u<6.22 ? 0.68 : 0.288)+0.252*porch)
        cue.scene.drops = Vec4(foliage,flow*drip,panes,roof)
        let westTrees = Stereo(-1.9,v+0.88), eastTrees = Stereo(13.8,v-0.74)
        let westPan = direction(westTrees,2.2), eastPan = direction(eastTrees,2.2)
        let leafPan = (left*westPan+right*eastPan)/(left+right)
        // Shared.metal's weatherPhaseAxis rotates the travelling pressure
        // field with the wind. The two canopies respond at their own roots.
        let clock = seconds
        let phaseAxis = alongWind*0.8382573 - Stereo(-alongWind.y,alongWind.x)*0.03737373
        func gust(_ position: Stereo) -> Float {
            let phase = 1.13*clock - dot(position,phaseAxis)
            let swell = 0.49 + 0.31*sinf(0.61*phase) + 0.20*cosf(1.71*phase+2.1)
            return 0.14 + 0.73*swell + 0.136*sinf(3.05*phase)
        }
        cue.scene.breeze = 1 + 0.34*wind*(gust(loc)-0.5)
        let rustle = wind*(0.042-0.011*rain)
        let exposure = 0.21*alongWind.x
        cue.scene.foliageWest = imageGain(rustle*left*(1+exposure)*(0.57+0.93*gust(westTrees)),westPan*0.77)
        cue.scene.foliageEast = imageGain(rustle*right*(1-exposure)*(0.57+0.93*gust(eastTrees)),eastPan*0.77)
        cue.scene.listener = Stereo(glassPan,leafPan)
        // Listen towards the source, opposite the leaves' displacement.
        let windwardAxis = -alongWind
        cue.scene.windAxis = Stereo(dot(side,windwardAxis),dot(ahead,windwardAxis))
        cue.scene.water = Vec4(direction(poolSource,1.53),eavePan,
                               direction(Stereo(-0.49*weirZ,weirZ),2.1),lip)
        cue.scene.wave0 = waves(Stereo(-36,v),0.279*reach)
        cue.scene.wave1 = waves(Stereo(-31,-42),0.157*reach)
        cue.scene.wave2 = waves(Stereo(-34,42),0.167*reach)
        cue.scene.volume = settings.muted ? 0 : clampSound(settings.volume)
        cue.scene.frozen = stopped
        let stride = clampSound(max(0.76,p.pace)/3.76,1.16)
        let depth = clampSound(1.7-p.position.y)
        let shoe: Float = onMat ? 0.421 : gym ? 0.796 : bath ? 1 : theatre ? 0.553 : soft ? 0.698 : 0.843
        let foot = (0.275+0.181*stride)*(inside>0.5 ? shoe : 1)
        cue.step = Vec3(foot,0.921+0.119*stride,depth)
        cue.tread = gym ? (onMat ? .rubber : .limestone) : (inside>0.5 ? .softSole : .heel)
        cue.panel = Stereo(proximity(distance(loc,opening),4.1),mouth*0.71)
        // Opening and closing use different speeds, and either can reverse.
        // The running track and the cushioned end stop are separate sounds.
        let entry = Stereo(p.entry.x,p.entry.y)
        for i in 0..<2 where previousEntry[i] > 0 && previousEntry[i] < 1 {
            guard entry[i] == 0 || entry[i] == 1 else { continue }
            let jamb = i == 0 ? deck : meeting
            let amount = proximity(distance(loc,jamb),4.1)*(entry[i] == 0 ? 0.184 : 0.127)
            if amount > cue.endStop.x { cue.endStop = Stereo(amount,direction(jamb,1.12)*0.71) }
        }
        previousEntry = entry
        cue.events = p.events
        if !settings.lightning { cue.events &= ~128 }
        if cue.events & 128 != 0 {
            let range = 880 + 239*sinf(0.757*seconds) + 61*cosf(1.761*seconds)
            strike = Vec3(-0.8634021,0.0705215,-0.4995633)*range
            cue.strikeDistance = distance(strike,p.position)
        }
        let bearing = direction(Stereo(strike.x,strike.z),92)
        cue.scene.thunder = imageGain(1,0.537*bearing)
        cue.scene.thunderEcho = imageGain(1,-0.293*bearing)
        return cue
    }
}

private struct Breaker {
    var position: Float
    let period: Float
    var stretch: Float = 1
    var strength: Float = 1
    var swell: Float = 0, fizz: Float = 0
    var bass: Float = 0, crest: Float = 0, foam: Float = 0
    mutating func advance(_ dt: Float, _ random: inout RandomStream) {
        position += dt/(period*stretch)
        if position >= 1 {
            position -= 1
            stretch = random.between(0.904,1.144)
            strength = random.between(0.794,1.181)
        }
        // A bass buildup leads the curling crest. Foam breaks later and
        // the thin wash is still audible after the large swell has passed.
        let p = position
        func ease(_ x: Float) -> Float {
            let t = clampSound(x)
            return t*t*(3-2*t)
        }
        let front = ease(p*4.35)
        let white = ease((p-0.139)*4.93)
        swell = 0.079 + strength*front*(1-p)*(1-p)
        fizz = strength*white*(1-ease((p-0.213)*1.271))*0.785
    }
    @inline(__always) mutating func tick(_ white: Float) -> Float {
        bass += 0.0211*(white-bass)
        crest += 0.0783*(white-crest)
        foam += 0.298*(white-foam)
        return (1.71*bass+0.659*(crest-bass))*swell + 0.333*(foam-crest)*fizz
    }
}

private struct Bed {
    var random = RandomStream(seed: 0x93adfc73)
    // Nominal periods of the long wave bands from Shaders/Ocean.metal
    // (waveBands: omega 1.27696366, 1.55168819, 1.121564). The audio breakers
    // run their own phase from reset rather than locking to Ocean's f.eye.w;
    // pausing the world holds both clocks.
    var west = Breaker(position: 0.36,period: pi2/1.27696366)
    var north = Breaker(position: 0.76,period: pi2/1.55168819)
    var south = Breaker(position: 0.12,period: pi2/1.121564)
    var groupPhase: Float = 0, group: Float = 1
    var drift: Float = 0, driftTarget: Float = 0
    var squall: Float = 1, eddy: Float = 1, gust: Float = 1
    var squallTarget: Float = 1, eddyTarget: Float = 1
    var untilGust: Float = 1.61, untilEddy: Float = 0.39
    var low = Stereo.zero, air = Stereo.zero, film = Stereo.zero
    var gustSlow: Float = 0, gustFast: Float = 0
    var pressure = Stereo.zero
    var rainfall: Float = 0
    var airStream = RandomStream(seed: 0x80bfca97)
    var rustle = Stereo.zero, rustleLow = Stereo.zero, roomAir = Stereo.zero

    // `dt` is world time, not audio time: a paused world advances by zero so
    // breakers, squall/eddy timers and the rainfall/gust envelopes hold while
    // the bed's noise generators keep rendering a stationary texture.
    mutating func advance(_ dt: Float, _ scene: SoundScene) {
        west.advance(dt,&random)
        north.advance(dt,&random)
        south.advance(dt,&random)
        groupPhase += dt*(1.55168819-1.27696366)
        if groupPhase >= pi2 { groupPhase -= pi2 }
        group = (1 + 0.159*sinf(groupPhase))*scene.levels.ocean
        untilGust -= dt
        untilEddy -= dt
        if untilGust <= 0 {
            untilGust = random.between(2.25,5.73)
            squallTarget = random.between(0.756,1.265)
            driftTarget = random.between(-0.296,0.296)
        }
        if untilEddy <= 0 {
            untilEddy = random.between(0.45,1.28)
            eddyTarget = random.between(0.886,1.147)
        }
        drift += (driftTarget-drift)*dt*0.437
        squall += (squallTarget-squall)*dt*0.64
        eddy += (eddyTarget-eddy)*dt*2.91
        gust = squall*eddy*scene.breeze
        let pan = scene.windAxis.x + drift*scene.windAxis.y
        pressure = imageGain(0.231*scene.weather.y*gust*scene.levels.wind,pan*0.598)
        rainfall = 0.079*scene.weather.x*(0.44+0.56*gust)*scene.levels.rain
    }
    // Borrow the filter state once per block instead of once per sample.
    mutating func fill(_ scene: SoundScene, _ frames: Int, _ outside: inout [Stereo], _ local: inout [Stereo]) {
        let west = scene.foliageWest*scene.levels.wind
        let east = scene.foliageEast*scene.levels.wind
        let room = scene.roomTone*scene.levels.room
        for i in 0..<frames {
            // Separate bands of an independent diffuse source. Foliage
            // remains audible in dry wind, room air stays behind the glass.
            let field = Stereo(airStream.bipolar(),airStream.bipolar())
            rustle += 0.271*(field-rustle)
            rustleLow += 0.060*(rustle-rustleLow)
            roomAir += 0.034*(rustleLow-roomAir)
            let leaves = rustle-rustleLow
            outside[i] = tick(scene) + west*leaves.x + east*leaves.y
            local[i] = roomAir*room
        }
    }
    @inline(__always) private mutating func tick(_ scene: SoundScene) -> Stereo {
        let a = west.tick(random.bipolar())
        let b = north.tick(random.bipolar())
        let c = south.tick(random.bipolar())
        let surf = a*scene.wave0 + b*scene.wave1 + c*scene.wave2
        let wind = random.bipolar()
        gustSlow += 0.0285*(wind-gustSlow)
        gustFast += 0.081*(wind-gustFast)
        let field = Stereo(random.bipolar(),random.bipolar())
        // Correlated bands model the different propagation losses of the
        // dense, distant rain front and its finer mist at the terrace.
        air += 0.497*(field-air)
        film += 0.331*(air-film)
        low += 0.069*(film-low)
        return group*surf + pressure*(gustSlow+0.28*(gustFast-gustSlow))
            + (film-low+0.166*(air-film))*rainfall
    }
}

private struct Grain {
    var sample = 0
    var length: Float = 0
    var index: Float = 0
    var step: Float = 1
    var gain = Stereo.zero
    var stem: Stem = .rain
    var exterior = true
    var delay = 0

    // Advance the playback cursor in the original order. Computing the four
    // positions as index + n*step would round differently on long sounds.
    @inline(__always) mutating func mix(_ pcm: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Stereo>,
                                       _ frames: Int, _ s: SoundScene) {
        let source = pcm + sample
        var j = min(delay,frames)
        delay -= j
        if j == frames { return }
        let gain: Stereo
        switch stem {
        case .rain: gain = self.gain*s.levels.rain
        case .water: gain = self.gain*s.levels.ocean
        case .room: gain = self.gain*s.levels.room
        case .step: gain = self.gain*s.levels.step
        case .thunder: gain = s.thunder*(self.gain.x*s.levels.thunder)
        case .thunderEcho: gain = s.thunderEcho*(self.gain.x*s.levels.thunder)
        }
        while j <= frames-4 {
            let b = index+step, c = b+step, d = c+step
            // Steps are positive and every sample region has one trailing
            // zero. A valid fourth position guarantees all eight reads.
            if d >= length { break }
            let positions = SIMD4<Float>(index,b,c,d)
            let k = simd_int(positions)
            let first = SIMD4<Float>(source[Int(k.x)],source[Int(k.y)],
                                     source[Int(k.z)],source[Int(k.w)])
            let next = SIMD4<Float>(source[Int(k.x)+1],source[Int(k.y)+1],
                                    source[Int(k.z)+1],source[Int(k.w)+1])
            let x = first + (next-first)*(positions-simd_float(k))
            output[j] += x.x*gain
            output[j+1] += x.y*gain
            output[j+2] += x.z*gain
            output[j+3] += x.w*gain
            index = d+step
            j += 4
        }
        // A short tail at either the sound or the callback boundary.
        while j < frames && index < length {
            let k = Int(index)
            let a = source[k]
            let x = a + (source[k+1]-a)*(index-Float(k))
            output[j] += x*gain
            index += step
            j += 1
        }
    }
}

private struct Deposits {
    // Expected arrivals until the next impact, one independent Poisson
    // clock per material. The density remains correct over rate changes.
    var hazard = SIMD16<Float>(repeating: 0.34)
    var stream = RandomStream(seed: 0xff3521e7)
    var count = 0
    var grains = [Grain](repeating: Grain(),count: 192)
    var right = false

    mutating func play(_ bank: ImpactBank, _ source: Timbre, _ level: Float, _ pan: Float,
                       _ rate: Float = 1, _ outside: Bool = false, _ lag: Int = 0,
                       stem: Stem = .rain) {
        guard count < grains.count, level > 0.0001 else { return }
        let take = min(source.takes-1,Int(stream.unit()*Float(source.takes)))
        let region = bank.region(source,take:take)
        let gain = source == .thunder ? Stereo(repeating:level) : imageGain(level,pan)
        grains[count] = Grain(sample:region.0,length:Float(region.1),index:0,
                              step:max(0.39,rate),gain:gain,stem:stem,
                              exterior:outside,delay:lag)
        count += 1
    }
    mutating func scatter(_ bank: ImpactBank, _ index: Int, _ source: Timbre,
                          _ amount: Float, _ rate: Float, _ level: Float,
                          _ angle: Float, _ spread: Float, _ outside: Bool,
                          _ frames: Int, _ pitch: Float = 1, stem: Stem = .rain) {
        guard amount > 0.004 else { return }
        let density = sqrtf(amount)
        hazard[index] -= rate*density*Float(frames)/pcmRate
        while hazard[index] <= 0 {
            hazard[index] -= logf(max(0.0001,stream.unit()))
            guard count < grains.count-24 else { continue }
            let size = stream.unit()
            let gain = level*(0.17+0.83*size*size*size)*sqrtf(density)*density
            let pan = angle+spread*stream.bipolar()
            let speed = pitch*stream.between(0.813,1.353)*(1.071-0.169*size)
            let wait = Int(Float(frames)*stream.unit())
            play(bank,source,gain,pan,speed,outside,wait,stem:stem)
        }
    }
    mutating func drops(_ bank: ImpactBank,_ s: SoundScene,_ gust: Float,_ frames: Int) {
        let a = s.weather, d = s.drops, side = s.listener
        scatter(bank,0,.stone,a.z*gust,351,0.164,0,0.793,true,frames)
        scatter(bank,1,.pool,a.w*gust,253,0.18,s.water.x*0.73,0.51,true,frames)
        scatter(bank,2,.leaf,d.x*gust,193,0.23,side.y*0.68,0.463,true,frames)
        scatter(bank,3,.runoff,d.y,58,0.181,s.water.y*0.79,0.32,true,frames)
        scatter(bank,4,.runoff,s.water.w,101,0.114,s.water.z*0.64,0.41,true,frames,1.091,stem:.water)
        scatter(bank,5,.window,d.z*gust,127,0.082,side.x*0.754,0.3,false,frames)
        scatter(bank,6,.window,d.w*gust,142,0.076,0,0.76,false,frames,0.573)
        scatter(bank,7,.window,s.endPane.x*gust,135,0.079,s.endPane.y*0.76,0.33,false,frames,0.939)
        scatter(bank,8,.rivulet,s.paneRun,4.15,0.086,side.x*0.811,0.224,false,frames)
        scatter(bank,9,.rivulet,s.endRun,4.79,0.081,s.endPane.y*0.805,0.263,false,frames,1.08)
        scatter(bank,10,.eave,s.eave,6.24,0.148,s.water.y*0.846,0.204,false,frames)
    }
    mutating func trigger(_ bank: ImpactBank,_ cue: SoundCue) {
        if cue.endStop.x > 0 { play(bank,.slideStop,cue.endStop.x,cue.endStop.y,stem:.room) }
        let events = cue.events
        guard events != 0 else { return }
        if events & 3 != 0 {
            right.toggle()
            let wet = events & 2 != 0
            let material: Timbre = wet ? .footWash : cue.tread
            let pitch = stream.between(0.886,1.118)*cue.step.y*(wet ? 1-0.265*cue.step.z : 1)
            play(bank,material,cue.step.x*(wet ? 1.29 : 1),right ? 0.21 : -0.21,pitch,stem:.step)
        }
        if events & 64 != 0 {
            let pitch = stream.between(0.777,1.148)
            play(bank,.foam,0.346*cue.step.x,right ? 0.14 : -0.14,pitch,stem:.step)
        }
        if events & 48 != 0 {
            play(bank,.slide,0.26*cue.panel.x,cue.panel.y,events & 16 != 0 ? 1.041 : 0.964,stem:.room)
        }
        if events & 128 != 0 {
            // Propagate in sample time so a slow frame cannot advance the
            // roll. A longer return path leads to the darker cliff echo.
            let metres = cue.strikeDistance
            let delay = Int((pcmRate*(metres/343)).rounded())
            let extra = Int(pcmRate*((58+metres*0.043)/343))
            let energy = sqrtf(760/max(470,metres))
            let pitch = stream.between(0.95,1.057)*(1.123-0.00017*metres)
            play(bank,.thunder,0.696*energy,0,pitch,true,delay,stem:.thunder)
            play(bank,.thunder,0.267*energy,0,pitch*0.896,true,delay+extra,stem:.thunderEcho)
        }
    }
    mutating func mix(_ bank: ImpactBank, _ frames: Int, _ scene: SoundScene,
                      _ exterior: inout [Stereo], _ local: inout [Stereo]) {
        // Borrow both buses and the read-only bank for this block only.
        bank.pcm.withUnsafeBufferPointer { pcm in
            exterior.withUnsafeMutableBufferPointer { outside in
                local.withUnsafeMutableBufferPointer { inside in
                    assert(frames <= outside.count && frames <= inside.count)
                    var i = 0
                    while i < count {
                        var g = grains[i]
                        assert(g.sample >= 0 && g.sample+Int(g.length) < pcm.count)
                        let output = g.exterior ? outside : inside
                        g.mix(pcm.baseAddress!,output.baseAddress!,frames,scene)
                        if g.index >= g.length {
                            count -= 1
                            grains[i] = grains[count]
                        } else {
                            grains[i] = g
                            i += 1
                        }
                    }
                }
            }
        }
    }
}

private struct RoomResponse {
    private var delay = [Stereo](repeating: .zero,count: 4096)
    private var cursor = 0
    private var low = Stereo.zero, air = Stereo.zero, dc = Stereo.zero
    private var tail = Stereo.zero, contact = Stereo.zero, output = Stereo.zero
    private var transmitted = Stereo.zero
    private var master: Float = 0
    var silent: Bool { master == 0 }

    // Audio-thread safe reset: clears the delay line, filters and master ramp
    // in place, without allocating a replacement struct. Called only from the
    // render thread when the mailbox delivers a reset (see RainRender).
    mutating func reset() {
        for i in delay.indices { delay[i] = .zero }
        cursor = 0
        low = .zero; air = .zero; dc = .zero
        tail = .zero; contact = .zero; output = .zero
        transmitted = .zero
        master = 0
    }

    mutating func write(_ scene: SoundScene, _ frames: Int, _ outside: [Stereo], _ local: [Stereo],
                        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        for i in 0..<frames {
            let sample = apply(outside[i],local[i],scene)
            left[i] = sample.x
            right[i] = sample.y
        }
    }
    @inline(__always) private func tap(_ offset: Int) -> Stereo {
        delay[(cursor-offset) & 4095]
    }
    @inline(__always) private mutating func apply(_ outside: Stereo, _ local: Stereo, _ s: SoundScene) -> Stereo {
        // The bass that penetrates a shut door and the high-frequency hiss
        // through the open doorway follow different paths.
        let k = s.medium.y
        let input = Stereo(outside.x*(1-s.bleed.x) + outside.y*s.bleed.y*0.735,
                           outside.y*(1-s.bleed.y) + outside.x*s.bleed.x*0.735)
        air += (input-air)*k
        low += (air-low)*k
        transmitted += (input-transmitted)*0.018
        contact += (local-contact)*s.contactTone
        let direct = low*s.medium.x + contact + transmitted*s.throughWall

        // First reflection at the nearest pane, then the darker room tail.
        let wall = tap(976) + 0.428*tap(1529)
        let early = s.glassReturn*((wall.x+wall.y)*0.5)
        let room = tap(543)*0.382 - tap(842)*0.255 + tap(1280)*0.211
        let echo = 0.148*tap(2074) - 0.122*tap(2754)
        let reflection = tap(3358)
        tail += s.tailTone*(Stereo(reflection.y,reflection.x)-tail)
        delay[cursor] = direct + tail*(0.089 + 0.832*s.medium.z)
        cursor = (cursor+1) & 4095
        let extra = (room + Stereo(echo.y,echo.x)+0.162*tail)*s.medium.z
        let total = direct+extra+early
        // Whole-mix colour filter; see `outputSmoothing` for the intent and
        // the measured -3 dB corner. The DC blocker and master ramp follow it.
        output += (total-output)*outputSmoothing
        dc += (output-dc)*0.003992
        master += (s.volume-master)*0.001468
        if s.volume==0 && master<0.00001 { master = 0 }
        var sample = (output-dc)*master
        // Linked soft knee, preserving the stereo image on rare coincident
        // thunder, footfalls and sliding doors. No gain pumping in rain.
        let peak = max(abs(sample.x),abs(sample.y))
        if peak>0.658 {
            sample *= (0.658 + 0.285*tanhf((peak-0.658)/0.285))/peak
        }
        return sample
    }
}

private final class RainRender {
    // Control -> audio handoff. `reset` is the safe replacement for mutating
    // render state from the control thread after stop(): it is consumed and
    // applied by the audio thread at its next safe point.
    private struct Mailbox {
        var cue = SoundCue()
        var reset = false
    }
    // A contended frame is deferred rather than blocking the audio thread.
    // The event bits are latched until the next successful read. A pending
    // reset is preserved across submits until the audio thread consumes it.
    private let mailbox = OSAllocatedUnfairLock(initialState: Mailbox())
    private let bank = ImpactBank()
    private var bed = Bed()
    private var drops = Deposits()
    private var room = RoomResponse()
    private var outside = [Stereo](repeating:.zero,count:blockSize)
    private var local = [Stereo](repeating:.zero,count:blockSize)
    // The DSP always advances on the fixed `blockSize` internal tick. A pull
    // is served from this carry buffer, so the samples on the wire do not
    // depend on the callback's frame count.
    private var carryLeft = [Float](repeating:.zero,count:blockSize)
    private var carryRight = [Float](repeating:.zero,count:blockSize)
    private var carryRead = 0
    private var carryCount = 0
    private var current = SoundScene()
    private var target = SoundScene()

    // Called on the control thread after the engine has stopped. Never touches
    // render state directly: the reset travels through the mailbox and is
    // applied by the audio thread before its next sample, so a pull that is
    // still unwinding after engine.stop() cannot race the reset. Do not replay
    // a pending thunderclap or an old echo on refocus.
    func resetAfterStop() {
        mailbox.withLock { state in
            state.cue = SoundCue()
            state.reset = true
        }
    }

    func submit(_ cue: SoundCue) {
        mailbox.withLock { state in
            let pending = state.cue
            let remaining = pending.events, endStop = pending.endStop, distance = pending.strikeDistance
            var next = cue
            if cue.scene.volume > 0 {
                next.events |= remaining
                if remaining & 128 != 0 && cue.events & 128 == 0 { next.strikeDistance = distance }
                if next.endStop.x == 0 { next.endStop = endStop }
            } else {
                next.events = 0
                next.endStop = .zero
            }
            state.cue = next
            // state.reset stays set until render() consumes it.
        }
    }

    // Audio thread only. In-place reset (no allocations): drops, reverb tails
    // and the partial tick are discarded so a restart begins clean.
    private func resetState() {
        drops.count = 0
        current = SoundScene()
        target = SoundScene()
        room.reset()
        carryRead = 0
        carryCount = 0
    }

    // Render one fixed-size world tick. `current` interpolates towards the
    // latest cue once per tick, so block and frame boundaries never perturb
    // grain timing, the hazard clocks or the bed's breaker phases. World time
    // only advances when the world is not paused; the noise generators keep
    // running so a frozen storm holds a steady texture instead of cutting out.
    private func renderTick() {
        let n = blockSize
        let duration = Float(n)/pcmRate
        current.approach(target,duration*12.74)
        bed.advance(current.frozen ? 0 : duration,current)
        bed.fill(current,n,&outside,&local)
        // Fade ongoing impacts with the master before clearing the
        // voices. Dropping a waveform mid-cycle creates a mute click.
        if target.volume > 0 || !room.silent {
            // Freezing the storm stops new impacts (rain, drips, eave runnels)
            // but lets grains already in flight ring out; steps, doors and
            // queued thunder still trigger from the cue.
            if !current.frozen { drops.drops(bank,current,bed.gust,n) }
            drops.mix(bank,n,current,&outside,&local)
        } else {
            drops.count = 0
        }
        carryLeft.withUnsafeMutableBufferPointer { l in
            carryRight.withUnsafeMutableBufferPointer { r in
                room.write(current,n,outside,local,l.baseAddress!,r.baseAddress!)
            }
        }
        carryRead = 0
        carryCount = n
    }

    func render(_ frames: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        // Poll once per external pull. Cues take effect at the pull boundary;
        // audio-check and sound-bench keep the 60 Hz world tick on fixed sample
        // positions, so cue timing is an input rather than a framing artefact.
        // The fixed internal tick below removes the callback-size dependence
        // from the rain-drop RNG, hazard clocks and bed simulation.
        let message = mailbox.withLockIfAvailable { state -> Mailbox in
            let copy = state
            state.cue.events = 0
            state.cue.endStop = .zero
            state.reset = false
            return copy
        }
        if let message {
            if message.reset { resetState() }
            target = message.cue.scene
            if target.volume > 0 { drops.trigger(bank,message.cue) }
        }
        var written = 0
        while written < frames {
            if carryRead >= carryCount { renderTick() }
            let n = min(frames-written,carryCount-carryRead)
            carryLeft.withUnsafeBufferPointer { src in
                for i in 0..<n { left[written+i] = src[carryRead+i] }
            }
            carryRight.withUnsafeBufferPointer { src in
                for i in 0..<n { right[written+i] = src[carryRead+i] }
            }
            carryRead += n
            written += n
        }
    }
}

// Both the source node and the CPU-only WAV writer pull this same mixer.
// The control thread alone owns the listener. Pulls only touch RainRender.
final class SoundSource {
    static let sampleRate = Int(pcmRate)
    // -3 dB corner of the whole-mix one-pole (see `outputSmoothing`).
    // Documented for the listening contract and asserted by audio-check so
    // the global output colour cannot change silently.
    static let outputCornerHz: Double = {
        let a = Double(outputSmoothing), b = 1 - a
        return acos(1 - a*a/(2*b))*Double(pcmRate)/(2*Double.pi)
    }()
    private let renderer = RainRender()
    private var listener = Listener()

    // `time` is the world clock (Player.time); `wetness` is surface wetness
    // (Player.wetness); `frozen` is the world pause (Player.frozen). `wetness`
    // falls back to min(1, rain); `frozen` falls back to a clock that stopped
    // advancing. All three default to nil so offline callers keep compiling.
    func update(_ player: PlayerState, _ settings: GameOptions, _ dt: Float,
                time: Float? = nil, wetness: Float? = nil, frozen: Bool? = nil) {
        renderer.submit(listener.parameters(player,settings,dt,time:time,wetness:wetness,frozen:frozen))
    }
    func render(_ frames: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        renderer.render(frames,left,right)
    }
    func resetAfterStop() {
        renderer.resetAfterStop()
        listener = Listener()
    }
}

final class Sound {
    enum State: Equatable { case stopped, running, unavailable }
    private let engine: AVAudioEngine
    private let source: SoundSource
    private var observer: NSObjectProtocol?
    private var retryTimer: DispatchSourceTimer?
    // Intent: the caller has started audio (including while a restart is being
    // retried). stop() clears it; a configuration change only recovers while
    // it is set, so unfocused windows do not restart audio behind the user's back.
    private var active = false
    private var recovering = false
    /// Last engine state known on the main thread. `.unavailable` means the
    /// output device or sample rate changed and audio could not restart.
    private(set) var state: State = .stopped
    /// Called on the main thread when the audio system, rather than an explicit
    /// start()/stop(), changes the engine's state: `.unavailable` after a failed
    /// device/sample-rate recovery, `.running` once a later retry succeeds.
    /// Game mirrors `state == .running` into `audioRunning` and can surface the
    /// failure ("音频设备不可用") without polling.
    var onStateChange: ((State) -> Void)?
    var isRunning: Bool { state == .running && engine.isRunning }

    convenience init() { self.init(engine: AVAudioEngine()) }
    // Injection is only for offline checks. Both modes use exactly the
    // same source, graph, sample format and spatial controls.
    init(engine: AVAudioEngine) {
        self.engine = engine
        let source = SoundSource()
        self.source = source
        let stereo = AVAudioFormat(standardFormatWithSampleRate:Double(pcmRate),channels:2)!
        let node = AVAudioSourceNode(format:stereo) { silent, _, count, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count == 2, let l = buffers[0].mData, let r = buffers[1].mData else {
                silent.pointee = true
                return kAudio_ParamError
            }
            source.render(Int(count),l.assumingMemoryBound(to:Float.self),r.assumingMemoryBound(to:Float.self))
            silent.pointee = false
            return noErr
        }
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:stereo)
        // The output device or sample rate changed: AVAudioEngine stopped
        // itself and posts this on an internal queue. Never touch the engine
        // on that thread; marshal to the main thread where start()/stop() live.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in self?.configurationChanged() }
    }
    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        stop()
    }
    // Main-thread control. `onStateChange` reports only changes the caller
    // cannot see from start()/stop() themselves (device recovery/retry).
    func start() throws {
        if engine.isRunning {
            active = true
            cancelRetry()
            setState(.running, notify: false)
            return
        }
        engine.prepare()
        do { try engine.start() }
        catch {
            // Keep the intent alive: a later device change or the retry timer
            // can bring audio back without the caller polling.
            active = true
            setState(.unavailable, notify: false)
            scheduleRetry()
            throw error
        }
        active = true
        cancelRetry()
        setState(.running, notify: false)
    }
    func stop() {
        active = false
        cancelRetry()
        if engine.isRunning { engine.stop() }
        source.resetAfterStop()
        setState(.stopped, notify: false)
    }
    func update(_ player: PlayerState, _ settings: GameOptions, _ dt: Float,
                time: Float? = nil, wetness: Float? = nil, frozen: Bool? = nil) {
        // Some devices stop the engine without posting a notification. If we
        // believe audio is running and a pull-time check says otherwise,
        // recover through the same safe path.
        if active && !recovering && state == .running && !engine.isRunning { recover() }
        source.update(player,settings,dt,time:time,wetness:wetness,frozen:frozen)
    }
    // AVAudioEngine posts the notification on an internal queue; only the main
    // thread may call into the engine.
    private func configurationChanged() {
        if Thread.isMainThread { recover() }
        else { DispatchQueue.main.async { [weak self] in self?.recover() } }
    }
    // Safe stop -> reset -> start. The renderer reset travels through the
    // mailbox, so no audio-thread state is mutated while a pull is in flight.
    // The mixer's output connection is left to track the new device format
    // (AVAudioEngine updates mainMixerNode -> outputNode on restart); our
    // source node keeps its 48 kHz format and the mixer converts.
    private func recover() {
        guard active, !recovering else { return }
        recovering = true
        defer { recovering = false }
        if engine.isRunning { engine.stop() }
        source.resetAfterStop()
        engine.prepare()
        do {
            try engine.start()
            cancelRetry()
            setState(.running, notify: true)
        } catch {
            setState(.unavailable, notify: true)
            scheduleRetry()
        }
    }
    private func setState(_ next: State, notify: Bool) {
        guard state != next else { return }
        state = next
        if notify { onStateChange?(next) }
    }
    private func scheduleRetry() {
        guard retryTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.recover() }
        timer.resume()
        retryTimer = timer
    }
    private func cancelRetry() {
        retryTimer?.cancel()
        retryTimer = nil
    }
}

// Run from storm-villa. No views, Metal devices, or render commands are created.
// mkdir -p .mac-build/perf-nav/cache
// swiftc -target arm64-apple-macos14.0 -module-cache-path .mac-build/perf-nav/cache -swift-version 5 -O -whole-module-optimization mac/Sources/{World,Forest,ForestPanels,Player,Navigation}.swift mac/Tools/navigation-bench.swift -o .mac-build/perf-nav/bench
// .mac-build/perf-nav/bench mac/Resources 60
import Foundation
import Darwin

@main enum NavigationBench {
    private enum Run: String, CaseIterable {
        case terrace, garden, stairs, gym, tour, court

        var start: Int {
            switch self {
            case .terrace: return 0
            case .garden: return 18
            case .stairs: return 17
            case .gym: return 19
            case .tour: return 5
            case .court: return 3
            }
        }

        func input(_ n: Int, _ hz: Int) -> Inputs {
            let tick = n * 60 / hz
            switch self {
            case .terrace, .tour: return Inputs()
            case .garden: return Inputs(pan: (tick % 300 < 150 ? 0.54 : -0.54) / Float(hz))
            case .stairs: return Inputs(z: tick % 600 < 300 ? -1 : 1)
            case .court: return Inputs(z: tick % 240 < 120 ? -1 : 1)
            case .gym:
                let sign: Float = tick % 96 < 48 ? 1 : -1
                return Inputs(x: 0.6 * sign, z: -sign)
            }
        }
    }

    private enum Stage: String, CaseIterable {
        case navigation, player, playerAndFrame
    }

    // Keep the matrix inverse and previous-camera dependency live under WMO.
    @inline(never) private static func frame(_ player: Player, _ n: Int, _ previous: Mat4,
                                            _ dt: Float) -> FrameData {
        player.frame(width: 3840, height: 2160, count: n, previous: previous,
                     history: n > 0, dt: dt, lightCount: 100)
    }

    private static func sample(_ root: URL, _ run: Run, _ stage: Stage,
                               _ inputs: [Inputs], _ hz: Int) throws -> (Double, UInt32) {
        let dt = 1 / Float(hz)
        let nav = try Navigation(at: root), game = try Player(at: root)
        nav.action("snap", run.start)
        game.action("snap", run.start)
        if run == .tour { nav.action("tour"); game.action("tour") }
        var previous = I4, sum: UInt32 = 0
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for n in inputs.indices {
            let state: PlayerState
            if stage == .navigation {
                state = nav.advance(dt, inputs[n])
            } else {
                game.input = inputs[n]
                game.advance(dt)
                state = game.state
                if stage == .playerAndFrame {
                    let data = frame(game, n, previous, dt)
                    previous = data.viewProj
                    sum &+= data.invViewProj.columns.2.z.bitPattern &+ data.climate.z.bitPattern
                }
            }
            sum &+= state.position.y.bitPattern &+ state.position.z.bitPattern &+ state.yaw.bitPattern
            sum &+= UInt32(state.events) &+ state.position.x.bitPattern
        }
        let end = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        guard end > start else { throw Failure("Thread CPU clock unavailable") }
        return (Double(end - start) / Double(inputs.count), sum)
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "mac/Resources")
        let hz = Int(CommandLine.arguments.dropFirst(2).first ?? "60") ?? 0
        guard (11...240).contains(hz) else { throw Failure("Expected 11 to 240 Hz") }
        print("Median thread CPU ns/frame, \(hz) Hz × 82 s × 15 trials. Player includes navigation.")
        print("scenario\tstage\tns/frame\tchecksum")
        for run in Run.allCases {
            let inputs = (0..<(hz * 82)).map { run.input($0, hz) }
            for stage in Stage.allCases {
                let (_, expected) = try sample(root, run, stage, inputs, hz)
                var times = [Double]()
                for _ in 0..<15 {
                    let (ns, sum) = try sample(root, run, stage, inputs, hz)
                    guard sum == expected else { throw Failure("Non-reproducible \(run) \(stage)") }
                    times.append(ns)
                }
                let median = times.sorted()[times.count / 2]
                print(run.rawValue, stage.rawValue, String(format: "%.1f", median),
                      String(expected, radix: 16), separator: "\t")
            }
        }
    }
}

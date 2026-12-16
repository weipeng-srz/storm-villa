// From storm-villa (check.sh compiles this with the navigation actors):
//   swiftc -target arm64-apple-macos14.0 -swift-version 5 -O \
//     mac/Sources/{World,AssetCatalog,AssetValidation,Forest,ForestPanels,ForestStill,Rest,Navigation,Player}.swift \
//     mac/Tools/player-check.swift -o .mac-build/player-check
//   .mac-build/player-check "mac/Build/岬雨.app/Contents/Resources"
// The resource directory only needs route.json. Missing arguments/resources and
// unknown options produce a readable error and a normal non-zero exit instead
// of a Swift top-level fatal trap (exit 133); nothing is written to
// ~/Library/Preferences.
import Foundation
import simd

@main enum PlayerCheck {
    private struct UsageError: Error, CustomStringConvertible { let description: String }
    private static let defaultResources = "mac/Build/岬雨.app/Contents/Resources"
    private static let expectedPlaces = 20
    private static let usage = """
    usage: player-check [<resources>]
      <resources>  a built app's Contents/Resources directory containing route.json
                   (check.sh passes CAPE_RESOURCES); defaults to $CAPE_RESOURCES, then
                   \(defaultResources)
      -h, --help   show this help
    """

    private static func parseArguments(_ arguments: [String]) throws -> URL? {
        var path: String?
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help":
                print(usage)
                return nil
            default:
                if argument.hasPrefix("-") {
                    throw UsageError(description: "Unknown option \(argument)")
                }
                guard path == nil else { throw UsageError(description: "Unexpected extra argument \(argument)") }
                path = argument
            }
            index += 1
        }
        let environment = ProcessInfo.processInfo.environment["CAPE_RESOURCES"].flatMap { $0.isEmpty ? nil : $0 }
        let root = URL(fileURLWithPath: path ?? environment ?? defaultResources)
        let route = root.appendingPathComponent("route.json")
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: route.path, isDirectory: &directory), !directory.boolValue else {
            throw Failure("Missing route.json under \(root.path). Pass the built app's Contents/Resources directory (check.sh sets CAPE_RESOURCES) after running mac/build.sh.")
        }
        return root
    }

    private static func main() {
        do {
            guard let root = try parseArguments(CommandLine.arguments) else { return }
            try run(root)
        } catch let error as UsageError {
            FileHandle.standardError.write(Data("player-check: \(error.description)\n\(usage)\n".utf8))
            exit(2)
        } catch {
            FileHandle.standardError.write(Data("Player check failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run(_ root: URL) throws {
        print("Resources:", root.path)
        let game = try Player(at: root)
        guard MemoryLayout<FrameData>.stride == 384 && MemoryLayout<Rig>.stride == 80 else {
            throw Failure("MSL packing mismatch: FrameData \(MemoryLayout<FrameData>.stride), Rig \(MemoryLayout<Rig>.stride)")
        }
        var locations = Set<Int>()
        for index in 0..<expectedPlaces {
            game.action("snap", index)
            game.advance(0)
            let snap = game.state
            guard snap.place == index && snap.position.y > 0 else { throw Failure("Invalid viewpoint " + String(index)) }
            let transform = snap.matrix(1920, 1080, .zero)
            let pos = Vec4(snap.position + snap.forward * 0.72, 1)
            guard length(transform.inverse * (transform * pos) - pos) < 0.003 else { throw Failure("projection") }
            locations.insert(index)
        }
        guard locations == Set(0..<expectedPlaces) else {
            throw Failure("Missing viewpoints: \(Set(0..<expectedPlaces).subtracting(locations))")
        }
        game.action("snap", 6)
        game.advance(0)
        game.settings.renderScale = 0.75
        game.settings.rain = 0
        let saturated = game.wetness
        for _ in 0..<60 { game.advance(1 / 60) }
        guard game.wetness < saturated && game.wetness > 0.85 && game.state.air.y > 0.8 else { throw Failure("Retained film") }
        let live = game.state
        let now = game.time
        let landscape = try game.still(at: root, wallpaper: false)
        let portrait = try game.still(at: root, wallpaper: true)
        guard landscape.time == now && portrait.time == now && landscape.travel == game.travel &&
            portrait.travel == game.travel && landscape.camera.position == live.position &&
            landscape.camera.forward == live.forward && landscape.camera.place == live.place &&
            portrait.camera.fixedCover && portrait.camera.place == 0 && landscape.settings.quality == 3 &&
            landscape.wetness == game.wetness && portrait.wetness == game.wetness &&
            landscape.settings.renderScale == 1 && portrait.settings.renderScale == 1 &&
            portrait.settings.quality == 3 && game.state.place == 6 && game.settings.quality == 2 &&
            game.settings.renderScale == 0.75
        else { throw Failure("Capture changed the running game") }
        let A = portrait.frame(width: 2160, height: 3840, count: 1, previous: I4, history: false, dt: 0, lightCount: 0, tripod: true)
        let B = portrait.frame(width: 2160, height: 3840, count: 2, previous: A.viewProj, history: true, dt: 0, lightCount: 0, tripod: true)
        guard A.eye == B.eye && A.eye.w == now && A.viewProj.columns.2 != B.viewProj.columns.2 &&
              A.optics.w == 1 && B.optics.w == 1 else { throw Failure("Photo samples") }
        let C = game.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 1 / 60, lightCount: 0)
        let D = game.frame(width: 1920, height: 1080, count: 1, previous: C.viewProj, history: true, dt: 1 / 60, lightCount: 0)
        guard C.viewProj == D.viewProj && C.optics.w == 0 && D.optics.w == 0 && C.lens.x > 1 &&
              C.weather.z == game.wetness && C.weather.z > 0 && C.climate.x < 0.011 && C.climate.x > 0 else {
            throw Failure("Live lens or moisture")
        }
        game.settings.rain = 1
        for _ in 0..<360 { game.advance(1 / 60) }
        guard game.wetness > 0.999 else { throw Failure("Rewetting") }
        game.action("snap", 0)
        game.advance(0)
        game.action("tour")
        var route = Set<Int>()
        for _ in 0..<2465 {
            game.advance(1 / 30)
            route.insert(game.state.place)
        }
        guard route == Set(0...5) && !game.state.touring else { throw Failure("Tour incomplete " + String(describing: route)) }
        // 100: one lightning event feeds picture and thunder. The range/energy
        // must match Sound.Listener's strike formula; the frame exposes the
        // event range only while the flash is active, and photo/tripod frames
        // keep optics.y == 0 so stills stay bit-identical.
        game.settings.lightning = true
        game.settings.lightningRate = 1
        game.action("snap", 0)
        game.advance(0)
        var flashSeen = false
        for _ in 0..<1500 {
            game.advance(1 / 60)
            if game.state.events & 128 != 0 { flashSeen = true; break }
        }
        guard flashSeen else { throw Failure("No lightning event") }
        let eventRange = game.flashRange, eventEnergy = game.flashEnergy
        let soundRange = 880 + 239 * sin(0.757 * game.time) + 61 * cos(1.761 * game.time)
        let soundEnergy = sqrt(760 / max(470, eventRange))
        guard abs(eventRange - soundRange) < 0.5 && abs(eventEnergy - soundEnergy) < 0.0001 &&
              eventRange > 470 && eventRange < 1180 else { throw Failure("100 event range/energy") }
        let flashAir = eventEnergy * (0.33 + 0.127 * exp(-0.26 * 15))
        guard abs(game.state.air.x - flashAir) < 0.002 else { throw Failure("100 flash energy scaling") }
        let liveFlash = game.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 0, lightCount: 0)
        let photoFlash = game.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 0, lightCount: 0, tripod: true)
        guard liveFlash.optics.y == eventRange && photoFlash.optics.y == 0 else { throw Failure("100 flash range in frame") }
        for _ in 0..<180 { game.advance(1 / 60) }
        let liveQuiet = game.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 0, lightCount: 0)
        guard game.state.air.x < 0.0002 && liveQuiet.optics.y == 0 else { throw Failure("100 flash off after decay") }
        print("100 flash range/energy/picture link verified")
        print(locations.count, "positions (0..<\(expectedPlaces)), wet film, exposure, both photo lenses, fixed live samples and the 82s route verified")
    }
}

import Foundation
import Darwin
import ImageIO
import Metal
import MetalFX
import UniformTypeIdentifiers
import simd

private struct Revision:Decodable { let id:String }
let buildID:String = {
    guard let url=Bundle.main.url(forResource:"build",withExtension:"json"),
          let data=try? Data(contentsOf:url),
          let build=try? JSONDecoder().decode(Revision.self,from:data) else{return "development"}
    return build.id
}()

func requireBuild()throws {
    if let requested=ProcessInfo.processInfo.environment["EXPECTED_BUILD"],requested != buildID {
        throw Failure("Requested build "+requested+", running "+buildID)
    }
}

// Storage failures must stay classifiable by FailureCopy on a localized
// system: the Chinese localizedDescription has no English keywords, so append
// the canonical permission/read-only/no-space words after it.
private func captureStorageDetail(_ error: Error) -> String {
    let ns = error as NSError
    var hints: [String] = []
    if ns.domain == NSCocoaErrorDomain {
        switch ns.code {
        case NSFileWriteNoPermissionError: hints.append("permission denied")
        case NSFileWriteVolumeReadOnlyError: hints.append("read-only volume")
        case NSFileWriteOutOfSpaceError: hints.append("no space left on device / disk full")
        default: break
        }
    } else if ns.domain == NSPOSIXErrorDomain {
        switch Int32(ns.code) {
        case EACCES, EPERM: hints.append("permission denied")
        case EROFS: hints.append("read-only file system")
        case ENOSPC: hints.append("no space left on device / disk full")
        default: break
        }
    }
    if hints.isEmpty { hints.append("couldn't be saved (permission / read-only / no space / disk full)") }
    return "\(ns.localizedDescription) [\(hints.joined(separator: "; "))]"
}

// Write a CPU-readable BGRA8 texture as PNG or JPEG. The pixel buffer is a
// checked raw allocation (an 8K frame is ~133 MB, too large for a trapping
// Swift array), ImageIO encodes without AppKit so Game.takePhoto may call this
// on its background queue, and the image is published atomically from a
// temporary file in the same directory. Error prefixes let the photo error
// page distinguish memory ("内存不足："), encoding ("编码失败：") and storage
// ("写入失败：", whose detail keeps the localized permission/no-space words).
func saveFrame(_ texture:MTLTexture, to url:URL)throws{
    let w=texture.width,h=texture.height
    guard w>0,h>0,w<=16384,h<=16384,w*h<=67_000_000 else{
        throw Failure("编码失败：不支持的截图尺寸 \(w)x\(h)")
    }
    guard texture.storageMode == .shared || texture.storageMode == .managed else{
        throw Failure("编码失败：截图纹理不可由 CPU 读取（storageMode=\(texture.storageMode.rawValue)）")
    }
    let pitch=w*4, count=pitch*h
    guard let raw=malloc(count) else{
        throw Failure("内存不足：无法为 \(w)x\(h) 截图分配 \(count) 字节（memory allocation failed for capture buffer）")
    }
    // Data owns the malloc buffer (CGDataProvider/CGImage retain the CFData);
    // one copy instead of the old [UInt8]+Data pair for 8K frames.
    texture.getBytes(raw,bytesPerRow:pitch,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
    let pixels=Data(bytesNoCopy:raw,count:count,deallocator:.free)
    guard let source=CGDataProvider(data:pixels as CFData) else{
        throw Failure("编码失败：无法创建像素数据源")
    }
    guard let space=CGColorSpace(name:CGColorSpace.sRGB) else{
        throw Failure("编码失败：sRGB 色彩空间不可用")
    }
    let info=CGBitmapInfo.byteOrder32Little.union(.init(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
    guard let cg=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:pitch,space:space,bitmapInfo:info,provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{
        throw Failure("编码失败：无法创建截图位图")
    }
    let ext=url.pathExtension.lowercased()
    let jpeg=ext=="jpg" || ext=="jpeg"
    let uti=(jpeg ? UTType.jpeg.identifier : UTType.png.identifier) as CFString
    let fm=FileManager.default
    let temp=url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString.prefix(8)).tmp")
    // Create the temporary file first so an unwritable/full destination is
    // reported as a storage failure rather than an image-encoder failure.
    do{
        try Data().write(to:temp,options:.withoutOverwriting)
    }catch{
        throw Failure("写入失败：\(url.path)（\(captureStorageDetail(error))）")
    }
    guard let destination=CGImageDestinationCreateWithURL(temp as CFURL,uti,1,nil) else{
        try? fm.removeItem(at:temp)
        throw Failure("编码失败：无法创建 \(jpeg ? "JPEG" : "PNG") 输出（\(url.lastPathComponent)）")
    }
    let properties:CFDictionary?=jpeg ? ([kCGImageDestinationLossyCompressionQuality:0.955] as CFDictionary) : nil
    CGImageDestinationAddImage(destination,cg,properties)
    guard CGImageDestinationFinalize(destination) else{
        try? fm.removeItem(at:temp)
        throw Failure("写入失败：\(url.path) 的 \(jpeg ? "JPEG" : "PNG") 编码未能完成（couldn't be saved; image encode or write failed）")
    }
    do{
        if fm.fileExists(atPath:url.path){
            _ = try fm.replaceItemAt(url,withItemAt:temp)
        }else{
            try fm.moveItem(at:temp,to:url)
        }
    }catch{
        try? fm.removeItem(at:temp)
        throw Failure("写入失败：\(url.path)（\(captureStorageDetail(error))）")
    }
}

// World-space reference lenses can be reused across scenes without
// changing the player path, collision tests or the heights of the beds.
private let gardens:[String:(Vec3,Vec3,Float)]=[
    "approach":(Vec3(5.2,1.65,-0.09),Vec3(5.58,0.84,-3.68),0.97),
    "poolRake":(Vec3(4.59,1.70,8.52),Vec3(1.00,0,1.60),1),
    "poolDown":(Vec3(4.59,1.70,8.52),Vec3(3.58,0,8.025),1),
    "courtGlass":(Vec3(5.54,2.02,-3.435),Vec3(8.35,2.87,-11.352),1),
    "insideSea":(Vec3(20.33,6.14,7.56),Vec3(4.57,5.05,4.30),1),
    "entrySea":(Vec3(9.075,2.66,-14.26),Vec3(-1.285,2.22,0),1),
    "wood":(Vec3(20.362,2.66,8.456),Vec3(19.286,1.755,9.36),0.685),
    "pillow":(Vec3(11.75,6.14,-17.97),Vec3(10.1,5.31,-19.019),0.724),
    "stone":(Vec3(3.896,5.4,20.866),Vec3(3.671,4.121,21.795),0.698),
    "dew":(Vec3(5.211,3.658,9.512),Vec3(5.501,2.936,8.714),0.644),
    "bluff":(Vec3(-1.872,2.105,-4.152),Vec3(-3.682,-0.745,-6.824),0.756),
    "orchid":(Vec3(4.612,1.767,-2.577),Vec3(3.955,1.756,-3.531),0.684),
    "border":(Vec3(5.229,1.70,-1.811),Vec3(3.098,1.384,-3.919),1),
    "stairs":(Vec3(5.150,1.7,7.29),Vec3(6.30,3.702,11.121),1),
    "fig":(Vec3(3.30,5.63,-8.40),Vec3(3.65,5.83,-10.892),0.72),
    "palm":(Vec3(1.67,4.72,-0.33),Vec3(-3.04,5.21,-7.94),0.82)
]
private let gardenStarts:[String:Int]=["insideSea":15,"entrySea":6,"wood":11,"pillow":8,"stone":5]

// MARK: - Capture environment

// Bounds mirror the interactive options (GameOptions.valid) where the same
// control exists, so a capture cannot request a state the menu would reject.
// The declared type is part of the capture contract (see upscale-check,
// visual-check, culling-check and stability-check for the same dimensions).
enum CaptureLimit {
    static let size = 16...8192
    static let pixels = 34_000_000
    static let frames = 1...10_000
    static let level = 0...3
    static let scale: ClosedRange<Float> = 0.5...1
    static let dt: ClosedRange<Float> = 0...0.25
    static let time: ClosedRange<Float> = 0...3600
    static let rain: ClosedRange<Float> = 0...2
    static let wind: ClosedRange<Float> = 0...2
    static let daylight: ClosedRange<Float> = 0.025...2
    static let lamplight: ClosedRange<Float> = 0...2
    static let exposure: ClosedRange<Float> = 0.16...2.4
    static let windAngle: ClosedRange<Float> = -180...180
    static let clouds: ClosedRange<Float> = 0...1
    static let swell: ClosedRange<Float> = 0...2
    static let mist: ClosedRange<Float> = 0...2
    static let hour: ClosedRange<Float> = 0...24
    static let fov: ClosedRange<Float> = 35...82
    static let views = 1...64
}

// Raw environment strings are kept verbatim in capture.json so the existing
// visual/upscale/stability tools can compare requested settings.
private let captureRecordedKeys:Set<String>=[
    "W","H","LEVEL","N","JPG","STEPS","DT","FREEZE","TIME","RAIN","WIND","EV","DAYLIGHT","LIGHT",
    "SCALE","HOUR","ANGLE","CLOUDS","SWELL","MIST","FOV",
    "CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE","CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE",
    "CAPE_ROOM_CULL","CAPE_NO_ROOM_CULL","CAPE_OCC_STATS","CAPE_RAIN_STATS","CAPE_NO_RING_CULL",
    "CAPE_NO_SECONDARY_CULL","CAPE_UPSCALER","CAPE_MV_DEBUG"
]
private let captureFeatureFlags=["CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE","CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE",
                                 "CAPE_ROOM_CULL","CAPE_NO_ROOM_CULL","CAPE_OCC_STATS","CAPE_RAIN_STATS","CAPE_NO_RING_CULL","CAPE_NO_SECONDARY_CULL","CAPE_MV_DEBUG"]

enum CaptureUpscaler:String { case spatial, temporal }

struct CaptureView {
    enum Kind {
        case place(Int)
        case garden(eye: Vec3, target: Vec3, zoom: Float, start: Int)
        case cover
    }
    let name: String
    let kind: Kind
}

struct CaptureSettings {
    let width, height: Int
    let frames: Int
    let level: Int
    let scale: Float
    let dt: Float
    let time: Float
    let freeze, steps, jpg, profile: Bool
    let rain, wind, daylight, lamplight, exposure: Float
    let windAngle, clouds, swell, mist, hour, fov: Float
    let force: Bool
    let upscaler: CaptureUpscaler
    let motionDebug: Bool
    let options: [String: String]
    let views: [CaptureView]
}

private func captureQuote(_ raw: String) -> String {
    raw.count <= 48 ? "\"\(raw)\"" : "\"\(raw.prefix(45))...\""
}

private func captureInteger(_ env: [String: String], _ name: String, _ fallback: Int,
                            _ range: ClosedRange<Int>) throws -> Int {
    guard let raw = env[name] else { return fallback }
    guard let value = Int(raw), range.contains(value) else {
        throw Failure("Invalid \(name)=\(captureQuote(raw)): expected an integer in \(range.lowerBound)...\(range.upperBound)")
    }
    return value
}

private func captureNumber(_ env: [String: String], _ name: String, _ fallback: Float,
                           _ range: ClosedRange<Float>) throws -> Float {
    guard let raw = env[name] else { return fallback }
    guard let value = Float(raw), value.isFinite, range.contains(value) else {
        throw Failure("Invalid \(name)=\(captureQuote(raw)): expected a finite number in \(range.lowerBound)...\(range.upperBound)")
    }
    return value
}

private func captureFlag(_ env: [String: String], _ name: String, _ fallback: Bool = false) throws -> Bool {
    guard let raw = env[name] else { return fallback }
    switch raw {
    case "0": return false
    case "1": return true
    default:
        throw Failure("Invalid \(name)=\(captureQuote(raw)): expected 0 or 1")
    }
}

// Only the 20 exported destinations, the named reference lenses and the cover
// frame are valid views. Names are restricted so they can be used as file
// names and recorded in capture.json without escaping the output folder.
func parseCaptureViews(_ rawViews: [String], locationCount: Int) throws -> [CaptureView] {
    guard !rawViews.isEmpty else { throw Failure("No capture views requested") }
    guard rawViews.count <= CaptureLimit.views.upperBound else {
        throw Failure("Too many capture views (\(rawViews.count)); expected at most \(CaptureLimit.views.upperBound)")
    }
    guard locationCount > 0 else { throw Failure("The scene has no locations to capture") }
    let presets = gardens.keys.sorted().joined(separator: ", ")
    var seen = Set<String>()
    var views: [CaptureView] = []
    for name in rawViews {
        guard seen.insert(name).inserted else {
            throw Failure("Duplicate capture view \(captureQuote(name)): each view may appear once")
        }
        if name == "cover" {
            views.append(CaptureView(name: name, kind: .cover))
            continue
        }
        if let (eye, target, zoom) = gardens[name] {
            let start = gardenStarts[name] ?? 0
            guard (0..<locationCount).contains(start) else {
                throw Failure("Camera preset \(captureQuote(name)) starts at location \(start + 1), but the scene has \(locationCount)")
            }
            views.append(CaptureView(name: name, kind: .garden(eye: eye, target: target, zoom: zoom, start: start)))
            continue
        }
        let canonical = !name.isEmpty && name.allSatisfy { $0.isASCII && $0.isNumber }
        guard canonical, let index = Int(name), (1...locationCount).contains(index), String(index) == name else {
            throw Failure("Invalid capture view \(captureQuote(name)): expected 1...\(locationCount), a camera preset (\(presets)), or cover")
        }
        views.append(CaptureView(name: name, kind: .place(index - 1)))
    }
    return views
}

func parseCaptureSettings(_ env: [String: String], views rawViews: [String],
                          locationCount: Int) throws -> CaptureSettings {
    let width = try captureInteger(env, "W", 1440, CaptureLimit.size)
    let height = try captureInteger(env, "H", 810, CaptureLimit.size)
    guard width * height <= CaptureLimit.pixels else {
        throw Failure("Invalid capture size \(width)x\(height): \(width * height) pixels exceeds the \(CaptureLimit.pixels) pixel limit")
    }
    let frames = try captureInteger(env, "N", 1, CaptureLimit.frames)
    let level = try captureInteger(env, "LEVEL", 2, CaptureLimit.level)
    let scale = try captureNumber(env, "SCALE", 1, CaptureLimit.scale)
    let dt = try captureNumber(env, "DT", 0.016, CaptureLimit.dt)
    let time = try captureNumber(env, "TIME", 4.735, CaptureLimit.time)
    let rain = try captureNumber(env, "RAIN", 1, CaptureLimit.rain)
    let wind = try captureNumber(env, "WIND", 0.92, CaptureLimit.wind)
    let daylight = try captureNumber(env, "DAYLIGHT", 1, CaptureLimit.daylight)
    let lamplight = try captureNumber(env, "LIGHT", 1, CaptureLimit.lamplight)
    let exposure = try captureNumber(env, "EV", 1, CaptureLimit.exposure)
    let windAngle = try captureNumber(env, "ANGLE", -25.53973, CaptureLimit.windAngle)
    let clouds = try captureNumber(env, "CLOUDS", 0.87, CaptureLimit.clouds)
    let swell = try captureNumber(env, "SWELL", 1, CaptureLimit.swell)
    let mist = try captureNumber(env, "MIST", 1, CaptureLimit.mist)
    let hour = try captureNumber(env, "HOUR", 18.5, CaptureLimit.hour)
    let fov = try captureNumber(env, "FOV", 55.2, CaptureLimit.fov)
    let freeze = try captureFlag(env, "FREEZE")
    let steps = try captureFlag(env, "STEPS")
    let jpg = try captureFlag(env, "JPG")
    let profile = try captureFlag(env, "PROFILE")
    let force = try captureFlag(env, "CAPE_CAPTURE_FORCE")
    let upscalerRaw = env["CAPE_UPSCALER"] ?? ""
    let upscaler: CaptureUpscaler
    switch upscalerRaw {
    case "", "spatial": upscaler = .spatial
    case "temporal": upscaler = .temporal
    default:
        throw Failure("Invalid CAPE_UPSCALER=\(captureQuote(upscalerRaw)): expected spatial or temporal")
    }
    if upscaler == .temporal && scale >= 1 {
        throw Failure("Invalid CAPE_UPSCALER=temporal: temporal upscaling requires SCALE<1 (for example SCALE=0.6667); set CAPE_MV_DEBUG=1 alone to inspect motion vectors")
    }
    let motionDebug = try captureFlag(env, "CAPE_MV_DEBUG")
    for key in captureFeatureFlags { _ = try captureFlag(env, key) }
    let views = try parseCaptureViews(rawViews, locationCount: locationCount)
    return CaptureSettings(width: width, height: height, frames: frames, level: level, scale: scale,
                           dt: dt, time: time, freeze: freeze, steps: steps, jpg: jpg, profile: profile,
                           rain: rain, wind: wind, daylight: daylight, lamplight: lamplight,
                           exposure: exposure, windAngle: windAngle, clouds: clouds, swell: swell,
                           mist: mist, hour: hour, fov: fov, force: force,
                           upscaler: upscaler, motionDebug: motionDebug,
                           options: env.filter { captureRecordedKeys.contains($0.key) }, views: views)
}

// MARK: - 8K memory preflight

struct CaptureMemoryEstimate {
    let gpuBytes: UInt64
    let cpuBytes: UInt64
    var totalBytes: UInt64 { gpuBytes + cpuBytes }
}

// Estimate the dominant allocations of one capture before touching the GPU:
// Renderer Targets for every render-size texture (depth, colour/normal/emission,
// class, glass, diffuse, exposed, two histories, mipmapped halation, HDR) plus
// the shared output texture, the optional indoor light caches and the MetalFX
// pair; on the CPU side the frame readback plus PNG/JPEG encoding copies.
// Temporal MetalFX adds its rgba16F output, bgra8 display target, half-size
// mipmapped halation and the motion MRT/resolved pair; motion debug adds the
// debug target.
func estimateCaptureMemory(width: Int, height: Int, quality: Int, renderScale: Float,
                           metalFX: Bool, temporal: Bool = false,
                           motionDebug: Bool = false) -> CaptureMemoryEstimate {
    let output = UInt64(width) * UInt64(height)
    let inputWidth = max(1, Int((Float(width) * renderScale).rounded()))
    let inputHeight = max(1, Int((Float(height) * renderScale).rounded()))
    let input = UInt64(inputWidth) * UInt64(inputHeight)
    var gpu = input * 96 + output * 4
    if (quality == 1 || quality == 2), input <= 8_500_000 {
        gpu += input * (quality == 2 ? 144 : 112)
    }
    if metalFX { gpu += (input + output) * 4 }
    if temporal || motionDebug { gpu += 2 * input * 4 }
    if motionDebug { gpu += input * 4 }
    if temporal {
        gpu += output * 8 + output * 4 + UInt64(Double(output) * 0.5 * 8 * 1.33)
    }
    let cpu = output * 16 + (512 << 20)
    return CaptureMemoryEstimate(gpuBytes: gpu, cpuBytes: cpu)
}

func estimateCaptureMemory(_ settings: CaptureSettings) -> CaptureMemoryEstimate {
    estimateCaptureMemory(width: settings.width, height: settings.height, quality: settings.level,
                          renderScale: settings.scale, metalFX: settings.scale < 1,
                          temporal: settings.upscaler == .temporal, motionDebug: settings.motionDebug)
}

// Shared budget check for --capture (offscreen 4K/8K exports) and for the
// interactive 4K/8K photo path in Game.takePhoto. Returns nil when the request
// fits, otherwise a user-facing reason. `width` and `height` are the final
// output dimensions (portrait allowed); `renderScale` is the MetalFX sensor
// scale and `metalFX` is whether MetalFX scaling is actually available/used.
func captureBudgetError(width: Int, height: Int, quality: Int, renderScale: Float,
                        metalFX: Bool, device: MTLDevice, temporal: Bool = false,
                        motionDebug: Bool = false) -> String? {
    // CAPE_TEST_* let a 16 GB machine exercise the low-memory refusal paths;
    // Renderer/RenderBudget read the same names (an invalid value is ignored).
    let env = ProcessInfo.processInfo.environment
    let gpuLimit: UInt64 = env["CAPE_TEST_GPU_GB"].flatMap(Double.init)
        .flatMap { $0.isFinite && $0 > 0 ? UInt64($0 * 1_073_741_824) : nil }
        ?? UInt64(device.recommendedMaxWorkingSetSize)
    let physical: UInt64 = env["CAPE_TEST_PHYSICAL_GB"].flatMap(Double.init)
        .flatMap { $0.isFinite && $0 > 0 ? UInt64($0 * 1_073_741_824) : nil }
        ?? ProcessInfo.processInfo.physicalMemory
    return captureBudgetError(width: width, height: height, quality: quality, renderScale: renderScale,
                              metalFX: metalFX, gpuLimit: gpuLimit, physicalMemory: physical,
                              temporal: temporal, motionDebug: motionDebug)
}

// Same check with explicit limits; lets tests exercise low-memory machines
// without needing a second GPU.
func captureBudgetError(width: Int, height: Int, quality: Int, renderScale: Float,
                        metalFX: Bool, gpuLimit: UInt64, physicalMemory physical: UInt64,
                        temporal: Bool = false, motionDebug: Bool = false) -> String? {
    let estimate = estimateCaptureMemory(width: width, height: height, quality: quality,
                                         renderScale: renderScale, metalFX: metalFX,
                                         temporal: temporal, motionDebug: motionDebug)
    // Leave half of physical memory to macOS, the scene and other GPU work.
    let systemLimit = UInt64(Double(physical) * 0.5)
    let gb: (UInt64) -> String = { String(format: "%.1f", Double($0) / 1_073_741_824) }
    let gpuOver = gpuLimit > 0 && estimate.gpuBytes > gpuLimit
    let systemOver = estimate.totalBytes > systemLimit
    guard gpuOver || systemOver else { return nil }
    let detail: String
    if gpuOver {
        detail = "the GPU working-set limit is \(gb(gpuLimit)) GB"
    } else {
        detail = "only \(gb(physical)) GB of memory is installed, with a \(gb(systemLimit)) GB capture budget"
    }
    return "\(width)x\(height) at quality \(quality) needs about \(gb(estimate.totalBytes)) GB (\(gb(estimate.gpuBytes)) GB GPU, \(gb(estimate.cpuBytes)) GB CPU), but \(detail). Use a smaller size such as W=3840 H=2160, or run on a Mac with more memory."
}

func preflightCaptureMemory(_ settings: CaptureSettings, device: MTLDevice) throws {
    if let reason = captureBudgetError(width: settings.width, height: settings.height,
                                       quality: settings.level, renderScale: settings.scale,
                                       metalFX: settings.scale < 1, device: device,
                                       temporal: settings.upscaler == .temporal,
                                       motionDebug: settings.motionDebug) {
        throw Failure("Capture \(reason)")
    }
}

// Strict 0/1 parse of CAPE_CAPTURE_FORCE for callers that need the same
// semantics as --capture/--smoke (an invalid value is an error, not "false").
func captureForceFlag() throws -> Bool {
    try captureFlag(ProcessInfo.processInfo.environment, "CAPE_CAPTURE_FORCE")
}

// MARK: - Output folders

private let smokeArtifacts:Set<String>=Set((1...8).map{"ui\($0).png"}).union(["verified-build.txt"])

private func normalizedOutputURL(_ folder: URL) -> URL {
    let raw = folder.standardizedFileURL
    let path = raw.path
    let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    return URL(fileURLWithPath: trimmed).standardizedFileURL
}

// A `--capture` result is staged in a sibling folder and published only after
// every frame and capture.json were written. On failure nothing is left in the
// requested folder, and an existing folder is never modified unless it holds
// only artifacts of a previous capture replaced with CAPE_CAPTURE_FORCE=1.
final class CaptureOutput {
    let folder: URL
    let staging: URL
    private let existed: Bool
    private let createdParents: [URL]
    private let backup: URL?
    private var committed = false

    init(folder: URL, force: Bool) throws {
        let fm = FileManager.default
        let target = normalizedOutputURL(folder)
        let path = target.path
        guard path != "/" else { throw Failure("Refusing to write captures into the filesystem root") }
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: path, isDirectory: &isDirectory)
        // lstat also catches a dangling symlink, which fileExists reports as absent.
        let attributes = try? fm.attributesOfItem(atPath: path)
        if (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw Failure("Refusing to write captures into symlink \(path)")
        }
        var entries: [URL] = []
        if exists {
            guard isDirectory.boolValue else {
                throw Failure("Capture output \(path) exists and is not a directory")
            }
            do {
                entries = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent != ".DS_Store" }
            } catch {
                throw Failure("写入失败：\(path)（\(captureStorageDetail(error))）")
            }
            if !entries.isEmpty && !force {
                let sample = entries.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
                throw Failure("Refusing to write captures into non-empty folder \(path): found \(entries.count) item(s) (\(sample)\(entries.count > 3 ? ", ..." : "")). Choose a new empty folder, or set CAPE_CAPTURE_FORCE=1 to replace a previous capture in place.")
            }
        }
        var created: [URL] = []
        var stagingURL: URL?
        var backupURL: URL?
        do {
            if exists && !entries.isEmpty {
                try CaptureOutput.checkReplaceable(folder: target, entries: entries)
            }
            let parent = target.deletingLastPathComponent()
            var missing: [URL] = []
            var cursor = parent
            while !fm.fileExists(atPath: cursor.path) {
                missing.append(cursor)
                let next = cursor.deletingLastPathComponent()
                if next.path == cursor.path { break }
                cursor = next
            }
            for directory in missing.reversed() {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false)
                created.append(directory)
            }
            let staging = parent.appendingPathComponent(".\(target.lastPathComponent).capture-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            stagingURL = staging
            // Move a previous capture aside instead of deleting it. The backup
            // is removed on commit and restored if the run fails, so force can
            // never destroy the only copy of an earlier result.
            if exists && !entries.isEmpty {
                let backup = parent.appendingPathComponent(".\(target.lastPathComponent).backup-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8))", isDirectory: true)
                try fm.createDirectory(at: backup, withIntermediateDirectories: false)
                backupURL = backup
                var moved: [(URL, URL)] = []
                do {
                    for entry in entries {
                        let destination = backup.appendingPathComponent(entry.lastPathComponent)
                        try fm.moveItem(at: entry, to: destination)
                        moved.append((entry, destination))
                    }
                } catch {
                    for (original, saved) in moved.reversed() {
                        try? fm.moveItem(at: saved, to: original)
                    }
                    throw error
                }
            }
        } catch {
            if let stagingURL { try? fm.removeItem(at: stagingURL) }
            if let backupURL { try? fm.removeItem(at: backupURL) }
            for directory in created.reversed() { try? fm.removeItem(at: directory) }
            if error is Failure { throw error }
            throw Failure("写入失败：\(target.path)（\(captureStorageDetail(error))）")
        }
        self.folder = target
        self.staging = stagingURL!
        self.existed = exists
        self.createdParents = created
        self.backup = backupURL
    }

    // Called from a defer in renderChecks; after commit() this is a no-op.
    func cleanup() {
        guard !committed else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        // Restore a previous capture that force moved aside before the run.
        if let backup, let saved = try? fm.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil) {
            for item in saved {
                try? fm.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
            }
            try? fm.removeItem(at: backup)
        }
        for directory in createdParents.reversed() {
            if let contents = try? fm.contentsOfDirectory(atPath: directory.path), contents.isEmpty {
                try? fm.removeItem(at: directory)
            }
        }
    }

    func commit() throws {
        guard !committed else { return }
        let fm = FileManager.default
        if !existed {
            do { try fm.moveItem(at: staging, to: folder) } catch {
                throw Failure("Cannot publish capture folder \(folder.path): \(error.localizedDescription)")
            }
            committed = true
            return
        }
        // An existing folder was empty (or held only a replaced capture). Move
        // the manifest last so a partial result is never mistaken for a
        // complete capture; roll back moved images if a move fails.
        let items = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            .sorted { a, b in
                let am = a.lastPathComponent == "capture.json", bm = b.lastPathComponent == "capture.json"
                return am != bm ? !am : a.lastPathComponent < b.lastPathComponent
            }
        var moved: [URL] = []
        do {
            for item in items {
                let destination = folder.appendingPathComponent(item.lastPathComponent)
                guard !fm.fileExists(atPath: destination.path) else {
                    throw Failure("Refusing to overwrite \(destination.path)")
                }
                try fm.moveItem(at: item, to: destination)
                moved.append(destination)
            }
        } catch {
            for item in moved { try? fm.removeItem(at: item) }
            throw Failure("写入失败：\(folder.path)（\(captureStorageDetail(error))）")
        }
        try? fm.removeItem(at: staging)
        if let backup { try? fm.removeItem(at: backup) }
        committed = true
    }

    // CAPE_CAPTURE_FORCE only replaces a recognizable capture from this tool:
    // a valid capture.json plus the images and frames it names, and the
    // verified-build stamp written by review.sh. Anything else is refused.
    private static func checkReplaceable(folder: URL, entries: [URL]) throws {
        guard let stamp = entries.first(where: { $0.lastPathComponent == "capture.json" }),
              let data = try? Data(contentsOf: stamp),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let build = object["build"] as? String, !build.isEmpty,
              let angles = object["angles"] as? [String], !angles.isEmpty,
              let samples = object["samples"] as? Int, samples > 0,
              let poses = object["poses"] as? [String: Any], Set(poses.keys) == Set(angles),
              angles.allSatisfy({ angle in
                  !angle.isEmpty && angle.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
              }) else {
            throw Failure("Refusing to replace \(folder.path): it does not contain a valid capture.json from --capture. Choose a new empty folder.")
        }
        let names = Set(angles)
        for entry in entries {
            let name = entry.lastPathComponent
            guard name == "capture.json" || name == "verified-build.txt" || CaptureOutput.isCaptureImage(name, angles: names) else {
                throw Failure("Refusing to replace \(folder.path): it contains \(name), which was not generated by --capture. Remove it or choose a new empty folder.")
            }
            let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else {
                throw Failure("Refusing to replace \(folder.path): \(name) is not a regular file")
            }
        }
    }

    private static func isCaptureImage(_ name: String, angles: Set<String>) -> Bool {
        let lower = name.lowercased()
        let stem: String
        if lower.hasSuffix(".png") { stem = String(name.dropLast(4)) }
        else if lower.hasSuffix(".jpg") { stem = String(name.dropLast(4)) }
        else { return false }
        if angles.contains(stem) { return true }
        guard let dash = stem.lastIndex(of: "-") else { return false }
        let base = String(stem[..<dash]), suffix = stem[stem.index(after: dash)...]
        return angles.contains(base) && suffix.count >= 3 && suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

// Mirrors the --capture guard for --smoke: the UI snapshot folder must not
// exist or be empty (ignoring Finder's .DS_Store). CAPE_CAPTURE_FORCE=1
// (passed as force) only replaces a previous smoke run (ui1..ui8.png and
// verified-build.txt); it never touches any other file.
func prepareSmokeDirectory(_ folder: URL, force: Bool) throws {
    let fm = FileManager.default
    let target = normalizedOutputURL(folder)
    let path = target.path
    guard path != "/" else { throw Failure("Refusing to write smoke snapshots into the filesystem root") }
    let replace = force
    var isDirectory: ObjCBool = false
    let exists = fm.fileExists(atPath: path, isDirectory: &isDirectory)
    let attributes = try? fm.attributesOfItem(atPath: path)
    if (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink {
        throw Failure("Refusing to write smoke snapshots into symlink \(path)")
    }
    if exists {
        guard isDirectory.boolValue else {
            throw Failure("Smoke output \(path) exists and is not a directory")
        }
        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != ".DS_Store" }
        } catch {
            throw Failure("写入失败：\(path)（\(captureStorageDetail(error))）")
        }
        if !entries.isEmpty {
            let names = Set(entries.map(\.lastPathComponent))
            let regular = entries.allSatisfy { entry in
                let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return values?.isRegularFile == true && values?.isSymbolicLink != true
            }
            guard replace, regular, names.isSubset(of: smokeArtifacts) else {
                if replace {
                    let detail: String
                    if !names.isSubset(of: smokeArtifacts) {
                        let bad = entries.map(\.lastPathComponent).filter { !smokeArtifacts.contains($0) }
                            .prefix(3).joined(separator: ", ")
                        detail = "it contains \(bad), which was not generated by --smoke"
                    } else {
                        detail = "it contains entries that are not regular smoke snapshots"
                    }
                    throw Failure("Refusing to replace \(path): \(detail). Choose a new empty folder.")
                }
                let sample = entries.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
                throw Failure("Refusing to write smoke snapshots into non-empty folder \(path): found \(entries.count) item(s) (\(sample)\(entries.count > 3 ? ", ..." : "")). Choose a new empty folder, or set CAPE_CAPTURE_FORCE=1 to replace a previous smoke run.")
            }
            for entry in entries { try fm.removeItem(at: entry) }
        }
    } else {
        do { try fm.createDirectory(at: target, withIntermediateDirectories: true) } catch {
            throw Failure("写入失败：\(path)（\(captureStorageDetail(error))）")
        }
    }
}

// Removes only the UI snapshots written by --smoke, so a failed smoke run can
// be cleaned up without touching any other file in the folder.
func discardSmokeOutput(_ folder: URL) {
    let fm = FileManager.default
    let target = normalizedOutputURL(folder)
    guard let entries = try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) else { return }
    for entry in entries where smokeArtifacts.contains(entry.lastPathComponent) && entry.lastPathComponent != "verified-build.txt" {
        try? fm.removeItem(at: entry)
    }
}

// MARK: - Capture render loop

func renderChecks(world:World,source:String,folder:URL,views:[String])throws{
    try requireBuild()
    let env=ProcessInfo.processInfo.environment
    let settings=try parseCaptureSettings(env,views:views,locationCount:world.config.locations.count)
    let temporal=settings.upscaler == .temporal
    // Renderer in this build has no temporal/motion-vector pipeline yet
    // (opt-mv-temporal wiring pending; Renderer always runs spatial). Reject
    // those switches instead of writing a capture.json that claims temporal
    // while the frames are spatial (QA-U-02). Once Renderer exposes
    // `upscaleMode`/`motionDebug`, replace this block with the effective-mode
    // guard and record the actual values in metadata.
    if temporal || settings.motionDebug {
        let flag = temporal ? "CAPE_UPSCALER=temporal" : "CAPE_MV_DEBUG=1"
        throw Failure("\(flag) is unavailable in this build: Renderer has no temporal/motion-vector pipeline yet; use CAPE_UPSCALER=spatial and omit CAPE_MV_DEBUG")
    }
    try preflightCaptureMemory(settings,device:world.device)
    if settings.scale < 1 && !Upscaler.supported(world.device) {
        throw Failure("Invalid SCALE=\(captureQuote(env["SCALE"] ?? "")): MetalFX is unavailable on this device")
    }
    let output=try CaptureOutput(folder:folder,force:settings.force)
    defer { output.cleanup() }
    let player=try Player(at:world.path)
    let renderer=try Renderer(world,source:source)
    guard settings.scale == 1 || renderer.supportsMetalFX else{throw Failure("MetalFX scale unavailable")}
    // NOTE (opt-mv-temporal): once Renderer exposes the effective upscale mode
    // and can fall back to spatial after a creation failure, verify
    // `renderer.upscaleMode == settings.upscaler` here and record the actual
    // mode in metadata; --capture must never silently run spatial for a
    // temporal request.
    let dst=try texture(world.device,settings.width,settings.height,.bgra8Unorm,"Camera",usage:[.shaderRead,.shaderWrite],shared:true)
    player.settings.rain=settings.rain
    player.settings.wind=settings.wind
    player.settings.daylight=settings.daylight
    player.settings.lamplight=settings.lamplight
    player.settings.windAngle=settings.windAngle
    player.settings.clouds=settings.clouds
    player.settings.swell=settings.swell
    player.settings.mist=settings.mist
    player.settings.hour=settings.hour
    player.settings.fov=settings.fov
    player.settings.exposure=settings.exposure
    player.settings.quality=settings.level
    player.settings.renderScale=settings.scale
    print("Build",buildID,"·",world.device.name)
    var metadata:[String:Any]=["build":buildID,"gpu":world.device.name,"width":settings.width,"height":settings.height,
        "inputWidth":Int((Float(settings.width)*settings.scale).rounded()),"inputHeight":Int((Float(settings.height)*settings.scale).rounded()),"scale":settings.scale,
        "quality":settings.level,"samples":settings.frames,"angles":settings.views.map(\.name),
        "upscaler":settings.upscaler.rawValue,"motionDebug":settings.motionDebug,"options":settings.options,
        "created":ISO8601DateFormatter().string(from:Date())]
    let current=player.settings
    metadata["weather"]=["rain":current.rain,"wind":current.wind,"windAngle":current.windAngle,
        "clouds":current.clouds,"swell":current.swell,"mist":current.mist,"hour":current.hour,
        "daylight":current.daylight,"lamplight":current.lamplight]
    var poses=[String:Any]()
    for view in settings.views{
        player.setTime(settings.time)
        player.cover=false
        player.stand=nil
        switch view.kind {
        case .garden(let eye,let target,let zoom,let start):
            guard player.action("snap",start) else{throw Failure("Invalid camera preset "+view.name)}
            player.advance(0)
            var lens=player.state
            let delta=target-eye
            lens.position=eye;lens.yaw=atan2(-delta.x,-delta.z)
            lens.pitch=atan2(delta.y,hypot(delta.x,delta.z));lens.zoom=zoom
            player.stand=lens
        case .cover:
            player.cover=true
            guard player.action("snap",0) else{throw Failure("Invalid view cover")}
        case .place(let index):
            guard player.action("snap",index) else{throw Failure("Invalid view "+view.name)}
        }
        var elapsed:[Double]=[]
        for i in 0..<settings.frames{
            let step=Float(i==0 || settings.freeze ? 0:settings.dt)
            player.advance(step)
            if i==0 {
                let lens=player.camera
                let m=lens.matrix(settings.width,settings.height,.zero)
                let v=cross(Vec3(m[0].y,m[1].y,m[2].y),lens.forward)
                let pose:[String:Any]=["position":[lens.position.x,lens.position.y,lens.position.z],
                    "yaw":lens.yaw,"pitch":lens.pitch,"roll":lens.roll,"zoom":lens.zoom,
                    "verticalFovDegrees":2*atan(1/length(v))*180/Float.pi,
                    "viewProjection":(0..<4).flatMap{ x in (0..<4).map{ y in m[x][y] }}]
                poses[view.name]=pose
            }
            let ms=try renderer.draw(player,step,to:dst,sync:true)
            elapsed.append(ms)
            if settings.steps {try saveFrame(dst,to:output.staging.appendingPathComponent(view.name+String(format:"-%03d.png",i+1)))}
        }
        if settings.profile {
            print("Final submitted",view.name,renderer.lastDrawCalls,renderer.lastTriangles,renderer.lastRainParticles,renderer.lastRefitTriangles)
        }
        let filename=view.name+(settings.jpg ? ".jpg":".png")
        try saveFrame(dst,to:output.staging.appendingPathComponent(filename))
        print("GPU",view.name,settings.width,settings.height,"ms",elapsed.prefix(2).map{String(format:"%.1f",$0)}, "last",String(format:"%.1f",elapsed.last!))
    }
    metadata["poses"]=poses
    // Diagnostics snapshot from the last draw (optional field; existing
    // culling/visual/upscale checks ignore unknown manifest keys).
    let diag=renderer.diagnostics
    var rendererInfo:[String:Any]=[
        "roomCache":["mode":diag.roomCache.mode,"bytes":diag.roomCache.bytes,
                     "failures":diag.roomCache.failures,"degraded":diag.roomCache.degraded,
                     "budgetLimited":diag.roomCache.budgetLimited,"requested":diag.roomCache.requested,
                     "indirect":diag.roomCache.indirect,"direct":diag.roomCache.direct],
        "gpuErrors":diag.gpuErrors,"gpuRecoveries":diag.gpuRecoveries,
        "gpuFailurePending":diag.gpuFailurePending,"targetBytes":diag.targetBytes,
        "upscalerBytes":diag.upscalerBytes,"retiredBytes":diag.retiredBytes,"inFlight":diag.inFlight]
    if let last=diag.lastGPUError { rendererInfo["lastGPUError"]=last }
    metadata["renderer"]=rendererInfo
    let manifest:Data
    do {
        manifest=try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys,.prettyPrinted])
    } catch {
        throw Failure("Cannot encode capture.json: \(error.localizedDescription)")
    }
    do {
        try manifest.write(to:output.staging.appendingPathComponent("capture.json"),options:.atomic)
    } catch {
        throw Failure("写入失败：\(output.folder.appendingPathComponent("capture.json").path)（\(captureStorageDetail(error))）")
    }
    try output.commit()
}

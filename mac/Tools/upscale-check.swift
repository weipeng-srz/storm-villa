// swiftc -O mac/Tools/upscale-check.swift -o .mac-build/upscale-check
// EXPECTED_BUILD="$id" .mac-build/upscale-check native/ scaled/ [restored-native/]
// .mac-build/upscale-check native.png scaled.png [restored-native.png]
//
// Use the same --capture lenses in the same order, e.g. W=1920 H=1080
// N=12 FREEZE=1 DT=.016 LEVEL=2 with SCALE=1 and SCALE=.75. The optional
// third input is a matched native frame after switching back. Only a
// continuous run checks history reset on mode changes. With STEPS=1
// the checker also compares the first restored frame before convergence.
import Foundation
import CoreGraphics
import ImageIO

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data(("upscale-check: " + reason + "\n").utf8))
    exit(2)
}

struct Capture: Decodable {
    let build, gpu: String
    let width, height, inputWidth, inputHeight, quality, samples: Int
    let scale: Double
    let angles: [String]
    let options: [String: String]

    func validate(native: Bool) {
        guard width >= 16, height >= 16, inputWidth > 0, inputHeight > 0,
              inputWidth <= width, inputHeight <= height, scale > 0, scale <= 1,
              abs(Double(inputWidth) - Double(width)*scale) <= 1.01,
              abs(Double(inputHeight) - Double(height)*scale) <= 1.01,
              native ? (scale == 1 && inputWidth == width && inputHeight == height)
                     : (scale < 1 && inputWidth < width && inputHeight < height) else {
            fail("Invalid \(native ? "native" : "scaled") dimensions \(inputWidth)×\(inputHeight) -> \(width)×\(height) at \(scale)")
        }
        for (name, value) in [("W",width), ("H",height), ("N",samples), ("LEVEL",quality)] {
            if let raw = options[name], Int(raw) != value { fail("\(name) disagrees with capture metadata") }
        }
        if let s = options["SCALE"] {
            guard let requested = Double(s), abs(requested-scale) < 0.001 else { fail("Requested scale was not applied") }
        }
        guard samples > 0, !angles.isEmpty, Set(angles).count == angles.count,
              angles.allSatisfy({ !$0.isEmpty && !$0.contains("/") }) else { fail("Invalid capture sequence") }
    }

    func match(_ reference: Capture) {
        guard build == reference.build, gpu == reference.gpu, width == reference.width,
              height == reference.height, quality == reference.quality, samples == reference.samples,
              angles == reference.angles else { fail("Build, GPU, output, quality, frame count or camera order changed") }
        for (name, fallback) in ["DT":0.016, "TIME":4.735, "FREEZE":0, "RAIN":1,
                                 "WIND":0.92, "DAYLIGHT":1, "LIGHT":1, "EV":1] {
            let standard = String(fallback)
            guard let a = Double(options[name] ?? standard), let b = Double(reference.options[name] ?? standard),
                  a == b else { fail("Different or invalid \(name) for matched frames") }
        }
    }

    func contains(_ name: String) -> Bool {
        if angles.contains(name) { return true }
        guard options["STEPS"] == "1", let separator = name.lastIndex(of: "-"),
              angles.contains(String(name[..<separator])),
              let index = Int(name[name.index(after: separator)...]), index >= 1, index <= samples else { return false }
        return name[separator...] == String(format: "-%03d", index)
    }
}

struct Frames {
    let root: URL
    let capture: Capture?
    let single: URL?

    init(_ path: String, native: Bool, expected: String?) {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { fail("Missing \(path)") }
        let url = URL(fileURLWithPath: path)
        single = directory.boolValue ? nil : url
        root = directory.boolValue ? url : url.deletingLastPathComponent()
        let manifest = root.appendingPathComponent("capture.json")
        if !FileManager.default.fileExists(atPath: manifest.path), single != nil, expected == nil {
            capture = nil
            return
        }
        guard let data = try? Data(contentsOf: manifest),
              let stamp = try? JSONDecoder().decode(Capture.self, from: data) else {
            fail("Missing or incomplete \(manifest.path). Capture with inputWidth, inputHeight and scale.")
        }
        if let expected, stamp.build != expected { fail("Expected build \(expected), found \(stamp.build)") }
        let tag = root.appendingPathComponent("verified-build.txt")
        if FileManager.default.fileExists(atPath: tag.path) {
            let value = try? String(contentsOf: tag, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            if value != stamp.build { fail("Build verification stamp differs in \(root.path)") }
        }
        stamp.validate(native: native)
        capture = stamp
    }

    func load(_ view: String) -> Image {
        let url = single ?? root.appendingPathComponent(view + ".png")
        let image = Image(url)
        if let capture, image.w != capture.width || image.h != capture.height {
            fail("Capture resolution disagrees with \(url.path)")
        }
        return image
    }
}

struct Image {
    let w, h: Int
    let pixels: [UInt8]
    let y: [Float]
    init(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              (16...8192).contains(image.width), (16...8192).contains(image.height),
              image.width*image.height <= 34_000_000 else { fail("Invalid PNG or capture dimensions at \(url.path)") }
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 0, count: width*height*4)
        rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: bytes.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width*4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("PNG decode failed") }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var light = [Float](repeating: 0, count: width*height)
        for i in light.indices {
            guard rgba[4*i+3] == 255 else { fail("Transparent output pixel in \(url.path)") }
            light[i] = 0.2126*Float(rgba[4*i]) + 0.7152*Float(rgba[4*i+1]) + 0.0722*Float(rgba[4*i+2])
        }
        w = width; h = height; pixels = rgba; y = light
    }

    func gradient(_ i: Int) -> Double {
        let dx = y[i+1]-y[i-1], dy = y[i+w]-y[i-w]
        return Double(sqrt(dx*dx + dy*dy))
    }
    func detail(_ i: Int) -> Double {
        Double(abs(y[i] - 0.25*(y[i+1]+y[i-1]+y[i+w]+y[i-w])))
    }
}

// Work on display-referred 8-bit samples. The edge mask always comes from
// the native image so sharpening unrelated texture noise cannot restore it.
func compare(_ reference: Image, _ test: Image, view: String, restored: Bool, checkScale: Bool = false) -> Bool {
    let w = reference.w, h = reference.h, n = Double(w*h)
    guard w == test.w && h == test.h else { fail("Mismatched PNG sizes for \(view)") }
    var delta = 0.0, errorY = 0.0, errorRGB = 0.0, ssim = 0.0
    var edge = 0.0, edgeTest = 0.0, detail = 0.0, detailTest = 0.0
    var border = [Double](repeating: 0, count: 4)
    var maxDrift = 0.0
    // 8×8 non-overlapping SSIM windows with population moments. Aggregate
    // the signed error over 32×32 too, catching a single broken display tile.
    for by in stride(from: 0, to: h, by: 32) {
        let bottom = min(by+32,h)
        for bx in stride(from: 0, to: w, by: 32) {
            let right = min(bx+32,w)
            var tile = 0.0
            for y0 in stride(from: by, to: bottom, by: 8) {
                for x0 in stride(from: bx, to: right, by: 8) {
                    let x1 = min(x0+8,right), y1 = min(y0+8,bottom)
                    var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
                    for y in y0..<y1 {
                        for x in x0..<x1 {
                            let i = y*w+x
                            let u = Double(reference.y[i]), v = Double(test.y[i]), d = abs(u-v)
                            a += u; b += v; aa += u*u; bb += v*v; ab += u*v
                            errorY += d
                            for k in (4*i)..<(4*i+3) { errorRGB += abs(Double(reference.pixels[k])-Double(test.pixels[k])) }
                            if y == 0 { border[0] += d/Double(w) }
                            if y == h-1 { border[1] += d/Double(w) }
                            if x == 0 { border[2] += d/Double(h) }
                            if x == w-1 { border[3] += d/Double(h) }
                            if x == 0 || y == 0 || x == w-1 || y == h-1 { continue }
                            let g = reference.gradient(i)
                            if g >= 30 { edge += g; edgeTest += test.gradient(i) }
                            detail += reference.detail(i); detailTest += test.detail(i)
                        }
                    }
                    let count = Double((x1-x0)*(y1-y0))
                    tile += b-a
                    a /= count; b /= count
                    let lum = (2*a*b+6.5025)/(a*a+b*b+6.5025)
                    let contrast = (2*(ab/count-a*b)+58.5225)/((aa+bb)/count-a*a-b*b+58.5225)
                    ssim += count*lum*contrast
                }
            }
            delta += tile
            let area = (right-bx)*(bottom-by)
            if area >= 256 { maxDrift = max(maxDrift, abs(tile)/Double(area)) }
        }
    }
    let worstEdge = border.max() ?? 0
    let gain = edgeTest/max(1,edge), high = detailTest/max(1,detail)
    var faults = [String]()
    // Regression guardrails for matched Cape Rain frames, not a perceptual
    // quality score. Emit the measurements even on failure for inspection.
    if edge < 300 || detail < n*0.05 { faults.append("insufficient-native-detail") }
    if checkScale && errorRGB == 0 { faults.append("identical-despite-scale") }
    if abs(delta/n) > 4 || errorY/n > 11 || errorRGB/(3*n) > 12 { faults.append("colour") }
    if worstEdge > max(12,3*errorY/n) { faults.append("border") }
    if maxDrift > 32 { faults.append("tile") }
    if ssim/n < 0.66 { faults.append("structure") }
    if gain < 0.70 || gain > 1.40 { faults.append("edges") }
    if high < 0.50 || high > 1.85 { faults.append("high-frequency") }
    if restored && (errorRGB/(3*n) > 0.75 || ssim/n < 0.98 || maxDrift > 5) { faults.append("restore") }
    let values = [delta/n, errorY/n, errorRGB/(3*n), ssim/n, gain, high, worstEdge, maxDrift]
    let columns = values.map { String(format: "%.5f", $0) }.joined(separator: "\t")
    let stage = restored ? "restored" : "scaled"
    print("\(view)\t\(stage)\t\(w)x\(h)\t\(columns)\t\(faults.isEmpty ? "PASS" : faults.joined(separator: ","))")
    return faults.isEmpty
}

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else { fail("Usage: upscale-check native scaled [restored-native] (PNG files or capture directories)") }
let expected = ProcessInfo.processInfo.environment["EXPECTED_BUILD"]
let inputs = (1..<args.count).map { Frames(args[$0], native: $0 != 2, expected: expected) }
let first = inputs[0]
let views: [String]
if let reference = first.capture {
    for item in inputs.dropFirst() {
        guard let info = item.capture, item.single?.lastPathComponent == first.single?.lastPathComponent else {
            fail("Use matching capture directories or matching view names")
        }
        info.match(reference)
    }
    if let single = first.single {
        let lens = single.deletingPathExtension().lastPathComponent
        guard inputs.allSatisfy({ $0.capture?.contains(lens) == true }) else { fail("Lens or frame missing from capture metadata") }
        views = [lens]
    } else { views = reference.angles }
    let info = inputs[1].capture!
    print("# \(reference.build) \(reference.gpu) quality=\(reference.quality) frames=\(reference.samples) scale=\(info.scale) input=\(info.inputWidth)x\(info.inputHeight) output=\(info.width)x\(info.height)")
} else {
    guard inputs.allSatisfy({ $0.capture == nil && $0.single != nil }) else { fail("Mixed stamped and unstamped inputs") }
    views = [first.single!.lastPathComponent]
    print("# PNG-only comparison. Build, lens, timing and internal resolution unverified.")
}
if inputs.count == 2 {
    print("# Native restoration after a mode switch was not tested.")
} else {
    let baseline = (first.single ?? first.root).resolvingSymlinksInPath()
    let restored = (inputs[2].single ?? inputs[2].root).resolvingSymlinksInPath()
    guard baseline != restored else { fail("Supply an independent post-switch capture") }
    print("# Comparing restoration pixels. Confirm mode changes ran in the same renderer process.")
}
let firstRestored = inputs.count == 3 && first.single == nil && (first.capture?.samples ?? 0) > 1
    && first.capture?.options["STEPS"] == "1" && inputs[2].capture?.options["STEPS"] == "1"
print("lens\tstage\toutput\tbiasY\tMAE_Y\tMAE_RGB\tSSIM8\tedgeRatio\thighFreqRatio\tmaxBorderMAE\tmaxTileBias\tresult")
var passed = true
for view in views {
    if firstRestored {
        let start = view + "-001"
        autoreleasepool {
            if !compare(first.load(start), inputs[2].load(start), view: start, restored: true) { passed = false }
        }
    }
    autoreleasepool {
        let ref = first.load(view)
        for i in 1..<inputs.count {
            if !compare(ref, inputs[i].load(view), view: view, restored: i == 2,
                        checkScale: i == 1 && first.capture != nil) { passed = false }
        }
    }
}
if !passed {
    FileHandle.standardError.write(Data("upscale-check: quality regression. Inspect the flagged rows.\n".utf8))
    exit(1)
}

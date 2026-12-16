// Run on native 16:9 PNG sequences with a fixed simulation clock and a live camera.
// W=1280 H=720 N=24 STEPS=1 FREEZE=1 DT=.016 LEVEL=2 <CapeRain> --capture <dir> 1 6 9 10 11 14 19 20 palm fig stairs border
// swiftc -O mac/Tools/stability-check.swift -o .mac-build/stability-check
// .mac-build/stability-check <dir> 13 24     # compare frames 13 through 24 inclusive
// .mac-build/stability-check <dir> 1 24 --full  # entire frames at any aspect ratio
import Foundation
import ImageIO
import CoreGraphics

enum Axis { case x, y, foliage, none }
struct Region {
    let name: String
    let x0, y0, x1, y1: Int
    let edge: Axis
    init(_ name: String, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ edge: Axis = .none) {
        self.name = name
        self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1
        self.edge = edge
    }
}

// Pixel coordinates use the top-left origin of the 1280 x 720 reference views.
let regions: [Int: [Region]] = [
    1: [Region("roof",917,128,1256,170,.y), Region("mullion",1101,160,1114,242,.x),
        Region("ledge",880,238,1275,266,.y)],
    6: [Region("window",534,143,564,425,.x), Region("chair",135,381,250,481),
        Region("stone",21,151,288,355), Region("ceiling",55,0,353,49), Region("floor",841,557,1240,688)],
    9: [Region("art",676,130,875,208), Region("wall",886,160,961,231),
        Region("bed",739,321,821,410), Region("floor",819,572,965,701)],
    10: [Region("counter",191,392,515,415), Region("cabinet",874,17,1210,140),
         Region("pan",1031,304,1110,344), Region("floor",927,576,1093,688)],
    11: [Region("lamp",345,62,479,149), Region("slats",834,187,1227,356), Region("table",262,437,480,492)],
    14: [Region("lamp",340,94,779,127), Region("clothes",49,217,134,318),
         Region("island",400,396,538,460), Region("drawers",215,504,879,636)],
    19: [Region("orchids",360,144,920,530,.foliage)],
    20: [Region("window",183,100,229,315,.x), Region("ceiling",380,12,876,77),
         Region("bench",785,375,816,414), Region("weights",1010,340,1168,404)]
]
let gardens: [String: Region] = [
    "palm": Region("leaves",339,25,838,447,.foliage),
    "fig": Region("leaves",424,17,905,327,.foliage),
    "stairs": Region("leaves",155,10,802,241,.foliage),
    "border": Region("leaves",20,68,637,346,.foliage)
]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
struct Picture {
    let width, height: Int
    let luma: [Double]
    let pixels: [UInt8]
    init(_ path: URL) {
        guard let src = CGImageSourceCreateWithURL(path as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("Missing or invalid " + path.path) }
        let w = img.width, h = img.height
        var rgba = [UInt8](repeating: 0, count: w*h*4)
        rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w*4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { fail("Cannot decode " + path.path) }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w; height = h
        pixels = rgba
        var values = [Double](repeating: 0, count: w*h)
        for i in values.indices {
            values[i] = 0.2126*Double(rgba[4*i]) + 0.7152*Double(rgba[4*i+1]) + 0.0722*Double(rgba[4*i+2])
        }
        luma = values
    }
    // Use the same green, high-contrast edge mask for every frame in a sequence.
    // This is a visual proxy for the visible leaf boundary, not a material ID.
    func leafEdge(_ i: Int) -> Bool {
        let dx = luma[i+1] - luma[i-1]
        let dy = luma[i+width] - luma[i-width]
        guard dx*dx + dy*dy >= 32*32 else { return false }
        func green(_ p: Int) -> Bool {
            let g = Int(pixels[4*p+1])
            return g > Int(pixels[4*p])+3 && g > Int(pixels[4*p+2])+1
        }
        return green(i) || green(i-1) || green(i+1) || green(i-width) || green(i+width)
    }
}

struct Metrics {
    let reference: Picture
    let indices: [Int]
    let offset: Int
    var changed: [Bool]
    var peakRGB = 0, over8 = 0, over32 = 0
    var total = 0.0, peak = 0.0
    var edgePeak: Double?
    init(_ first: Picture, _ r: Region) {
        reference = first
        let w = first.width, h = first.height
        offset = r.edge == .x ? 1 : (r.edge == .y ? w : 0)
        let inset = r.edge == .foliage ? 1 : 0
        var selected = [Int]()
        for y in (r.y0*h/720 + inset)..<(r.y1*h/720 - inset) {
            for x in (r.x0*w/1280 + inset)..<(r.x1*w/1280 - inset) {
                let i = y*w+x
                if r.edge != .foliage || first.leafEdge(i) { selected.append(i) }
            }
        }
        guard !selected.isEmpty else { fail("No samples for \(r.name)") }
        indices = selected
        changed = [Bool](repeating: false, count: selected.count)
    }
    mutating func record(_ a: Picture, _ b: Picture) {
        guard a.width == b.width, a.height == b.height else { fail("Capture dimensions changed within a sequence") }
        var flow = 0.0, energy = 0.0
        for (slot, i) in indices.enumerated() {
            let delta = b.luma[i] - a.luma[i], d = abs(delta)
            total += d
            peak = max(peak, d)
            if d > 8 { over8 += 1 }
            if d > 32 { over32 += 1 }
            // Count each pixel once, even if it changes on several frames.
            for c in (4*i)..<(4*i+3) {
                if b.pixels[c] != reference.pixels[c] {
                    changed[slot] = true
                    peakRGB = max(peakRGB, abs(Int(b.pixels[c]) - Int(reference.pixels[c])))
                }
            }
            // Normal optical flow is an estimate. Illumination may bias it.
            if offset != 0 {
                let slope = (a.luma[i+offset] - a.luma[i-offset]) * 0.5
                if abs(slope) >= 16 { flow += slope*delta; energy += slope*slope }
            }
        }
        if energy > 0 { edgePeak = max(edgePeak ?? 0, abs(flow/energy)) }
    }
}

let args = CommandLine.arguments
guard args.count >= 4, let first = Int(args[2]), let last = Int(args[3]), first > 0, last > first else {
    fail("Usage: stability-check <capture-directory> <first-frame> <last-frame> [--full] [view ...]")
}
let directory = URL(fileURLWithPath: args[1])
let whole = args.dropFirst(4).contains("--full")
var selected = args.dropFirst(4).filter { $0 != "--full" }
// Prefer the manifest so a missing first frame cannot silently remove a lens.
// Support older captures that only contain numbered PNGs.
struct Manifest: Decodable {
    let build: String
    let width, height, samples: Int
    let angles: [String]
}
let metadata = directory.appendingPathComponent("capture.json")
let stamp = directory.appendingPathComponent("verified-build.txt")
var capture: Manifest?
if FileManager.default.fileExists(atPath: metadata.path) {
    guard let record = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: metadata)),
          record.samples >= last else { fail("Invalid capture metadata or frame range in " + metadata.path) }
    if FileManager.default.fileExists(atPath: stamp.path) {
        let verified = try? String(contentsOf: stamp, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard verified == record.build else { fail("Build ID mismatch in " + directory.path) }
    }
    capture = record
}
if selected.isEmpty {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    let suffix = String(format: "-%03d.png", first)
    let available = capture?.angles ?? names.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }
    selected = available.filter { whole || regions[Int($0) ?? 0] != nil || gardens[$0] != nil }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
guard !selected.isEmpty else { fail("No matching frame sequences in " + directory.path) }
print("view\tregion\tmeanAbsDeltaY\t%>8\t%>32\tmaxAbsDeltaY\tpeakEdgeDriftPx\tpixels\tchangedRGBvsFirst\tpeakRGBvsFirst")
for view in selected {
    guard !view.contains("/"), capture?.angles.contains(view) != false else { fail("Unknown view " + view) }
    let areas: [Region]
    if whole { areas = [Region("frame",0,0,1280,720)] }
    else if let leaves = gardens[view] { areas = [leaves] }
    else if let named = regions[Int(view) ?? 0] { areas = named }
    else { fail("No regions for view \(view)") }
    func load(_ index: Int) -> Picture {
        let filename = view + String(format: "-%03d.png", index)
        return autoreleasepool { Picture(directory.appendingPathComponent(filename)) }
    }
    var previous = load(first)
    if let capture, previous.width != capture.width || previous.height != capture.height {
        fail("PNG dimensions disagree with capture metadata for " + view)
    }
    if !whole && (previous.width < 320 || previous.width*9 != previous.height*16) {
        fail("Reference regions need a 16:9 image at least 320 pixels wide. Use --full for other sizes.")
    }
    var metrics = areas.map { Metrics(previous, $0) }
    for index in (first+1)...last {
        let current = load(index)
        for j in areas.indices { metrics[j].record(previous, current) }
        previous = current
    }
    for (r, m) in zip(areas, metrics) {
        let n = Double(m.indices.count) * Double(last-first)
        let values = [m.total/n, 100*Double(m.over8)/n, 100*Double(m.over32)/n, m.peak]
        let stats = values.map { String(format: "%.8f", $0) }.joined(separator: "\t")
        let shift = m.edgePeak.map { String(format: "%.5f", $0) } ?? "-"
        let changed = m.changed.filter { $0 }.count
        print("\(view)\t\(r.name)\t\(stats)\t\(shift)\t\(m.indices.count)\t\(changed)\t\(m.peakRGB)")
    }
}

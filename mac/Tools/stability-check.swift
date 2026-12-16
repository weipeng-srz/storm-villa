// Run on native 16:9 PNG sequences with a fixed simulation clock and a live camera.
// W=1280 H=720 N=24 STEPS=1 FREEZE=1 DT=.016 LEVEL=2 <CapeRain> --capture <dir> 1 6 9 10 11 14 19 20 palm fig stairs border
// swiftc -O mac/Tools/stability-check.swift -o .mac-build/stability-check
// .mac-build/stability-check <dir> 13 24     # compare frames 13 through 24 inclusive
// .mac-build/stability-check <dir> 1 24 --full  # entire frames at any aspect ratio
//
// Output is a tab-separated table, one row per analysed region:
//   view region meanAbsDeltaY %>8 %>32 maxAbsDeltaY peakEdgeDriftPx pixels changedRGBvsFirst peakRGBvsFirst
// peakEdgeDriftPx is the peak per-frame median edge displacement along the
// region's normal, in pixels, estimated by normalised cross-correlation of
// luminance profiles with parabolic subpixel refinement. It is linear for
// shifts within +/-min(8, span/3) px and "‑" when the region has no edge axis,
// a weak edge (contrast < 12) or an ambiguous correlation (< 0.60). The earlier
// per-pixel flow/energy ratio saturated near 1 px on hard edges; this estimator
// does not. Illumination changes still bias any optical estimate; treat it as
// a screening trend, not a calibration.
//
// The capture manifest and verified-build.txt are checked when capture.json is
// present. A non-development capture without verified-build.txt is an error; a
// PNG-only directory without capture.json is reported as unchecked on stderr.
// Without --full, views that have no named region are skipped and listed both
// on stderr and as a leading "# skipped" comment line in the TSV output; use
// --full to cover every captured view (including the frozen views 4 and
// courtGlass), or add named regions below.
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
func warn(_ message: String) {
    FileHandle.standardError.write(Data(("WARNING " + message + "\n").utf8))
}
let usage = "Usage: stability-check <capture-directory> <first-frame> <last-frame> [--full] [view ...]"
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

/// Subpixel displacement of a straight edge along its normal between two frames.
///
/// For `.x` every row of the region is a 1-D profile across x; for `.y` every
/// column is a profile across y. The profile's central difference (gradient)
/// is mean-centred and correlated at integer lags within +/-maxLag, so a hard
/// step has a sharp one-pixel peak instead of the broad plateau that intensity
/// correlation gives. The best lag is refined by a parabola through its
/// neighbours. Lines are weighted by gradient energy and combined with a
/// weighted median, so a moving foreground object on a few lines cannot
/// dominate the estimate. Positive values mean the edge in `b` moved towards
/// increasing x/y. Returns nil for non-edge regions, weak edges or when fewer
/// than three lines correlate above 0.60.
func edgeShift(_ a: Picture, _ b: Picture, _ r: Region) -> Double? {
    guard r.edge == .x || r.edge == .y else { return nil }
    let w = a.width, h = a.height
    let alongRows = r.edge == .x
    // Pad the profile by one pixel along the normal so the central difference
    // at the region boundary still sees the neighbouring pixel; without this a
    // hard edge that moves to the box edge loses its gradient peak.
    let x0 = alongRows ? max(0, r.x0*w/1280 - 1) : r.x0*w/1280
    let x1 = alongRows ? min(w, r.x1*w/1280 + 1) : r.x1*w/1280
    let y0 = alongRows ? r.y0*h/720 : max(0, r.y0*h/720 - 1)
    let y1 = alongRows ? r.y1*h/720 : min(h, r.y1*h/720 + 1)
    let len = alongRows ? x1-x0 : y1-y0
    let lines = alongRows ? Array(y0..<y1) : Array(x0..<x1)
    let maxLag = min(8, max(2, len/3))
    guard len >= 8, lines.count >= 3, maxLag >= 2 else { return nil }
    var samples: [(shift: Double, weight: Double)] = []
    for line in lines {
        var pa = [Double](repeating: 0, count: len)
        var pb = [Double](repeating: 0, count: len)
        var lo = Double.infinity, hi = -Double.infinity
        for k in 0..<len {
            let i = alongRows ? line*w + x0 + k : (y0 + k)*w + line
            pa[k] = a.luma[i]; pb[k] = b.luma[i]
            lo = min(lo, pa[k]); hi = max(hi, pa[k])
        }
        let contrast = hi - lo
        guard contrast >= 12 else { continue }
        var ga = [Double](repeating: 0, count: len)
        var gb = [Double](repeating: 0, count: len)
        var energy = 0.0
        for k in 1..<(len-1) {
            ga[k] = 0.5*(pa[k+1] - pa[k-1])
            gb[k] = 0.5*(pb[k+1] - pb[k-1])
            energy += ga[k]*ga[k]
        }
        guard energy >= 16 else { continue }
        var corr = [Double](repeating: -2, count: 2*maxLag + 1)
        for d in (-maxLag)...maxLag {
            let start = max(1, 1 - d), end = min(len - 1, len - 1 - d)
            let n = end - start
            guard n >= 5 else { continue }
            var sa = 0.0, sb = 0.0
            for k in start..<end { sa += ga[k]; sb += gb[k+d] }
            let ma = sa/Double(n), mb = sb/Double(n)
            var na = 0.0, nb = 0.0, dot = 0.0
            for k in start..<end {
                let da = ga[k] - ma, db = gb[k+d] - mb
                na += da*da; nb += db*db; dot += da*db
            }
            guard na > 1e-9, nb > 1e-9 else { continue }
            corr[d + maxLag] = dot / sqrt(na*nb)
        }
        var best = 0
        for index in corr.indices where corr[index] > corr[best] { best = index }
        guard corr[best] >= 0.60 else { continue }
        var shift = Double(best - maxLag)
        if best > 0 && best < corr.count - 1 {
            let left = corr[best-1], right = corr[best+1]
            let denom = left - 2*corr[best] + right
            if denom < -1e-9 {
                // Parabola through the three points; clamp to +/-1 lag so a flat
                // or noisy neighbourhood cannot extrapolate.
                let delta = 0.5*(left - right)/denom
                shift += max(-1, min(1, delta))
            }
        }
        samples.append((shift, energy))
    }
    guard samples.count >= 3 else { return nil }
    let sorted = samples.sorted { $0.shift < $1.shift }
    let total = sorted.reduce(0.0) { $0 + $1.weight }
    var acc = 0.0
    var median = sorted[sorted.count - 1].shift
    for sample in sorted {
        acc += sample.weight
        if acc >= total/2 { median = sample.shift; break }
    }
    return median
}

struct Metrics {
    let reference: Picture
    let region: Region
    let indices: [Int]
    var changed: [Bool]
    var peakRGB = 0, over8 = 0, over32 = 0
    var total = 0.0, peak = 0.0
    var edgePeak: Double?
    init(_ first: Picture, _ r: Region) {
        reference = first
        region = r
        let w = first.width, h = first.height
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
        }
        if let shift = edgeShift(a, b, region) {
            edgePeak = max(edgePeak ?? 0, abs(shift))
        }
    }
}

let args = CommandLine.arguments
if args.count >= 2, args[1] == "-h" || args[1] == "--help" {
    print(usage)
    print("Reads a capture directory (capture.json optional) and writes a TSV table to stdout.")
    print("--full analyses the whole frame for every captured view at any aspect ratio;")
    print("without it only views with named regions below are analysed and the rest are")
    print("listed as a '# skipped' comment line (and a stderr warning).")
    print("Exit codes: 0 success, 1 error (missing/invalid input, bad build marker, or no views).")
    exit(0)
}
guard args.count >= 4, let first = Int(args[2]), let last = Int(args[3]), first > 0, last > first else {
    fail(usage)
}
let directory = URL(fileURLWithPath: args[1])
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
    fail("Capture directory not found: " + directory.path)
}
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
    // Captures normally live in mac/Proof/cr-<id>/<label>; if the parent is a
    // build directory, its identifier must agree with the record.
    let parent = directory.deletingLastPathComponent().lastPathComponent
    if parent.hasPrefix("cr-") && parent.count == 19 && record.build != "development" {
        guard record.build == parent else {
            fail("Build ID \(record.build) disagrees with build directory \(parent) in \(directory.path)")
        }
    }
    if FileManager.default.fileExists(atPath: stamp.path) {
        let verified = try? String(contentsOf: stamp, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard verified == record.build else {
            fail("Build ID mismatch in \(directory.path): verified-build.txt and capture.json disagree")
        }
    } else if record.build == "development" {
        warn("development capture has no verified-build.txt; build identity is not proven")
    } else {
        fail("Missing verified-build.txt in \(directory.path) for build \(record.build). "
             + "Capture through review.sh/benchmark.sh so the build marker is written.")
    }
    capture = record
} else {
    warn("no capture.json in \(directory.path); build ID, dimensions and frame range are unchecked (PNG-only capture)")
}
let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
let suffix = String(format: "-%03d.png", first)
let available = capture?.angles ?? names.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }
func sortedViews(_ list: [String]) -> [String] {
    list.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
// No named region means no edge-box or foliage analysis without --full.
let analysable = available.filter { whole || regions[Int($0) ?? 0] != nil || gardens[$0] != nil }
let skippedNoRegion: [String]
let notSelected: [String]
if selected.isEmpty {
    selected = sortedViews(analysable)
    skippedNoRegion = whole ? [] : sortedViews(available.filter { !analysable.contains($0) })
    notSelected = []
} else {
    skippedNoRegion = []
    notSelected = sortedViews(available.filter { !selected.contains($0) })
}
guard !selected.isEmpty else {
    fail("No matching frame sequences in " + directory.path
         + (skippedNoRegion.isEmpty ? "" : "; without --full these views have no named region: " + skippedNoRegion.joined(separator: " ")))
}
if !skippedNoRegion.isEmpty {
    warn("without --full, skipped \(skippedNoRegion.count) captured view(s) with no named region: "
         + skippedNoRegion.joined(separator: " ") + ". Use --full to analyse the whole frame.")
}
if !notSelected.isEmpty {
    warn("not selected, so not analysed: " + notSelected.joined(separator: " "))
}
FileHandle.standardError.write(Data(("stability-check: analysing \(selected.count) view(s)"
    + (whole ? " (whole frame)" : " (named regions)") + "; skipped without --full: \(skippedNoRegion.count)"
    + "; not selected: \(notSelected.count)\n").utf8))
print("view\tregion\tmeanAbsDeltaY\t%>8\t%>32\tmaxAbsDeltaY\tpeakEdgeDriftPx\tpixels\tchangedRGBvsFirst\tpeakRGBvsFirst")
for view in selected {
    guard !view.contains("/"), capture?.angles.contains(view) != false else { fail("Unknown view " + view) }
    let areas: [Region]
    if whole { areas = [Region("frame",0,0,1280,720)] }
    else if let leaves = gardens[view] { areas = [leaves] }
    else if let named = regions[Int(view) ?? 0] { areas = named }
    else { fail("No regions for view \(view) without --full; add named regions or use --full") }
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
if !skippedNoRegion.isEmpty {
    print("# skipped without --full (no named region; use --full for whole-frame statistics): "
          + skippedNoRegion.joined(separator: " "))
}

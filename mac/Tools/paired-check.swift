// Runs two independent copies of the same signed scene on one GPU. A and B
// see identical simulated frames, in alternating AB BA order. The two worlds
// cannot share mutable BLAS, visibility, histories, weather or lamp caches.
// This measures work per frame. It deliberately does not report display FPS.
//
// Outputs: pairs.json (per-pair deltas, block statistics, visual diff metrics),
// frames.csv (raw pair samples plus per-pair delta columns), control/<view>.png
// and candidate/<view>.png (SAVE!=0), diff/<view>.png (amplified per-channel
// absolute difference, SAVE!=0), diff.json (it) and meta.json (008).
// Visual guardrails (010): per-view mean/percentile differences, local tile
// differences, new-surface / reflection-loss indicators, edge-energy ratio
// (stable blur) and hot tiles. They are reported; set VISUAL_ENFORCE=1 to make
// any flagged view fail the run after writing outputs.
import Foundation
import AppKit
import Metal
import CryptoKit
import Darwin

private typealias Report = [String:Any]

private struct Assets:Decodable {
    let id,source:String
    let inputs:[String:String]?
    let resources:[String:String]
}
private struct Branch {
    let engine:Renderer, player:Player, image:MTLTexture
    init(_ gpu:MTLDevice,_ root:URL,_ source:String,_ quality:Int,_ disabled:[String])throws {
        for flag in disabled {setenv(flag,"1",1)}
        defer {for flag in disabled {unsetenv(flag)}}
        let environment=ProcessInfo.processInfo.environment
        for flag in disabled where environment[flag] != "1" {throw Failure("Cannot toggle "+flag)}
        let world=try World(gpu,path:root)
        engine=try Renderer(world,source:source)
        player=try Player(at:root)
        player.settings.quality=quality
        player.settings.lightning=false
        player.settings.renderScale=1
        image=try texture(gpu,1920,1080,.bgra8Unorm,"Paired exposure",usage:[.shaderRead,.shaderWrite],shared:true)
    }
    func snap(_ view:Int,_ rain:Float) throws {
        player.settings.rain=rain
        guard player.action("snap",view-1) else{throw Failure("Unknown view \(view)")}
        player.setTime(4.735)
    }
    func step()throws->Sample {
        let before=DispatchTime.now().uptimeNanoseconds
        let cpu=clock()
        let dt:Float=1/60
        player.advance(dt)
        let gpu=try engine.draw(player,dt,to:image,sync:true)
        guard gpu>0,gpu.isFinite else{throw Failure("Missing GPU timing")}
        let time=1000*Double(clock()-cpu)/Double(CLOCKS_PER_SEC)
        let wall=Double(DispatchTime.now().uptimeNanoseconds-before)*1e-6
        return Sample(gpu:gpu,cpu:time,wall:wall,tri:engine.lastTriangles,draws:engine.lastDrawCalls,
                      drops:engine.lastRainParticles,refit:engine.lastRefitTriangles)
    }
}
private struct Sample {
    let gpu,cpu,wall:Double
    let tri,draws,drops,refit:Int
    var csv:String {"\(gpu),\(cpu),\(wall),\(tri),\(draws),\(drops),\(refit)"}
}
private struct Pair {
    let a,b:Sample
    var deltaGpu:Double {b.gpu-a.gpu}
    var deltaCpu:Double {b.cpu-a.cpu}
    var deltaWall:Double {b.wall-a.wall}
}

private func mean(_ values:[Double])->Double {values.isEmpty ? 0 : values.reduce(0,+)/Double(values.count)}
private func median(_ values:[Double])->Double {
    guard !values.isEmpty else{return 0}
    let v=values.sorted()
    return 0.5*(v[(v.count-1)/2]+v[v.count/2])
}
private func stdev(_ values:[Double])->Double {
    guard values.count>1 else{return 0}
    let m=mean(values)
    return sqrt(values.reduce(0){$0+($1-m)*($1-m)}/Double(values.count-1))
}
private func quantile(_ values:[Double],_ p:Int)->Double {
    guard !values.isEmpty else{return 0}
    let v=values.sorted()
    return v[(v.count*p-1)/100]
}
private func distribution(_ values:[Double])->[String:Any] {
    guard !values.isEmpty else{return ["count":0]}
    return ["count":values.count,"mean":mean(values),"min":values.min()!,"p25":quantile(values,25),
            "median":median(values),"p75":quantile(values,75),"p95":quantile(values,95),
            "max":values.max()!,"stdev":stdev(values),"range":values.max()!-values.min()!,
            "negativeCount":values.filter{$0<0}.count,"positiveCount":values.filter{$0>0}.count]
}

private func stats(_ points:[Pair])->[String:Any] {
    func summary(_ column:[Sample])->[String:Any] {
        ["gpuMeanMs":mean(column.map(\.gpu)), "gpuMedianMs":median(column.map(\.gpu)),
         "gpuStdevMs":stdev(column.map(\.gpu)),
         "cpuMeanMs":mean(column.map(\.cpu)), "wallMeanMs":mean(column.map(\.wall)),
         "draws":mean(column.map{Double($0.draws)}), "triangles":mean(column.map{Double($0.tri)}),
         "rain":mean(column.map{Double($0.drops)}), "refit":mean(column.map{Double($0.refit)})]
    }
    let raw=points.map{$0.b.gpu-$0.a.gpu}
    // Compare adjacent pairs as well, so both sides have gone first.
    let blocks=stride(from:0,to:points.count,by:2).map{(raw[$0]+raw[$0+1])*0.5}
    let control=points.map(\.a), candidate=points.map(\.b)
    let cMean=mean(control.map(\.gpu)), bMean=mean(candidate.map(\.gpu))
    return ["pairs":points.count,"control":summary(control),"candidate":summary(candidate),
            "medianDeltaGpuMs":median(raw),"meanDeltaGpuMs":mean(raw),
            "abbaBlocks":blocks.count,"medianBlockDeltaMs":median(blocks),
            "fasterBlocks":blocks.filter{$0<0}.count,
            "rainMismatchPairs":points.filter{$0.a.drops != $0.b.drops}.count,
            // P1 005: per-pair delta and fluctuation range for each cost column.
            "deltaGpuMs":distribution(raw),
            "deltaCpuMs":distribution(points.map{$0.b.cpu-$0.a.cpu}),
            "deltaWallMs":distribution(points.map{$0.b.wall-$0.a.wall}),
            "blockDeltaGpuMs":distribution(blocks),
            "candidateVsControlGpuPct":cMean>0 ? 100*(bMean-cMean)/cMean : 0,
            "rawDeltaGpuMs":raw,
            "blockDeltaGpuValues":blocks]
}

// Amplified per-channel |B-A| image and local difference statistics (P1 010).
private let visualThresholds:[String:Any]=[
    "changedOver10Pct":1.0,          // % of pixels with max channel diff > 10
    "changedOver24Pct":0.2,          // % of pixels with max channel diff > 24
    "newSurfacePct":0.05,            // % of pixels that flip bright<->dark strongly
    "reflectionLossPct":1.0,         // % of bright control pixels losing >32 luma
    "edgeRatioMin":0.80,             // candidate/control edge gradient energy
    "edgeRatioMax":1.30,
    "tileMeanMax":8.0,               // worst 120x120 tile mean max-channel diff (8-bit units)
    "hotTileMean":4.0                // a "hot" tile has mean diff above this
]
private func diffStats(_ control:[UInt8],_ candidate:[UInt8],_ w:Int,_ h:Int)->(Report,[UInt8]) {
    let n=w*h
    var histogram=[Int](repeating:0,count:256)
    var sumAbsR=0,sumAbsG=0,sumAbsB=0,sumAbsY=0.0
    var brightControl=0,reflectionLoss=0,reflectionGain=0
    var brightToDark=0,darkToBright=0
    var yControl=[Float](repeating:0,count:n),yCandidate=[Float](repeating:0,count:n)
    let tilesX=16,tilesY=9
    var tileSum=[Double](repeating:0,count:tilesX*tilesY)
    var diff=[UInt8](repeating:255,count:n*4)
    for i in 0..<n {
        let p=i*4
        let b0=Int(control[p]),g0=Int(control[p+1]),r0=Int(control[p+2])
        let b1=Int(candidate[p]),g1=Int(candidate[p+1]),r1=Int(candidate[p+2])
        let dr=abs(r1-r0),dg=abs(g1-g0),db=abs(b1-b0),md=max(dr,dg,db)
        histogram[md]+=1
        sumAbsR+=dr;sumAbsG+=dg;sumAbsB+=db
        let y0=0.2126*Float(r0)+0.7152*Float(g0)+0.0722*Float(b0)
        let y1=0.2126*Float(r1)+0.7152*Float(g1)+0.0722*Float(b1)
        yControl[i]=y0;yCandidate[i]=y1
        sumAbsY+=Double(abs(y0-y1))
        if y0>=160 {
            brightControl+=1
            if y1<y0-32 {reflectionLoss+=1}
            if y1>y0+32 {reflectionGain+=1}
        }
        if y0>40 && y1<0.35*y0 && md>24 {brightToDark+=1}
        if y0<=80 && y1>y0+40 {darkToBright+=1}
        diff[p]=UInt8(min(255,db*8));diff[p+1]=UInt8(min(255,dg*8));diff[p+2]=UInt8(min(255,dr*8));diff[p+3]=255
        let tx=(i%w)*tilesX/w,ty=(i/w)*tilesY/h
        tileSum[ty*tilesX+tx]+=Double(md)
    }
    func fromHistogram(_ pct:Int)->Int {
        let rank=(n*pct-1)/100
        var seen=0
        for value in 0..<256 {
            seen+=histogram[value]
            if seen>rank {return value}
        }
        return 255
    }
    var maxDiff=0
    for value in stride(from:255,through:0,by:-1) where histogram[value]>0 {maxDiff=value;break}
    func over(_ threshold:Int)->Int { histogram[(threshold+1)...].reduce(0,+) }
    var edgeControl=0.0,edgeCandidate=0.0,detailControl=0.0,detailCandidate=0.0
    for y in 1..<(h-1) {
        for x in 1..<(w-1) {
            let i=y*w+x
            let dxC=Double(yControl[i+1]-yControl[i-1]),dyC=Double(yControl[i+w]-yControl[i-w])
            let dxT=Double(yCandidate[i+1]-yCandidate[i-1]),dyT=Double(yCandidate[i+w]-yCandidate[i-w])
            let gC=sqrt(dxC*dxC+dyC*dyC),gT=sqrt(dxT*dxT+dyT*dyT)
            if gC>=30 {edgeControl+=gC;edgeCandidate+=gT}
            detailControl+=Double(abs(yControl[i]-0.25*(yControl[i+1]+yControl[i-1]+yControl[i+w]+yControl[i-w])))
            detailCandidate+=Double(abs(yCandidate[i]-0.25*(yCandidate[i+1]+yCandidate[i-1]+yCandidate[i+w]+yCandidate[i-w])))
        }
    }
    let tileArea=Double(w*h)/Double(tilesX*tilesY)
    var tileMeans=[Double](repeating:0,count:tileSum.count)
    for i in tileMeans.indices {tileMeans[i]=tileSum[i]/tileArea}
    var worstTile=0
    for i in tileMeans.indices where tileMeans[i]>tileMeans[worstTile] {worstTile=i}
    let hotTiles=tileMeans.filter{$0>4.0}.count
    let edgeRatio:Any=edgeControl>300 ? edgeCandidate/edgeControl : NSNull()
    let detailRatio:Any=detailControl>Double(n)*0.05 ? detailCandidate/detailControl : NSNull()
    let changed10Pct=100*Double(over(10))/Double(n)
    let changed24Pct=100*Double(over(24))/Double(n)
    let severe48Pct=100*Double(over(48))/Double(n)
    let newSurfacePct=100*Double(brightToDark+darkToBright)/Double(n)
    let reflectionLossPct=100*Double(reflectionLoss)/Double(max(1,brightControl))
    let reflectionGainPct=100*Double(reflectionGain)/Double(max(1,brightControl))
    var flags=[String]()
    func threshold(_ key:String)->Double {visualThresholds[key] as? Double ?? 0}
    if changed10Pct>threshold("changedOver10Pct") {flags.append("local-diff")}
    if changed24Pct>threshold("changedOver24Pct") {flags.append("severe-diff")}
    if newSurfacePct>threshold("newSurfacePct") {flags.append("new-surface")}
    if reflectionLossPct>threshold("reflectionLossPct") {flags.append("reflection-loss")}
    if let ratio=edgeRatio as? Double {
        if ratio<threshold("edgeRatioMin") {flags.append("stable-blur")}
        if ratio>threshold("edgeRatioMax") {flags.append("edge-edge-jump")}
    }
    if tileMeans[worstTile]>threshold("tileMeanMax") {flags.append("local-tile")}
    let report:Report=[
        "width":w,"height":h,"pixels":n,
        "meanAbsRgb":Double(sumAbsR+sumAbsG+sumAbsB)/Double(3*n),
        "meanAbsY":sumAbsY/Double(n),
        "maxChannelDiff":maxDiff,
        "maxChannelDiffP50":fromHistogram(50),"maxChannelDiffP95":fromHistogram(95),
        "maxChannelDiffP99":fromHistogram(99),
        "changedOver4Pct":100*Double(over(4))/Double(n),
        "changedOver10Pct":changed10Pct,"changedOver24Pct":changed24Pct,"changedOver48Pct":severe48Pct,
        "brightToDarkPct":100*Double(brightToDark)/Double(n),
        "darkToBrightPct":100*Double(darkToBright)/Double(n),
        "newSurfacePct":newSurfacePct,
        "reflectionLossPct":reflectionLossPct,"reflectionGainPct":reflectionGainPct,
        "brightControlPixels":brightControl,
        "edgeRatio":edgeRatio,"detailRatio":detailRatio,
        "tileMeanMax":tileMeans[worstTile],"hotTiles":hotTiles,
        "worstTile":["column":worstTile%tilesX,"row":worstTile/tilesX,
                     "x":(worstTile%tilesX)*w/tilesX,"y":(worstTile/tilesX)*h/tilesY,
                     "meanDiff":tileMeans[worstTile]],
        "tileGrid":[tilesX,tilesY],
        "flags":flags,"ok":flags.isEmpty
    ]
    return (report,diff)
}

private func textureBytes(_ texture:MTLTexture)->[UInt8] {
    let w=texture.width,h=texture.height
    var bytes=[UInt8](repeating:0,count:w*h*4)
    texture.getBytes(&bytes,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
    return bytes
}
private func savePNG(_ bytes:[UInt8],_ w:Int,_ h:Int,to url:URL)throws {
    let source=try checked(CGDataProvider(data:Data(bytes) as CFData),"Pixel data")
    let space=CGColorSpace(name:CGColorSpace.sRGB)!
    let info=CGBitmapInfo.byteOrder32Little.union(.init(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
    let cg=try checked(CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:space,bitmapInfo:info,provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent),"Diff image")
    let data=try checked(NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]),"Diff encoding")
    try data.write(to:url,options:.atomic)
}

@main private enum Comparison {
    static func main(){
        do {try run()} catch {fputs("paired-check: \(error)\n",stderr);exit(1)}
    }
    static func run()throws {
        let args=CommandLine.arguments
        guard args.count==3 else{throw Failure("Expected Resources output-dir")}
        let env=ProcessInfo.processInfo.environment
        let fm=FileManager.default
        let root=URL(fileURLWithPath:args[1]),out=URL(fileURLWithPath:args[2])
        let input=try Data(contentsOf:root.appendingPathComponent("build.json"))
        let build=try JSONDecoder().decode(Assets.self,from:input)
        let shader=try Data(contentsOf:root.appendingPathComponent("lighting.metal"))
        let hash=SHA256.hash(data:shader).map{String(format:"%02x",$0)}.joined()
        guard build.id==env["EXPECTED_BUILD"],hash==build.resources["Resources/lighting.metal"],
              let source=String(data:shader,encoding:.utf8) else {throw Failure("Build or shader mismatch")}
        let views=try (env["VIEWS"] ?? "1,2,3,6,9,16").split(separator:",").map{ s -> Int in
            guard let view=Int(s),(1...20).contains(view) else{throw Failure("Invalid view")}
            return view
        }
        guard !views.isEmpty,views.count==Set(views).count,
              let count=Int(env["PAIRS"] ?? "48"),(4...500).contains(count),count%2==0,
              let warm=Int(env["WARMUP_FRAMES"] ?? "54"),(0...360).contains(warm),
              let level=Int(env["LEVEL"] ?? "2"),(0...3).contains(level),
              let rain=Float(env["RAIN"] ?? "1"),(0...2).contains(rain)
        else{throw Failure("Invalid options or uneven pair count")}
        // Only switches the renderer actually reads. CAPE_FULL_REFIT was never
        // implemented; reject it instead of silently comparing identical work.
        let toggles=["CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE",
                     "CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE"]
        let flags=(env["CONTROL"] ?? "CAPE_NO_STILL,CAPE_NO_ROOM_CACHE").split(separator:",").map(String.init)
        guard flags.allSatisfy(toggles.contains),!flags.isEmpty,Set(flags).count==flags.count else {
            throw Failure("Use CONTROL with known switches: "+toggles.joined(separator:","))
        }
        for key in env.keys {
            if key.hasPrefix("CAPE_") && key != "CAPE_RESOURCES" && !toggles.contains(key) && key != "CONTROL" {
                throw Failure("Unsupported or misplaced switch \(key). Use CONTROL for switches.")
            }
        }
        guard !toggles.contains(where:{env[$0] != nil}) else {throw Failure("Use CONTROL for switches")}
        if flags.contains("CAPE_NO_ROOM_CACHE") &&
            !fm.fileExists(atPath:root.appendingPathComponent("room-bounds.json").path) {
            throw Failure("CAPE_NO_ROOM_CACHE has no effect: Resources/room-bounds.json is absent")
        }
        guard !fm.fileExists(atPath:out.path) else{throw Failure("Output already exists")}
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"No Metal device")
        let proc=ProcessInfo.processInfo
        let a=try Branch(gpu,root,source,level,flags)
        let b=try Branch(gpu,root,source,level,[])
        let save=env["SAVE"] != "0"
        let enforce=env["VISUAL_ENFORCE"] == "1"
        try fm.createDirectory(at:out,withIntermediateDirectories:true)
        if save {for k in ["control","candidate","diff"] {try fm.createDirectory(at:out.appendingPathComponent(k),withIntermediateDirectories:false)}}
        let cols=["gpu_ms","cpu_ms","wall_ms","triangles","draws","rain","refit"]
        var csv="view,frame,time_s,order,thermal,"+["a_","b_"].flatMap{p in cols.map{p+$0}}.joined(separator:",")+",delta_gpu_ms,delta_cpu_ms,delta_wall_ms\n"
        var all=[Pair](),results=[[String:Any]](),visualViews=[[String:Any]]()
        var visualOK=true
        let start=ISO8601DateFormatter().string(from:Date())
        for view in views {
            try a.snap(view,rain)
            try b.snap(view,rain)
            var pairs=[Pair]()
            for frame in 0..<(warm+count) {
                try autoreleasepool {
                    let first=frame%2==0
                    let pair:Pair
                    if first {pair=Pair(a:try a.step(),b:try b.step())}
                    else {let sample=try b.step();pair=Pair(a:try a.step(),b:sample)}
                    guard a.player.time==b.player.time && a.player.state.entry==b.player.state.entry &&
                          a.engine.previous==b.engine.previous else{throw Failure("Camera mismatch")}
                    if frame>=warm {
                        pairs.append(pair)
                        let order=first ? "AB":"BA"
                        csv+="\(view),\(frame),\(a.player.time),\(order),\(proc.thermalState.rawValue),"+pair.a.csv+","+pair.b.csv
                        csv+=String(format:",%.4f,%.4f,%.4f",pair.deltaGpu,pair.deltaCpu,pair.deltaWall)+"\n"
                    }
                }
            }
            // Same last frame on both sides. Save PNGs and compare pixels (010).
            let controlBytes=textureBytes(a.image), candidateBytes=textureBytes(b.image)
            let (diff, diffBytes)=diffStats(controlBytes,candidateBytes,a.image.width,a.image.height)
            if save {
                try saveFrame(a.image,to:out.appendingPathComponent("control/\(view).png"))
                try saveFrame(b.image,to:out.appendingPathComponent("candidate/\(view).png"))
                try savePNG(diffBytes,a.image.width,a.image.height,to:out.appendingPathComponent("diff/\(view).png"))
            }
            all+=pairs
            var result=stats(pairs)
            result["view"]=view
            result["visual"]=diff
            results.append(result)
            var visualEntry=diff
            visualEntry["view"]=view
            visualEntry["diffImage"]=save ? "diff/\(view).png" : NSNull()
            visualViews.append(visualEntry)
            if diff["ok"] as? Bool != true {visualOK=false}
            print("View",view,"GPU median block delta ms",result["medianBlockDeltaMs"]!,
                  "visual",diff["ok"] as? Bool == true ? "OK" : (diff["flags"] as? [String] ?? []).joined(separator:","))
        }
        let scene=MeasureMeta.scene(root,stamp:MeasureMeta.stamp(root))
        let visualReport:Report=[
            "thresholds":visualThresholds,
            "method":"Amplified per-channel |B-A| image (x8, BGRA) of the last rendered frame per view. Metrics are 8-bit display-referred. Flags are guardrails for review, not a perceptual score. changedOver10/24: percent of pixels whose max channel difference exceeds the threshold. newSurface: strong bright<->dark flips. reflectionLoss: bright control pixels losing more than 32 luma. edgeRatio: candidate/control luma gradient energy on control edges (blur below min, edge jump above max). tileMeanMax/hotTiles: 16x9 grid over the image; grid size is encoded in tileGrid. VISUAL_ENFORCE=1 exits 1 when any view has flags.",
            "enforced":enforce,"ok":visualOK,"views":visualViews
        ]
        let metadata:[String:Any]=[
            "build":build.id,"source":build.source,"shaderSHA256":hash,
            "gpu":gpu.name,"thermalEnd":proc.thermalState.rawValue,"created":start,
            "width":1920,"height":1080,"quality":level,"warmupPairsPerView":warm,
            "controlFlags":flags,"availableControlFlags":toggles,
            "rain":rain,"initialTime":4.735,"step":1.0/60.0,"views":views,
            "visual":visualReport,
            "method":"Two independent worlds. AB then BA. Delta = candidate minus control. GPU command times, not a throughput benchmark. Per-pair delta columns are appended to frames.csv; deltaGpuMs/blockDeltaGpuMs distributions are in each view and the overall summary.",
            "summary":stats(all),"segments":results]
        let meta:Report=[
            "schema":MeasureMeta.schema,"tool":"paired-check","toolVersion":1,
            "created":start,"build":build.id,"buildSource":build.source,
            "buildInputs":["count":build.inputs?.count ?? 0],
            "scene":scene,"resources":root.path,"host":MeasureMeta.host(gpu.name),
            "measurement":[
                "outputWidth":1920,"outputHeight":1080,"inputWidth":1920,"inputHeight":1080,
                "scale":1,"quality":level,"targetFPS":NSNull(),
                "weather":["rain":rain],"lightning":false,
                "features":["controlFlags":flags.joined(separator:","),"available":toggles],
                "warmupPairsPerView":warm,"pairsPerView":count,"views":views,
                "renderer":"offscreen-sync","clock":"CLOCK_UPTIME_RAW"
            ] as Report
        ]
        try csv.write(to:out.appendingPathComponent("frames.csv"),atomically:true,encoding:.utf8)
        try JSONSerialization.data(withJSONObject:metadata,options:[.prettyPrinted,.sortedKeys])
            .write(to:out.appendingPathComponent("pairs.json"),options:.atomic)
        try JSONSerialization.data(withJSONObject:visualReport,options:[.prettyPrinted,.sortedKeys])
            .write(to:out.appendingPathComponent("diff.json"),options:.atomic)
        try MeasureMeta.write(meta,to:out.appendingPathComponent("meta.json"))
        print(build.id,all.count,"matched frames / branch")
        if !visualOK {
            let flagged=visualViews.filter{($0["ok"] as? Bool) != true}.map{ "\($0["view"] ?? "?")" }
            print("Visual guardrails flagged views",flagged.joined(separator:","),"enforced",enforce)
            if enforce {exit(1)}
        }
    }
}

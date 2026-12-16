// Runs two independent copies of the same signed scene on one GPU. A and B
// see identical simulated frames, in alternating AB BA order. The two worlds
// cannot share mutable BLAS, visibility, histories, weather or lamp caches.
// This measures work per frame. It deliberately does not report display FPS.
import Foundation
import Metal
import CryptoKit
import Darwin

private struct Assets:Decodable {
    let id,source:String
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
}
private func stats(_ points:[Pair])->[String:Any] {
    func mean(_ values:[Double])->Double {values.reduce(0,+)/Double(values.count)}
    func median(_ values:[Double])->Double {
        let v=values.sorted()
        return 0.5*(v[(v.count-1)/2]+v[v.count/2])
    }
    func summary(_ column:[Sample])->[String:Any] {
        ["gpuMeanMs":mean(column.map(\.gpu)), "gpuMedianMs":median(column.map(\.gpu)),
         "cpuMeanMs":mean(column.map(\.cpu)), "wallMeanMs":mean(column.map(\.wall)),
         "draws":mean(column.map{Double($0.draws)}), "triangles":mean(column.map{Double($0.tri)}),
         "rain":mean(column.map{Double($0.drops)}), "refit":mean(column.map{Double($0.refit)})]
    }
    let raw=points.map{$0.b.gpu-$0.a.gpu}
    // Compare adjacent pairs as well, so both sides have gone first.
    let blocks=stride(from:0,to:points.count,by:2).map{(raw[$0]+raw[$0+1])*0.5}
    return ["pairs":points.count,"control":summary(points.map(\.a)),"candidate":summary(points.map(\.b)),
            "medianDeltaGpuMs":median(raw),"meanDeltaGpuMs":mean(raw),
            "abbaBlocks":blocks.count,"medianBlockDeltaMs":median(blocks),
            "fasterBlocks":blocks.filter{$0<0}.count,
            "rainMismatchPairs":points.filter{$0.a.drops != $0.b.drops}.count]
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
        let toggles=["CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE",
                     "CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE","CAPE_FULL_REFIT"]
        let flags=(env["CONTROL"] ?? "CAPE_NO_STILL,CAPE_NO_ROOM_CACHE").split(separator:",").map(String.init)
        guard flags.allSatisfy(toggles.contains),!flags.isEmpty,Set(flags).count==flags.count,
              !toggles.contains(where:{env[$0] != nil}) else {throw Failure("Use CONTROL for switches")}
        guard !fm.fileExists(atPath:out.path) else{throw Failure("Output already exists")}
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"No Metal device")
        let proc=ProcessInfo.processInfo
        let a=try Branch(gpu,root,source,level,flags)
        let b=try Branch(gpu,root,source,level,[])
        let save=env["SAVE"] != "0"
        try fm.createDirectory(at:out,withIntermediateDirectories:true)
        if save {for k in ["control","candidate"] {try fm.createDirectory(at:out.appendingPathComponent(k),withIntermediateDirectories:false)}}
        let cols=["gpu_ms","cpu_ms","wall_ms","triangles","draws","rain","refit"]
        var csv="view,frame,time_s,order,thermal,"+["a_","b_"].flatMap{p in cols.map{p+$0}}.joined(separator:",")+"\n"
        var all=[Pair](),results=[[String:Any]]()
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
                        csv+="\(view),\(frame),\(a.player.time),\(order),\(proc.thermalState.rawValue),"+pair.a.csv+","+pair.b.csv+"\n"
                    }
                }
            }
            if save {
                try saveFrame(a.image,to:out.appendingPathComponent("control/\(view).png"))
                try saveFrame(b.image,to:out.appendingPathComponent("candidate/\(view).png"))
            }
            all+=pairs
            var result=stats(pairs)
            result["view"]=view
            results.append(result)
            print("View",view,"GPU median block delta ms",result["medianBlockDeltaMs"]!)
        }
        let metadata:[String:Any]=[
            "build":build.id,"source":build.source,"shaderSHA256":hash,
            "gpu":gpu.name,"thermalEnd":proc.thermalState.rawValue,"created":start,
            "width":1920,"height":1080,"quality":level,"warmupPairsPerView":warm,"controlFlags":flags,
            "rain":rain,"initialTime":4.735,"step":1.0/60.0,"views":views,
            "method":"Two independent worlds. AB then BA. Delta = candidate minus control. GPU command times, not a throughput benchmark.",
            "summary":stats(all),"segments":results]
        try csv.write(to:out.appendingPathComponent("frames.csv"),atomically:true,encoding:.utf8)
        try JSONSerialization.data(withJSONObject:metadata,options:[.prettyPrinted,.sortedKeys])
            .write(to:out.appendingPathComponent("pairs.json"),options:.atomic)
        print(build.id,all.count,"matched frames / branch")
    }
}

// Development tool only. Compile via pass-timing.mjs, never with production Renderer.swift.
// W=1920 H=1080 LEVEL=2 VIEWS=1,2,3,6,9 WARMUP_FRAMES=24 FRAMES=60 PASS_MODE=auto
// FRAMES is per view. PASS_MODE can also force counter or split.
// SCALE defaults to 1 (native). SCALE=0.5...1 enables the MetalFX path, adding
// magnify (spatial filter) and copy (tail blit) stages; LEVEL=0/1 are supported.
// WARMUP_FRAMES=0 samples the first frame after the camera snap (cut-frame cost).
// SNAP_KEEP_TIME=1 keeps the player clock instead of setTime(4.735), separating
// a normal camera cut from a time-jump resync.
import Foundation
import Metal
import CryptoKit

enum PassStage: String, CaseIterable {
    case bend, refit, tlas, rings, opaque, gather, filter, illumination, rain, glass, film, temporal, halation, develop, magnify, copy
}

private struct CounterFault: Error, CustomStringConvertible {
    let description: String
    init(_ detail: String) { description = detail }
}

struct PassSpan {
    let stage: PassStage
    let encoder: String
    let start, end: UInt64

    static func decode(_ data: Data, labels: [(PassStage,String)], after: UInt64) throws -> [PassSpan] {
        let width=MemoryLayout<MTLCounterResultTimestamp>.stride
        guard !labels.isEmpty, data.count==labels.count*2*width else {
            throw CounterFault("Incomplete Metal counter data")
        }
        return try data.withUnsafeBytes { bytes in
            func tick(_ i: Int) -> UInt64 {
                bytes.loadUnaligned(fromByteOffset:i*width,as:MTLCounterResultTimestamp.self).timestamp
            }
            return try labels.enumerated().map { i,entry in
                let start=tick(i*2), end=tick(i*2+1)
                // The command queue is synchronous across frames. A stale
                // slot from a different set of active passes must be rejected.
                guard start>0, start>=after, end>=start, end != UInt64.max else {
                    throw CounterFault("Invalid GPU counter at \(entry.0.rawValue) \(entry.1)")
                }
                return PassSpan(stage:entry.0,encoder:entry.1,start:start,end:end)
            }
        }
    }

    // Vertex and fragment execution can overlap. Merge intervals within each
    // stage only, leaving inter-stage overlap visible in the raw timestamps.
    static func durations(_ spans: [PassSpan], msPerTick: Double) -> [PassStage:Double] {
        Dictionary(grouping:spans,by:\.stage).mapValues { intervals in
            var latest: UInt64 = 0, total: UInt64 = 0
            for interval in intervals.sorted(by:{ $0.start < $1.start }) where interval.end > latest {
                total += interval.end - max(interval.start,latest)
                latest = interval.end
            }
            return Double(total) * msPerTick
        }
    }
}

final class PassClock {
    let buffer: MTLCounterSampleBuffer?
    var last = [PassSpan]()
    private let device: MTLDevice
    private let startGPU, startNS: UInt64

    init(_ device: MTLDevice, counters: Bool) throws {
        self.device=device
        if counters {
            guard device.supportsCounterSampling(.atStageBoundary),
                  let set=device.counterSets?.first(where:{$0.name == MTLCommonCounterSet.timestamp.rawValue})
            else {throw CounterFault("Timestamp counter or stage boundaries unavailable")}
            let d=MTLCounterSampleBufferDescriptor()
            d.counterSet=set
            d.label="Cape Rain GPU stage timestamps"
            d.sampleCount=128
            d.storageMode = .shared
            do {buffer=try device.makeCounterSampleBuffer(descriptor:d)}
            catch {throw CounterFault("Counter creation failed: \(error)")}
        } else {buffer=nil}
        startGPU=counters ? device.sampleTimestamps().gpu : 0
        startNS=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    // Calibrate across the complete diagnostic run, rather than assuming CPU
    // and GPU tick frequencies match. The split path records integer ns.
    func msPerTick() throws -> Double {
        guard buffer != nil else {return 1e-6}
        let endNS=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let endGPU=device.sampleTimestamps().gpu
        guard endGPU>startGPU, endNS>startNS else {throw CounterFault("Invalid GPU timestamp calibration")}
        return Double(endNS-startNS) / Double(endGPU-startGPU) / 1e6
    }
}

// The generator changes only the command argument types of the four helpers
// that encode work inside World and Rain. Initial scene construction is untouched.
final class PassCommand {
    private let clock: PassClock
    private let queue: MTLCommandQueue
    private var raw: MTLCommandBuffer?
    private var stageName: PassStage?
    private var labels = [(PassStage,String)]()
    private var result = [PassSpan]()
    // Non-empty work for the two boundary blit encoders that bracket MetalFX.
    // Empty encoders may not emit stage-boundary samples (QA-P-12).
    private var boundarySource: MTLBuffer?
    private var boundaryTarget: MTLBuffer?

    init(_ clock: PassClock, _ queue: MTLCommandQueue) {
        self.clock=clock
        self.queue=queue
    }
    var device: MTLDevice { queue.device }

    func stage(_ next: PassStage) throws {
        if clock.buffer == nil {try flush()}
        stageName=next
    }

    private func command() throws -> MTLCommandBuffer {
        guard let stageName else {throw Failure("Unmarked pass encoder")}
        if let raw {return raw}
        let cmd=try checked(queue.makeCommandBuffer(),"Diagnostic command buffer")
        cmd.label=clock.buffer == nil ? stageName.rawValue : "GPU timestamps"
        raw=cmd
        return cmd
    }

    private func pair(_ kind: String) throws -> Int {
        let index=labels.count*2
        guard let stageName, let buffer=clock.buffer, index+1<buffer.sampleCount else {
            throw CounterFault("Unexpected number of stage samples")
        }
        labels.append((stageName,kind))
        return index
    }

    private func encoder<T>(_ value: T?) throws -> T? {
        if value == nil, clock.buffer != nil {
            throw CounterFault("Metal rejected counter attachments at \(stageName?.rawValue ?? "unknown")")
        }
        return value
    }

    func makeComputeCommandEncoder() throws -> MTLComputeCommandEncoder? {
        let cmd=try command()
        guard let buffer=clock.buffer else {return cmd.makeComputeCommandEncoder()}
        let desc=MTLComputePassDescriptor()
        let a=desc.sampleBufferAttachments[0]!
        a.sampleBuffer=buffer
        a.startOfEncoderSampleIndex=try pair("compute")
        a.endOfEncoderSampleIndex=a.startOfEncoderSampleIndex+1
        return try encoder(cmd.makeComputeCommandEncoder(descriptor:desc))
    }

    func makeBlitCommandEncoder() throws -> MTLBlitCommandEncoder? {
        let cmd=try command()
        guard let buffer=clock.buffer else {return cmd.makeBlitCommandEncoder()}
        let desc=MTLBlitPassDescriptor()
        let a=desc.sampleBufferAttachments[0]!
        a.sampleBuffer=buffer
        a.startOfEncoderSampleIndex=try pair("blit")
        a.endOfEncoderSampleIndex=a.startOfEncoderSampleIndex+1
        return try encoder(cmd.makeBlitCommandEncoder(descriptor:desc))
    }

    func makeAccelerationStructureCommandEncoder() throws -> MTLAccelerationStructureCommandEncoder? {
        let cmd=try command()
        guard let buffer=clock.buffer else {return cmd.makeAccelerationStructureCommandEncoder()}
        let desc=MTLAccelerationStructurePassDescriptor()
        let a=desc.sampleBufferAttachments[0]!
        a.sampleBuffer=buffer
        a.startOfEncoderSampleIndex=try pair("acceleration")
        a.endOfEncoderSampleIndex=a.startOfEncoderSampleIndex+1
        return try encoder(cmd.makeAccelerationStructureCommandEncoder(descriptor:desc))
    }

    // Runs work that encodes directly into a command buffer, such as MetalFX.
    // Split mode isolates it in its own synchronously waited buffer; counter
    // mode brackets it with two empty blit encoders that sample the stage
    // boundary just before and just after the work (MetalFX has no encoder of
    // its own to carry sample attachments). Keeping this separate lets
    // magnify and the tail copy be timed as distinct stages.
    @discardableResult
    func direct<T>(_ body: (MTLCommandBuffer) throws -> T) throws -> T {
        guard let stageName else {throw Failure("Unmarked direct pass")}
        if let buffer=clock.buffer {
            let cmd=try command()
            let start=try pair("direct")
            try boundarySample(cmd,buffer,index:start,atStart:false)
            let value=try body(cmd)
            try boundarySample(cmd,buffer,index:start+1,atStart:true)
            return value
        }
        if raw != nil {try flush()}
        let cmd=try checked(queue.makeCommandBuffer(),"Diagnostic command buffer")
        cmd.label=stageName.rawValue
        let value=try body(cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error=cmd.error {throw error}
        guard cmd.status == .completed else {throw Failure("Incomplete diagnostic command")}
        let begin=cmd.gpuStartTime, end=cmd.gpuEndTime
        guard begin.isFinite,end.isFinite,begin>0,end>=begin else {
            throw Failure("Invalid command buffer timing for \(stageName.rawValue)")
        }
        result.append(PassSpan(stage:stageName,encoder:"commandBuffer",
                               start:UInt64((begin*1e9).rounded()),end:UInt64((end*1e9).rounded())))
        return value
    }

    private func boundarySample(_ cmd: MTLCommandBuffer,_ buffer: MTLCounterSampleBuffer,
                                index: Int, atStart: Bool) throws {
        let desc=MTLBlitPassDescriptor()
        let attachment=desc.sampleBufferAttachments[0]!
        attachment.sampleBuffer=buffer
        if atStart {
            attachment.startOfEncoderSampleIndex=index
            attachment.endOfEncoderSampleIndex=MTLCounterDontSample
        }else{
            attachment.startOfEncoderSampleIndex=MTLCounterDontSample
            attachment.endOfEncoderSampleIndex=index
        }
        if boundarySource == nil {
            boundarySource=queue.device.makeBuffer(length:16,options:.storageModePrivate)
            boundaryTarget=queue.device.makeBuffer(length:16,options:.storageModePrivate)
        }
        guard let boundarySource,let boundaryTarget,
              let blit=cmd.makeBlitCommandEncoder(descriptor:desc) else {
            throw CounterFault("Metal rejected the stage-boundary counter encoder")
        }
        blit.label="Stage boundary sampler"
        // A real 16-byte copy forces the encoder to execute so its boundary
        // timestamp is written; it touches no render target.
        blit.copy(from:boundarySource,sourceOffset:0,to:boundaryTarget,destinationOffset:0,size:16)
        blit.endEncoding()
    }

    func makeRenderCommandEncoder(descriptor: MTLRenderPassDescriptor) throws -> MTLRenderCommandEncoder? {
        let cmd=try command()
        if let buffer=clock.buffer {
            let a=descriptor.sampleBufferAttachments[0]!
            a.sampleBuffer=buffer
            a.startOfVertexSampleIndex=try pair("vertex")
            a.endOfVertexSampleIndex=a.startOfVertexSampleIndex+1
            a.startOfFragmentSampleIndex=try pair("fragment")
            a.endOfFragmentSampleIndex=a.startOfFragmentSampleIndex+1
        }
        return try encoder(cmd.makeRenderCommandEncoder(descriptor:descriptor))
    }

    private func flush() throws {
        guard let raw, let stageName else {return}
        raw.commit()
        raw.waitUntilCompleted()
        if let error=raw.error {throw error}
        guard raw.status == .completed else {throw Failure("Incomplete diagnostic command")}
        if clock.buffer == nil {
            let start=raw.gpuStartTime, end=raw.gpuEndTime
            guard start.isFinite, end.isFinite, start>0, end>start else {
                throw Failure("Invalid command buffer timing for \(stageName.rawValue)")
            }
            result.append(PassSpan(stage:stageName,encoder:"commandBuffer",
                                   start:UInt64((start*1e9).rounded()),end:UInt64((end*1e9).rounded())))
        }
        self.raw=nil
    }

    func finish() throws {
        try flush()
        if let buffer=clock.buffer {
            let count=labels.count*2
            guard count>0, let data=try? buffer.resolveCounterRange(0..<count) else {
                throw CounterFault("Could not resolve \(count) GPU timestamps")
            }
            result=try PassSpan.decode(data,labels:labels,after:clock.last.map(\.end).max() ?? 0)
            guard result.contains(where:{$0.stage == .develop && $0.end>$0.start}) else {
                throw CounterFault("Missing or empty develop timestamp interval")
            }
        }
        guard result.contains(where:{$0.stage == .develop}) else {throw Failure("Missing develop pass")}
        clock.last=result
    }
}

private typealias Report = [String:Any]

private struct Request {
    let root, output: URL
    let width, height, quality, warmup, frames: Int
    let scale: Float
    let keepTime: Bool
    let mode: String
    let views: [Int]
    let time: Float = 4.735
    let dt: Float = 1/60

    init(_ args: [String], _ env: [String:String]) throws {
        guard args.count == 3 else {throw Failure("Usage: pass-check Contents/Resources output-directory")}
        root=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
        output=URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL
        func number(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard let text=env[key] else {return fallback}
            guard let n=Int(text), range.contains(n) else {throw Failure("Invalid \(key)")}
            return n
        }
        mode=env["PASS_MODE"] ?? "auto"
        guard ["auto","counter","split"].contains(mode) else {throw Failure("Use PASS_MODE=auto, counter or split")}
        views=try (env["VIEWS"] ?? "1,2,3,6,9").split(separator:",",omittingEmptySubsequences:false).map {
            guard let i=Int($0.trimmingCharacters(in:.whitespaces)), i>0 else {throw Failure("Invalid VIEWS")}
            return i
        }
        width=try number("W",1920,16...8192)
        height=try number("H",1080,16...8192)
        quality=try number("LEVEL",2,0...3)
        warmup=try number("WARMUP_FRAMES",24,0...10000)
        frames=try number("FRAMES",60,1...10000)
        keepTime=env["SNAP_KEEP_TIME"] == "1" || env["PASS_KEEP_TIME"] == "1"
        if let text=env["SCALE"] {
            guard let value=Float(text),value.isFinite,(0.5...1).contains(value) else {
                throw Failure("Invalid SCALE (use 0.5...1; the renderer clamps to the same range)")
            }
            scale=value
        }else{scale=1}
        guard !views.isEmpty, Set(views).count==views.count, width*height<=34_000_000,
              views.count*frames<=100_000 else {throw Failure("Invalid dimensions or frame batch")}
        for file in ["passes.json","passes.csv","intervals.csv","passes.md"] {
            if FileManager.default.fileExists(atPath:output.appendingPathComponent(file).path) {
                throw Failure("Choose a fresh diagnostic output directory")
            }
        }
    }
}

private struct Row {
    let view, frame: Int
    let simulation: Float
    let intervals: [PassSpan]
}

private struct BatchResult {
    let rows: [Row]
    let names: [Int:String]
    let mode: String
    let msPerTick: Double
    let inputWidth, inputHeight: Int
}

private func measure(_ options: Request, gpu: MTLDevice, source: String, counters: Bool) throws -> BatchResult {
    let world=try World(gpu,path:options.root)
    guard options.views.allSatisfy({$0<=world.config.locations.count}) else {throw Failure("Unknown view")}
    let renderer=try Renderer(world,source:source)
    if options.scale < 1 && !renderer.supportsMetalFX {
        throw Failure("MetalFX spatial scaling is unavailable for SCALE=\(options.scale)")
    }
    let target=try texture(gpu,options.width,options.height,.bgra8Unorm,"Stage diagnostic",usage:[.shaderRead,.shaderWrite])
    let clock=try PassClock(gpu,counters:counters)
    renderer.passClock=clock
    var rows=[Row](), names=[Int:String]()
    rows.reserveCapacity(options.views.count*options.frames)
    for view in options.views {
        let player=try Player(at:world.path)
        player.settings.quality=options.quality
        player.settings.renderScale=options.scale
        player.settings.dynamicScale=false
        player.settings.lightning=false
        guard player.action("snap",view-1) else {throw Failure("Cannot snap to view \(view)")}
        if !options.keepTime { player.setTime(options.time) }
        names[view]=world.config.locations[view-1].name
        print("View",view,names[view] ?? "",counters ? "counter":"split")
        for i in 0..<(options.warmup+options.frames) {
            try autoreleasepool {
                player.advance(options.dt)
                _=try renderer.draw(player,options.dt,to:target,sync:true)
                if i>=options.warmup {
                    rows.append(Row(view:view,frame:i-options.warmup+1,simulation:player.time,intervals:clock.last))
                }
            }
        }
    }
    let expectedWidth=max(1,Int((Float(options.width)*options.scale).rounded()))
    let expectedHeight=max(1,Int((Float(options.height)*options.scale).rounded()))
    guard let input=renderer.attachments, input.width==expectedWidth, input.height==expectedHeight,
          target.width==options.width, target.height==options.height else {
        throw Failure("Diagnostic input size mismatch (expected \(expectedWidth) x \(expectedHeight))")
    }
    return BatchResult(rows:rows,names:names,mode:counters ? "counter":"split",
                       msPerTick:try clock.msPerTick(),inputWidth:input.width,inputHeight:input.height)
}

private struct StageSummary {
    let stage: PassStage
    let frames: Int
    let measured: [Double]
    var mean: Double {measured.reduce(0,+)/Double(frames)}
    func quantile(_ p: Int) -> Double? {
        measured.isEmpty ? nil : measured[(measured.count*p-1)/100]
    }
    var report: Report {
        ["activeFrames":measured.count, "skippedFrames":frames-measured.count,
         "meanMsPerFrame":measured.isEmpty ? NSNull() as Any : mean as Any,
         "activeP50Ms":quantile(50) as Any, "activeP95Ms":quantile(95) as Any,
         "activeMaxMs":measured.last as Any]
    }
    static func summarize(_ frames: [[PassStage:Double]]) -> [StageSummary] {
        PassStage.allCases.map { stage in
            StageSummary(stage:stage,frames:frames.count,measured:frames.compactMap{$0[stage]}.sorted())
        }.sorted { $0.mean == $1.mean ? $0.stage.rawValue < $1.stage.rawValue : $0.mean > $1.mean }
    }
}

private let warning = "仅用于定位 GPU 开销。阶段可并行，逐段同步会改变流水线。禁止将各阶段相加换算总帧率。"

private func publish(_ batch: BatchResult, options: Request, metadata: Report) throws {
    var report=metadata
    report["diagnosticOnly"]=true
    report["warning"]=warning
    report["mode"]=batch.mode
    report["scale"]=options.scale
    report["inputWidth"]=batch.inputWidth
    report["inputHeight"]=batch.inputHeight
    report["upscaler"]=options.scale < 1 ? "MetalFX spatial" : "none"
    report["keepTimeAtSnap"]=options.keepTime
    report["msPerTick"]=batch.msPerTick
    report["method"]=batch.mode=="counter"
        ? "Metal stage boundary timestamps. Union of encoder intervals per stage, including vertex and fragment. magnify is bracketed by two boundary blit encoders (each performs a 16-byte copy so it cannot be elided) that sample the boundary before and after MetalFX; copy uses the tail blit encoder. GPU ticks calibrated against monotonic wall time over the run."
        : "One command buffer per nonempty stage with a synchronous wait after every commit. Ticks are rounded gpuStartTime and gpuEndTime in nanoseconds."
    report["stats"]="Means use every sampled frame including skipped stages. Percentiles cover active frames only. All-skipped stages have null timings. Empty CSV fields mean skipped. magnify and copy only run when SCALE < 1."
    var raw="view,frame,simulation_s,"+PassStage.allCases.map{$0.rawValue+"_ms"}.joined(separator:",")+"\n"
    var intervals="view,frame,stage,encoder,start_tick,end_tick\n"
    var byView=[Int:[[PassStage:Double]]]()
    var all=[[PassStage:Double]]()
    for row in batch.rows {
        let durations=PassSpan.durations(row.intervals,msPerTick:batch.msPerTick)
        byView[row.view,default:[]].append(durations)
        all.append(durations)
        raw+="\(row.view),\(row.frame),\(row.simulation),"
        raw+=PassStage.allCases.map{durations[$0].map{String($0)} ?? ""}.joined(separator:",")+"\n"
        for sample in row.intervals {
            intervals+="\(row.view),\(row.frame),\(sample.stage.rawValue),\(sample.encoder),\(sample.start),\(sample.end)\n"
        }
    }
    let note=batch.mode=="counter" ? "同一命令缓冲区内采集时间戳，各阶段分别合并自身重叠区间。" : "每阶段单独提交命令缓冲区并等待 GPU 完成。"
    var md="""
    # 岬雨 GPU 阶段诊断

    **\(warning)**

    构建 \(metadata["build"] ?? "development") · \(metadata["gpu"] ?? "") · \(options.width) × \(options.height)\(options.scale < 1 ? "（内部 \(batch.inputWidth) × \(batch.inputHeight)，MetalFX \(String(format:"%.4f",options.scale))）" : "") · 画质 \(options.quality) · \(batch.mode)

    \(note) 每个固定机位预热 \(options.warmup) 帧，之后采样 \(options.frames) 帧。平均耗时按全部采样帧分摊，P50 和 P95 仅计算该阶段实际执行的帧。全程跳过的阶段显示为横线。bend / refit / tlas 分别对应风动写回、底层 BLAS 更新与顶层实例重建；magnify / copy 仅在 MetalFX 放大路径执行（SCALE < 1）。旧版 bendRefit 数据不可与新拆分直接比较。

    """
    if let reason=metadata["fallbackReason"] as? String {
        md+="\n时间戳采样失败，已用分段同步重新采集整批机位。Metal 返回 \(reason)。\n"
    }
    if let differences=metadata["sourceDifferences"] as? [String], !differences.isEmpty {
        md+="\n**诊断源码与包内构建清单有差异。** 涉及 \(differences.joined(separator:"、"))。\n"
    }
    func section(_ title: String,_ frames: [[PassStage:Double]]) -> Report {
        let stats=StageSummary.summarize(frames)
        md+="\n## \(title)\n\n| 阶段 | 执行帧 / 采样帧 | 每帧均值 ms | P50 ms | P95 ms |\n|---|---:|---:|---:|---:|\n"
        func show(_ value: Double?) -> String {value.map{String(format:"%.4f",$0)} ?? "—"}
        for s in stats {
            let average=show(s.measured.isEmpty ? nil : s.mean)
            md+="| \(s.stage.rawValue) | \(s.measured.count) / \(s.frames) | \(average) | \(show(s.quantile(50))) | \(show(s.quantile(95))) |\n"
        }
        return Dictionary(uniqueKeysWithValues:stats.map{($0.stage.rawValue,$0.report)})
    }
    report["summary"]=section("全部机位",all)
    report["views"]=options.views.map { view -> Report in
        let name=batch.names[view] ?? ""
        return ["view":view,"name":name,"stages":section("\(view) \(name)",byView[view] ?? [])]
    }
    md+="\n[完整数据](passes.json) · [逐帧耗时](passes.csv) · [原始时间戳](intervals.csv)\n"
    let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
    try FileManager.default.createDirectory(at:options.output,withIntermediateDirectories:true)
    for (file,text) in [("passes.csv",raw),("intervals.csv",intervals),("passes.md",md)] {
        try text.write(to:options.output.appendingPathComponent(file),atomically:true,encoding:.utf8)
    }
    try data.write(to:options.output.appendingPathComponent("passes.json"),options:.atomic)
    print("Saved",batch.mode,options.output.path)
}

private struct BuildInfo: Decodable {
    let id: String
    let inputs, resources: [String:String]?
}

@main private enum PassCheck {
    static func run() throws {
        let env=ProcessInfo.processInfo.environment
        let request=try Request(CommandLine.arguments,env)
        let manifest=request.root.appendingPathComponent("build.json")
        let build=try FileManager.default.fileExists(atPath:manifest.path)
            ? JSONDecoder().decode(BuildInfo.self,from:Data(contentsOf:manifest)) : nil
        let id=build?.id ?? "development"
        if let expected=env["EXPECTED_BUILD"], expected != id {throw Failure("Expected \(expected), found \(id)")}
        let data=try Data(contentsOf:request.root.appendingPathComponent("lighting.metal"))
        let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        if let declared=build?.resources?["Resources/lighting.metal"], declared != hash {
            throw Failure("Lighting differs from the resource manifest")
        }
        let source=try checked(String(data:data,encoding:.utf8),"Lighting source is not UTF-8")
        let different=passSourceHashes.keys.filter{build?.inputs?[$0] != passSourceHashes[$0]}.sorted()
        if build?.inputs != nil && !different.isEmpty {
            print("Diagnostic sources differ from packaged build",different)
        }
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"GPU unavailable")
        let info=ProcessInfo.processInfo
        var metadata: Report=[
            "build":id, "shaderSHA256":hash, "sourceSHA256":passSourceHashes,
            "sourceDifferences":build?.inputs == nil ? NSNull() as Any : different as Any,
            "created":ISO8601DateFormatter().string(from:Date()),
            "gpu":gpu.name, "os":info.operatingSystemVersionString,
            "thermalStart":info.thermalState.rawValue, "requestedMode":request.mode,
            "width":request.width, "height":request.height, "quality":request.quality,
            "warmupFramesPerView":request.warmup, "framesPerView":request.frames,
            "dt":request.dt, "timeAtSnap":request.time, "keepTimeAtSnap":request.keepTime,
            "scale":request.scale, "lightning":false
        ]
        print(warning)
        func sample(_ counters: Bool) throws -> BatchResult {
            try autoreleasepool {try measure(request,gpu:gpu,source:source,counters:counters)}
        }
        let batch: BatchResult
        do {batch=try sample(request.mode != "split")}
        catch let error as CounterFault where request.mode == "auto" {
            print("Restarting all views in split mode",error)
            metadata["fallbackReason"]=error.description
            batch=try sample(false)
        }
        metadata["thermalEnd"]=info.thermalState.rawValue
        try publish(batch,options:request,metadata:metadata)
    }

    static func main() {
        do {try run()}
        catch {
            FileHandle.standardError.write(Data("pass-check: \(error)\n".utf8))
            exit(1)
        }
    }
}

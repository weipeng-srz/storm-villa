import Foundation
import Metal
import simd

// Camera index selection only. BLAS layout, ray poses and the original
// index stream are unchanged. Each child spans whole triangles, even when
// its vertices are shared with a neighbour.
final class ForestStill {
    private static let strideIndices=64*3
    private struct Cell {
        let center,extent:Vec3
    }
    private struct Span {
        let first,count,cell:Int
    }
    private struct Slice {
        let source:Bool
        var range:Range<Int>
    }
    private struct Selection {
        let calls:[Slice]
        let packed:MTLBuffer?
    }
    private struct Pose: Equatable {
        let viewProj:Mat4
        let eye:Vec3
        let viewport:Vec4
    }
    private struct MotionKey: Equatable {
        let eye:Vec3
        let doors:SIMD2<Float>
        let panels:Bool
        let weather:Bool
    }
    private enum Phase {
        case idle, mask, refine, ready, motion
    }

    // A camera that only turns (or zooms) keeps the same eye, so an occlusion
    // proof from that eye stays valid for every orientation: the mask tests
    // whole rays from the eye, not screen-space sprites. Translation is the
    // only part that needs a margin. The cell's projected box is enlarged by
    // the relative angular shift of the cell and of its occluder for an eye
    // ball of `motionAllowance` metres. The constants are deliberately
    // conservative; larger moves, doors, weather outside the envelope or a
    // viewport/scene change drop back to the complete projected draw list.
    private static let defaultMotionAllowance: Float = 0.20

    private let mask:OcclusionDepth
    private let enabled:Bool
    private let allowMotion:Bool
    private let motionAllowance:Float
    private let gpu:MTLDevice
    private let indices:MTLBuffer
    private var cells=[Cell]()
    private var spans=[Span]()
    private var low=[Vec3](),high=[Vec3]()
    private var selected=[Selection?]()
    private var next=0,still:Float=0
    private var intervals=[Range<Int>]()
    private(set) var packedBytes=0

    // State of the conservative stop/motion reuse. `refPose` is the eye and
    // projection for which `mask`, `occMask` and `occAll` were computed.
    // `occMask` holds cells proven hidden for every eye within the allowance;
    // `occAll` also includes cells hidden by a panel for the reference eye
    // (valid for rotation only, never for translation).
    private var phase:Phase = .idle
    private var lastPose:Pose?
    private var refPose:Pose?
    private var refDoors=SIMD2<Float>.zero
    private var buildPose:Pose?
    private var selectedIsMotion=false
    private var motionKey:MotionKey?
    private var occMask=[[Range<Int>]]()
    private var occAll=[[Range<Int>]]()
    private var statFrames=0,statMoved=0,statMotion=0,statSavedTris=0,statSavedCalls=0
    private let statsEnabled:Bool
    private var lastLog:Float = -Float.infinity

    init(_ device:MTLDevice,_ source:MTLBuffer,_ m:Manifest,_ vertices:MTLBuffer) {
        let env=ProcessInfo.processInfo.environment
        enabled=env["CAPE_NO_STILL"] != "1" && env["CAPE_NO_FINE_LEAVES"] != "1"
        let raw=env["CAPE_STILL_MOTION"].flatMap{Float($0)}
        motionAllowance=raw?.isFinite == true ? min(0.5,max(0,raw!)):Self.defaultMotionAllowance
        allowMotion=env["CAPE_NO_MOTION_CULL"] != "1"
        statsEnabled=env["CAPE_STILL_STATS"] == "1"
        mask=OcclusionDepth(m,vertices.contents(),source.contents(),enabled)
        gpu=device
        indices=source
        guard enabled else{return}
        cells.reserveCapacity(source.length/(Self.strideIndices*4)+10000)
        intervals.reserveCapacity(384)
    }

    // Invoked once during the original index reorder, when all vertices of
    // one patch already lie in [base, end). Use each vertex's own all-weather
    // envelope, avoiding a stiff stem inheriting the largest tip's motion.
    func append(_ first:Int,_ count:Int,_ base:Int,_ end:Int,_ vertices:UnsafeRawPointer) {
        guard enabled else{return}
        let n=end-base
        if low.count<n {
            low=Array(repeating:.zero,count:n)
            high=Array(repeating:.zero,count:n)
        }
        for u in base..<end {
            let p=vertices.advanced(by:u*48)
            let q=p.load(as:Vec4.self)
            let c=Vec3(q.x,q.y,q.z)
            let leaf=p.load(fromByteOffset:12,as:UInt16.self)==4
            let b=abs(Float(p.load(fromByteOffset:leaf ? 42:40,as:Float16.self)))
            let tip=leaf ? abs(Float(p.load(fromByteOffset:44,as:Float16.self))):0
            let xz=leaf ? 1.89*b+0.39*tip:3.21*b
            let y=leaf ? 0.30*b+0.95*tip:0.95*b
            let pad=Vec3(xz,y,xz)+Vec3(repeating:0.003)
            low[u-base]=c-pad
            high[u-base]=c+pad
        }
        let ix=indices.contents().assumingMemoryBound(to:UInt32.self)
        spans.append(Span(first:first,count:count,cell:cells.count))
        let limit=first+count
        for j in stride(from:first,to:limit,by:Self.strideIndices) {
            var lo=Vec3(repeating:Float.infinity),hi = -lo
            for k in j..<min(limit,j+Self.strideIndices) {
                let v=Int(ix[k])-base
                lo=simd_min(lo,low[v])
                hi=simd_max(hi,high[v])
            }
            cells.append(Cell(center:(lo+hi)*0.5,extent:(hi-lo)*0.5))
        }
    }
    func finish(_ count:Int) {
        low=[];high=[]
        selected=Array(repeating:nil,count:count)
        occMask=Array(repeating:[],count:count)
        occAll=Array(repeating:[],count:count)
    }
    func invalidate() {
        for i in selected.indices {selected[i]=nil}
        for i in occMask.indices {occMask[i].removeAll(keepingCapacity:true);occAll[i].removeAll(keepingCapacity:true)}
        next=0;still=0;packedBytes=0
        phase = .idle;lastPose=nil;refPose=nil;buildPose=nil
        selectedIsMotion=false;motionKey=nil
        mask.clear()
    }

    // Pure selection algebra, kept separate so still-check can exercise it
    // without a GPU. The result is always a subset of `base`; any index in
    // `base` that is not in the result is covered by `occ`. When the number
    // of runs cannot grow: full runs hidden by `occ` pay for the extra draw
    // calls needed to split runs around interior hidden stretches. Returns
    // nil when no index would be removed.
    static func motionSelection(base:ArraySlice<Range<Int>>,occ:[Range<Int>],
                                budget:inout Int)->[Range<Int>]? {
        if base.isEmpty || occ.isEmpty {return nil}
        enum Decision {
            case drop
            case keep([Range<Int>])
            case candidate(Int)
        }
        var decisions=[Decision]()
        decisions.reserveCapacity(base.count)
        var candidates=[(segments:[Range<Int>],saved:Int,cost:Int,index:Int)]()
        var dropped=0
        var oi=0
        var savedTotal=0
        for run in base {
            while oi<occ.count && occ[oi].upperBound<=run.lowerBound {oi+=1}
            var cursor=run.lowerBound
            var kept=[Range<Int>]()
            var j=oi
            while j<occ.count && occ[j].lowerBound<run.upperBound {
                let o=occ[j]
                if o.lowerBound>cursor {
                    let end=min(o.lowerBound,run.upperBound)
                    if cursor<end {kept.append(cursor..<end)}
                }
                if o.upperBound>cursor {cursor=min(o.upperBound,run.upperBound)}
                if o.upperBound<=run.upperBound {j+=1} else {break}
            }
            if cursor<run.upperBound {kept.append(cursor..<run.upperBound)}
            if kept.isEmpty {
                decisions.append(.drop)
                dropped+=1
                savedTotal+=run.count
            } else if kept.count==1 {
                decisions.append(.keep(kept))
                savedTotal+=run.count-kept[0].count
            } else {
                let removed=run.count-kept.reduce(0){$0+$1.count}
                if removed>0 {
                    decisions.append(.candidate(candidates.count))
                    candidates.append((segments:kept,saved:removed,cost:kept.count-1,index:decisions.count-1))
                } else {
                    decisions.append(.keep([run]))
                }
            }
        }
        if savedTotal==0 {return nil}
        // Interior splits cost extra draw calls. `budget` is shared across
        // sectors and only receives calls freed by completely hidden runs;
        // largest triangle saving first. The caller's total draw calls can
        // therefore never grow, even when one sector pays for another.
        budget+=dropped
        candidates.sort{$0.saved>$1.saved}
        for candidate in candidates where candidate.cost>0 && candidate.cost<=budget {
            budget-=candidate.cost
            decisions[candidate.index] = .keep(candidate.segments)
        }
        var result=[Range<Int>]()
        var saved=0
        for (i,decision) in decisions.enumerated() {
            switch decision {
            case .drop:
                saved+=base[base.startIndex+i].count
            case .keep(let segments):
                result.append(contentsOf:segments)
                saved+=base[base.startIndex+i].count-segments.reduce(0){$0+$1.count}
            case .candidate:
                // Not affordable: draw the complete run; it stays conservative.
                let index=base.startIndex+i
                result.append(base[index])
            }
        }
        return saved>0 ? result:nil
    }

    // Always called once per frame, after Forest.project on frames whose
    // camera changed. On other frames `runs`/`sectors` are unchanged.
    func refine(_ frame:FrameData,_ panels:ForestPanels,_ sectors:[Forest.Sector],
                _ runs:[Range<Int>],_ draws:inout Int,_ submitted:inout Int) {
        guard enabled else{return}
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        let pose=Pose(viewProj:frame.viewProj,eye:eye,viewport:frame.viewport)
        // Frozen/photo frames jitter the projection and are not refined. A
        // still list built before the tripod flag is only safe for the same
        // camera; any pose change while frozen drops it.
        if frame.optics.w>=0.5 {
            if lastPose != pose {
                lastPose=pose
                still=0
                clearSelections()
                for i in occMask.indices {
                    occMask[i].removeAll(keepingCapacity:true)
                    occAll[i].removeAll(keepingCapacity:true)
                }
                next=0;refPose=nil;buildPose=nil;phase = .idle
                mask.clear()
            }
            return
        }
        let moved = lastPose != pose
        lastPose=pose
        statFrames+=1
        if moved {
            statMoved+=1
            still=0
            if phase == .mask || phase == .refine {
                mask.clear();buildPose=nil
                phase = refPose == nil ? .idle : .motion
            } else if phase == .ready {
                phase = .motion
            }
            if phase == .motion {
                if allowMotion {applyMotion(frame,sectors,runs)}
                else {clearSelections()}
            } else if phase == .idle {
                clearSelections()
            }
            recompute(sectors,runs,&draws,&submitted)
            logStats(frame)
            return
        }
        // The camera pose is unchanged. Accumulate set-up time from scratch
        // after any motion; a moving camera never inherits a stale mask.
        still=min(still+min(0.05,max(1/120,frame.gaze.w)),10)
        switch phase {
        case .idle:
            clearSelections()
            if still >= 0.22 {mask.clear();buildPose=pose;phase = .mask}
        case .motion:
            if selectedIsMotion {applyMotionIfNeeded(frame,sectors,runs)}
            if still >= 0.22 {mask.clear();buildPose=pose;phase = .mask}
        case .mask:
            if selectedIsMotion {applyMotionIfNeeded(frame,sectors,runs)}
        case .refine, .ready:
            break
        }
        if phase == .mask {
            if mask.prepare(frame) {
                refPose=pose
                refDoors=SIMD2(frame.door.x,frame.door.y)
                resetForBuild()
                phase = .refine
            } else {
                recompute(sectors,runs,&draws,&submitted)
                logStats(frame)
                return
            }
        }
        if phase == .refine {
            refineSectors(frame,panels,sectors,runs)
            if next >= selected.count {phase = .ready}
        }
        recompute(sectors,runs,&draws,&submitted)
        logStats(frame)
    }

    private static func weatherOK(_ frame:FrameData)->Bool {
        // Forest's all-weather envelopes were derived for wind <= 1.5 and
        // rain <= 2.0. Keep motion proofs inside that contract.
        let rain=frame.climate.x,wind=frame.climate.y
        // The swept leaf envelopes assume a unit wind heading: animateBotany
        // displaces along `along` itself (not its normalized direction), so a
        // vector longer than 1 can leave the bounds. Player emits cos/sin, but
        // any other FrameData producer must hold the same contract.
        let heading=frame.weather.x*frame.weather.x+frame.weather.y*frame.weather.y
        return rain.isFinite && wind.isFinite && rain>=0 && rain<=2.0 &&
               wind>=0 && wind<=1.5 && heading.isFinite && heading<=1.0201
    }

    private func motionValid(_ frame:FrameData,_ ref:Pose)->Bool {
        guard allowMotion else{return false}
        guard Self.weatherOK(frame) else{return false}
        guard frame.door.x==refDoors.x,frame.door.y==refDoors.y else{return false}
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        return simd_distance(eye,ref.eye)<=motionAllowance+0.000001
    }

    private func applyMotionIfNeeded(_ frame:FrameData,_ sectors:[Forest.Sector],_ runs:[Range<Int>]) {
        if let ref=refPose,selectedIsMotion {
            let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
            let key=MotionKey(eye:eye,doors:SIMD2(frame.door.x,frame.door.y),
                              panels:eye==ref.eye,weather:Self.weatherOK(frame))
            if motionKey == key {return}
        }
        applyMotion(frame,sectors,runs)
    }

    // Recompute the current draw list as the intersection of the current
    // cameras' runs with the complement of the recorded occlusion proofs.
    // Nothing is ever added: a cell not present in `runs` is untouched, so
    // rotating to previously hidden parts of the scene cannot create holes.
    private func applyMotion(_ frame:FrameData,_ sectors:[Forest.Sector],_ runs:[Range<Int>]) {
        guard let ref=refPose,motionValid(frame,ref) else {
            clearSelections()
            return
        }
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        let useAll=eye==ref.eye
        var baseTris=0,baseCalls=0
        var savedTris=0,savedCalls=0
        let measure=statsEnabled
        let started=DispatchTime.now().uptimeNanoseconds
        var budget=0
        for i in sectors.indices where i<selected.count {
            let sector=sectors[i]
            if sector.runs.isEmpty {
                selected[i]=nil
                continue
            }
            let occ=useAll ? occAll[i]:occMask[i]
            if occ.isEmpty {
                selected[i]=nil
                if measure {
                    for r in sector.runs {baseTris+=runs[r].count/3}
                    baseCalls+=sector.runs.count
                }
                continue
            }
            if DispatchTime.now().uptimeNanoseconds-started>=1_500_000 {
                selected[i]=nil
                if measure {
                    for r in sector.runs {baseTris+=runs[r].count/3}
                    baseCalls+=sector.runs.count
                }
                continue
            }
            if let ranges=Self.motionSelection(base:runs[sector.runs],occ:occ,budget:&budget) {
                selected[i]=Selection(calls:ranges.map{Slice(source:true,range:$0)},packed:nil)
                if measure {
                    let kept=ranges.reduce(0){$0+$1.count}
                    var prior=0
                    for r in sector.runs {prior+=runs[r].count}
                    baseTris+=prior/3;baseCalls+=sector.runs.count
                    savedTris+=(prior-kept)/3;savedCalls+=sector.runs.count-ranges.count
                }
            } else {
                selected[i]=nil
                if measure {
                    for r in sector.runs {baseTris+=runs[r].count/3}
                    baseCalls+=sector.runs.count
                }
            }
        }
        selectedIsMotion=true
        packedBytes=0
        motionKey=MotionKey(eye:eye,doors:SIMD2(frame.door.x,frame.door.y),
                            panels:useAll,weather:Self.weatherOK(frame))
        if measure {
            statMotion+=1
            statSavedTris+=savedTris
            statSavedCalls+=savedCalls
            _=baseTris;_=baseCalls
        }
    }

    private func clearSelections() {
        for i in selected.indices {selected[i]=nil}
        packedBytes=0
        selectedIsMotion=false
        motionKey=nil
    }

    private func resetForBuild() {
        clearSelections()
        for i in occMask.indices {
            occMask[i].removeAll(keepingCapacity:true)
            occAll[i].removeAll(keepingCapacity:true)
        }
        next=0
    }

    // Amortise refinement across frames. The still-camera culling proof is
    // recorded as it goes (`occMask`/`occAll`) so a subsequent rotation or a
    // small translation can reuse it without rebuilding the depth mask.
    private func refineSectors(_ frame:FrameData,_ panels:ForestPanels,_ sectors:[Forest.Sector],
                               _ runs:[Range<Int>]) {
        let rows=frame.viewProj.transpose
        let x=rows.columns.0,y=rows.columns.1,z=rows.columns.2,w=rows.columns.3
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        let left=w+x,right=w-x,bottom=w+y,top=w-y
        let start=DispatchTime.now().uptimeNanoseconds
        let move=allowMotion ? motionAllowance:0
        while next<selected.count {
            let sector=sectors[next]
            let id=next
            next+=1
            occMask[id].removeAll(keepingCapacity:true)
            occAll[id].removeAll(keepingCapacity:true)
            guard !sector.runs.isEmpty else {continue}
            var run=sector.runs.lowerBound
            intervals.removeAll(keepingCapacity:true)
            var begin=0,last=0
            for j in sector.patches {
                let p=spans[j]
                while run<sector.runs.upperBound && runs[run].upperBound<=p.first {run+=1}
                if run==sector.runs.upperBound {break}
                if p.first<runs[run].lowerBound {continue}
                let end=p.first+p.count
                var a=p.first,child=p.cell
                while a<end {
                    let b=min(end,a+Self.strideIndices)
                    let box=cells[child]
                    defer {a=b;child+=1}
                    let c=box.center,e=box.extent
                    // Frustum planes use the current reference camera. Cells
                    // outside it are not used for motion proofs either: the
                    // mask only proves occlusion inside the reference view.
                    if Self.outside(c,e,w) || Self.outside(c,e,left) || Self.outside(c,e,right) ||
                       Self.outside(c,e,top) || Self.outside(c,e,bottom) || Self.outside(c,e,z) {continue}
                    let panelHidden=panels.blocked(c-eye,e)
                    let maskHidden=mask.covers(c,e)
                    var motionHidden=false
                    if allowMotion && maskHidden {
                        motionHidden = move<=0 || mask.motionCovers(c,e,move)
                    }
                    if motionHidden {Self.record(&occMask[id],a..<b)}
                    // `occAll` is the proof for an unchanged eye: the tight
                    // mask test is already ray-based and orientation-free,
                    // so it remains valid for any rotation or zoom.
                    if maskHidden || panelHidden {Self.record(&occAll[id],a..<b)}
                    if panelHidden || maskHidden {continue}
                    if last != a {
                        if begin<last {intervals.append(begin..<last)}
                        begin=a
                    }
                    last=b
                }
            }
            if begin<last {intervals.append(begin..<last)}
            if let pick=compact() {selected[id]=pick}
            if DispatchTime.now().uptimeNanoseconds-start>=450_000 {break}
        }
    }
    @inline(__always) private static func record(_ list:inout [Range<Int>],_ range:Range<Int>) {
        guard range.lowerBound<range.upperBound else{return}
        if let last=list.last,last.upperBound==range.lowerBound {
            list[list.count-1]=last.lowerBound..<range.upperBound
        } else {list.append(range)}
    }
    @inline(__always) private static func outside(_ c:Vec3,_ e:Vec3,_ plane:Vec4)->Bool {
        let p=Vec3(plane.x,plane.y,plane.z)
        return dot(c,p)+dot(e,simd_abs(p))+plane.w<0
    }

    // Recompute the forest-only counters from the current selections. This
    // keeps the statistics exact when a sector switches between a build,
    // a motion-reused list and the complete projected runs.
    private func recompute(_ sectors:[Forest.Sector],_ runs:[Range<Int>],
                           _ draws:inout Int,_ submitted:inout Int) {
        var calls=0,tris=0
        for (i,sector) in sectors.enumerated() where !sector.runs.isEmpty {
            if i<selected.count,let pick=selected[i] {
                for call in pick.calls {tris+=call.range.count/3}
                calls+=pick.calls.count
            } else {
                for r in sector.runs {tris+=runs[r].count/3}
                calls+=sector.runs.count
            }
        }
        draws=calls;submitted=tris
    }

    private func logStats(_ frame:FrameData) {
        guard statsEnabled else{return}
        let t=frame.eye.w
        guard t-lastLog>=1.0 || lastLog == -Float.infinity else{return}
        lastLog=t
        var ranges=0,cellsHidden=0
        for i in occMask.indices {ranges+=occMask[i].count}
        for i in occAll.indices {for r in occAll[i] {cellsHidden+=r.count/3}}
        let line=String(format:"[forestStill] t=%.2f phase=\(phaseName()) frames=%d moved=%d motion=%d savedTris=%d savedCalls=%d occRanges=%d occTri=%d\n",
                        t,statFrames,statMoved,statMotion,statSavedTris,statSavedCalls,ranges,cellsHidden)
        FileHandle.standardError.write(Data(line.utf8))
    }
    private func phaseName()->String {
        switch phase {
        case .idle:return "idle"
        case .mask:return "mask"
        case .refine:return "refine"
        case .ready:return "ready"
        case .motion:return "motion"
        }
    }

    // Avoid copying long stretches. Consecutive short fragments use a
    // compact immutable buffer in the same primitive order. A failed
    // allocation simply leaves this sector on its original draw list.
    private func compact()->Selection? {
        let threshold=12288*3
        var size=0
        for segment in intervals where segment.count<threshold {size+=segment.count}
        let packed:MTLBuffer?
        if size>0 && intervals.count>1 {
            let bytes=4*size
            guard packedBytes+bytes<=64*1024*1024,
                  let result=gpu.makeBuffer(length:bytes,options:.storageModeShared) else{return nil}
            packed=result
            packedBytes+=bytes
        } else {packed=nil}
        var calls=[Slice]()
        var offset=0,start=0
        let src=indices.contents(),dst=packed?.contents()
        for segment in intervals {
            if segment.count<threshold,let dst {
                dst.advanced(by:4*offset).copyMemory(from:src.advanced(by:segment.lowerBound*4),byteCount:4*segment.count)
                offset+=segment.count
            } else {
                if offset>start {calls.append(Slice(source:false,range:start..<offset));start=offset}
                calls.append(Slice(source:true,range:segment))
            }
        }
        if offset>start {calls.append(Slice(source:false,range:start..<offset))}
        return Selection(calls:calls,packed:packed)
    }

    func draw(_ id:Int,_ encoder:MTLRenderCommandEncoder,
              safe:MTLRenderPipelineState,cut:MTLRenderPipelineState)->Bool {
        guard let pick=selected[id] else{return false}
        for state in [safe,cut] {
            encoder.setRenderPipelineState(state)
            for call in pick.calls {
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:call.range.count,indexType:.uint32,
                    indexBuffer:call.source ? indices:pick.packed!,indexBufferOffset:4*call.range.lowerBound)
            }
        }
        return true
    }
}

// This mask covers a continuous range of rays. A tile counts only when
// the whole enlarged tile is strictly inside a static opaque triangle.
private final class OcclusionDepth {
    private struct Face {let a,b,c:Vec3}
    private var faces=[Face]()
    private static let width=320,height=180
    private static let levels=9
    // Screen-space safety for the eye-ball occlusion proof. The derived
    // margin already accounts for the cell and occluder parallax; these add
    // a fixed guard for projection/rounding differences.
    private static let motionSafety: Double = 1.25
    private static let motionMarginPixels: Double = 2
    private static let logTable:[Int]={
        var table=[Int](repeating:0,count:width+1)
        for i in 2...width {table[i]=table[i/2]+1}
        return table
    }()
    private var depth=[Float]()
    private var near=[Float]()
    private var maxTable=[Float]()
    private var minTable=[Float]()
    private var transform=I4,absX=Vec4.zero,absY=Vec4.zero,absZ=Vec4.zero
    private var focal:Double=0
    private var ready=false
    private var rangeReady=false
    private var cursor=0

    init(_ m:Manifest,_ vertices:UnsafeRawPointer,_ indices:UnsafeRawPointer,_ enabled:Bool) {
        guard enabled else{return}
        depth=Array(repeating:.infinity,count:Self.width*Self.height)
        near=Array(repeating:.infinity,count:Self.width*Self.height)
        let ix=indices.assumingMemoryBound(to:UInt32.self)
        func read(_ i:Int)->Vec3 {
            let p=vertices.load(fromByteOffset:Int(ix[i])*48,as:Vec4.self)
            return Vec3(p.x,p.y,p.z)
        }
        for g in m.groups {
            let rock=g.family==5 && g.rig==World.vegetation
            guard g.solid && (rock || (g.rig==0 && g.family<=3)) else{continue}
            func masked(_ i:Int)->Bool {
                let a=Int(ix[i])*48
                if Int(vertices.load(fromByteOffset:a+12,as:UInt16.self)) != g.family {return true}
                if rock {
                    return vertices.load(fromByteOffset:a+40,as:UInt16.self) != 0 ||
                           vertices.load(fromByteOffset:a+32,as:UInt8.self)>74
                }
                return g.family==2 && vertices.load(fromByteOffset:a+14,as:UInt16.self)==8
            }
            for i in stride(from:g.first,to:g.first+g.count,by:3) {
                let a=read(i),b=read(i+1),c=read(i+2)
                if simd_length_squared(cross(b-a,c-a))<0.0025 {continue}
                if masked(i) || masked(i+1) || masked(i+2) {continue}
                faces.append(Face(a:a,b:b,c:c))
            }
        }
    }
    func clear(){ready=false;rangeReady=false;cursor=0}
    func prepare(_ frame:FrameData)->Bool {
        if ready {return true}
        let start=DispatchTime.now().uptimeNanoseconds
        let m=frame.viewProj
        let W=Self.width,H=Self.height
        if cursor==0 {
            transform=m
            absX=simd_abs(m.columns.0)
            absY=simd_abs(m.columns.1)
            absZ=simd_abs(m.columns.2)
            focal=Double(max(Double(W)*0.5*abs(Double(m.columns.0.x)),
                             Double(H)*0.5*abs(Double(m.columns.1.y))))
            for i in depth.indices {depth[i] = .infinity;near[i] = .infinity}
        }
        let scale=SIMD2<Double>(Double(W)*0.5,Double(H)*0.5)
        let guardBand=scale/SIMD2<Double>(Double(frame.viewport.x),Double(frame.viewport.y))+SIMD2<Double>(repeating:0.51)
        @inline(__always) func project(_ p:Vec4)->SIMD2<Double> {
            let a=SIMD2<Double>(Double(p.x),Double(p.y))
            return (a/Double(p.w)+1)*scale
        }
        while cursor<faces.count {
            if (cursor&31)==0 && cursor>0 && DispatchTime.now().uptimeNanoseconds-start>=390_000 {
                return false
            }
            let face=faces[cursor]
            cursor+=1
            let A=m*Vec4(face.a,1),B=m*Vec4(face.b,1),C=m*Vec4(face.c,1)
            if min(A.w,B.w,C.w)<0.12 || min(A.z,B.z,C.z)<=0 {continue}
            let a=project(A),b=project(B),c=project(C)
            let lo=simd_min(a,simd_min(b,c)),hi=simd_max(a,simd_max(b,c))
            if !lo.x.isFinite || !lo.y.isFinite || !hi.x.isFinite || !hi.y.isFinite {continue}
            if lo.x>=Double(W) || hi.x<0 || lo.y>=Double(H) || hi.y<0 {continue}
            if hi.x-lo.x<1 || hi.y-lo.y<1 {continue}
            if simd_reduce_max(simd_max(simd_abs(lo),simd_abs(hi)))>50000 {continue}
            let area=(b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
            if abs(area)<2 {continue}
            let sign=area>0 ? 1.0 : -1.0
            let nx=SIMD3(a.y-b.y,b.y-c.y,c.y-a.y)*sign
            let ny=SIMD3(b.x-a.x,c.x-b.x,a.x-c.x)*sign
            let base=nx*SIMD3(a.x,b.x,c.x)+ny*SIMD3(a.y,b.y,c.y)
            let bias=base+simd_abs(nx)*guardBand.x+simd_abs(ny)*guardBand.y
            let minX=max(0,Int(lo.x)),maxX=min(W-1,Int(hi.x))
            let minY=max(0,Int(lo.y)),maxY=min(H-1,Int(hi.y))
            let bound=max(A.w,B.w,C.w)+0.01
            let nearW=min(A.w,B.w,C.w)
            // Each enlarged tile must lie inside all three half-planes.
            // Solve the inequalities per row, so an oblique face does
            // not require scanning its mostly empty bounding rectangle.
            depth.withUnsafeMutableBufferPointer { table in
                near.withUnsafeMutableBufferPointer { nearTable in
                    rows: for y in minY...maxY {
                        let row=ny*(Double(y)+0.5)-bias
                        var first=Double(minX),last=Double(maxX)
                        for j in 0..<3 {
                            if nx[j]>0 {first=max(first,-row[j]/nx[j]-0.5)}
                            else if nx[j]<0 {last=min(last,-row[j]/nx[j]-0.5)}
                            else if row[j]<=0 {continue rows}
                        }
                        if first>last {continue}
                        let from=Int(ceil(first)),to=Int(floor(last))
                        if from>to {continue}
                        for slot in (y*W+from)...(y*W+to) where bound<table[slot] {
                            table[slot]=bound
                            nearTable[slot]=nearW
                        }
                    }
                }
            }
        }
        ready=true
        buildRanges()
        return DispatchTime.now().uptimeNanoseconds-start<120_000
    }
    // Per-row sparse tables answer "is every tile in this rectangle covered
    // by a face in front of `front`?" in O(height) instead of O(area). They
    // are built once when the mask becomes ready.
    private func buildRanges() {
        let W=Self.width,H=Self.height,L=Self.levels
        maxTable=Array(repeating:-Float.infinity,count:L*H*W)
        minTable=Array(repeating:Float.infinity,count:L*H*W)
        for y in 0..<H {
            let base=y*W
            for x in 0..<W {
                maxTable[base+x]=depth[base+x]
                minTable[base+x]=near[base+x]
            }
            for k in 1..<L {
                let half=1<<(k-1),len=1<<k
                let prev=(k-1)*H*W+y*W,cur=k*H*W+y*W
                if W-len<0 {continue}
                for x in 0...(W-len) {
                    maxTable[cur+x]=max(maxTable[prev+x],maxTable[prev+x+half])
                    minTable[cur+x]=min(minTable[prev+x],minTable[prev+x+half])
                }
            }
        }
        rangeReady=true
    }
    @inline(__always) private func stats(_ l:Int,_ b:Int,_ h:Int,_ u:Int)->(Float,Float) {
        let len=h-l+1
        let k=Self.logTable[len]
        let span=1<<k,x1=h-span+1
        var mx = -Float.infinity
        var mn = Float.infinity
        let offset=k*Self.height*Self.width
        for y in b...u {
            let row=offset+y*Self.width
            mx=max(mx,max(maxTable[row+l],maxTable[row+x1]))
            mn=min(mn,min(minTable[row+l],minTable[row+x1]))
        }
        return (mx,mn)
    }
    @inline(__always) func covers(_ c:Vec3,_ e:Vec3)->Bool {
        guard rangeReady else{return false}
        let p=transform*Vec4(c,1)
        let r=absX*e.x+absY*e.y+absZ*e.z
        let front=p.w-r.w,back=p.w+r.w
        if front<=0.12 || !back.isFinite{return false}
        let W=Self.width,H=Self.height
        let sx=Float(W)*0.5,sy=Float(H)*0.5
        let lo=p-r,hi=p+r
        let l=Int(max(0,min(Float(W-1),sx*(1+lo.x/(lo.x<0 ? front:back))-0.08)))
        let b=Int(max(0,min(Float(H-1),sy*(1+lo.y/(lo.y<0 ? front:back))-0.08)))
        let h=Int(max(0,min(Float(W-1),sx*(1+hi.x/(hi.x>0 ? front:back))+0.08)))
        let u=Int(max(0,min(Float(H-1),sy*(1+hi.y/(hi.y>0 ? front:back))+0.08)))
        if h<l || u<b {return false}
        return stats(l,b,h,u).0<front
    }
    // Occlusion proof valid for every eye within `motionAllowance` metres of
    // the reference eye. The cell's projected box is grown by the relative
    // angular shift of the cell and of the face covering each tile. The
    // expanded box must stay inside the mask (no clamped edges) and every
    // tile in it must be covered by a face whose nearest depth keeps the
    // margin sufficient; otherwise the cell is not used for motion culling.
    @inline(__always) func motionCovers(_ c:Vec3,_ e:Vec3,_ move:Float)->Bool {
        guard rangeReady else{return false}
        if move<=0 {return covers(c,e)}
        let p=transform*Vec4(c,1)
        let r=absX*e.x+absY*e.y+absZ*e.z
        let front=p.w-r.w,back=p.w+r.w
        if front<=0.12 || !back.isFinite{return false}
        let d=Double(move)
        // The eye ball must stay on the near side of the cell's front plane.
        if Double(front)<=d+0.25 || !(Double(front)-d>0.05) {return false}
        let W=Self.width,H=Self.height
        let sx=Double(W)*0.5,sy=Double(H)*0.5
        let lo=p-r,hi=p+r
        let rawL=sx*(1+Double(lo.x)/Double(lo.x<0 ? front:back))-0.08
        let rawR=sx*(1+Double(hi.x)/Double(hi.x>0 ? front:back))+0.08
        let rawB=sy*(1+Double(lo.y)/Double(lo.y<0 ? front:back))-0.08
        let rawT=sy*(1+Double(hi.y)/Double(hi.y>0 ? front:back))+0.08
        if !(rawL.isFinite && rawR.isFinite && rawB.isFinite && rawT.isFinite) {return false}
        if rawL<0 || rawB<0 || rawR>Double(W-1) || rawT>Double(H-1) {return false}
        let l=Int(rawL),b=Int(rawB),h=Int(rawR),u=Int(rawT)
        if l>h || b>u {return false}
        var margin=0.0
        for _ in 0..<4 {
            let m=Int(ceil(margin))
            let l2=l-m,b2=b-m,h2=h+m,u2=u+m
            if l2<0 || b2<0 || h2>W-1 || u2>H-1 {return false}
            let (mx,mn)=stats(l2,b2,h2,u2)
            if !(mx<front) || !mn.isFinite {return false}
            let nearBound=max(Double(mn),0.12)
            let need=focal*d*(1.0/(Double(front)-d)+1.0/nearBound)*Self.motionSafety
            if Double(m)>=need+Self.motionMarginPixels {return true}
            margin=need+Self.motionMarginPixels
        }
        return false
    }
}

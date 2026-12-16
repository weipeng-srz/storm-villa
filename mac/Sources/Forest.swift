import Metal
import simd
import Foundation

// Split the existing opaque foliage at points with no shared vertex on
// either side. Only the in-memory index stream changes order. All original
// mesh vertices, materials and absolute addresses are preserved.
//
// Sectors are deliberately not uniform. The main walking route and the
// review viewpoints sit inside a dense garden, so the near field is cut into
// many medium sectors while the distant forest is left in a few large ones.
// A second, much smaller set of rigid patches (rock, soil, a few fern banks)
// is kept out of the per-frame wind update entirely.
final class Forest {
    private struct Patch {
        var center, extent: Vec3
        var first,count,base,end:Int
        let bend,sag:Float
        // Worst-case displacement from rest under wind<=1.5 and rain<=2.
        let deform:Float
        @inline(__always) func distance2(_ p:Vec3)->Float {
            simd_length_squared(simd_max(simd_abs(p-center)-extent,.zero))
        }
        @inline(__always) func outside(_ plane:Vec4)->Bool {
            let v=Vec3(plane.x,plane.y,plane.z)
            return dot(center,v)+plane.w+dot(extent,simd_abs(v))<0
        }
    }
    // Only quantities that actually change animateBotany's vertex positions.
    // Keep the complete wind direction of the captured pose: rotating an old
    // displacement by the new direction moves the reflection discontinuously.
    struct Pose:Equatable {
        let time,rain,wind:Float
        let direction:SIMD2<Float>
        init(_ f:FrameData) {
            rain=f.climate.x
            wind=max(0,min(1.5,f.climate.y))
            time=wind==0 && rain==0 ? 0:f.eye.w
            direction=wind==0 ? .zero:SIMD2(f.weather.x,f.weather.y)
        }
        var phaseAxis:SIMD2<Float> {
            direction*0.8382573-SIMD2(-direction.y,direction.x)*0.03737373
        }
    }
    struct Sector {
        let patches,indices,lanes:Range<Int>
        let bend,sag:Float
        let focus:SIMD2<Float>
        // Rigid patches: raster, shadow and reflection all read the undeformed
        // rest pose, and the sector is never bent, shifted or refitted.
        let isStatic:Bool
        // Largest per-patch swept displacement in the sector (diagnostics).
        let maxDeform:Float
        // Number of vertices in the sector's wind lanes; dirtyVertices sums
        // this for the sectors refitted in the last prepared frame.
        let vertices:Int
        var runs=0..<0
        var distance=Float.infinity
        var approaching=false
        var near=false
        var anchor:Pose?
        var base=Vec3.zero
        var direct=true
        var shift=Vec3.zero
    }
    // The near field is measured from the main walking route and the typical
    // review viewpoints (places 1, 2, 3, 6, 9 and 16 in route.json). These are
    // scene constants, like the rest of the procedural estate layout.
    static let nearReach:Float=7.0
    static let nearSectorBudget=20
    static let maxSectors=32
    // Rigid: below 1 mm worst-case displacement anywhere. Low-deformation
    // patches are only frozen outside the near field, where a <=2 cm
    // difference between the exact leaf pose and the rest pose cannot be
    // resolved by the main view, shadows or reflections.
    static let rigidLimit:Float=0.001
    static let staticLimit:Float=0.02
    static let staticSectorTarget=1_000_000
    // Rigid sectors are tiny (about 0.1M triangles today); if a future export
    // makes them larger, split them so one static BLAS never grows huge.
    static let maxStaticSectors=4
    // Camera positions of the route's main viewpoints, in world XZ.
    private static let viewpoints:[SIMD2<Float>]=[
        SIMD2(5.59,14.03),SIMD2(4.52,5.18),SIMD2(0.70,-0.63),
        SIMD2(5.86,24.29),SIMD2(14.04,-15.34),SIMD2(21.03,7.35)]
    // The main route's key points (route.json course).
    private static let route:[SIMD2<Float>]=[
        SIMD2(5.86,24.29),SIMD2(5.96,23.53),SIMD2(6.21,20.40),SIMD2(6.18,17.23),
        SIMD2(5.59,14.03),SIMD2(5.32,11.92),SIMD2(4.94,8.96),SIMD2(4.52,7.18),
        SIMD2(3.95,4.51),SIMD2(3.09,1.81),SIMD2(2.01,-0.65),SIMD2(1.79,-0.78),
        SIMD2(3.25,-0.96),SIMD2(5.18,-1.95),SIMD2(5.61,-5.59),SIMD2(8.65,-5.71),
        SIMD2(9.25,-5.52),SIMD2(6.68,-5.57),SIMD2(5.63,-5.41),SIMD2(5.60,-2.11),
        SIMD2(9.91,-0.46),SIMD2(11.09,3.54),SIMD2(10.87,6.81),SIMD2(7.63,8.61),
        SIMD2(7.04,9.48),SIMD2(6.15,12.36),SIMD2(5.59,14.03)]
    // Dense samples of the route plus the review viewpoints. Distance is
    // measured from each patch's swept AABB, as the near test does.
    private static func focusSamples()->[SIMD2<Float>] {
        var points=[SIMD2<Float>]()
        for i in 0..<(route.count-1) {
            let a=route[i],b=route[i+1]
            let length=simd_length(b-a)
            let n=max(1,Int((length/0.35).rounded(.up)))
            for k in 0...n {
                let t=Float(k)/Float(n)
                points.append(a+(b-a)*t)
            }
        }
        points.append(contentsOf:viewpoints)
        return points
    }
    private static func focusDistance(_ center:Vec3,_ extent:Vec3,_ samples:[SIMD2<Float>])->Float {
        let lo=SIMD2(center.x-extent.x,center.z-extent.z)
        let hi=SIMD2(center.x+extent.x,center.z+extent.z)
        var best=Float.infinity
        for p in samples {
            let d=simd_max(simd_max(lo-p,p-hi),.zero)
            best=min(best,simd_length(d))
        }
        return best
    }
    private let stillLeaves:ForestStill
    private var panels:ForestPanels
    private let patches:[Patch]
    private(set) var sectors:[Sector]=[]
    let lanes:MTLBuffer
    private var lastWeather:Pose?
    private var lastEye:Vec3?
    private var lastProjection:Mat4?
    private var lastRadius:Float?
    private var runs=[Range<Int>]()
    private(set) var dirty=[Bool]()
    // Statistics cover foliage alone, in triangles and actual indexed draws.
    private(set) var work=0
    private(set) var submitted=0
    private(set) var draws=0
    private(set) var changing=false
    // Breakdown of the last prepared frame: where the refit work went.
    private(set) var nearWork=0
    private(set) var farWork=0
    private(set) var resyncWork=0
    // Vertices in the dirty sectors (the wind-loop lanes, not triangles).
    private(set) var dirtyVertices=0
    private(set) var corrections=0
    private(set) var resynced=false
    // Sector layout, fixed at load time (read-only for reports and wind-check).
    private(set) var staticSectorCount=0
    private(set) var nearSectorCount=0
    private(set) var farSectorCount=0
    private(set) var staticTriangles=0
    private(set) var nearTriangles=0
    private(set) var farTriangles=0
    var dispatch:Bool { work>0 }

    init(_ gpu:MTLDevice,_ m:Manifest,_ vertices:MTLBuffer,_ indices:MTLBuffer,_ temporary:MTLBuffer)throws {
        panels=ForestPanels(m,vertices,indices)
        stillLeaves=ForestStill(gpu,indices,m,vertices)
        let vi=vertices.contents()
        let ix=indices.contents().assumingMemoryBound(to:UInt32.self)
        var start=Int.max,stop=0,firstVertex=0
        var list=[Patch]()
        // The reverse pass gives the smallest future vertex index. A cut
        // after a triangle is safe if every subsequent index is larger.
        var suffix=[UInt32]()
        for group in m.groups {
            defer {firstVertex+=group.base}
            guard group.rig==World.vegetation else {continue}
            let n=group.count/3,base=group.first
            guard group.solid,n>0,group.base>0,start==Int.max || base==stop else {throw Failure("Unexpected foliage ranges")}
            start=min(start,base);stop=base+group.count
            if suffix.count<=n {suffix=[UInt32](repeating:0,count:n+1)}
            let endVertex=firstVertex+group.base
            suffix[n]=UInt32(endVertex)
            for t in (0..<n).reversed(){
                let j=base+t*3
                suffix[t]=min(suffix[t+1],ix[j],ix[j+1],ix[j+2])
            }
            var low=firstVertex,high=UInt32(firstVertex),begin=base
            for t in 0..<n {
                let j=base+t*3
                high=max(high,ix[j],ix[j+1],ix[j+2])
                let endIndex=j+3
                if t+1 != n && (endIndex-begin<6144 || high>=suffix[t+1]) {continue}
                let upper=Int(suffix[t+1])
                guard upper>low,upper<=endVertex,Int(high)<upper else {throw Failure("Invalid foliage interval")}
                var lo=Vec3(repeating:Float.infinity),hi = -lo
                var maxB:UInt16=0,maxT:UInt16=0
                let leaf=group.family==4
                for u in low..<upper {
                    let p=vi.advanced(by:u*48)
                    let q=p.load(as:Vec4.self)
                    let pos=Vec3(q.x,q.y,q.z)
                    lo=simd_min(lo,pos);hi=simd_max(hi,pos)
                    // Non-negative half floats sort in storage order.
                    maxB=max(maxB,p.load(fromByteOffset:leaf ? 42:40,as:UInt16.self)&0x7fff)
                    if leaf {maxT=max(maxT,p.load(fromByteOffset:44,as:UInt16.self)&0x7fff)}
                }
                let b=Float(Float16(bitPattern:maxB)),tip=Float(Float16(bitPattern:maxT))
                // Shader caps wind at 1.5. Rain can reach 2.0, including
                // wet palm sag of 2*(0.203+0.069*1.5) plus tip flutter.
                let xz=leaf ? 1.89*b+0.39*tip:3.21*b
                let y=leaf ? 0.30*b+0.95*tip:0.95*b
                let extent=(hi-lo)*0.5+Vec3(xz+0.003,y+0.003,xz+0.003)
                list.append(Patch(center:(hi+lo)*0.5,extent:extent,first:begin,count:endIndex-begin,
                                  base:low,end:upper,bend:(leaf ? 1.25:1.62)*b,
                                  sag:leaf ? 0.19*tip:0.104*1.62*b,deform:xz))
                low=upper;begin=endIndex
            }
        }

        // Partition the patches. The route/viewpoint distance decides which
        // patches belong to the near field; worst-case deformation decides
        // which patches are rigid enough to leave out of the wind update.
        let focusSamples=Self.focusSamples()
        var focus=[Float](repeating:0,count:list.count)
        for j in list.indices {focus[j]=Self.focusDistance(list[j].center,list[j].extent,focusSamples)}
        var rigid=[Int](),near=[Int](),far=[Int]()
        for j in list.indices {
            let d=list[j].deform
            if d<=Self.rigidLimit || (d<=Self.staticLimit && focus[j]>Self.nearReach) {
                rigid.append(j)
            } else if focus[j]<=Self.nearReach {
                near.append(j)
            } else {
                far.append(j)
            }
        }
        staticTriangles=rigid.reduce(0){$0+list[$1].count}/3
        nearTriangles=near.reduce(0){$0+list[$1].count}/3
        farTriangles=far.reduce(0){$0+list[$1].count}/3

        // Rigid patches are grouped in their original order. They do not
        // refit, so their size matters only for BLAS build time, not per frame.
        var staticGroups=[[Int]]()
        if !rigid.isEmpty {
            let total=rigid.reduce(0){$0+list[$1].count}
            let count=max(1,min(Self.maxStaticSectors,Int((Float(total/3)/Float(Self.staticSectorTarget)).rounded(.up))))
            let ideal=total/count
            var current=[Int](),size=0
            for j in rigid {
                if !current.isEmpty && size+list[j].count>ideal && staticGroups.count<count-1 {
                    staticGroups.append(current);current=[];size=0
                }
                current.append(j);size+=list[j].count
            }
            if !current.isEmpty {staticGroups.append(current)}
        }

        // Split a group into `count` spatial sectors. The split axis is the
        // longest centre extent; the cut balances deformation-weighted cost,
        // so a sector full of flexible leaves stays smaller than a stiff one.
        func split(_ indices:[Int],_ count:Int)->[[Int]] {
            guard count>0, !indices.isEmpty else {return []}
            if count==1 || indices.count==1 {return [indices]}
            @inline(__always) func cost(_ j:Int)->Float {
                Float(list[j].count)*(1+list[j].deform)
            }
            var nodes=[[Int]]()
            nodes.append(indices)
            while nodes.count<count {
                var pick = -1, bestCost:Float = -1
                for (i,node) in nodes.enumerated() where node.count>1 {
                    var sum:Float=0
                    for j in node {sum+=cost(j)}
                    if sum>bestCost {bestCost=sum;pick=i}
                }
                if pick<0 {break}
                let node=nodes.remove(at:pick)
                var lo=Vec3(repeating:Float.infinity),hi = -lo
                for j in node {lo=simd_min(lo,list[j].center);hi=simd_max(hi,list[j].center)}
                let size=hi-lo
                let dim=size.x>size.z ? (size.x>size.y ? 0:1):(size.z>size.y ? 2:1)
                let sorted=node.sorted {
                    let a=list[$0].center[dim],b=list[$1].center[dim]
                    return a != b ? a<b:$0<$1
                }
                var total:Float=0
                for j in sorted {total+=cost(j)}
                var acc:Float=0,k=1
                for i in 0..<(sorted.count-1) {
                    acc+=cost(sorted[i])
                    if acc>=total*0.5 {k=i+1;break}
                }
                k=max(1,min(sorted.count-1,k))
                nodes.append(Array(sorted[..<k]))
                nodes.append(Array(sorted[k...]))
            }
            return nodes
        }

        // Reserve sectors for the rigid patches first, then share the rest
        // between the near field and the distant forest. With the current
        // single rigid sector this yields 20 near + 11 far for 32 sectors.
        let dynamicBudget=Self.maxSectors-staticGroups.count
        var nearBudget=min(Self.nearSectorBudget,dynamicBudget)
        if near.isEmpty {nearBudget=0}
        if far.isEmpty {nearBudget=dynamicBudget}
        var farBudget=dynamicBudget-nearBudget
        if far.isEmpty {farBudget=0}
        let nearGroups=split(near,nearBudget)
        let farGroups=split(far,farBudget)
        let groups=nearGroups+farGroups+staticGroups
        let staticStart=groups.count-staticGroups.count
        nearSectorCount=nearGroups.count
        farSectorCount=farGroups.count
        staticSectorCount=staticGroups.count
        precondition(groups.count<=Self.maxSectors)

        // Flatten the sector groups into the final patch order. Every sector's
        // patches become contiguous in the reordered index stream, so
        // ForestStill cell spans and ray-indexed runs stay aligned.
        var ordered=[Patch]()
        ordered.reserveCapacity(list.count)
        var sectorRanges=[Range<Int>]()
        for group in groups {
            let begin=ordered.count
            for j in group {ordered.append(list[j])}
            sectorRanges.append(begin..<ordered.count)
        }
        var ranges=[SIMD2<UInt32>]()
        let count=max(0,stop-(list.isEmpty ? 0:start))
        let ready=temporary.length>=count*4
        let tmp=ready ? temporary.contents():UnsafeMutableRawPointer.allocate(byteCount:count*4,alignment:16)
        defer { if !ready {tmp.deallocate()} }
        if count>0 {tmp.copyMemory(from:ix.advanced(by:start),byteCount:count*4)}
        var next=start
        for (slot,range) in sectorRanges.enumerated() {
            let first=next
            let isStatic=slot>=staticStart
            var bend:Float=0,sag:Float=0,weight:Float=0,focus=Vec3.zero,maxDeform:Float=0,vertices=0
            for j in range {
                let item=ordered[j]
                let src=tmp.advanced(by:(item.first-start)*4)
                UnsafeMutableRawPointer(ix.advanced(by:next)).copyMemory(from:src,byteCount:item.count*4)
                stillLeaves.append(next,item.count,item.base,item.end,vi)
                ordered[j].first=next;next+=item.count
                let scale=Float(item.count)
                bend+=scale*item.bend;sag+=scale*item.sag;weight+=scale;focus+=item.center*scale
                maxDeform=max(maxDeform,item.deform)
                vertices+=item.end-item.base
                for v in stride(from:item.base,to:item.end,by:256) {
                    ranges.append(SIMD2(UInt32(v),UInt32(min(256,item.end-v))))
                }
            }
            focus/=weight
            // Rigid sectors keep zero motion: they are never shifted or refit.
            sectors.append(Sector(patches:range,indices:first..<next,lanes:slot..<ranges.count,
                                  bend:isStatic ? 0:min(0.19,bend/weight*0.55),
                                  sag:isStatic ? 0:sag/weight*0.55,
                                  focus:SIMD2(focus.x,focus.z),isStatic:isStatic,
                                  maxDeform:isStatic ? 0:maxDeform,vertices:vertices))
        }
        precondition(list.isEmpty || next==stop)
        patches=ordered
        stillLeaves.finish(sectors.count)
        runs.reserveCapacity(1024)
        dirty=[Bool](repeating:false,count:sectors.count)
        if ranges.isEmpty {ranges.append(.zero)}
        lanes=try checked(ranges.withUnsafeBytes{gpu.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)},"Leaf ranges")
        lanes.label="Leaf vertex runs"
        // Rigid patches still occupy their wind-buffer slice. World fills the
        // whole leaf span with the rest pose at load time, so a direct static
        // sector reads the same undeformed surface as its immutable BLAS.
    }

    // The view can be stationary while weather continues to change. All
    // directional and rain extremes are inside the precomputed patch bounds.
    private func project(_ projection:Mat4,_ eye:Vec3,_ moved:Bool) {
        panels.prepare(projection,eye)
        let m=projection.transpose
        let x=m.columns.0,y=m.columns.1,z=m.columns.2,w=m.columns.3
        let left=w+x,right=w-x,bottom=w+y,top=w-y
        runs.removeAll(keepingCapacity:true)
        submitted=0
        for i in sectors.indices {
            let start=runs.count
            var nearest=Float.infinity
            var begin=0,end=0
            for j in sectors[i].patches {
                let p=patches[j]
                if moved {nearest=min(nearest,p.distance2(eye))}
                if p.outside(w) || p.outside(left) || p.outside(right) ||
                   p.outside(bottom) || p.outside(top) || p.outside(z) ||
                   panels.blocked(p.center-eye,p.extent) {continue}
                if end==0 {begin=p.first}
                else if p.first>end {
                    runs.append(begin..<end)
                    submitted+=(end-begin)/3
                    begin=p.first
                }
                end=p.first+p.count
            }
            if end>begin {
                runs.append(begin..<end)
                submitted+=(end-begin)/3
            }
            if moved {
                let d=sqrt(nearest)
                let old=sectors[i].distance
                sectors[i].approaching=old.isFinite && old>d+0.001
                sectors[i].distance=d
            }
            sectors[i].runs=start..<runs.count
        }
        draws=runs.count
        lastProjection=projection
        lastEye=eye
    }

    // As in Shared.metal, rotate the travelling front with the wind. The
    // average crown follows this wave between exact secondary-ray updates.
    private func motion(_ sector:Sector,_ state:Pose)->Vec3 {
        let phase=dot(sector.focus,state.phaseAxis)
        let a=state.time*1.13-phase
        let swell:Float=0.49+0.31*sin(a*0.61)+0.20*cos(a*1.71+2.1)
        let gust:Float=0.14+0.73*swell+0.136*sin(a*3.05)
        let push=sector.bend*state.wind*gust
        let sag=sector.sag*state.rain*(1+0.17*sin(1.824*state.time+phase))
        return Vec3(state.direction.x*push,-0.155*push-sag,state.direction.y*push)
    }

    // Rank distant sectors for a bounded exact refresh. The rigid shift
    // already follows the sector's average crown motion, so the residual is
    // the differential deformation accumulated since the anchor plus any
    // one-off wind/rain/direction change. Age is a separate term: a sector
    // that has waited too long is refreshed even when its estimated error is
    // small, which is what keeps stable wind and rain from starving the far
    // forest (the old priority returned 0 when the weather was unchanged).
    private func priority(_ s:Sector,_ current:Pose,_ old:Pose,_ elapsed:Float)->Float {
        let sway=s.bend*current.wind+s.sag*current.rain
        let drift=2*sway*(1-exp(-max(0,elapsed)/Self.driftTau))
        let turn=abs(dot(s.focus,current.phaseAxis-old.phaseAxis))
        let flow=simd_length(current.direction*current.wind-old.direction*old.wind)
        let load=s.bend*(flow+0.5*min(1,turn)*min(current.wind,old.wind)) +
                 s.sag*abs(current.rain-old.rain)
        let error=drift+load
        let limit:Float=s.runs.isEmpty ? 0.0028:0.0015
        let allowed=max(0.018,s.distance*limit)
        // The age term carries twice the weight of a full error budget, so a
        // stale sector is refreshed even when a high-deformation neighbour
        // keeps scoring above its allowed error. At 60 fps this bounds the
        // longest wait to roughly maxWait; at low frame rates the adaptive
        // limit below grows with the actual frame time.
        return error/allowed + 2*elapsed/Self.maxWait
    }
    private static let driftTau:Float=0.35
    // Soft longest-wait target; the per-frame limit is raised to at least the
    // time needed to cycle through the far set at the current frame rate.
    private static let maxWait:Float=0.25

    // Camera rays always use the full leaf animation. Never remove a
    // hidden sector from the acceleration structure: its shadow and its
    // reflection in a window can remain visible after the tree leaves view.
    func prepare(_ f:FrameData,_ radius:Float) {
        let eye=Vec3(f.eye.x,f.eye.y,f.eye.z)
        let moved=lastEye != eye
        let viewChanged=moved || lastProjection != f.viewProj
        let state=Pose(f)
        let dt=max(0,min(0.1,f.gaze.w))
        let photo=f.optics.w>0.5
        let high=f.lens.y>=1.5
        // Renderer passes radius 0 for quality>=1.5 and for tripod captures.
        // Quality 0/1 keep the original 5 m near field. Quality 2/3 (default
        // and photography quality) use a 7 m near field and two far
        // corrections per frame; photography and any explicit radius 0 stay
        // fully exact.
        let reach:Float=photo ? 0:(high ? Self.nearReach:max(0,radius))
        let budget=high && !photo ? 2:1
        let initial=lastWeather==nil
        let changing=state != lastWeather
        // A weather jump or a discontinuous clock (time set by a tool, a
        // photo jump, resuming from pause) is not approximated: refresh every
        // dynamic sector once, then fall back to bounded corrections.
        var resync=initial || reach==0
        if !resync, let old=lastWeather, changing {
            let windJump=abs(state.wind-old.wind)
            let rainJump=abs(state.rain-old.rain)
            // Calm poses have no meaningful wind direction; only compare it
            // when both poses are actually windy.
            let turnJump=state.wind>0.05 && old.wind>0.05 ? simd_length(state.direction-old.direction):0
            // A frozen clock (same time, dt passed only for exposure) is not a jump.
            let timeJump=state.time==old.time ? 0:abs((state.time-old.time)-dt)
            resync=windJump>0.35 || rainJump>0.75 || turnJump>0.55 || timeJump>0.12
        }
        self.changing=changing
        nearWork=0;farWork=0;resyncWork=0;corrections=0;resynced=resync;dirtyVertices=0
        if dispatch {
            for i in dirty.indices {dirty[i]=false}
            work=0
        }
        // First compute the current runs/panels, then give ForestStill a
        // chance to drop proven-occluded cells on every frame, including
        // moving ones. ForestStill owns the validity/margin decision.
        if viewChanged {project(f.viewProj,eye,moved)}
        stillLeaves.refine(f,panels,sectors,runs,&draws,&submitted)
        if !changing && !viewChanged && lastRadius==reach && !pendingCorrection {return}
        lastWeather=state
        lastRadius=reach
        if resync {
            for i in sectors.indices where !sectors[i].isStatic {
                let s=sectors[i]
                if s.anchor==state {
                    sectors[i].direct=true
                    sectors[i].shift = .zero
                    continue
                }
                capture(i,state,motion(s,state))
            }
            resyncWork=work
            pendingCorrection=false
            return
        }
        var candidates=[Int]()
        var waits=[Float](repeating:0,count:sectors.count)
        var scores=[Float](repeating:0,count:sectors.count)
        for i in sectors.indices {
            let s=sectors[i]
            if s.isStatic {
                // Rigid sectors stay at the rest pose: direct=true reads the
                // rest wind stream in raster and ray passes alike.
                sectors[i].direct=true
                sectors[i].shift = .zero
                sectors[i].near=false
                continue
            }
            // A one-off weather correction is not an entry into the near
            // field. Latch only real approaches, so a stationary observer
            // does not inherit extra refits after a photo or a rain change.
            let closing=moved && s.approaching && reach>0 && s.distance<=reach+0.30
            let nearby=s.distance<=reach || (s.near && s.distance<=reach+0.45)
            sectors[i].near=reach>0 && nearby
            if s.anchor==state {
                sectors[i].direct=true
                sectors[i].shift = .zero
                continue
            }
            let offset=motion(s,state)
            let shift=offset-s.base
            // Start at a low point in the far instance's motion during
            // the approach, without delaying the exact distance cut.
            let entering=closing && simd_length_squared(shift)<0.012*0.012
            if nearby || entering {
                if entering {sectors[i].near=true}
                let tris=s.indices.count/3
                capture(i,state,offset)
                nearWork+=tris
                continue
            }
            sectors[i].direct=false
            sectors[i].shift=shift
            if let old=s.anchor {
                let elapsed=max(0,state.time-old.time)
                waits[i]=elapsed
                scores[i]=priority(s,state,old,elapsed)
                candidates.append(i)
            }
        }
        // Never exceed the per-quality correction budget. Among the distant
        // sectors, the oldest overdue ones go first; remaining slots are
        // ranked by accumulated error and wait. The effective longest wait is
        // the time to cycle through the far set at this budget, and at least
        // `maxWait` when the frame rate allows it.
        var chosen=[Int]()
        var maxWait=Self.maxWait
        if !candidates.isEmpty {
            let drain=(candidates.count+budget-1)/budget
            maxWait=max(Self.maxWait,Float(drain)*dt*1.05)
            let overdue=candidates.filter{waits[$0]>=maxWait}.sorted{
                waits[$0] != waits[$1] ? waits[$0]>waits[$1]:$0<$1
            }
            for i in overdue.prefix(budget) {chosen.append(i)}
            if chosen.count<budget {
                let rest=candidates.filter{!chosen.contains($0)}.sorted{
                    scores[$0] != scores[$1] ? scores[$0]>scores[$1]:$0<$1
                }
                chosen.append(contentsOf:rest.prefix(budget-chosen.count))
            }
        }
        for i in chosen {
            let tris=sectors[i].indices.count/3
            capture(i,state,motion(sectors[i],state))
            farWork+=tris
            corrections+=1
        }
        // Keep draining after the weather stops changing if any distant
        // sector still carries an older weather pose or has waited too long.
        // Time-based steady drift is handled by `changing` alone, so a
        // frozen clock settles and then stops refitting and rebuilding.
        var backlog=false
        for i in candidates where !chosen.contains(i) {
            let s=sectors[i]
            guard let old=s.anchor else {continue}
            if old.rain != state.rain || old.wind != state.wind || old.direction != state.direction ||
               waits[i]>=maxWait {backlog=true;break}
        }
        pendingCorrection=backlog
    }

    private var pendingCorrection=false
    private func capture(_ i:Int,_ state:Pose,_ offset:Vec3) {
        sectors[i].anchor=state
        sectors[i].base=offset
        sectors[i].direct=true
        sectors[i].shift = .zero
        work+=sectors[i].indices.count/3
        dirtyVertices+=sectors[i].vertices
        dirty[i]=true
    }

    // Call after prepare with an eye-relative centre and world-space half extents.
    func cameraBlocked(_ centerRelative:Vec3,_ extent:Vec3)->Bool {
        panels.blocked(centerRelative,extent)
    }

    func draw(_ encoder:MTLRenderCommandEncoder,_ indices:MTLBuffer) {
        var previous:Bool?
        for (id,sector) in sectors.enumerated() where !sector.runs.isEmpty {
            if previous != sector.direct {
                var entry=Rig()
                entry.index.y=sector.direct ? 1:0
                encoder.setVertexBytes(&entry,length:MemoryLayout<Rig>.stride,index:2)
                previous=sector.direct
            }
            if stillLeaves.draw(id,encoder) {continue}
            for i in sector.runs {
                let run=runs[i]
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:run.count,indexType:.uint32,
                                              indexBuffer:indices,indexBufferOffset:4*run.lowerBound)
            }
        }
    }
}

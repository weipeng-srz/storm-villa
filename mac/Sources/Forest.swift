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
        // Worst-case displacement from rest under wind<=1.5 and rain<=2
        // (animateBotany clamps both; see the bounds in prepare()).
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
            // animateBotany caps rain at 2.0 like wind at 1.5: the motion
            // envelope below is derived for rain<=2, so a benchmark RAIN
            // above 2 must not silently exceed the swept bounds.
            rain=max(0,min(2.0,f.climate.x))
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
    // One byte per scene vertex: 1 when the raster triangle must run through
    // the cutout pipeline. Built once from the immutable geometry before the
    // index stream is partitioned, so the renderer can split the exact same
    // triangle set into a cutout-free pass and a cutout pass.
    let leafRisk:MTLBuffer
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

    init(_ gpu:MTLDevice,_ m:Manifest,_ vertices:MTLBuffer,_ indices:MTLBuffer,_ temporary:MTLBuffer,
         risk:MTLBuffer? = nil)throws {
        if let risk {leafRisk=risk}
        else {leafRisk=try Forest.makeLeafRisk(gpu,m,vertices,indices)}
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
                // Shader caps wind at 1.5 and rain at 2.0. Family 4 worst
                // case: displacement 1.25*1.5*1.006*b=1.886b; palm-finger
                // flutter .649*(1.08+.39)*.25*1.5*1.064*tip=.381tip; sag
                // 2*(0.203+0.069*1.5)*tip=.613tip; vertical flutter
                // .55*1.47*.25*1.5*1.064*tip=.323tip. The 0.30/0.95 factors
                // cover .292b+.936tip and 1.89/0.39 cover 1.886b+.381tip.
                let xz=leaf ? 1.89*b+0.39*tip:3.21*b
                let y=leaf ? 0.30*b+0.95*tip:0.95*b
                let extent=(hi-lo)*0.5+Vec3(xz+0.003,y+0.003,xz+0.003)
                list.append(Patch(center:(hi+lo)*0.5,extent:extent,first:begin,count:endIndex-begin,
                                  base:low,end:upper,bend:(leaf ? 1.25:1.62)*b,
                                  // motion multiplies by (1+0.17 sin) and
                                  // rain; .262*1.17=.3065 is the palm-finger
                                  // sag coefficient (0.203+0.069*1.5).
                                  sag:leaf ? 0.262*tip:0.104*1.62*b,deform:xz))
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
            // `ranges` accumulates every sector's vertex runs in this same
            // order, so a sector owns exactly the lanes emitted while it is
            // processed. Using `slot..<ranges.count` would dispatch runs from
            // all later sectors (and the static sector) again for each dirty
            // sector: a 7-10x over-dispatch in bendLeaves.
            let laneStart=ranges.count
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
            sectors.append(Sector(patches:range,indices:first..<next,lanes:laneStart..<ranges.count,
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

    // Mirrors Shared.metal's weatherRelief/weatherGustExposure (067): the
    // ridge bands of forest.js hills() and the along-wind terrain exposure.
    // Keep these coefficients in sync with Shared.metal; wind-check.swift
    // mirrors the same functions for the plant vertex pose.
    private static func gustSmooth(_ t:Float)->Float {
        let c = max(0, min(1, t)); return c * c * (3 - 2 * c)
    }
    private static func gustRelief(_ x:Float, _ z:Float)->Float {
        let qx = max(0, x - 24.22), qz = max(0, -20.9 - z)
        let d = sqrt(qx * qx + qz * qz)
        let r = d + 2.67 * sin(0.112 * x + 0.086 * z) + 2.1 * cos(0.087 * x - 0.117 * z)
        let fold = 3.13 * exp(-((r - 13) / 5.2) * ((r - 13) / 5.2))
                 + 6.38 * exp(-((r - 31) / 8.6) * ((r - 31) / 8.6))
                 + 10.37 * exp(-((r - 57) / 10.7) * ((r - 57) / 10.7))
                 + 15.49 * exp(-((r - 91) / 14.5) * ((r - 91) / 14.5))
        let massif = 1 + 0.246 * sin(0.068 * x - 0.041 * z) + 0.17 * cos(0.064 * x + 0.059 * z)
        let west = -3.36 + 0.072 * max(0, -20.9 - z) + 1.33 * cos(0.165 * z)
        let shoulder = gustSmooth((x - west) / 49.8)
        let end = gustSmooth((54 - z) / 24)
        let growth = gustSmooth(d * 0.14)
        return fold * massif * growth * (0.195 + 0.805 * shoulder) * end
    }
    private static func gustExposure(_ p:SIMD2<Float>, _ wind:SIMD2<Float>)->Float {
        let dir = wind * (1 / sqrt(max(simd_length_squared(wind), 1e-8)))
        let span:Float = 11
        let h0 = gustRelief(p.x, p.y)
        let up = gustRelief(p.x - dir.x * span, p.y - dir.y * span)
        let down = gustRelief(p.x + dir.x * span, p.y + dir.y * span)
        let e = 0.55 * (2 * h0 - up - down) + 0.5 * (down - up)
        var s = max(-1.3, min(1.3, e * 0.34))
        s *= gustSmooth((p.x + 4) / 6)
        let qx = max(0, p.x - 24.22), qz = max(0, -20.9 - p.y)
        s *= gustSmooth(sqrt(qx * qx + qz * qz) / 3)
        return s
    }
    // As in Shared.metal, rotate the travelling front with the wind. The
    // average crown follows this wave between exact secondary-ray updates.
    // The terrain lead/swing mirrors Shared.weatherGustSway at the sector
    // focus; exact refits use each vertex's own position.
    private func motion(_ sector:Sector, _ state:Pose)->Vec3 {
        let phase = dot(sector.focus, state.phaseAxis)
        let s = Self.gustExposure(sector.focus, state.direction)
        let a = (state.time + 0.72 * s) * 1.13 - phase
        let swell:Float = 0.49 + 0.31 * sin(a * 0.61) + 0.20 * cos(a * 1.71 + 2.1)
        let gust:Float = 0.14 + 0.73 * swell + 0.136 * sin(a * 3.05)
        // Valleys and lee slopes swing less around weatherPulse's mean (the
        // world gust's pivot). The push expression keeps room-bounds' motion
        // regex (push = sector.bend * state.wind * gust).
        let swing:Float = s < 0 ? 1 + 0.30 * s : 1
        let push = sector.bend * state.wind * gust * swing + sector.bend * state.wind * 0.4977 * (1 - swing)
        let sag = sector.sag * state.rain * (1 + 0.17 * sin(1.824 * state.time + phase))
        return Vec3(state.direction.x * push, -0.155 * push - sag, state.direction.y * push)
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

    // 015: which secondary consumers can see foliage this frame. Any true
    // channel needs the wind/refit/TLAS update. Only a sky-only frame (no
    // visible raster receiver, glass pane, water/wet receiver or shadow
    // receiver) can skip it: the main raster then animates every leaf exactly
    // in the vertex shader (direct=false), and no ray pass samples the tree.
    struct SecondaryContribution:Equatable {
        var main=false, glass=false, water=false, shadows=false
        static let all=SecondaryContribution(main:true,glass:true,water:true,shadows:true)
        var any:Bool { main || glass || water || shadows }
    }
    private(set) var secondarySkipped=false
    private(set) var secondarySkipFrames=0

    // Camera rays always use the full leaf animation. Never remove a
    // hidden sector from the acceleration structure: its shadow and its
    // reflection in a window can remain visible after the tree leaves view.
    func prepare(_ f:FrameData,_ radius:Float,
                 contribution:SecondaryContribution = .all) {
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
        // 015: a sky-only frame skips the foliage update entirely; the first
        // frame after a skip re-anchors every sector like an initial build.
        let resumed=secondarySkipFrames>0
        // 015: defer the final decision until `project` has current runs.
        let skipCandidate = !contribution.any && !initial && reach>0 && !photo
        // A weather jump, or a discontinuous clock while the camera stays
        // still (a tool clock reset, a photo jump, resuming from pause), is
        // not approximated: refresh every dynamic sector once, then fall back
        // to bounded corrections. A clock reset that coincides with a camera
        // cut keeps the near field exact and drains the far set within the
        // normal correction budget instead of re-fitting the whole forest on
        // the cut frame (see below).
        var resync=initial || reach==0 || resumed
        if !resync, let old=lastWeather, changing {
            let windJump=abs(state.wind-old.wind)
            let rainJump=abs(state.rain-old.rain)
            // Calm poses have no meaningful wind direction; only compare it
            // when both poses are actually windy.
            let turnJump=state.wind>0.05 && old.wind>0.05 ? simd_length(state.direction-old.direction):0
            // A frozen clock (same time, dt passed only for exposure) is not a jump.
            let timeJump=state.time==old.time ? 0:abs((state.time-old.time)-dt)
            // A clock jump only forces a full re-anchor while the camera is
            // still. A real view cut (or a tool that resets TIME at every
            // cut) keeps the near field exact and refreshes the far set
            // through the bounded correction budget, so the cut never charges
            // a full 14-22.5M-triangle resync. Photo/tripod frames already
            // take the exact reach==0 path; weather jumps still resync.
            resync=windJump>0.35 || rainJump>0.75 || turnJump>0.55 || (timeJump>0.12 && !moved)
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
        // 015: never skip while any foliage sector is submitted to the main
        // view. `runs` is from this frame's project, so a first foliage-only
        // frame after a sky-only cut cannot skip the TLAS/BLAS update.
        let skip = skipCandidate && runs.isEmpty
        if skip {
            // Raster stays exact: not touching `direct` here would read the
            // stale wind buffer, so every dynamic sector animates in the
            // vertex shader. Shifts stay frozen, so world.rigs/updateTrees
            // keep the previous TLAS and nothing is bent or refitted.
            for i in sectors.indices where !sectors[i].isStatic {
                sectors[i].direct=false
                sectors[i].near=false
            }
            work=0;nearWork=0;farWork=0;resyncWork=0;corrections=0;resynced=false;dirtyVertices=0
            pendingCorrection=false
            secondarySkipped=true;secondarySkipFrames+=1
            lastWeather=state
            lastRadius=reach
            return
        }
        secondarySkipped=false
        if resumed {secondarySkipFrames=0}
        if !changing && !viewChanged && lastRadius==reach && !pendingCorrection && !resumed {return}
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
                // After a clock jump the camera may have moved too; an anchor
                // stamped later than the new clock is just as stale as an
                // older one, so age is the absolute clock difference. Normal
                // playback is monotonic and keeps the same value.
                let elapsed=abs(state.time-old.time)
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

    // Conservative raster cutout proof. A triangle only needs the discard
    // shader when one of its vertices is in a risky species/layer/age class,
    // or when its interpolated attributes could cross such a class boundary.
    // Triangles that can be cut are propagated to their whole shared-vertex
    // component, so the two raster passes always own a complete triangle and
    // never split one. The rules mirror floraLeafGap/floraGroveGap, the
    // dormant atlas-alpha branch in floraSpecimen, and the shader cutout
    // function constants in Shared.metal; keep them in sync when a new cutout
    // is added.
    private static func makeLeafRisk(_ gpu:MTLDevice,_ m:Manifest,_ vertices:MTLBuffer,
                                     _ indices:MTLBuffer) throws -> MTLBuffer {
        let nv=max(1,m.nv)
        let output=try checked(gpu.makeBuffer(length:nv,options:.storageModeShared),"Leaf cutout proof")
        output.label="Leaf cutout proof"
        guard m.nv>0 else{return output}
        let size=m.nv
        let parent=UnsafeMutablePointer<Int32>.allocate(capacity:size)
        let rootRisk=UnsafeMutablePointer<UInt8>.allocate(capacity:size)
        let attr=UnsafeMutablePointer<UInt32>.allocate(capacity:size)
        defer { parent.deallocate();rootRisk.deallocate();attr.deallocate() }
        let vp=vertices.contents()
        for i in 0..<size {
            parent[i]=Int32(i)
            let p=vp.advanced(by:i*48)
            let family=p.load(fromByteOffset:12,as:UInt16.self)
            let species=p.load(fromByteOffset:32,as:UInt8.self)
            let age=p.load(fromByteOffset:34,as:UInt8.self)
            let layer=p.load(fromByteOffset:39,as:UInt8.self)
            attr[i]=UInt32(family&0xff)|(UInt32(species)<<8)|(UInt32(age)<<16)|(UInt32(layer)<<24)
            var risky:UInt8=0
            if family==5 {
                // The garden wing can cut its own grove openings (and shares
                // the atlas-alpha branch), so it keeps the full discard shader.
                risky=1
            }else if family==4 && layer != 3 {
                let k=Int(species)
                // k=5 has modelled Monstera holes; k=1..4 can tear with age;
                // layer-0 k<=3 still uses the atlas-alpha silhouette.
                if k==5 || (k>0 && k<6 && Float(age)/255.0 > 0.71) || (k<=3 && layer==0) {risky=1}
            }
            rootRisk[i]=risky
        }
        @inline(__always) func find(_ x:Int)->Int {
            var r=x
            while Int(parent[r]) != r {r=Int(parent[r])}
            var c=x
            while Int(parent[c]) != c {let next=Int(parent[c]);parent[c]=Int32(r);c=next}
            return r
        }
        let ix=indices.contents().assumingMemoryBound(to:UInt32.self)
        for g in m.groups where g.rig==World.vegetation && g.solid && (g.family==4 || g.family==5) {
            let n=g.count/3
            for t in 0..<n {
                let a=Int(ix[g.first+t*3]),b=Int(ix[g.first+t*3+1]),c=Int(ix[g.first+t*3+2])
                guard a>=0,a<size,b>=0,b<size,c>=0,c<size else {continue}
                var ra=find(a),rb=find(b)
                if ra != rb {parent[rb]=Int32(ra);rootRisk[ra] |= rootRisk[rb]}
                ra=find(a);rb=find(c)
                if ra != rb {parent[rb]=Int32(ra);rootRisk[ra] |= rootRisk[rb]}
                if attr[a] != attr[b] || attr[a] != attr[c] {rootRisk[find(a)]=1}
            }
        }
        let risk=output.contents().assumingMemoryBound(to:UInt8.self)
        for i in 0..<size {risk[i]=rootRisk[find(i)]}
        return output
    }

    func draw(_ encoder:MTLRenderCommandEncoder,_ indices:MTLBuffer,
              safe:MTLRenderPipelineState,cut:MTLRenderPipelineState) {
        var previous:Bool?
        for (id,sector) in sectors.enumerated() where !sector.runs.isEmpty {
            if previous != sector.direct {
                var entry=Rig()
                entry.index.y=sector.direct ? 1:0
                encoder.setVertexBytes(&entry,length:MemoryLayout<Rig>.stride,index:2)
                previous=sector.direct
            }
            if stillLeaves.draw(id,encoder,safe:safe,cut:cut) {continue}
            // Both passes see the complete visible runs. The vertex functions
            // mask the disjoint safe/cut triangle sets, so the pair preserves
            // the old single draw's exact geometry while the safe pass runs
            // with no fragment discard.
            for state in [safe,cut] {
                encoder.setRenderPipelineState(state)
                for i in sector.runs {
                    let run=runs[i]
                    encoder.drawIndexedPrimitives(type:.triangle,indexCount:run.count,indexType:.uint32,
                                                  indexBuffer:indices,indexBufferOffset:4*run.lowerBound)
                }
            }
        }
    }
}

import Metal
import simd
import Foundation

// Split the existing opaque foliage at points with no shared vertex on
// either side. Only the in-memory index stream changes order. All original
// mesh vertices, materials and absolute addresses are preserved.
final class Forest {
    private struct Patch {
        var center, extent: Vec3
        var first,count,base,end:Int
        let bend,sag:Float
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
        var runs=0..<0
        var distance=Float.infinity
        var approaching=false
        var near=false
        var anchor:Pose?
        var base=Vec3.zero
        var direct=true
        var shift=Vec3.zero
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
                                  sag:leaf ? 0.19*tip:0.104*1.62*b))
                low=upper;begin=endIndex
            }
        }

        // A median split keeps related beds together and balances work.
        // Also bound the number of 80-byte Rig records in the inline buffer.
        var cuts=[Range<Int>]()
        func divide(_ r:Range<Int>,_ depth:Int,_ withinSector:Bool=false){
            if withinSector && r.count<8 {return}
            var lo=Vec3(repeating:Float.infinity),hi = -lo
            var total=0
            for j in r {
                lo=simd_min(lo,list[j].center);hi=simd_max(hi,list[j].center)
                total+=list[j].count
            }
            let local=withinSector || r.count<2 || depth==5 || total<=2_300_000
            if local && !withinSector {cuts.append(r)}
            if local && r.count<8 {return}
            let size=hi-lo
            let dim=size.x>size.z ? (size.x>size.y ? 0:1):(size.z>size.y ? 2:1)
            list[r].sort{$0.center[dim]<$1.center[dim]}
            // Inside a sector order small neighbours together. Frustum
            // and wall cuts then leave fewer disjoint indexed draws.
            var mid=r.lowerBound+r.count/2
            if !local {
                var sizeSoFar=0
                mid=r.lowerBound
                repeat {sizeSoFar+=list[mid].count;mid+=1}
                    while sizeSoFar<total/2 && mid<r.upperBound-1
            }
            divide(r.lowerBound..<mid,depth+1,local)
            divide(mid..<r.upperBound,depth+1,local)
        }
        if !list.isEmpty {divide(list.indices,0)}
        var ranges=[SIMD2<UInt32>]()
        let count=max(0,stop-(list.isEmpty ? 0:start))
        let ready=temporary.length>=count*4
        let tmp=ready ? temporary.contents():UnsafeMutableRawPointer.allocate(byteCount:count*4,alignment:16)
        defer { if !ready {tmp.deallocate()} }
        if count>0 {tmp.copyMemory(from:ix.advanced(by:start),byteCount:count*4)}
        var next=start
        for range in cuts {
            let first=next,slot=ranges.count
            var bend:Float=0,sag:Float=0,weight:Float=0,focus=Vec3.zero
            for j in range {
                let item=list[j]
                let src=tmp.advanced(by:(item.first-start)*4)
                UnsafeMutableRawPointer(ix.advanced(by:next)).copyMemory(from:src,byteCount:item.count*4)
                stillLeaves.append(next,item.count,item.base,item.end,vi)
                list[j].first=next;next+=item.count
                let scale=Float(item.count)
                bend+=scale*item.bend;sag+=scale*item.sag;weight+=scale;focus+=item.center*scale
                for v in stride(from:item.base,to:item.end,by:256) {
                    ranges.append(SIMD2(UInt32(v),UInt32(min(256,item.end-v))))
                }
            }
            focus/=weight
            sectors.append(Sector(patches:range,indices:first..<next,lanes:slot..<ranges.count,
                                  bend:min(0.19,bend/weight*0.55),sag:sag/weight*0.55,
                                  focus:SIMD2(focus.x,focus.z)))
        }
        precondition(list.isEmpty || next==stop)
        patches=list
        stillLeaves.finish(sectors.count)
        runs.reserveCapacity(1024)
        dirty=[Bool](repeating:false,count:sectors.count)
        if ranges.isEmpty {ranges.append(.zero)}
        lanes=try checked(ranges.withUnsafeBytes{gpu.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)},"Leaf ranges")
        lanes.label="Leaf vertex runs"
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

    // Correct accumulated *weather* drift separately from the animated
    // wave. A smooth slider change must not schedule every distant BLAS.
    private func priority(_ s:Sector,_ current:Pose,_ old:Pose)->Float {
        if current.wind==0 && current.rain==0 {return 1}
        guard current.rain != old.rain || current.wind != old.wind ||
              current.direction != old.direction else {return 0}
        let turn=abs(dot(s.focus,current.phaseAxis-old.phaseAxis))
        let flow=simd_length(current.direction*current.wind-old.direction*old.wind)
        let load=s.bend*(flow+0.5*min(1,turn)*min(current.wind,old.wind)) +
                 s.sag*abs(current.rain-old.rain)
        let limit:Float=s.runs.isEmpty ? 0.0028:0.0015
        let error=load/max(0.018,s.distance*limit)
        // Prefer correcting at a low point in the sway, away from the eye.
        return error>1 ? error/(1+18*simd_length(s.shift)):0
    }

    // Camera rays always use the full leaf animation. Never remove a
    // hidden sector from the acceleration structure: its shadow and its
    // reflection in a window can remain visible after the tree leaves view.
    func prepare(_ f:FrameData,_ radius:Float) {
        let eye=Vec3(f.eye.x,f.eye.y,f.eye.z)
        let moved=lastEye != eye
        let viewChanged=moved || lastProjection != f.viewProj
        let state=Pose(f)
        let reach:Float=f.optics.w>0.5 ? 0:max(0,radius)
        let initial=lastWeather==nil
        changing=state != lastWeather
        if dispatch {
            for i in dirty.indices {dirty[i]=false}
            work=0
        }
        if viewChanged {stillLeaves.invalidate()}
        else {stillLeaves.refine(f,panels,sectors,runs,&draws,&submitted)}
        if !changing && !viewChanged && lastRadius==reach && !pendingCorrection {return}
        if viewChanged {project(f.viewProj,eye,moved)}
        lastWeather=state
        lastRadius=reach
        var best:Float=0,choice:Int?
        for i in sectors.indices {
            let s=sectors[i]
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
            if initial || reach==0 || nearby || entering {
                if entering {sectors[i].near=true}
                capture(i,state,offset)
                continue
            }
            sectors[i].direct=false
            sectors[i].shift=shift
            if let old=s.anchor {
                let score=priority(sectors[i],state,old)
                if score>best {best=score;choice=i}
            }
        }
        // Never exceed one optional distant refresh in a frame. The
        // complete near field, extreme and photographic modes are uncapped.
        pendingCorrection=choice != nil
        if let i=choice {capture(i,state,motion(sectors[i],state))}
    }

    private var pendingCorrection=false
    private func capture(_ i:Int,_ state:Pose,_ offset:Vec3) {
        sectors[i].anchor=state
        sectors[i].base=offset
        sectors[i].direct=true
        sectors[i].shift = .zero
        work+=sectors[i].indices.count/3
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

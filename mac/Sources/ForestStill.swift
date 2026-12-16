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

    private let mask:OcclusionDepth
    private let enabled:Bool
    private let gpu:MTLDevice
    private let indices:MTLBuffer
    private var cells=[Cell]()
    private var spans=[Span]()
    private var low=[Vec3](),high=[Vec3]()
    private var selected=[Selection?]()
    private var next=0,still:Float=0
    private var intervals=[Range<Int>]()
    private(set) var packedBytes=0

    init(_ device:MTLDevice,_ source:MTLBuffer,_ m:Manifest,_ vertices:MTLBuffer) {
        let env=ProcessInfo.processInfo.environment
        enabled=env["CAPE_NO_STILL"] != "1" && env["CAPE_NO_FINE_LEAVES"] != "1"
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
    }
    func invalidate() {
        if next>0 {
            for i in 0..<next {selected[i]=nil}
        }
        next=0;still=0;packedBytes=0
        mask.clear()
    }

    // Amortise refinement across frames. A small movement, changed jitter
    // or zoom immediately restores the prior conservative draw list.
    func refine(_ frame:FrameData,_ panels:ForestPanels,_ sectors:[Forest.Sector],
                _ runs:[Range<Int>],_ draws:inout Int,_ submitted:inout Int) {
        guard enabled,next<selected.count && frame.optics.w<0.5 else {return}
        still+=min(0.05,max(1/120,frame.gaze.w))
        guard still>=0.22,mask.prepare(frame) else{return}
        let rows=frame.viewProj.transpose
        let x=rows.columns.0,y=rows.columns.1,z=rows.columns.2,w=rows.columns.3
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        let left=w+x,right=w-x,bottom=w+y,top=w-y
        let start=DispatchTime.now().uptimeNanoseconds
        while next<selected.count {
            let sector=sectors[next]
            let id=next
            next+=1
            guard !sector.runs.isEmpty else {continue}
            var run=sector.runs.lowerBound,kept=0,prior=0
            intervals.removeAll(keepingCapacity:true)
            var begin=0,last=0
            for j in sector.patches {
                let p=spans[j]
                while run<sector.runs.upperBound && runs[run].upperBound<=p.first {run+=1}
                if run==sector.runs.upperBound {break}
                if p.first<runs[run].lowerBound {continue}
                prior+=p.count
                let end=p.first+p.count
                var a=p.first,child=p.cell
                while a<end {
                    let b=min(end,a+Self.strideIndices)
                    let box=cells[child]
                    defer {a=b;child+=1}
                    let c=box.center,e=box.extent
                    if Self.outside(c,e,w) || Self.outside(c,e,left) || Self.outside(c,e,right) ||
                       Self.outside(c,e,top) || Self.outside(c,e,bottom) || Self.outside(c,e,z) ||
                       panels.blocked(c-eye,e) || mask.covers(c,e) {continue}
                    if last != a {
                        if begin<last {intervals.append(begin..<last)}
                        begin=a
                    }
                    kept+=b-a
                    last=b
                }
            }
            if begin<last {intervals.append(begin..<last)}
            if let pick=compact() {
                selected[id]=pick
                submitted-=(prior-kept)/3
                draws+=pick.calls.count-sector.runs.count
            }
            if DispatchTime.now().uptimeNanoseconds-start>=450_000 {break}
        }
    }
    @inline(__always) private static func outside(_ c:Vec3,_ e:Vec3,_ plane:Vec4)->Bool {
        let p=Vec3(plane.x,plane.y,plane.z)
        return dot(c,p)+dot(e,simd_abs(p))+plane.w<0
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
        }else {packed=nil}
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

    func draw(_ id:Int,_ encoder:MTLRenderCommandEncoder)->Bool {
        guard let pick=selected[id] else{return false}
        for call in pick.calls {
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:call.range.count,indexType:.uint32,
                indexBuffer:call.source ? indices:pick.packed!,indexBufferOffset:4*call.range.lowerBound)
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
    private var depth=[Float](repeating:.infinity,count:width*height)
    private var transform=I4,absX=Vec4.zero,absY=Vec4.zero,absZ=Vec4.zero
    private var ready=false
    private var cursor=0

    init(_ m:Manifest,_ vertices:UnsafeRawPointer,_ indices:UnsafeRawPointer,_ enabled:Bool) {
        guard enabled else{return}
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
    func clear(){ready=false;cursor=0}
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
            for i in depth.indices {depth[i] = .infinity}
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
            // Each enlarged tile must lie inside all three half-planes.
            // Solve the inequalities per row, so an oblique face does
            // not require scanning its mostly empty bounding rectangle.
            depth.withUnsafeMutableBufferPointer { table in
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
                    for slot in (y*W+from)...(y*W+to) {
                        table[slot]=min(table[slot],bound)
                    }
                }
            }
        }
        ready=true
        return DispatchTime.now().uptimeNanoseconds-start<120_000
    }
    @inline(__always) func covers(_ c:Vec3,_ e:Vec3)->Bool {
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
        for y in b...u {
            for j in (y*W+l)...(y*W+h) where depth[j]>=front {return false}
        }
        return true
    }
}

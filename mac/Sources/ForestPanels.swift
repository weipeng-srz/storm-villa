import simd
import Metal

// A screen-space mask can hide a moving leaf through a window. Instead,
// extract only closed rectangular panels from the actual opaque mesh.
// Every patch is inflated for all wind/weather settings before this test.
struct ForestPanels {
    private struct Panel {
        let center,halfSize: Vec3
        let axis:Int
        let area:Float
    }
    private struct Cone {
        var slopes=Vec4.zero, absolute=Vec4.zero
        var axis=0
        var depth:Float=0
        var sign:Float=1
        var rank:Float=0

        // The back of a solid wall can be entirely behind its front.
        // Keep the nearer cone only when all four edge tests imply it.
        func contains(_ other:Cone)->Bool {
            axis==other.axis && sign==other.sign && depth<=other.depth &&
            all(slopes .<= other.slopes)
        }
    }
    private var panels=[Panel]()
    private var cones=[Cone]()
    init(_ m:Manifest,_ vertices:MTLBuffer,_ indices:MTLBuffer) {
        self.init(m,UnsafeRawPointer(vertices.contents()),UnsafeRawPointer(indices.contents()))
    }
    init(_ m:Manifest,_ verts:UnsafeRawPointer,_ indices:UnsafeRawPointer) {
        let ix=indices.assumingMemoryBound(to:UInt32.self)
        func point(_ index:Int)->Vec3 {
            let v=verts.load(fromByteOffset:Int(ix[index])*48,as:Vec4.self)
            return Vec3(v.x,v.y,v.z)
        }
        for g in m.groups where g.rig==0 && g.solid && (0...3).contains(g.family) {
            for first in stride(from:g.first,to:g.first+g.count-5,by:6) {
                let a=point(first),b=point(first+1),c=point(first+2)
                let lo=simd_min(a,simd_min(b,c)),hi=simd_max(a,simd_max(b,c))
                let size=hi-lo
                guard simd_reduce_max(size)>1.4 else{continue}
                let d:Int
                if size.x==0 {d=0}
                else if size.y==0 {d=1}
                else if size.z==0 {d=2}
                else {continue}
                let x=(d+1)%3,y=(d+2)%3
                let area=size[x]*size[y]
                guard area>=2, min(size[x],size[y])>0.35 else {continue}
                func corner(_ j:Int)->Int {
                    let p=point(j)
                    if g.family==2 && verts.load(fromByteOffset:Int(ix[j])*48+14,as:UInt16.self)==8 {return 0}
                    if p[d] != lo[d] || (p[x] != lo[x] && p[x] != hi[x]) ||
                       (p[y] != lo[y] && p[y] != hi[y]) {return 0}
                    return 1 << ((p[x]==lo[x] ? 0:1)+(p[y]==lo[y] ? 0:2))
                }
                let p=corner(first)|corner(first+1)|corner(first+2)
                let q=corner(first+3)|corner(first+4)|corner(first+5)
                // Exactly four corners, shared diagonal and two nonzero triangles.
                guard p.nonzeroBitCount==3,q.nonzeroBitCount==3,(p|q)==15,
                      (p&q)==6 || (p&q)==9 else {continue}
                panels.append(Panel(center:(lo+hi)*0.5,halfSize:size*0.5,axis:d,area:area))
            }
        }
        cones.reserveCapacity(panels.count)
    }
    mutating func prepare(_ m:Mat4,_ eye:Vec3) {
        let rows=m.transpose
        let w=rows.columns.3,x=rows.columns.0,y=rows.columns.1
        let z=Vec3(w.x,w.y,w.z)
        func tangent(_ axis:Vec4)->Float {
            let p=Vec3(axis.x,axis.y,axis.z),shift=dot(p,z)
            return (1+abs(shift))/max(0.0001,simd_length(p-shift*z))
        }
        let tx=tangent(x),ty=tangent(y)
        // No selected blocker can intersect the near plane inside the view.
        let margin=max(0.16,0.055*sqrt(1+tx*tx+ty*ty))
        cones.removeAll(keepingCapacity:true)
        for panel in panels {
            let p=panel.center-eye,e=panel.halfSize,d=panel.axis
            let len=abs(p[d])
            guard len>margin else {continue}
            func outside(_ axis:Vec4)->Bool {
                let v=Vec3(axis.x,axis.y,axis.z)
                return dot(v,p)+dot(simd_abs(v),e)<0
            }
            if outside(w+x) || outside(w-x) || outside(w+y) || outside(w-y) {continue}
            let i=(d+1)%3,j=(d+2)%3
            let a=p[i],b=p[j],s=e[i]-0.012,t=e[j]-0.012
            let slope=Vec4(a-s,b-t,-a-s,-b-t)/len
            let r2=simd_length_squared(p)
            let score=panel.area*len/max(0.01,r2*sqrt(r2))
            cones.append(Cone(slopes:slope,absolute:simd_abs(slope),axis:d,depth:len+0.015,sign:p[d]<0 ? -1:1,rank:score))
        }
        cones.sort{$0.rank>$1.rank}
        var keep=0
        for i in cones.indices {
            let test=cones[i]
            if (0..<keep).contains(where:{cones[$0].contains(test)}) {continue}
            cones[keep]=test
            keep+=1
            if keep==32 {break}
        }
        cones.removeLast(cones.count-keep)
    }
    @inline(__always)
    func blocked(_ p:Vec3,_ e:Vec3)->Bool {
        for cone in cones {
            let d=cone.axis,t=cone.sign*p[d],radius=e[d]
            if t-radius<=cone.depth {continue}
            let a,b,c,f:Float
            switch d {
            case 0:a=p.y;b=p.z;c=e.y;f=e.z
            case 1:a=p.z;b=p.x;c=e.z;f=e.x
            default:a=p.x;b=p.y;c=e.x;f=e.y
            }
            let h=Vec4(a-c,b-f,-a-c,-b-f)
            if all(h .> cone.slopes*t+cone.absolute*radius) {return true}
        }
        return false
    }
}

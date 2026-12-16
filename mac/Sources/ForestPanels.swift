import simd
import Metal

// A screen-space mask can hide a moving leaf through a window. Instead,
// extract only closed rectangular panels from the actual opaque mesh.
// Every patch is inflated for all wind/weather settings before this test.
//
// The extraction pairs whole triangles by their shared rectangle and shared
// diagonal, so it does not depend on six-index quad blocks staying aligned.
// Authorship filters (zero-area triangles dropped in Joinery.build) and quad
// reordering (single-sided blocks) therefore keep every intact rectangle.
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
    // Exact rectangle identity: one shared plane coordinate and the two
    // spanned extents, compared as float bits so tiny different quads never
    // pair accidentally.
    private struct Key:Hashable {
        let axis:Int
        let lo0,lo1,lo2,hi0,hi1,hi2:UInt32
    }
    private var panels=[Panel]()
    private var cones=[Cone]()
    init(_ m:Manifest,_ vertices:MTLBuffer,_ indices:MTLBuffer) {
        self.init(m,UnsafeRawPointer(vertices.contents()),UnsafeRawPointer(indices.contents()))
    }
    init(_ m:Manifest,_ verts:UnsafeRawPointer,_ indices:UnsafeRawPointer) {
        let ix=indices.assumingMemoryBound(to:UInt32.self)
        let nv=m.nv,ni=m.ni
        // still-check and other tools build panels from a decoded manifest
        // without going through World: every index is range checked, so a
        // malformed batch simply contributes no panel instead of trapping.
        guard m.stride==48,nv>0,ni>0 else{return}
        @inline(__always) func point(_ index:Int)->Vec3? {
            guard index>=0,index<ni else{return nil}
            let vertex=Int(ix[index])
            guard vertex>=0,vertex<nv else{return nil}
            let v=verts.load(fromByteOffset:vertex*48,as:Vec4.self)
            return Vec3(v.x,v.y,v.z)
        }
        @inline(__always) func bit(_ x:Float)->UInt32 { (x==0 ? 0:x).bitPattern }
        @inline(__always) func corner(_ p:Vec3,_ lo:Vec3,_ hi:Vec3,_ d:Int,_ x:Int,_ y:Int)->Int {
            guard p[d]==lo[d], p[x]==lo[x] || p[x]==hi[x], p[y]==lo[y] || p[y]==hi[y]
                else{return 0}
            return 1 << ((p[x]==lo[x] ? 0:1)+(p[y]==lo[y] ? 0:2))
        }
        var vertexCursor=0
        for g in m.groups {
            let windowStart=vertexCursor
            vertexCursor+=g.base
            guard g.rig==0, g.solid, (0...3).contains(g.family),
                  g.first>=0, g.count>0, g.count%3==0, g.first<=ni-g.count,
                  g.base>0, windowStart<=nv-g.base else{continue}
            let window=windowStart..<(windowStart+g.base)
            let family=g.family
            // Pending half-panels keyed by rectangle; the value counts how
            // many triangles with each corner mask wait for the opposite half.
            var pending=[Key:[Int:Int]]()
            var first=g.first
            let end=g.first+g.count
            while first<end {
                let i0=first,i1=first+1,i2=first+2
                first+=3
                let ia=Int(ix[i0]),ib=Int(ix[i1]),ic=Int(ix[i2])
                guard window.contains(ia),window.contains(ib),window.contains(ic) else{continue}
                // Family 2 code 8 marks trim/cutout pieces, never a panel.
                if family==2 {
                    let a=verts.load(fromByteOffset:ia*48+14,as:UInt16.self)
                    let b=verts.load(fromByteOffset:ib*48+14,as:UInt16.self)
                    let c=verts.load(fromByteOffset:ic*48+14,as:UInt16.self)
                    guard a != 8,b != 8,c != 8 else{continue}
                }
                guard let pa=point(i0),let pb=point(i1),let pc=point(i2) else{continue}
                let lo=simd_min(pa,simd_min(pb,pc)),hi=simd_max(pa,simd_max(pb,pc))
                let size=hi-lo
                guard simd_reduce_max(size)>1.4 else{continue}
                let d:Int
                if size.x==0 {d=0}
                else if size.y==0 {d=1}
                else if size.z==0 {d=2}
                else {continue}
                let x=(d+1)%3,y=(d+2)%3
                let area=size[x]*size[y]
                guard area>=2, min(size[x],size[y])>0.35 else{continue}
                // Three distinct corners of the same axis-aligned rectangle.
                let p=corner(pa,lo,hi,d,x,y)|corner(pb,lo,hi,d,x,y)|corner(pc,lo,hi,d,x,y)
                guard p.nonzeroBitCount==3 else{continue}
                // The only partner that tiles the rectangle is the one that
                // takes the missing corner and the diagonal contained in p.
                let diagonal=(p&9).nonzeroBitCount==2 ? 9:6
                let partner=(15^p)|(p&diagonal)
                let key=Key(axis:d,lo0:bit(lo.x),lo1:bit(lo.y),lo2:bit(lo.z),
                            hi0:bit(hi.x),hi1:bit(hi.y),hi2:bit(hi.z))
                var slots=pending[key] ?? [:]
                if let waiting=slots[partner],waiting>0 {
                    if waiting==1 {slots.removeValue(forKey:partner)} else {slots[partner]=waiting-1}
                    if slots.isEmpty {pending.removeValue(forKey:key)} else {pending[key]=slots}
                    panels.append(Panel(center:(lo+hi)*0.5,halfSize:size*0.5,axis:d,area:area))
                } else {
                    slots[p,default:0]+=1
                    pending[key]=slots
                }
            }
        }
        cones.reserveCapacity(panels.count)
    }
    // Read-only diagnostics for still-check and regression coverage.
    var panelCount:Int { panels.count }
    var coneCount:Int { cones.count }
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

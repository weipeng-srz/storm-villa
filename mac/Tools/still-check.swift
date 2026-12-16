// CPU only. Run from storm-villa with the unmodified exported scene.
// swiftc -O mac/Sources/{World,AssetCatalog,Forest,ForestPanels,Navigation,Rest,Player,StillView}.swift mac/Tools/still-check.swift -o .mac-build/still-check
// .mac-build/still-check .mac-build/scenery
// CAPE_NO_STILL=1 .mac-build/still-check .mac-build/scenery --disabled
import Foundation
import simd

@main enum StillCheck {
    static func require(_ ok: Bool,_ reason: String) throws {
        if !ok { throw Failure("Still view: "+reason) }
    }

    // Independent reference: transform actual triangle vertices, never the
    // CPU tile bounds. A rejected swept triangle must lie outside a common
    // plane or be completely covered by a single opaque building panel.
    struct Clip {
        let matrix: Mat4
        let slack: Vec4
        let depth: SIMD2<Float>
        init(_ matrix: Mat4, _ sweep: Vec3) {
            self.matrix=matrix
            let m=matrix.transpose
            let x=m.columns.0,y=m.columns.1,w=m.columns.3,z=m.columns.2
            func margin(_ v: Vec4) -> Float {
                abs(v.x)*sweep.x+abs(v.y)*sweep.y+abs(v.z)*sweep.z
            }
            slack=Vec4(margin(w+x),margin(w-x),margin(w+y),margin(w-y))
            depth=SIMD2(margin(w),margin(z))
        }
        @inline(__always)
        func outside(_ point: Vec4) -> UInt8 {
            let c=matrix*point
            var m: UInt8=0
            if c.w+c.x < -slack.x { m |= 1 }
            if c.w-c.x < -slack.y { m |= 2 }
            if c.w+c.y < -slack.z { m |= 4 }
            if c.w-c.y < -slack.w { m |= 8 }
            if c.w < -depth.x { m |= 16 }
            if c.z < -depth.y { m |= 32 }
            return m
        }
    }

    static func verify(_ f: FrameData, _ poses: [Rig], _ still: StillView, _ m: Manifest,
                       _ vertices: UnsafeRawBufferPointer, _ indices: UnsafeRawBufferPointer,
                       _ drops: UnsafeRawBufferPointer, _ panels: ForestPanels?) throws -> SIMD2<Int32> {
        let ix=indices.bindMemory(to:UInt32.self)
        let eye=Vec3(f.eye.x,f.eye.y,f.eye.z)
        var saved=SIMD2<Int32>.zero
        for (index,g) in m.groups.enumerated() {
            let selected=still.ranges(for:index)
            let water=g.family==8 || g.family==9
            try require(selected==nil || water,"filtered a non-water batch")
            if water && selected==nil {
                if g.family==8 { try require(still.needsRings,"unfiltered pool without ring atlas") }
                continue
            }
            let wet=g.family==0 && !still.needsRings
            if !water && !wet && !(g.clear && !still.hasGlass) { continue }
            let sweep=g.family==9 ? StillView.seaSweep:(g.family==8 ? Vec3(0,0.85,0):.zero)
            let test=Clip(f.viewProj*poses[g.rig].matrix,sweep)
            let end=g.first+g.count
            var start=g.first
            let ranges=selected ?? []
            try require(still.indexCount(for:index)==selected?.reduce(0) { $0+$1.count },
                        "incorrect submission count")
            try require(still.drawCount(for:index)==(selected?.count ?? 1),"incorrect draw count")
            if let count=still.indexCount(for:index), count>0 {
                var packed=Data(count:4*count)
                try packed.withUnsafeMutableBytes { buffer in
                    StillView.copyIndices(ranges,from:indices.baseAddress!,to:buffer.baseAddress!)
                    let words=buffer.bindMemory(to:UInt32.self)
                    var j=0
                    for range in ranges {
                        for old in range {
                            if words[j] != ix[old] { throw Failure("Water vertex order changed") }
                            j+=1
                        }
                    }
                    try require(j==words.count,"invalid water index stream")
                }
            }
            if g.family==8 && !ranges.isEmpty {
                try require(still.needsRings,"pool retained without ring atlas")
            }
            for range in ranges+[end..<end] {
                try require(range.lowerBound>=start && range.upperBound<=end &&
                            (range.lowerBound-g.first)%3==0 && range.count%3==0,
                            "unordered or partial triangle range")
                if water { saved[g.family-8]+=Int32((range.lowerBound-start)/3) }
                for first in stride(from:start,to:range.lowerBound,by:3) {
                    var flags: UInt8=63
                    var top=false
                    for i in first..<(first+3) {
                        let offset=48*Int(ix[i])
                        var position=vertices.loadUnaligned(fromByteOffset:offset,as:Vec4.self)
                        position.w=1
                        flags &= test.outside(position)
                        if wet && vertices.loadUnaligned(fromByteOffset:offset+18,as:Float16.self)>=0.72 { top=true }
                    }
                    if flags==0 && (!wet || top) {
                        // Reconstruct the smaller, actual swept triangle in
                        // world space and require a full panel occlusion.
                        var lo=Vec3(repeating:Float.infinity), hi = -lo
                        for i in first..<(first+3) {
                            var v=vertices.loadUnaligned(fromByteOffset:48*Int(ix[i]),as:Vec4.self)
                            v.w=1
                            let q=poses[g.rig].matrix*v
                            let p=Vec3(q.x,q.y,q.z)
                            lo=simd_min(lo,p);hi=simd_max(hi,p)
                        }
                        if panels?.blocked((hi+lo)*0.5-eye,(hi-lo)*0.5+sweep) != true {
                            throw Failure("Unproven cull in \(g.name), triangle \(first/3)")
                        }
                    }
                }
                start=range.upperBound
            }
        }
        var cursor=0
        for i in 0..<(drops.count/28) {
            var point=drops.loadUnaligned(fromByteOffset:i*28,as:Vec4.self)
            point.w=1
            let c=f.viewProj*point
            let visible=c.w>0.071 && c.w<46 && abs(c.x)<c.w+7.6 && abs(c.y)<c.w+7.6
            if cursor<still.contactIDs.count && still.contactIDs[cursor]==i {
                cursor+=1
            } else if visible {
                throw Failure("Missing original rainContact site \(i)")
            }
        }
        try require(cursor==still.contactIDs.count && cursor==still.contactCount,"invalid filtered contact order")
        if cursor>0 {
            var packed=Data(count:cursor*28)
            try packed.withUnsafeMutableBytes { buffer in
                still.copyContacts(from:drops.baseAddress!,to:buffer.baseAddress!)
                for (j,id) in still.contactIDs.enumerated() {
                    let site=buffer.baseAddress!.advanced(by:j*28)
                    let original=drops.baseAddress!.advanced(by:id*28)
                    if memcmp(site,original,28) != 0 { throw Failure("Rain site or phase changed") }
                }
            }
        }
        return saved
    }

    static func main() throws {
        try motionSelectionTest()
        let root=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? ".mac-build/scenery")
        func load(_ path: String) throws -> Data {
            try Data(contentsOf:root.appendingPathComponent(path),options:.alwaysMapped)
        }
        let m=try JSONDecoder().decode(Manifest.self,from:load("scene.json"))
        let vertices=try load("vertices.dat"), indices=try load("triangles.dat")
        let splashes=try load("splashes.f32")
        try require(m.stride==48 && vertices.count==m.nv*48 && indices.count==m.ni*4 &&
                    splashes.count>0 && splashes.count%28==0,"unexpected packed scene")
        let player=try Player(at:root)
        try vertices.withUnsafeBytes { v in
            try indices.withUnsafeBytes { ix in
                try splashes.withUnsafeBytes { drops in
                    try run(m,player,v,ix,drops)
                }
            }
        }
    }

    // Pure CPU test of the draw-list algebra used when a moving camera reuses
    // an earlier occlusion proof. It cannot add cells, only removes cells
    // covered by the proof; across a frame (shared budget) it never increases
    // the number of draw calls, and never returns an empty no-op result.
    static func motionSelectionTest() throws {
        var seed: UInt64=0x9e3779b97f4a7c15
        func next(_ n:Int)->Int {
            seed=seed&*6364136223846793005&+1442695040888963407
            return Int((seed>>33)%UInt64(n))
        }
        for _ in 0..<2000 {
            var budget=0,baseCalls=0,outCalls=0
            for _ in 0..<(1+next(4)) {
                var base=[Range<Int>]()
                var p=next(24)
                for _ in 0..<(1+next(6)) {
                    let len=1+next(24)
                    base.append(p..<(p+len))
                    p+=len+1+next(9)
                }
                var occ=[Range<Int>]()
                var q=next(24)
                for _ in 0..<(1+next(8)) {
                    let len=1+next(14)
                    occ.append(q..<(q+len))
                    q+=len+next(12)
                }
                baseCalls+=base.count
                guard let out=ForestStill.motionSelection(base:base[...],occ:occ,budget:&budget) else {
                    outCalls+=base.count
                    continue
                }
                outCalls+=out.count
                let baseSet=Set(base.flatMap{Array($0)}),occSet=Set(occ.flatMap{Array($0)})
                let outSet=Set(out.flatMap{Array($0)})
                try require(outSet.isSubset(of:baseSet),"motion selection added a cell")
                try require(baseSet.subtracting(outSet).isSubset(of:occSet),"motion selection removed an unproven cell")
                try require(out.allSatisfy{!$0.isEmpty},"empty motion range")
                try require(outSet.count<baseSet.count,"motion selection without saving")
                if out.count>1 {
                    for i in 1..<out.count {
                        try require(out[i].lowerBound>out[i-1].upperBound,"motion selection ranges overlap")
                    }
                }
            }
            try require(budget>=0,"motion selection overspent draw calls")
            try require(outCalls<=baseCalls,"motion selection increased total draw calls")
        }
        print("motion selection OK: 2000 frames, subset of runs, removals proven, draw calls do not grow")
    }

    static func run(_ m: Manifest,_ player: Player,_ vertices: UnsafeRawBufferPointer,
                    _ indices: UnsafeRawBufferPointer,_ drops: UnsafeRawBufferPointer) throws {
        var panels: ForestPanels?
        if !CommandLine.arguments.contains("--frustum-only") {
            panels=ForestPanels(m,vertices.baseAddress!,indices.baseAddress!)
        }
        let still=StillView(m,vertices:vertices,indices:indices,splashes:drops,covered:{
            panels?.blocked($0,$1) ?? false
        })
        var poses=Array(repeating:Rig(),count:World.vegetation)
        if CommandLine.arguments.contains("--disabled") {
            for n in m.locations.indices {
                player.action("snap",n)
                player.advance(0)
                let f=player.frame(width:1440,height:810,count:n,previous:I4,history:false,
                                   dt:0.016,lightCount:m.lights.count)
                for _ in 0..<60 { still.prepare(f,poses,wakes:player.wakes) }
                try require(still.revision==0 && still.contactCount==nil && still.contactIDs.isEmpty &&
                            still.hasGlass && still.needsRings,"disabled visibility changed render passes")
                for i in m.groups.indices {
                    try require(still.ranges(for:i)==nil && still.indexCount(for:i)==nil &&
                                still.drawCount(for:i)==1,"disabled visibility altered a batch")
                }
            }
            print("PASS disabled",m.locations.count,"views, no visibility rebuild or pass suppression")
            return
        }
        let sites=drops.count/28
        var noAtlas=0,noGlass=0,wetOnly=0,emptyContacts=0
        var removed=SIMD2<Int32>.zero
        var tested=0
        print("CPU scene:",m.groups.count,"groups,",sites,"contact sites")
        print("view\tpool triangles culled\tsea triangles culled\tsites culled\tatlas\tglass")
        func check(_ name: String,_ original: FrameData) throws {
            var f=original
            f.gaze.w=1.0/60
            panels?.prepare(f.viewProj,Vec3(f.eye.x,f.eye.y,f.eye.z))
            let before=still.revision
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==before+1 && still.contactCount==nil,"motion did not reset selection")
            for _ in 0..<32 {
                f.eye.w+=f.gaze.w
                still.prepare(f,poses,wakes:player.wakes)
            }
            try require(still.revision==before+2,"selection did not settle exactly once")
            let counts=try verify(f,poses,still,m,vertices,indices,drops,panels)
            let atlas=still.needsRings, glass=still.hasGlass
            let skipped=sites-still.contactIDs.count
            if !atlas { noAtlas+=1 }
            if !glass { noGlass+=1 }
            if skipped==sites { emptyContacts+=1 }
            if atlas && m.groups.enumerated().allSatisfy({ $0.element.family != 8 || still.ranges(for:$0.offset)?.isEmpty==true }) {
                wetOnly+=1
            }
            removed &+= counts
            tested+=1
            print("\(name)\t\(counts.x)\t\(counts.y)\t\(skipped)\t\(atlas ? 1:0)\t\(glass ? 1:0)")
            let stable=still.revision
            for k in 0..<150 {
                f.eye.w+=f.gaze.w
                f.climate.x=k<10 ? 0:1
                f.climate.y=Float(k%16)*0.1
                f.environment.y=Float(k%21)*0.1
                f.weather.x=cos(Float(k))
                f.weather.y=sin(Float(k))
                still.prepare(f,poses,wakes:player.wakes)
                try require(still.revision==stable && still.hasGlass==glass &&
                            still.needsRings==(atlas && k>=10),"stale or rebuilt fixed camera")
            }
        }
        for n in m.locations.indices {
            player.action("snap",n)
            player.advance(0)
            let f=player.frame(width:1440,height:810,count:n,previous:I4,history:false,dt:0.016,lightCount:m.lights.count)
            for i in 1..<World.vegetation {
                let shift=(i<3 ? f.door.x*1.25:f.door.y*1.025)*(i%2==0 ? 1:-1)
                poses[i].matrix=translated(shift,0,0)
            }
            try check(String(n+1),f)
        }
        let views: [(String,Vec3,Vec3)] = [
            ("poolDown",Vec3(4.59,1.7,8.52),Vec3(3.58,0,8.025)),
            ("west",Vec3(-1,5,3),Vec3(-18,3,3)),
            ("paving",Vec3(11,2,4),Vec3(12,0,4)),
            ("sky",Vec3(10,12,-1),Vec3(11,60,-1)),
            ("window",Vec3(6.2,5.4,20),Vec3(6.2,5.4,18.6)),
            ("vertical",Vec3(20.33,6.14,7.56),Vec3(4.57,5.05,4.30))
        ]
        var last=FrameData()
        for (name,eye,target) in views {
            let delta=target-eye
            var lens=PlayerState()
            lens.position=eye;lens.yaw=atan2(-delta.x,-delta.z)
            lens.pitch=atan2(delta.y,hypot(delta.x,delta.z))
            if name=="vertical" { lens.roll=0.39;lens.zoom=1.26 }
            player.stand=lens
            last=player.frame(width:name=="vertical" ? 810:1440,height:name=="vertical" ? 1440:810,
                              count:1,previous:I4,history:false,dt:0.016,lightCount:m.lights.count)
            try check(name,last)
        }
        // Keep the same matrix while changing each other cache key in turn.
        func invalidate(_ wakes: [Vec4]) throws {
            let rev=still.revision
            still.prepare(last,poses,wakes:wakes)
            try require(still.revision==rev+1 && still.contactCount==nil,"failed to invalidate selection")
        }
        poses[1].matrix=translated(-0.563,0,0)
        try invalidate(player.wakes)
        last.viewport.x+=1
        try invalidate(player.wakes)
        last.viewProj.columns.2.x+=0.000001
        try invalidate(player.wakes)
        var wakes=player.wakes
        wakes[0].w=1
        try invalidate(wakes)
        for (i,g) in m.groups.enumerated() where g.family==8 {
            try require(still.ranges(for:i)==nil && still.needsRings,"large wake did not fall back")
        }
        last.climate.y=3
        try invalidate(wakes)
        last.climate.y=1
        try invalidate(player.wakes)
        last.environment.y=3
        try invalidate(player.wakes)
        for (i,g) in m.groups.enumerated() where g.family==8 || g.family==9 {
            try require(still.ranges(for:i)==nil,"unbounded weather was culled")
        }
        try require(noAtlas>0 && wetOnly>0 && noGlass>0 && emptyContacts>0 &&
                    removed.x>0 && removed.y>0,"missing coverage for a visibility path")
        // Run the live navigation and frame builder, including exposure,
        // changing storm conditions and automatic doors, then turn the lens.
        player.stand=nil
        player.action("snap",1)
        let dt: Float=1.0/60
        var rev=0, old=I4
        let began=player.time
        for n in 0...240 {
            if n==180 { player.settings.wind=1.17; player.settings.swell=1.38 }
            if n==240 { player.input.pan=0.08 }
            player.advance(dt)
            let f=player.frame(width:1440,height:810,count:n,previous:old,history:n>0,
                               dt:dt,lightCount:m.lights.count)
            if f.viewProj != old {
                panels?.prepare(f.viewProj,Vec3(f.eye.x,f.eye.y,f.eye.z))
                old=f.viewProj
            }
            for i in 1..<World.vegetation {
                let delta=(i<3 ? f.door.x*1.25:f.door.y*1.025)*(i%2==0 ? 1:-1)
                poses[i].matrix=translated(delta,0,0)
            }
            still.prepare(f,poses,wakes:player.wakes)
            if n==179 { rev=still.revision }
            if (180..<240).contains(n) {
                try require(still.revision==rev && still.contactCount != nil,"live camera did not settle")
            }
        }
        try require(player.time>began+3.9 && still.revision==rev+1 && still.contactCount==nil,
                    "motion failed to restore the live selection on its first frame")
        print("PASS",tested,"views, atlas skipped",noAtlas,"wet paving without pool",wetOnly,
              "glass skipped",noGlass,"no impact sites",emptyContacts,"live steps",241)
    }
}

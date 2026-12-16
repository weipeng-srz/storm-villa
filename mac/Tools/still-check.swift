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
        // still-check bypasses World, so run the same manifest/buffer/index
        // validation before any raw pointer is addressed. Errors stay on
        // stderr through the throwing @main instead of corrupting stdout.
        try AssetCatalog.validateScene(m, at: root)
        let vertices=try load("vertices.dat"), indices=try load("triangles.dat")
        let splashes=try load("splashes.f32")
        try require(m.stride==48 && vertices.count==m.nv*48 && indices.count==m.ni*4 &&
                    splashes.count>0 && splashes.count%28==0,"unexpected packed scene")
        let player=try Player(at:root)
        // The malformed-manifest fallback only applies when the filter is on;
        // the --disabled regression checks the disabled path separately.
        if ProcessInfo.processInfo.environment["CAPE_NO_STILL"] != "1" {
            try malformedManifestTest()
        }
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

    // Baseline panel count of the cooked estate (23 candidate groups). Update
    // only with a documented geometry change after checking ForestPanels'
    // panelCount on the new bake; never relax to hide a misaligned extraction.
    // Build10 cooked scene (7db57cf0, Gym/architecture/salon geometry) keeps
    // all 23 candidate groups but "Tea room walls, coves and floor" drops from
    // 16 to 14 panels: its cove top moved 4.39 -> 4.33 m and five old rectangles
    // became three at the new height, so two end panels no longer exist. The
    // shipped 6-block scan and the order-independent extraction both report 820
    // (shuffle/drop checks agree); the 41-group cull audit is unchanged. Update
    // only with a documented geometry change; never relax to hide misalignment.
    static let expectedPanels=820

    // Settle boundary: StillView must not filter water, paving or contact
    // sites before 0.4 s of unchanged camera. A changed matrix, door pose or
    // receipt key resets the timer; tripod jitter never settles. The loop
    // mirrors the Float accumulator in StillView.prepare so the first refined
    // frame is exact (24-25 frames at 60 Hz, 4 at >=0.1 s).
    static func settleBoundaryTest(_ m:Manifest,_ player:Player,
                                   _ vertices:UnsafeRawBufferPointer,_ indices:UnsafeRawBufferPointer,
                                   _ drops:UnsafeRawBufferPointer,_ panels:ForestPanels?) throws {
        var poses=Array(repeating:Rig(),count:World.vegetation)
        let still=StillView(m,vertices:vertices,indices:indices,splashes:drops,covered:{
            panels?.blocked($0,$1) ?? false
        })
        let filtered=m.groups.indices.filter{ [0,8,9].contains(m.groups[$0].family) }
        func unfiltered(_ label:String) throws {
            for i in filtered {
                try require(still.ranges(for:i)==nil && still.indexCount(for:i)==nil && still.drawCount(for:i)==1,
                            "\(label): batch \(i) filtered before settle")
            }
            try require(still.contactCount==nil && still.contactsInView==nil,
                        "\(label): contact sites filtered before settle")
        }
        player.stand=nil
        player.action("snap",0)
        player.advance(0)
        let base=player.frame(width:1440,height:810,count:0,previous:I4,history:false,dt:0.125,
                              lightCount:m.lights.count)
        var mark=base.viewProj.columns.2.x
        for (index,dt) in [Float(0.125),Float(0.0625),Float(0.2),Float(1.0/60.0)].enumerated() {
            var f=base
            f.gaze.w=dt
            mark+=0.000001
            f.viewProj.columns.2.x=mark
            let rev=still.revision
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==rev+1,"settle dt=\(dt): first frame did not rebuild")
            try unfiltered("dt=\(dt) changed")
            // Same Float accumulation as StillView's elapsed clamp.
            var acc:Float=0,k=0
            while acc < StillView.settleTime { acc += max(0,min(dt,0.1)); k+=1 }
            try require(k>=4 && k<=26,"unexpected settle frame count \(k) for dt \(dt)")
            for step in 1..<k {
                still.prepare(f,poses,wakes:player.wakes)
                try require(still.revision==rev+1,
                            "settle dt=\(dt): refined early at step \(step)/\(k)")
                try unfiltered("dt=\(dt) step \(step)")
            }
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==rev+2,"settle dt=\(dt): did not refine at frame \(k)")
            try require(still.contactCount != nil,"settle dt=\(dt): contact selection missing")
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==rev+2,"settle dt=\(dt): rebuilt after refine")
            // A changed projection resets the timer and needs k frames again.
            f.viewProj.columns.2.x=mark+0.000001
            let rev2=still.revision
            still.prepare(f,poses,wakes:player.wakes)
            mark=f.viewProj.columns.2.x
            try require(still.revision==rev2+1,"settle dt=\(dt): projection change did not reset")
            try unfiltered("dt=\(dt) reset")
            for step in 1..<k {
                still.prepare(f,poses,wakes:player.wakes)
                try require(still.revision==rev2+1,
                            "settle dt=\(dt): refined early after reset at \(step)/\(k)")
            }
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==rev2+2,"settle dt=\(dt): did not refine after reset")
        }
        // A camera that jitters every frame never settles, so it never filters.
        var f=base
        f.gaze.w=1.0/60.0
        f.optics.w=1
        let revJ=still.revision
        for step in 0..<80 {
            f.viewProj.columns.2.x=mark+Float(step+1)*0.000001
            still.prepare(f,poses,wakes:player.wakes)
            try require(still.revision==revJ+step+1,"jitter: missing rebuild")
        }
        try unfiltered("jitter")
        // Door rigs 1..4 are exact keys, not a water-culling gate: moving them
        // resets the timer but the settled selection remains valid and the
        // water/contact filter is still allowed (no allSatisfy identity gate).
        for i in 1..<World.vegetation { poses[i].matrix=translated(Float(i)*0.2,0,0) }
        var door=base
        door.gaze.w=0.125
        door.viewProj.columns.2.x=mark+1
        let revD=still.revision
        still.prepare(door,poses,wakes:player.wakes)
        try require(still.revision==revD+1,"door pose: did not rebuild")
        try unfiltered("door changed")
        var acc:Float=0
        while acc < StillView.settleTime { acc += 0.1; still.prepare(door,poses,wakes:player.wakes) }
        try require(still.revision==revD+2,"door pose: did not settle")
        try require(still.contactCount != nil,"door pose: contacts missing")
        print("settle boundary OK: dt 0.125/0.0625/0.2/1-60, jitter never refines, door rigs are exact keys")
    }

    // Malformed manifests must fall back conservatively instead of trapping:
    // an unreadable glass group forces hasGlass=true, an unreadable receiver
    // group forces hasReceiver/needsRings=true, and unknown groups are never
    // filtered (ranges stay nil -> full draw).
    static func malformedManifestTest() throws {
        let nv=3
        var raw=Data(count:48*nv)
        raw.withUnsafeMutableBytes { bytes in
            let base=bytes.bindMemory(to:Float.self)
            for (i,p) in [Vec3(0,0,0),Vec3(1,0,0),Vec3(0,1,0)].enumerated() {
                base[i*12]=p.x;base[i*12+1]=p.y;base[i*12+2]=p.z
            }
        }
        let ix:[UInt32]=[0,1,2, 0,1,2, 0,1,2]
        func batch(_ name:String,_ family:Int,_ rig:Int,_ clear:Bool,_ first:Int,_ count:Int,
                   _ base:Int,_ lo:[Float],_ hi:[Float]) -> Batch {
            Batch(name:name,family:family,rig:rig,clear:clear,first:first,count:count,base:base,
                  lo:lo,hi:hi,cull:nil,cullRuns:nil,room:nil)
        }
        let m=Manifest(stride:48,nv:nv,ni:ix.count,groups:[
            // clear family 11 with a short lo/hi pair -> unknownPane
            batch("bad panes",11,0,true,0,3,nv,[0,0],[1,1,1]),
            // family 0 with a non-zero rig -> unknownReceiver
            batch("bad paving",0,1,false,0,3,nv,[0,0,0],[1,1,1]),
            // well-formed pool batch: handled, but the unknown receiver keeps
            // rings required and the malformed group is never filtered
            batch("pool",8,0,false,3,3,nv,[-1,0,-1],[1,1,1])
        ],lights:[],assets:[],locations:[],wind:nil,house:nil)
        let splash=Data(count:28)
        try raw.withUnsafeBytes { vp in
            try ix.withUnsafeBytes { ip in
                try splash.withUnsafeBytes { sp in
                    // Every panel is treated as covering: the pool batch must
                    // be handled as an empty selection, not left unaddressed.
                    let still=StillView(m,vertices:vp,indices:ip,splashes:sp,covered:{ _,_ in true })
                    var f=FrameData()
                    f.viewProj=Mat4(Vec4(1,0,0,0),Vec4(0,1,0,0),Vec4(0,0,-1,0),Vec4(0,0,0,1))
                    f.invViewProj=f.viewProj.inverse
                    f.viewport=Vec4(1440,810,1/1440,1/810)
                    f.eye=Vec4(0,0,5,1);f.gaze=Vec4(0,0,-1,1.0/60)
                    f.climate=Vec4(1,0.92,1,1);f.environment=Vec4(0.87,1,1,18.5)
                    f.weather=Vec4(0.902,-0.431,1,0.5)
                    let poses=Array(repeating:Rig(),count:World.vegetation)
                    let wakes=[Vec4](repeating:.zero,count:12)
                    for _ in 0..<60 { still.prepare(f,poses,wakes:wakes) }
                    try require(still.hasGlass,"malformed panes: hasGlass not conservative")
                    try require(still.needsRings,"malformed receiver: needsRings not conservative")
                    let bad=m.groups.firstIndex{ $0.family==0 }!
                    let pool=m.groups.firstIndex{ $0.family==8 }!
                    try require(still.ranges(for:bad)==nil,"malformed group was addressed")
                    try require(still.ranges(for:pool)?.isEmpty==true,
                                "valid pool batch was not handled as fully hidden")
                    try require(still.contactCount != nil,"malformed manifest: contacts not selected")
                    print("malformed manifest fallback OK: hasGlass/needsRings conservative, unknown groups untouched")
                }
            }
        }
    }

    static func run(_ m: Manifest,_ player: Player,_ vertices: UnsafeRawBufferPointer,
                    _ indices: UnsafeRawBufferPointer,_ drops: UnsafeRawBufferPointer) throws {
        var panels: ForestPanels?
        if !CommandLine.arguments.contains("--frustum-only") {
            panels=ForestPanels(m,vertices.baseAddress!,indices.baseAddress!)
            // Order-independent extraction must recover the baseline panel
            // set (822 rectangles on the cooked estate; zero-area filtering
            // and quad-atomic reordering must not drop or invent panels).
            try require(panels!.panelCount==Self.expectedPanels,
                        "panel extraction drifted: \(panels!.panelCount) != \(Self.expectedPanels)")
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
        if !CommandLine.arguments.contains("--frustum-only") {
            try settleBoundaryTest(m,player,vertices,indices,drops,panels)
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
        try require(noAtlas==7 && noGlass==9,
                    "documented skip counts drifted: atlas \(noAtlas)/7, glass \(noGlass)/9")
        try require(wetOnly>0 && emptyContacts>0 && removed.x>0 && removed.y>0,
                    "missing coverage for a visibility path")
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

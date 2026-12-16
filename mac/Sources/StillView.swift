import Foundation
import Metal
import simd

/// Camera pass only. Nothing here removes a triangle from the ray trees or
/// caches lighting, a particle phase, a water position or a previous image.
final class StillView {
    // R3 waveSwell, maximum wind 1.5 and sea amplitude 1.386.
    // Summing eleven independent wave bands gives (5.16,12.03,4.70) m,
    // plus spray below (1.01,1.03,1.01) m. Recheck if the shader changes.
    // room-bounds.mjs certifies swell displacement < 15 m at SWELL=2, WIND=1.5
    // (Ocean.metal source-derived vertical bound 14.72 m); keep the frozen-photo
    // cull sweep at that certified allowance so extreme swell is never clipped.
    static let seaSweep = Vec3(7,15,6.5)
    static let settleTime: Float = 0.4
    private let enabled: Bool

    private struct Bounds {
        let center, radius: Vec4
        init(_ lo: Vec3, _ hi: Vec3) {
            let error = simd_max(simd_abs(lo),simd_abs(hi))*0.000016 + Vec3(repeating:0.002)
            center = Vec4((lo+hi)*0.5,1)
            radius = Vec4((hi-lo)*0.5+error,0)
        }
    }

    private struct Frustum {
        let planes: [Vec4]
        init(_ projection: Mat4) {
            let m=projection.transpose
            let x=m.columns.0, y=m.columns.1, z=m.columns.2, w=m.columns.3
            // Reversed-Z Metal clip space, including the off-centre lens.
            // Retain a little extra at the near plane for the eye.
            planes=[w,w+x,w-x,w+y,w-y,z]
        }
        @inline(__always)
        func sees(_ bounds: Bounds, _ sweep: Vec3 = .zero) -> Bool {
            let radius=bounds.radius+Vec4(sweep,0)
            for plane in planes {
                if dot(bounds.center,plane)+dot(radius,simd_abs(plane)) < 0 { return false }
            }
            return true
        }
    }

    private struct Surface {
        let group: Int
        let full: Range<Int>
        let pool: Bool
        let bounds: Bounds
        let tiles: [Bounds]
        // Six indices per quad. Groups of sixteen quads divide both the
        // radial sea and pool rows. Other triangle lists work unchanged.
        static let step = 96
    }
    private var water=[Surface]()
    private var paving=[Bounds]()
    private var panes=[(rig:Int, bounds:Bounds)]()
    private var unknownReceiver=false
    private var unknownPane=false
    private var points=[Vec4]()
    private var sourceIndices: MTLBuffer?
    private var sourceContacts: MTLBuffer?
    private var covered: ((Vec3,Vec3)->Bool)?
    private var projection: Mat4?
    private var viewport=Vec4.zero
    private var eye=Vec3.zero
    private var poses=[Mat4]()
    private var elapsed: Float=0
    private var refined=false
    private var safeWater=false
    private var validPool=false
    private var hasReceiver=true
    private var selected=[Int:[Range<Int>]]()
    private var compact=[Int:MTLBuffer]()
    private(set) var hasGlass=true
    private(set) var needsRings=true
    private(set) var contactsInView: MTLBuffer?
    private(set) var contactCount: Int?
    private(set) var revision=0
    private(set) var contactIDs=[Int]()

    convenience init(_ world: World) {
        func bytes(_ data: MTLBuffer) -> UnsafeRawBufferPointer {
            UnsafeRawBufferPointer(start:data.contents(),count:data.length)
        }
        self.init(world.config,vertices:bytes(world.vertices),indices:bytes(world.indices),
                  splashes:bytes(world.splashes),covered:world.forest.cameraBlocked)
        guard enabled else { return }
        sourceIndices=world.indices
        sourceContacts=world.splashes
    }

    // No pointers escape this initializer. A mapped scene exercises exactly
    // the same classification in still-check without constructing a device.
    init(_ manifest: Manifest, vertices: UnsafeRawBufferPointer,
         indices: UnsafeRawBufferPointer, splashes: UnsafeRawBufferPointer,
         covered: ((Vec3,Vec3)->Bool)?=nil) {
        // A/B baseline. Read once, before any geometry scan or allocation.
        enabled=ProcessInfo.processInfo.environment["CAPE_NO_STILL"] != "1"
        guard enabled else { return }
        self.covered=covered
        for group in manifest.groups where group.clear {
            guard group.family==11, group.lo.count==3, group.hi.count==3,
                  all(group.minP .<= group.maxP) else { unknownPane=true; continue }
            panes.append((group.rig,Bounds(group.minP,group.maxP)))
        }
        guard manifest.stride==48, manifest.nv==vertices.count/48,
              manifest.ni==indices.count/4 else { unknownReceiver=true; return }
        let ids=indices.bindMemory(to:UInt32.self)
        for (i,g) in manifest.groups.enumerated() where [0,8,9].contains(g.family) {
            guard g.rig==0, g.first>=0, g.count>0, g.count%3==0,
                  g.count<=ids.count, g.first<=ids.count-g.count else {
                if g.family != 9 { unknownReceiver=true }
                continue
            }
            let step=g.family==0 ? 3:Surface.step
            let end=g.first+g.count
            var tiles=[Bounds]()
            if g.family != 0 { tiles.reserveCapacity((g.count+step-1)/step) }
            var lower=Vec3(repeating:Float.infinity), upper = -lower
            var valid=true
            for start in stride(from:g.first,to:end,by:step) {
                var lo=Vec3(repeating:Float.infinity), hi = -lo
                var upward=false
                let stop=min(start+step,end)
                if g.family != 0 && (stop-start)%6==0 {
                    // A quad usually repeats the two diagonal vertices and
                    // shares the edge with the next quad. Skip only exact
                    // index matches, and preserve arbitrary triangle lists.
                    var lastR=UInt32.max,lastL=UInt32.max
                    @inline(__always) func include(_ raw:UInt32) {
                        let v=Int(raw)
                        guard v<manifest.nv else { valid=false;return }
                        let a=vertices.loadUnaligned(fromByteOffset:48*v,as:Vec4.self)
                        let p=Vec3(a.x,a.y,a.z)
                        lo=simd_min(lo,p);hi=simd_max(hi,p)
                    }
                    for j in stride(from:start,to:stop,by:6) {
                        if j==start || ids[j] != lastR { include(ids[j]) }
                        if j==start || ids[j+1] != lastL { include(ids[j+1]) }
                        lastR=ids[j+2]; include(lastR)
                        if ids[j+3] != ids[j+1] { include(ids[j+3]) }
                        lastL=ids[j+4]; include(lastL)
                        if ids[j+5] != lastR { include(ids[j+5]) }
                    }
                } else {
                    for j in start..<stop {
                        let v=Int(ids[j])
                        if v>=manifest.nv { valid=false;break }
                        let a=vertices.loadUnaligned(fromByteOffset:48*v,as:Vec4.self)
                        let p=Vec3(a.x,a.y,a.z)
                        lo=simd_min(lo,p);hi=simd_max(hi,p)
                        // rainRipples rejects interpolated i.n.y below .72
                        // on paving. Keep all triangles even close to that cut.
                        if g.family==0 && vertices.loadUnaligned(fromByteOffset:48*v+18,as:Float16.self) >= 0.70 {
                            upward=true
                        }
                    }
                }
                if !valid { break }
                if g.family==0 {
                    if upward { paving.append(Bounds(lo,hi)) }
                } else {
                    tiles.append(Bounds(lo,hi))
                    lower=simd_min(lower,lo);upper=simd_max(upper,hi)
                }
            }
            if !valid { unknownReceiver=true;continue }
            if g.family != 0 {
                water.append(Surface(group:i,full:g.first..<end,pool:g.family==8,
                                     bounds:Bounds(lower,upper),tiles:tiles))
            }
        }
        if splashes.count%28==0 {
            points.reserveCapacity(splashes.count/28)
            for byte in stride(from:0,to:splashes.count,by:28) {
                var p=splashes.loadUnaligned(fromByteOffset:byte,as:Vec4.self)
                p.w=1
                points.append(p)
            }
        }
    }

    // Forest.prepare has already selected opaque panels for this camera.
    // Reject only if a single panel hides the complete swept box. A depth
    // sample at the centre could hide water or a pane seen through a gap.
    private func hidden(_ bounds: Bounds, _ sweep: Vec3 = .zero, pose: Mat4?=nil) -> Bool {
        guard let covered else { return false }
        var c=bounds.center, r=bounds.radius
        if let pose {
            c=pose*c
            r=simd_abs(pose.columns.0)*r.x+simd_abs(pose.columns.1)*r.y+simd_abs(pose.columns.2)*r.z
        }
        return covered(Vec3(c.x,c.y,c.z)-eye,Vec3(r.x,r.y,r.z)+sweep)
    }

    /// The matrix, viewport and all non-vegetation rig poses are exact keys.
    /// Wind, time, exposure and changing rain remain live within the sweep.
    func prepare(_ f: FrameData, _ rigs: [Rig], wakes: [Vec4]) {
        guard enabled else { return }
        let fixed=rigs.prefix(World.vegetation)
        // Door/window rigs are exact keys in `poses`/`changed`; the static
        // panels reaching `covered` are rig 0 only, so a moving door never
        // invalidates water culling. The previous `fixed.first?.matrix == I4`
        // test read only rig 0 and was therefore always true; the weather
        // bounds here are what actually scope the pool and sea sweep.
        let safe=(0...2).contains(f.climate.y) && (0...2).contains(f.environment.y) &&
                 abs(f.weather.x)<=1.01 && abs(f.weather.y)<=1.01
        // wavePoolAt: .02 m for wind and weir, then per wake at most
        // 1/31 + .38/47 + .075 + .37/31 < .128 times its amplitude.
        // Unusual scripted impulses fall back to the complete pool.
        let normalWakes=wakes.count==12 && wakes.allSatisfy { $0.w.isFinite && $0.w<=0.5 }
        let position=Vec3(f.eye.x,f.eye.y,f.eye.z)
        let changed=projection != f.viewProj || viewport != f.viewport || eye != position ||
                    !poses.elementsEqual(fixed,by:{ $0==$1.matrix }) ||
                    safeWater != safe || validPool != normalWakes
        if changed {
            projection=f.viewProj; viewport=f.viewport; eye=position
            poses=fixed.map(\.matrix)
            safeWater=safe; validPool=normalWakes
            elapsed=0; refined=false
            hasGlass=unknownPane || panes.contains { pane in
                guard poses.indices.contains(pane.rig) else { return true }
                return Frustum(f.viewProj*poses[pane.rig]).sees(pane.bounds) &&
                       !hidden(pane.bounds,pose:poses[pane.rig])
            }
            contactsInView=nil; contactCount=nil; contactIDs.removeAll(keepingCapacity:true)
        } else if !refined {
            elapsed+=max(0,min(f.gaze.w,0.1))
        }
        if changed || (!refined && elapsed>=Self.settleTime) {
            refined = !changed
            revision+=1
            selected.removeAll(keepingCapacity:true)
            compact.removeAll(keepingCapacity:true)
            let frustum=Frustum(f.viewProj)
            hasReceiver=unknownReceiver || paving.contains { frustum.sees($0) && !hidden($0) }
            for batch in water {
                guard safeWater && (!batch.pool || validPool) else {
                    if batch.pool { hasReceiver=true }
                    continue
                }
                let sweep=batch.pool ? Vec3(0,0.85,0):Self.seaSweep
                if !frustum.sees(batch.bounds,sweep) || hidden(batch.bounds,sweep) {
                    selected[batch.group]=[]
                    continue
                }
                if refined { select(batch,frustum,sweep) }
                if batch.pool && selected[batch.group]?.isEmpty != true { hasReceiver=true }
            }
        }
        needsRings=f.climate.x>0.0001 && hasReceiver
        if refined && f.climate.x>0.0001 && contactCount==nil { selectContacts(f.viewProj) }
    }

    private func select(_ batch: Surface,_ frustum: Frustum,_ sweep: Vec3) {
        var ranges=[Range<Int>]()
        var start: Int?
        var count=0
        for (i,tile) in batch.tiles.enumerated() {
            let first=batch.full.lowerBound+i*Surface.step
            if frustum.sees(tile,sweep) && !hidden(tile,sweep) {
                if start==nil { start=first }
            } else if let lower=start {
                ranges.append(lower..<first);count+=first-lower
                start=nil
            }
        }
        if let lower=start {
            ranges.append(lower..<batch.full.upperBound)
            count+=batch.full.upperBound-lower
        }
        guard count<batch.full.count else { return }
        if ranges.count>1, let source=sourceIndices {
            // Retained by each in-flight command. Never overwrite a buffer a
            // preceding frame may still read, and never edit the world mesh.
            guard let data=source.device.makeBuffer(length:count*4,options:.storageModeShared) else { return }
            data.label=batch.pool ? "Visible pool indices":"Visible swell indices"
            Self.copyIndices(ranges,from:source.contents(),to:data.contents())
            compact[batch.group]=data
        }
        selected[batch.group]=ranges
    }

    private func selectContacts(_ matrix: Mat4) {
        // Match the *first* rainContact test, on the undeformed site, with
        // wider boundaries. The shader retains its full 7.6 clip-unit guard
        // for incoming streaks and tests every airborne drop at live time.
        contactIDs.reserveCapacity(points.count)
        for (i,point) in points.enumerated() {
            let clip=matrix*point
            if clip.w<0.06 || clip.w>46.01 ||
               max(abs(clip.x),abs(clip.y))>clip.w+7.62 { continue }
            contactIDs.append(i)
        }
        let n=contactIDs.count
        guard !points.isEmpty else { return }
        contactCount=n
        if n>0 && n<points.count, let source=sourceContacts {
            guard let data=source.device.makeBuffer(length:n*28,options:.storageModeShared) else {
                contactCount=points.count
                return
            }
            data.label="Visible impact sites"
            copyContacts(from:source.contents(),to:data.contents())
            contactsInView=data
        }
    }

    static func copyIndices(_ ranges: [Range<Int>], from source: UnsafeRawPointer,
                            to destination: UnsafeMutableRawPointer) {
        var offset=0
        for range in ranges {
            destination.advanced(by:offset).copyMemory(from:source.advanced(by:range.lowerBound*4),
                                                       byteCount:range.count*4)
            offset+=range.count*4
        }
    }

    func copyContacts(from source: UnsafeRawPointer, to destination: UnsafeMutableRawPointer) {
        for (i,id) in contactIDs.enumerated() {
            destination.advanced(by:i*28).copyMemory(from:source.advanced(by:id*28),byteCount:28)
        }
    }

    /// Original global indices, in order. nil means use the whole group.
    func ranges(for group: Int) -> [Range<Int>]? { selected[group] }

    /// Avoid traversing hundreds of source ranges for frame statistics.
    func indexCount(for group: Int) -> Int? {
        if let buffer=compact[group] { return buffer.length/4 }
        return selected[group]?.reduce(0) { $0+$1.count }
    }
    func drawCount(for group: Int) -> Int {
        if compact[group] != nil { return 1 }
        return selected[group]?.count ?? 1
    }

    /// Returns true when this group was handled, including an empty selection.
    func drawWater(_ encoder: MTLRenderCommandEncoder,group: Int,indices: MTLBuffer) -> Bool {
        guard let ranges=selected[group] else { return false }
        if let buffer=compact[group] {
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:buffer.length/4,indexType:.uint32,
                                          indexBuffer:buffer,indexBufferOffset:0)
        } else {
            for range in ranges {
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:range.count,indexType:.uint32,
                                              indexBuffer:indices,indexBufferOffset:4*range.lowerBound)
            }
        }
        return true
    }
}

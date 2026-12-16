import simd

/// Camera raster passes only. Keep the complete scene for ray queries.
final class Visibility {
    private struct Box {
        let center, radius: Vec4
        let group: Int
        // Extra half-extent for animated receivers (sea swell, pool weir).
        let sweep: Vec4
        init(center: Vec4, radius: Vec4, group: Int, sweep: Vec4 = .zero) {
            self.center = center; self.radius = radius; self.group = group; self.sweep = sweep
        }

        @inline(__always) func outside(_ p: Vec4) -> Bool {
            simd_dot(center, p) + simd_dot(radius + sweep, simd_abs(p)) < 0
        }
    }

    private struct Section {
        let rig: Int
        var boxes: [Box] = []
    }

    private let sections: [Section]
    private let house: HouseVisibility
    private let water: [Box]
    private let waterUnknown: Bool
    private let receiverUnknown: Bool
    private var shown: [Bool]
    private var poses: [Mat4?]
    private var projection = I4

    init(_ manifest: Manifest) {
        var sets = [Section]()
        var receiverUnknown = false
        shown = Array(repeating: true, count: manifest.groups.count)
        for (index, batch) in manifest.groups.enumerated() {
            // Leave the offshore fan, the pool (wake records follow FrameData),
            // and any new deformation types in both passes.
            let receiver=(0...3).contains(batch.family) || batch.family == 10 || batch.family == 11
            guard receiver, batch.lo.count == 3, batch.hi.count == 3 else { if receiver {receiverUnknown=true}; continue }
            let lo = batch.minP, hi = batch.maxP
            guard all(lo .<= hi), simd_length_squared(lo) + simd_length_squared(hi) < Float.infinity else { receiverUnknown=true; continue }
            let slot = sets.firstIndex { $0.rig == batch.rig } ?? sets.count
            if slot == sets.count { sets.append(Section(rig: batch.rig)) }
            // Account for Float rounding at export and matrix evaluation.
            let slack = simd_max(simd_abs(lo), simd_abs(hi)) * 0.000008 + Vec3(repeating: 0.0005)
            sets[slot].boxes.append(Box(center: Vec4((lo + hi) * 0.5, 1),
                                        radius: Vec4((hi - lo) * 0.5 + slack, 0), group: index))
        }
        sections = sets
        poses = Array(repeating: nil, count: sets.count)
        house = HouseVisibility(manifest.house, groupRooms: manifest.groups.map { $0.room ?? -1 })
        // 015: water is not culled by Visibility (ray/wake passes need it),
        // but the foliage gate must know whether a pool or sea receiver is on
        // screen even when only that water surface fills the view.
        var waterBoxes = [Box]()
        var waterUnknown = false
        for (index, batch) in manifest.groups.enumerated() where batch.family == 8 || batch.family == 9 {
            guard batch.lo.count == 3, batch.hi.count == 3 else { waterUnknown = true; continue }
            let lo = batch.minP, hi = batch.maxP
            guard all(lo .<= hi), simd_length_squared(lo) + simd_length_squared(hi) < Float.infinity else { waterUnknown = true; continue }
            let slack = simd_max(simd_abs(lo), simd_abs(hi)) * 0.000008 + Vec3(repeating: 0.0005)
            // Pool weir 0.85 m; sea 15 m vertical matches StillView.seaSweep
            // and the certified room-bounds allowance at SWELL=2/WIND=1.5.
            let sweep: Vec4 = batch.family == 8 ? Vec4(0, 0.85, 0, 0) : Vec4(7, 15, 6.5, 0)
            waterBoxes.append(Box(center: Vec4((lo + hi) * 0.5, 1),
                                  radius: Vec4((hi - lo) * 0.5 + slack, 0), group: index, sweep: sweep))
        }
        water = waterBoxes
        self.waterUnknown = waterUnknown
        self.receiverUnknown = receiverUnknown
    }

    // Forest owns the swept bounds and panel occlusion of all moving leaves.
    func update(_ f: FrameData, _ rigs: [Rig]) {
        // 023: room visibility depends on the eye and the projection. A change
        // in the visible room set forces the frustum test even if the matrix
        // is unchanged. Ray queries never read `shown`, so the full scene is
        // still available to glass transmission and mirror reflections.
        let rooms = house.prepare(f)
        let changed = projection != f.viewProj || rooms
        projection = f.viewProj
        let rows = projection.transpose
        let x = rows.columns.0, y = rows.columns.1, z = rows.columns.2, w = rows.columns.3
        for i in sections.indices {
            let section = sections[i]
            guard rigs.indices.contains(section.rig) else {
                for box in section.boxes { shown[box.group] = house.groupVisible(box.group) }
                poses[i] = nil
                continue
            }
            let pose=rigs[section.rig].matrix
            if !changed && poses[i] == pose { continue }
            poses[i] = pose
            var transpose = pose.transpose
            transpose.columns.3 = Vec4(0,0,0,1) // vertex shader uses the transformed xyz only
            func local(_ plane: Vec4) -> Vec4 {
                var p = transpose * plane
                p.w += 0.000008 * abs(p.w)
                return p
            }
            // Metal clip coordinates satisfy -w <= x,y <= w and 0 <= z <= w.
            // Use the actual off-axis, jittered projection. Reversed Z makes
            // z >= 0 the far plane. Relax the near plane back to the eye so
            // even a very small batch surrounding the camera is retained.
            let left = local(w + x), right = local(w - x)
            let bottom = local(w + y), top = local(w - y)
            let far = local(z), eye = local(w)
            for box in section.boxes {
                shown[box.group] = !(box.outside(eye) || box.outside(left) || box.outside(right) ||
                                     box.outside(bottom) || box.outside(top) || box.outside(far)) &&
                                    house.groupVisible(box.group)
            }
        }
    }

    @inline(__always)
    func visible(_ group: Int) -> Bool { shown[group] }

    /// True when any non-vegetation raster batch passed the current frustum
    /// and room test. The 015 secondary-contribution gate treats a visible
    /// raster surface as a shadow/indirect receiver; a sky-only frame has none.
    /// Only groups in `sections` can be receivers here: `shown` defaults to
    /// true for water/vegetation groups that Visibility deliberately leaves
    /// untouched, so `shown.contains(true)` would always be true.
    var anyVisible: Bool {
        if receiverUnknown { return true }
        for section in sections {
            for box in section.boxes where shown[box.group] { return true }
        }
        return false
    }

    /// True when a pool or sea receiver can be on screen (including animated
    /// sweep) so the 015 gate cannot skip foliage updates while water is visible.
    func anyWaterVisible(_ f: FrameData) -> Bool {
        if waterUnknown { return true }
        if water.isEmpty { return false }
        let rows = f.viewProj.transpose
        let x = rows.columns.0, y = rows.columns.1, z = rows.columns.2, w = rows.columns.3
        let planes = [w, w + x, w - x, w + y, w - y, z]
        for box in water {
            var visible = true
            for plane in planes where box.outside(plane) { visible = false; break }
            if visible { return true }
        }
        return false
    }
}

import simd

/// Camera raster passes only. Keep the complete scene for ray queries.
final class Visibility {
    private struct Box {
        let center, radius: Vec4
        let group: Int

        @inline(__always) func outside(_ p: Vec4) -> Bool {
            simd_dot(center, p) + simd_dot(radius, simd_abs(p)) < 0
        }
    }

    private struct Section {
        let rig: Int
        var boxes: [Box] = []
    }

    private let sections: [Section]
    private let house: HouseVisibility
    private var shown: [Bool]
    private var poses: [Mat4?]
    private var projection = I4

    init(_ manifest: Manifest) {
        var sets = [Section]()
        shown = Array(repeating: true, count: manifest.groups.count)
        for (index, batch) in manifest.groups.enumerated() {
            // Leave the offshore fan, the pool (wake records follow FrameData),
            // and any new deformation types in both passes.
            guard (0...3).contains(batch.family) || batch.family == 10 || batch.family == 11,
                  batch.lo.count == 3, batch.hi.count == 3 else { continue }
            let lo = batch.minP, hi = batch.maxP
            guard all(lo .<= hi), simd_length_squared(lo) + simd_length_squared(hi) < Float.infinity else { continue }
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
    var anyVisible: Bool { shown.contains(true) }
}

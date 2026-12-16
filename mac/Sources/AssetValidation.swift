import Foundation

/// Pure content checks for the baked scene bundle.
///
/// The bundle is copied next to the signed executable and covered by the
/// build fingerprint, but a development directory, a half-copied resource
/// folder or a hand-edited scene can still contain an inconsistent manifest.
/// `World` used to trust these values and read raw buffers directly: a
/// negative count, an overflowing range, a short `lo`/`hi` pair, a light row
/// of the wrong length or an out-of-range triangle index would trap or read
/// out of bounds on the background loading queue instead of reaching the
/// HUD's error page (or a non-zero `--smoke` / `--capture` exit).
///
/// The rules live here, with only Foundation imported, so they can be
/// exercised offline without Metal or a GPU. `AssetCatalog` adds the file
/// sizes and mapped reads, and `World` calls it before addressing any buffer.
enum AssetValidation {
    static let vertexStride = 48
    static let lightRowFloats = 8
    static let lightCellCount = 27 * 10 * 36 * 16
    /// Indices, index-buffer offsets and light counts are `UInt32` in Swift
    /// and Metal; `UInt32(...)` traps on larger values.
    static let maximumIndex = Int(UInt32.max)
    /// Positions are `Float`, and the forest envelope subtracts and pads
    /// them. Keep the planted scene far from values that overflow to
    /// infinity and turn bounds into NaN.
    static let maximumCoordinate: Float = 1_000_000

    /// A user-facing, catchable failure. Rendered through `Launch.failure`
    /// on the HUD or printed by the `--capture` / `--smoke` paths.
    struct Issue: LocalizedError, CustomStringConvertible, Equatable {
        let file: String
        let reason: String
        var description: String { "岬雨资源「\(file)」\(reason)" }
        var errorDescription: String? { description }
        init(_ file: String, _ reason: String) {
            self.file = file
            self.reason = reason
        }
    }

    /// Mirrors the fields of `Batch` that affect addresses and bounds. Kept
    /// separate so this file does not depend on `World.swift`.
    struct Group: Equatable {
        let name: String
        let family: Int
        let rig: Int
        let clear: Bool
        let first: Int
        let count: Int
        let base: Int
        let lo: [Float]
        let hi: [Float]
    }

    /// The address-relevant part of `Manifest`.
    struct Scene: Equatable {
        let stride: Int
        let nv: Int
        let ni: Int
        let groups: [Group]
        let lights: [[Float]]
    }

    /// A batch's validated position in the two global streams. `vertices` is
    /// the running sum of `base` over the preceding batches; `indices` is the
    /// batch's exact `first..<first+count` range.
    struct Placement: Equatable {
        let vertices: Range<Int>
        let indices: Range<Int>
    }

    /// Check every count, range, bound and light row in the manifest, without
    /// reading any vertex or index bytes. Returns the derived per-batch
    /// placements used by `validateIndices`.
    ///
    /// `bake.mjs` emits batches back to back: `first` and `base` are running
    /// sums in JSON order, and `Forest`/`Rain` recover each batch's global
    /// vertex window by accumulating `base` across all batches. Requiring
    /// exact contiguity therefore proves both stream totals and the
    /// non-overlap that the Swift consumers assume.
    @discardableResult
    static func validateScene(_ scene: Scene) throws -> [Placement] {
        guard scene.stride == vertexStride else {
            throw Issue("scene.json", "顶点步长应为 \(vertexStride)，实际 \(scene.stride)")
        }
        guard scene.nv > 0, scene.nv <= maximumIndex, scene.nv <= Int.max / vertexStride else {
            throw Issue("scene.json", "顶点数无效：\(scene.nv)")
        }
        guard scene.ni > 0, scene.ni <= maximumIndex, scene.ni <= Int.max / 4, scene.ni % 3 == 0 else {
            throw Issue("scene.json", "索引数无效：\(scene.ni)（须为正且为 3 的倍数）")
        }
        guard !scene.groups.isEmpty else {
            throw Issue("scene.json", "缺少批次")
        }

        var placements = [Placement]()
        placements.reserveCapacity(scene.groups.count)
        var vertexCursor = 0
        var indexCursor = 0
        for (number, group) in scene.groups.enumerated() {
            let label = group.name.isEmpty ? "第 \(number + 1) 个批次" : "批次「\(group.name)」"
            // World preserves rigs 0...4 for rigid bodies and 5 for foliage.
            guard (0...5).contains(group.rig) else {
                throw Issue("scene.json", "\(label)的 rig \(group.rig) 无效")
            }
            // Forest only accepts solid family-4/5 batches inside rig 5; a
            // clear or other-family batch there would fail (or be misread)
            // later. Reject it with the manifest as the source.
            if group.rig == 5 {
                guard group.family == 4 || group.family == 5, !group.clear else {
                    throw Issue("scene.json", "\(label)是植被批次，但 family 或 clear 不匹配")
                }
            }
            guard group.first >= 0 else {
                throw Issue("scene.json", "\(label)的 first 为负：\(group.first)")
            }
            guard group.count > 0, group.count % 3 == 0 else {
                throw Issue("scene.json", "\(label)的 count \(group.count) 无效（须为正且为 3 的倍数）")
            }
            guard group.base > 0 else {
                throw Issue("scene.json", "\(label)的 base \(group.base) 无效（须为正）")
            }
            guard group.first == indexCursor else {
                throw Issue("scene.json", "\(label)的 first \(group.first) 与前一索引位置 \(indexCursor) 不连续")
            }
            // The remaining checks subtract from the declared totals, so no
            // `first + count` or running sum can overflow here.
            guard group.count <= scene.ni - indexCursor else {
                throw Issue("scene.json", "\(label)的 count \(group.count) 超出索引总数 \(scene.ni)")
            }
            guard group.base <= scene.nv - vertexCursor else {
                throw Issue("scene.json", "\(label)的 base \(group.base) 超出顶点总数 \(scene.nv)")
            }
            guard group.lo.count == 3, group.hi.count == 3 else {
                throw Issue("scene.json", "\(label)的 lo/hi 须各含 3 个坐标")
            }
            for axis in 0..<3 {
                let lo = group.lo[axis], hi = group.hi[axis]
                guard lo.isFinite, hi.isFinite,
                      abs(lo) <= maximumCoordinate, abs(hi) <= maximumCoordinate else {
                    throw Issue("scene.json", "\(label)的 lo/hi 含非有限或越界坐标")
                }
                guard lo <= hi else {
                    throw Issue("scene.json", "\(label)的 lo/hi 顺序颠倒（轴 \(axis)）")
                }
            }
            placements.append(Placement(vertices: vertexCursor..<(vertexCursor + group.base),
                                        indices: indexCursor..<(indexCursor + group.count)))
            vertexCursor += group.base
            indexCursor += group.count
        }
        guard vertexCursor == scene.nv else {
            throw Issue("scene.json", "批次 base 之和 \(vertexCursor) 与 nv \(scene.nv) 不符")
        }
        guard indexCursor == scene.ni else {
            throw Issue("scene.json", "批次 count 之和 \(indexCursor) 与 ni \(scene.ni) 不符")
        }
        try validateLights(scene.lights)
        return placements
    }

    /// Each light is eight floats: position xyz, power, profile, radius and
    /// two reserved values. The Metal `Light` struct is two float4s, so a
    /// shorter row would make the GPU read past the light buffer; the shader
    /// also branches on profile/radius, so keep them finite and sane.
    static func validateLights(_ lights: [[Float]]) throws {
        guard !lights.isEmpty else {
            throw Issue("scene.json", "灯光列表为空")
        }
        // The light grid stores light indices as UInt16; 65535 is its empty
        // sentinel, so a valid index must stay below it.
        guard lights.count <= Int(UInt16.max) else {
            throw Issue("scene.json", "灯光数量超过 \(UInt16.max)：\(lights.count)")
        }
        for (i, row) in lights.enumerated() {
            guard row.count == lightRowFloats else {
                throw Issue("scene.json", "第 \(i + 1) 盏灯应有 \(lightRowFloats) 个数值，实际 \(row.count)")
            }
            for (j, value) in row.enumerated() {
                guard value.isFinite else {
                    throw Issue("scene.json", "第 \(i + 1) 盏灯的第 \(j + 1) 个数值不是有限数")
                }
            }
            for axis in 0..<3 {
                guard abs(row[axis]) <= maximumCoordinate else {
                    throw Issue("scene.json", "第 \(i + 1) 盏灯的位置超出范围")
                }
            }
            guard row[3] > 0 else {
                throw Issue("scene.json", "第 \(i + 1) 盏灯的功率无效：\(row[3])")
            }
            guard row[5] >= 0 else {
                throw Issue("scene.json", "第 \(i + 1) 盏灯的半径无效：\(row[5])")
            }
        }
    }

    /// Scan every index once. Besides `< nv`, each batch may only reference
    /// vertices in its own `base`-wide window: `Forest` addresses vegetation
    /// through that window (`ForestStill` subtracts the window base from an
    /// index), and `StillView`/`Rain`/`ForestPanels` all read vertices through
    /// the raw stream. `bake.mjs` offsets every batch by its own vertex start,
    /// so a cross-batch or negative reference is always corruption.
    static func validateIndices(_ bytes: UnsafeRawBufferPointer,
                                scene: Scene,
                                placements: [Placement]) throws {
        guard scene.ni > 0, scene.ni <= Int.max / 4 else {
            throw Issue("triangles.dat", "索引数无效")
        }
        let expected = scene.ni * 4
        guard bytes.count == expected else {
            throw Issue("triangles.dat", "长度不符，实际 \(bytes.count) 字节，预期 \(expected) 字节")
        }
        guard placements.count == scene.groups.count else {
            throw Issue("triangles.dat", "批次与索引区间不匹配")
        }
        // Mapped files are page aligned on this platform; the rebound pointer
        // keeps the 300 MB scan in the tens of milliseconds. Fall back to
        // unaligned loads if an in-memory buffer ever arrives unaligned.
        if let base = bytes.baseAddress,
           Int(bitPattern: base) % MemoryLayout<UInt32>.alignment == 0 {
            try bytes.withMemoryRebound(to: UInt32.self) { raw in
                for (i, group) in scene.groups.enumerated() {
                    let placement = placements[i]
                    let low = placement.vertices.lowerBound, high = placement.vertices.upperBound
                    guard low >= 0, high <= scene.nv, low < high else {
                        throw Issue("triangles.dat", "批次「\(group.name)」的顶点区间无效")
                    }
                    let start = placement.indices.lowerBound, end = placement.indices.upperBound
                    guard start >= 0, end <= scene.ni, start < end else {
                        throw Issue("triangles.dat", "批次「\(group.name)」的索引区间无效")
                    }
                    for j in start..<end {
                        let vertex = Int(raw[j])
                        guard vertex < scene.nv else {
                            throw Issue("triangles.dat", "第 \(j) 项索引 \(vertex) 超出顶点数 \(scene.nv)")
                        }
                        guard vertex >= low, vertex < high else {
                            throw Issue("triangles.dat",
                                        "批次「\(group.name)」的第 \(j) 项索引 \(vertex) 应位于顶点区间 \(low)..<\(high)")
                        }
                    }
                }
            }
        } else {
            for (i, group) in scene.groups.enumerated() {
                let placement = placements[i]
                let low = placement.vertices.lowerBound, high = placement.vertices.upperBound
                guard low >= 0, high <= scene.nv, low < high else {
                    throw Issue("triangles.dat", "批次「\(group.name)」的顶点区间无效")
                }
                let start = placement.indices.lowerBound, end = placement.indices.upperBound
                guard start >= 0, end <= scene.ni, start < end else {
                    throw Issue("triangles.dat", "批次「\(group.name)」的索引区间无效")
                }
                for j in start..<end {
                    let vertex = Int(bytes.loadUnaligned(fromByteOffset: j * 4, as: UInt32.self))
                    guard vertex < scene.nv else {
                        throw Issue("triangles.dat", "第 \(j) 项索引 \(vertex) 超出顶点数 \(scene.nv)")
                    }
                    guard vertex >= low, vertex < high else {
                        throw Issue("triangles.dat",
                                    "批次「\(group.name)」的第 \(j) 项索引 \(vertex) 应位于顶点区间 \(low)..<\(high)")
                    }
                }
            }
        }
    }

    /// The shader stops its light-cell loop at the first index that is not
    /// below `f.stats.y` (the scenario light count). An index past the end
    /// therefore silently drops the rest of the cell's lights instead of
    /// reading out of bounds, but it still means the grid and `scene.json`
    /// came from different builds. 65535 is the exporter's empty-cell
    /// sentinel.
    static func validateLightGrid(_ bytes: UnsafeRawBufferPointer, lightCount: Int) throws {
        let expected = lightCellCount * 2
        guard bytes.count == expected else {
            throw Issue("light-grid.u16", "长度不符，实际 \(bytes.count) 字节，预期 \(expected) 字节")
        }
        guard lightCount > 0, lightCount <= Int(UInt16.max) else {
            throw Issue("light-grid.u16", "灯光数量无效：\(lightCount)")
        }
        func check(_ index: Int, _ value: UInt16) throws {
            if value != UInt16.max, Int(value) >= lightCount {
                throw Issue("light-grid.u16", "第 \(index) 项引用灯光 \(value)，但只有 \(lightCount) 盏灯")
            }
        }
        if let base = bytes.baseAddress,
           Int(bitPattern: base) % MemoryLayout<UInt16>.alignment == 0 {
            try bytes.withMemoryRebound(to: UInt16.self) { raw in
                for i in 0..<lightCellCount { try check(i, raw[i]) }
            }
        } else {
            for i in 0..<lightCellCount {
                try check(i, bytes.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self))
            }
        }
    }
}

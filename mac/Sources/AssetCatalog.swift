import Foundation
import MetalKit

/// Native scene inputs only. The build fingerprint covers full file contents.
/// At launch, check the layout without hashing or decoding a second copy.
enum AssetCatalog {
    // One error shape for every resource problem, including the pure content
    // checks in AssetValidation. Launch.failure renders its description on the
    // HUD; --capture / --smoke print it and exit non-zero.
    private typealias Issue = AssetValidation.Issue

    struct Image {
        let name: String
        let width, height: Int
        let alpha: Bool
        var filename: String { name + ".png" }
        var mipLevels: Int { Int.bitWidth - max(width, height).leadingZeroBitCount }

        init(_ name: String, _ width: Int, _ height: Int, alpha: Bool = false) {
            self.name = name
            self.width = width
            self.height = height
            self.alpha = alpha
        }
    }

    // Atlas dimensions are shared with the UVs and texel offsets in Metal.
    // Load the large gallery last, after checking the smaller texture files.
    static let images = [
        Image("sea", 1672, 941), Image("pano", 1774, 887),
        Image("slate", 1254, 1254), Image("botany", 1536, 1024, alpha: true),
        Image("finishes", 1254, 1254), Image("shore", 1672, 941),
        Image("Gallery", 6144, 4608)
    ]

    /// Check file sizes before allocating the large geometry buffers. Counts
    /// here are elements, including individual UInt32 indices, not triangles.
    static func validateBuffers(at root: URL, vertices: Int, indices: Int) throws {
        func check(_ name: String, stride: Int, count: Int? = nil) throws {
            let file = root.appendingPathComponent(name)
            let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info?.isRegularFile == true, let n = info?.fileSize else {
                throw Issue(name, "缺失或无法读取")
            }
            if let count {
                guard count > 0, count <= Int.max / stride, n == count * stride else {
                    throw Issue(name, "长度不符，实际 \(n) 字节，预期 \(count) 项，每项 \(stride) 字节")
                }
            } else if n <= 0 || !n.isMultiple(of: stride) {
                throw Issue(name, "记录不完整，每项应为 \(stride) 字节")
            }
        }
        guard indices.isMultiple(of: 3) else { throw Issue("scene.json", "三角形索引数无效") }
        try check("vertices.dat", stride: 48, count: vertices)
        try check("triangles.dat", stride: 4, count: indices)
        try check("light-grid.u16", stride: 2, count: 27 * 10 * 36 * 16)
        try check("rainSeeds.f32", stride: 5 * 4)
        try check("splashes.f32", stride: 7 * 4)
        try check("eaves.f32", stride: 8 * 4)
        try check("humidity.r8", stride: 1, count: 96 * 96 * 96)
        try check("sea.rgba", stride: 4, count: 384 * 384)
    }

    /// Decode `scene.json` and prove that its counts, ranges, light rows and
    /// index stream are consistent before `World` allocates buffers or hands
    /// them to `Forest`/`Rain`. Previously an overflowing range, a negative
    /// count or an out-of-range triangle index could trap or read out of
    /// bounds on the background loading queue; now every such bundle throws
    /// a descriptive `Issue` that reaches the HUD error page (or a non-zero
    /// exit for the headless capture paths).
    static func loadManifest(at root: URL) throws -> Manifest {
        let file = root.appendingPathComponent("scene.json")
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw Issue("scene.json", "缺失或无法读取")
        }
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw Issue("scene.json", "格式无效：\(error.localizedDescription)")
        }
        try validateScene(manifest, at: root)
        return manifest
    }

    /// Content-level validation for an already decoded manifest. Kept separate
    /// from `loadManifest` so tools that decode `scene.json` themselves can
    /// apply the same rules without going through `World`.
    static func validateScene(_ manifest: Manifest, at root: URL) throws {
        let scene = validationScene(manifest)
        let placements = try AssetValidation.validateScene(scene)
        // File sizes first: no large buffer is allocated or mapped before the
        // exact byte counts are known to match the manifest.
        try validateBuffers(at: root, vertices: manifest.nv, indices: manifest.ni)
        // triangles.dat is mapped, not copied; the scan reads each index once
        // (tens of ms warm, about 0.4 s when the 300 MB file is cold).
        let indexURL = root.appendingPathComponent("triangles.dat")
        let indices: Data
        do {
            indices = try Data(contentsOf: indexURL, options: .mappedIfSafe)
        } catch {
            throw Issue("triangles.dat", "缺失或无法读取")
        }
        try indices.withUnsafeBytes { bytes in
            try AssetValidation.validateIndices(bytes, scene: scene, placements: placements)
        }
        let gridURL = root.appendingPathComponent("light-grid.u16")
        let grid: Data
        do {
            grid = try Data(contentsOf: gridURL, options: .mappedIfSafe)
        } catch {
            throw Issue("light-grid.u16", "缺失或无法读取")
        }
        try grid.withUnsafeBytes { bytes in
            try AssetValidation.validateLightGrid(bytes, lightCount: manifest.lights.count)
        }
    }

    /// Validate only the manifest-level rules (no file I/O). Useful for tools
    /// that construct or decode a manifest before opening raw buffers.
    static func validateScene(_ manifest: Manifest) throws {
        try AssetValidation.validateScene(validationScene(manifest))
    }

    private static func validationScene(_ manifest: Manifest) -> AssetValidation.Scene {
        AssetValidation.Scene(
            stride: manifest.stride, nv: manifest.nv, ni: manifest.ni,
            groups: manifest.groups.map { group in
                AssetValidation.Group(name: group.name, family: group.family, rig: group.rig,
                                      clear: group.clear, first: group.first, count: group.count,
                                      base: group.base, lo: group.lo, hi: group.hi)
            },
            lights: manifest.lights)
    }

    /// Read just the PNG signature, IHDR and IEND. A dimension change or a
    /// missing alpha channel would otherwise silently break atlas sampling.
    static func validateTextures(at root: URL, names: [String]) throws {
        let requested = Set(names)
        guard requested.count == names.count else { throw Issue("scene.json", "纹理名称重复") }
        // Legacy manifests listed the two composition studies. They are
        // never opened or uploaded, even when reviewing an earlier bundle.
        let allowed = Set(images.map(\.name)).union(["reference", "villa"])
        if let unexpected = requested.subtracting(allowed).sorted().first {
            throw Issue("scene.json", "含未登记的纹理 \(unexpected)")
        }
        for image in images {
            let name = image.filename
            guard requested.contains(image.name) else { throw Issue("scene.json", "缺少 \(name)") }
            let url = root.appendingPathComponent(name)
            guard let file = try? FileHandle(forReadingFrom: url) else { throw Issue(name, "缺失或无法读取") }
            defer { try? file.close() }
            guard let header = try? file.read(upToCount: 33), header.count == 33,
                  header.starts(with: [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]) else {
                throw Issue(name, "PNG 文件头无效")
            }
            func u32(_ offset: Int) -> Int {
                header[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
            }
            guard u32(16) == image.width, u32(20) == image.height else {
                throw Issue(name, "分辨率应为 \(image.width) × \(image.height)")
            }
            guard header[24] == 8, header[25] == (image.alpha ? 6 : 2) else {
                throw Issue(name, image.alpha ? "应为 8 位 RGBA 图像" : "应为 8 位 RGB 图像")
            }
            guard let end = try? file.seekToEnd(), end > 45,
                  (try? file.seek(toOffset: end - 12)) != nil,
                  let tail = try? file.read(upToCount: 12),
                  tail.elementsEqual([0,0,0,0,73,69,78,68,174,66,96,130]) else {
                throw Issue(name, "PNG 文件末尾缺失或损坏")
            }
        }
    }

    /// Called by the background World initializer. Only the returned textures
    /// survive the load. In particular no decoded copy of Gallery is cached.
    static func loadTextures(device: MTLDevice, at root: URL, names: [String]) throws -> [String: MTLTexture] {
        try validateTextures(at: root, names: names)
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false, .origin: MTKTextureLoader.Origin.bottomLeft,
            .generateMipmaps: true, .textureStorageMode: MTLStorageMode.private.rawValue
        ]
        var loaded = [String: MTLTexture]()
        for image in images {
            let url = root.appendingPathComponent(image.filename)
            let texture: MTLTexture
            do {
                texture = try autoreleasepool { try loader.newTexture(URL: url, options: options) }
            } catch {
                throw Issue(image.filename, "纹理加载失败，\(error.localizedDescription)")
            }
            guard texture.width == image.width, texture.height == image.height,
                  texture.mipmapLevelCount == image.mipLevels else {
                throw Issue(image.filename, "纹理尺寸或 Mip 层数异常，预期 \(image.mipLevels) 层")
            }
            texture.label = image.name
            loaded[image.name] = texture
        }
        return loaded
    }
}

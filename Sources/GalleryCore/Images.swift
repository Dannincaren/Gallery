import AppKit
import CryptoKit

extension SHA256.Digest {
    /// Content keys are part of the archive format. Emit the same lowercase
    /// bytes without allocating a formatted string for each digest byte.
    var galleryHex: String {
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in self {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public enum CursorImages {
    public static func png(_ image: CGImage) throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ThemeError.invalid(L("无法编码图像。"))
        }
        return data
    }
    public static func bitmap(_ data: Data) throws -> CGImage {
        let (source, _, _) = try metadata(data)
        return try decode(source)
    }
    private static func decode(_ source: CGImageSource) throws -> CGImage {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: true] as CFDictionary) else {
            throw ThemeError.invalid(L("图像无法解码或像素过大。"))
        }
        return image
    }
    private static func imageSource(_ data: Data) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw ThemeError.invalid(L("图像无法解码或像素过大。")) }
        return source
    }
    private static func metadata(_ data: Data) throws -> (CGImageSource, Int, Int) {
        let source = try imageSource(data)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0, width <= 16384, height <= 16384, width * height <= 32_000_000 else {
            throw ThemeError.invalid(L("图像无法解码或像素过大。"))
        }
        return (source, width, height)
    }
    /// Check the entire unique-image budget before decoding any frame. Aliases
    /// and mapping copies sharing the same image are counted once.
    public static func validateResources(_ theme: GalleryTheme) throws {
        _ = try checkedFrames(theme)
    }
    fileprivate static func validateImport(_ theme: GalleryTheme) throws {
        // Finish the aggregate budget check first. Reuse its immutable
        // data set without keeping thousands of ImageIO sources alive.
        for frame in try checkedFrames(theme) {
            try autoreleasepool { _ = try decode(imageSource(frame)) }
        }
    }
    private static func checkedFrames(_ theme: GalleryTheme) throws -> Set<Data> {
        var checked = Set<Data>(), pixels = 0
        func include(_ data: Data) throws {
            guard checked.insert(data).inserted else { return }
            let (_, width, height) = try metadata(data)
            guard checked.count <= 12000, width * height <= 128_000_000 - pixels else {
                throw ThemeError.invalid(L("主题解码后的图像总量过大，请拆分主题。"))
            }
            pixels += width * height
        }
        if let cover = theme.coverFrame { try include(cover) }
        for role in theme.roles + (theme.mapping?.sources ?? []) {
            for clip in Array(role.clips.values) + role.variants.values.flatMap({ $0.map(\.clip) }) {
                for frame in clip.frames { try include(frame) }
                for frame in clip.originalFrames ?? [] { try include(frame) }
            }
        }
        return checked
    }
    /// File imports need portable PNGs. Recognition can sample the validated
    /// strip directly without encoding and decoding every individual frame.
    struct CapeStrip {
        let image: CGImage
        let count: Int
        let duration, width, height, hotX, hotY: Double
        func frame(_ index: Int) -> CGImage? {
            let h = image.height / count
            return image.cropping(to: CGRect(x: 0, y: index * h, width: image.width, height: h))
        }
    }
    static func capeStrip(_ dictionary: [String: Any]) throws -> CapeStrip {
        guard let reps = dictionary["Representations"] as? [Data], (1...16).contains(reps.count),
              let count = dictionary["FrameCount"] as? NSNumber, (1...240).contains(count.intValue),
              let width = dictionary["PointsWide"] as? NSNumber,
              let height = dictionary["PointsHigh"] as? NSNumber else {
            throw ThemeError.invalid(L("光标缺少有效图像、尺寸或帧数。"))
        }
        let duration = (dictionary["FrameDuration"] as? NSNumber)?.doubleValue ?? 0.1
        let hotX = (dictionary["HotSpotX"] as? NSNumber)?.doubleValue ?? 0
        let hotY = (dictionary["HotSpotY"] as? NSNumber)?.doubleValue ?? 0
        try CursorClip(frames: [Data([0])], frameDuration: duration, width: width.doubleValue,
            height: height.doubleValue, hotX: hotX, hotY: hotY).validate()
        // Inspect metadata only; retaining every decoded representation permits
        // a small compressed cape to allocate many large bitmaps at once.
        var selected: CGImageSource?, selectedWidth = 0
        for data in reps {
            let (source, pixelsWide, pixelsHigh) = try metadata(data)
            guard pixelsHigh % count.intValue == 0 else { throw ThemeError.invalid(L("动画条带高度必须是帧数的整数倍。")) }
            if pixelsWide > selectedWidth { selected = source; selectedWidth = pixelsWide }
        }
        // Keep the highest resolution representation. Logical points preserve
        // the display size and hotspot on both Retina and non-Retina displays.
        guard let selected, let image = CGImageSourceCreateImageAtIndex(selected, 0, [kCGImageSourceShouldCache: true] as CFDictionary) else {
            throw ThemeError.invalid(L("图像无法解码或像素过大。"))
        }
        return CapeStrip(image: image, count: count.intValue, duration: duration,
            width: width.doubleValue, height: height.doubleValue, hotX: hotX, hotY: hotY)
    }
    public static func fromCape(_ dictionary: [String: Any]) throws -> CursorClip {
        let strip = try capeStrip(dictionary)
        let frames = try (0..<strip.count).map { index -> Data in
            guard let frame = strip.frame(index) else { throw ThemeError.invalid(L("动画裁切失败。")) }
            return try png(frame)
        }
        let clip = CursorClip(frames: frames, frameDuration: strip.duration,
            width: strip.width, height: strip.height, hotX: strip.hotX, hotY: strip.hotY)
        try clip.validate()
        return clip
    }
    public static func capeDictionary(_ original: CursorClip, smoothEdges: Bool = true) throws -> [String: Any] {
        try original.validate()
        let clip = original.sampled()
        let images = try clip.frames.map { try bitmap($0) }
        let representations = try rasters(images, width: clip.width, height: clip.height, smoothEdges: smoothEdges).map(png)
        return ["FrameCount": images.count, "FrameDuration": clip.frameDuration,
                "PointsWide": clip.width, "PointsHigh": clip.height,
                "HotSpotX": clip.hotX, "HotSpotY": clip.hotY, "Representations": representations]
    }
    /// The same point grid and frame order for file export and live resources.
    /// Live playback can pass these bitmaps straight to WindowServer, without
    /// encoding PNG and immediately decoding it again on the input callback.
    public static func rasters(_ images: [CGImage], width: Double, height: Double,
                               smoothEdges: Bool = true, maximumScale: Int = 3) throws -> [CGImage] {
        guard (1...24).contains(images.count), width.isFinite, height.isFinite,
              (1...128).contains(width), (1...128).contains(height), (1...3).contains(maximumScale) else {
            throw ThemeError.invalid(L("光标图像、大小或分辨率超出有效范围。"))
        }
        return try (1...maximumScale).map { scale in
            let pixelsWide = max(1, Int((width * Double(scale)).rounded()))
            let pixelsHigh = max(1, Int((height * Double(scale)).rounded()))
            guard let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh * images.count,
                bitsPerComponent: 8, bytesPerRow: pixelsWide * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw ThemeError.invalid(L("无法创建动画条带。"))
            }
            context.interpolationQuality = smoothEdges ? .high : .none
            context.setShouldAntialias(smoothEdges)
            for (index, image) in images.enumerated() {
                context.draw(image, in: CGRect(x: 0, y: (images.count - index - 1) * pixelsHigh, width: pixelsWide, height: pixelsHigh))
            }
            guard let strip = context.makeImage() else { throw ThemeError.invalid(L("无法创建动画条带。")) }
            return strip
        }
    }
    /// Match the bitmap AND hotspot. No semantic guessing from a position, AX
    /// role or foreground app; unknown/custom application cursors are skipped.
    public static func signature(_ data: Data, hotX: Double, hotY: Double, width: Double, height: Double) -> String? {
        guard width.isFinite, height.isFinite, hotX.isFinite, hotY.isFinite,
              width > 0, height > 0, width <= 16384, height <= 16384,
              hotX >= 0, hotY >= 0, hotX < width, hotY < height,
              let image = try? bitmap(data) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32 * 32 * 4)
        let success = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                          bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return true
        }
        guard success else { return nil }
        let hash = SHA256.hash(data: Data(bytes)).galleryHex
        return "\(hash):\(Int((hotX / width * 100).rounded())):\(Int((hotY / height * 100).rounded()))"
    }
}

/// Lives only for one registration or export. Different target IDs often
/// share one source. Keep timing, logical size and hotspot in the key too.
public struct CursorRegistrationEncoder {
    private let smoothEdges: Bool
    private var encoded: [CursorClip: [String: Any]] = [:]
    public init(smoothEdges: Bool) { self.smoothEdges = smoothEdges }
    public mutating func encode(_ clip: CursorClip) throws -> [String: Any] {
        if let cached = encoded[clip] { return cached }
        let result = try autoreleasepool { try CursorImages.capeDictionary(clip, smoothEdges: smoothEdges) }
        encoded[clip] = result
        return result
    }
}

public enum ThemeFiles {
    /// Use the same file type and size checks for imports, compatibility
    /// copies and rollback snapshots of a library file.
    public static func libraryData(at url: URL) throws -> Data {
        try BoundedFile.read(url, limit: 80_000_000)
    }
    public static func load(_ url: URL, legacyPointerScale: Double = 1) throws -> GalleryTheme {
        let data = try libraryData(at: url)
        var theme: GalleryTheme
        if url.pathExtension.lowercased() == "cape" {
            guard let p = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let cursors = p["Cursors"] as? [String: [String: Any]], (1...80).contains(cursors.count) else {
                throw ThemeError.invalid(L("无法读取 Mousecape 主题。"))
            }
            let roles = try cursors.keys.sorted().map { key in
                CursorRole(id: key, name: roleName(key), clips: [Motion.normal.rawValue: try CursorImages.fromCape(cursors[key]!)])
            }
            theme = GalleryTheme(name: p["CapeName"] as? String ?? url.deletingPathExtension().lastPathComponent,
                                 author: p["Author"] as? String ?? "", roles: roles)
        } else {
            // Decode the header and the selected format from a single JSON parse.
            struct Document: Decodable {
                struct Header: Decodable { var formatVersion: Int; var pointerScale: Double? }
                let header: Header
                let theme: GalleryTheme
                init(from decoder: Decoder) throws {
                    header = try Header(from: decoder)
                    if header.formatVersion == 2 {
                        theme = try ThemeArchive(from: decoder).theme()
                    } else {
                        theme = try GalleryTheme(from: decoder)
                    }
                }
            }
            let document = try JSONDecoder().decode(Document.self, from: data)
            theme = document.theme
            // Only existing library files opt into the old application setting.
            // External imports use 100% unless their archive specifies a size.
            if document.header.pointerScale == nil { theme.pointerScale = legacyPointerScale }
        }
        try theme.validate()
        try CursorImages.validateImport(theme)
        return theme
    }
    public static func encoded(_ theme: GalleryTheme) throws -> Data {
        try theme.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(ThemeArchive(theme))
        guard bytes.count <= 80_000_000 else { throw ThemeError.invalid(L("主题文件过大，无法保存。请减少帧数或素材版本。")) }
        return bytes
    }
    public static func save(_ theme: GalleryTheme, to url: URL) throws {
        try encoded(theme).write(to: url, options: .atomic)
    }
    public static func exportCape(_ theme: GalleryTheme, to url: URL) throws {
        try theme.validate()
        let selected = theme.roles.compactMap { role -> (String, CursorClip, Double)? in
            guard !role.usesNative, !CursorCatalog.assetOnly(role.id), let normal = role.clip(.normal) else { return nil }
            return (role.id, normal, role.scale)
        }
        guard !selected.isEmpty else { throw ThemeError.invalid(L("没有需要导出的自定义光标。完整设置请保存为 Gallery 主题。")) }
        var appearance = CursorAppearanceRenderer(theme.appearance)
        var encoder = CursorRegistrationEncoder(smoothEdges: theme.appearance.effectiveSmoothEdges)
        let cursors = try Dictionary(uniqueKeysWithValues: selected.map { id, clip, scale in
            (id, try encoder.encode(appearance.render(clip).scaled(by: theme.pointerScale * scale)))
        })
        let dictionary: [String: Any] = ["CapeName": theme.name, "Author": theme.author,
            "Identifier": "local.gallery.export", "CapeVersion": 1.0, "Version": 2.0,
            "MinimumVersion": 2.0, "HiDPI": true, "Cloud": false, "Cursors": cursors]
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0).write(to: url, options: .atomic)
    }
    public static func roleName(_ id: String) -> String {
        CursorCatalog.title(id)
    }
}

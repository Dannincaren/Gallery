import AppKit

/// Stored with a theme; source artwork and application-owned cursors stay intact.
public struct CursorAppearance: Codable, Equatable, Sendable {
    public var smoothEdges = true
    public var shadow = false
    public var pixelArt = false
    public var effectiveSmoothEdges: Bool { smoothEdges && !pixelArt }
    public func geometry(of original: CursorClip) -> CursorClip {
        guard shadow else { return original }
        let factor = min(1, 120 / max(original.width, original.height))
        var clip = original
        clip.width = original.width * factor + 8; clip.height = original.height * factor + 8
        clip.hotX = original.hotX * factor + 4; clip.hotY = original.hotY * factor + 4
        return clip
    }
    public init(smoothEdges: Bool = true, shadow: Bool = false, pixelArt: Bool = false) {
        self.smoothEdges = smoothEdges; self.shadow = shadow; self.pixelArt = pixelArt
    }
    private enum CodingKeys: String, CodingKey { case smoothEdges, shadow, pixelArt }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        smoothEdges = try values.decodeIfPresent(Bool.self, forKey: .smoothEdges) ?? true
        shadow = try values.decodeIfPresent(Bool.self, forKey: .shadow) ?? false
        pixelArt = try values.decodeIfPresent(Bool.self, forKey: .pixelArt) ?? false
    }
}

/// Bake a soft shadow once when preparing a theme, never on mouse movement.
/// Identical frames shared by aliases and animation phases reuse one bitmap.
public struct CursorAppearanceRenderer {
    private struct Key: Hashable { let data: Data; let width: Double; let height: Double }
    private var frames: [Key: Data] = [:]
    public let appearance: CursorAppearance
    public init(_ appearance: CursorAppearance) { self.appearance = appearance }
    public mutating func render(_ original: CursorClip) throws -> CursorClip {
        guard appearance.shadow else { return original }
        try original.validate()
        var clip = appearance.geometry(of: original)
        clip.frames = try original.frames.map { data in
            let key = Key(data: data, width: original.width, height: original.height)
            if let cached = frames[key] { return cached }
            let png = try autoreleasepool { try CursorImages.png(shadowed(data, original: original, geometry: clip)) }
            frames[key] = png
            return png
        }
        try clip.validate(); return clip
    }

    /// A transient editor preview needs a bitmap only. Use the same shadow
    /// geometry as registration without a round trip through PNG.
    public func preview(_ data: Data, clip: CursorClip) throws -> CGImage {
        guard appearance.shadow else { return try CursorImages.bitmap(data) }
        var still = clip
        still.useStill(data)
        try still.validate()
        return try shadowed(data, original: still, geometry: appearance.geometry(of: still))
    }

    private func shadowed(_ data: Data, original: CursorClip, geometry clip: CursorClip) throws -> CGImage {
        let padding = 4.0
        let factor = min(1, (128 - padding * 2) / max(original.width, original.height))
        let image = try CursorImages.bitmap(data), scale = 3.0
        let width = Int((clip.width * scale).rounded()), height = Int((clip.height * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ThemeError.invalid(L("无法创建光标阴影。")) }
        context.interpolationQuality = appearance.effectiveSmoothEdges ? .high : .none
        context.setShouldAntialias(appearance.effectiveSmoothEdges)
        context.setShadow(offset: CGSize(width: 0, height: -scale), blur: 1.5 * scale,
                          color: CGColor(gray: 0, alpha: 0.32))
        context.draw(image, in: CGRect(x: padding * scale, y: padding * scale,
            width: original.width * factor * scale, height: original.height * factor * scale))
        guard let rendered = context.makeImage() else { throw ThemeError.invalid(L("无法创建光标阴影。")) }
        return rendered
    }
}

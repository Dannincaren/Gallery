import Foundation
import CryptoKit

/// Version 2 stores identical PNGs once. A complete animated theme contains many
/// system aliases and repeated ANI frames; embedding those bytes per role made
/// a portable theme needlessly large. Version 1 remains readable.
struct ThemeArchive: Codable {
    var formatVersion = 2
    var name: String
    var author: String
    var pointerScale: Double?
    var appearance: CursorAppearance?
    var coverFrame: String?
    var idleDelay: Double
    var idleEnabled: Bool
    var clickEnabled: Bool
    var excludedBundleIDs: [String]
    var roles: [Role]
    var mapping: Mapping?
    var images: [String: Data]
    struct Mapping: Codable { var sources: [Role]; var bindings: [String: RoleMappingChoice]; var detailedNativeRoles: Bool?; var importBindings: [String: RoleMappingChoice]? }
    struct Role: Codable {
        var id: String
        var name: String
        var splitClickAnimation: Bool
        var scale: Double?
        var usesNative: Bool?
        var sourceThemeName: String?
        var idleDelayOverride: Double?
        var clips: [String: Clip]
        var variants: [String: [Variant]]?
        var selectedVariants: [String: String]?
    }
    struct Variant: Codable { var id: String; var name: String; var clip: Clip }
    struct Clip: Codable {
        var frames: [String]
        var originalFrames: [String]?
        var frameNumbers: [FrameNumber]?
        var lastAssignedFrameNumber: Int?
        var frameDuration: Double
        var width: Double
        var height: Double
        var hotX: Double
        var hotY: Double
        var loopOverride: Bool?
    }
    init(_ theme: GalleryTheme) {
        name = theme.name; author = theme.author; idleDelay = theme.idleDelay; pointerScale = theme.pointerScale; appearance = theme.appearance
        idleEnabled = theme.idleEnabled; clickEnabled = theme.clickEnabled; excludedBundleIDs = theme.excludedBundleIDs
        var pool: [String: Data] = [:]
        var frameKeys: [Data: String] = [:]
        func imageKey(_ data: Data) -> String {
            if let cached = frameKeys[data] { return cached }
            let key = SHA256.hash(data: data).galleryHex
            frameKeys[data] = key; pool[key] = data
            return key
        }
        func archive(_ clip: CursorClip) -> Clip {
            let keys = clip.frames.map(imageKey)
            return Clip(frames: keys, originalFrames: clip.originalFrames?.map(imageKey), frameNumbers: clip.frameNumbers, lastAssignedFrameNumber: clip.lastAssignedFrameNumber, frameDuration: clip.frameDuration, width: clip.width, height: clip.height, hotX: clip.hotX, hotY: clip.hotY, loopOverride: clip.loopOverride)
        }
        func archiveRole(_ role: CursorRole) -> Role {
            let clips = role.clips.mapValues(archive)
            let variants = role.variants.mapValues { $0.map { Variant(id: $0.id, name: $0.name, clip: archive($0.clip)) } }
            return Role(id: role.id, name: role.name, splitClickAnimation: role.splitClickAnimation,
                        scale: role.scale, usesNative: role.usesNative, sourceThemeName: role.sourceThemeName, idleDelayOverride: role.idleDelayOverride,
                        clips: clips, variants: variants.isEmpty ? nil : variants, selectedVariants: role.selectedVariants.isEmpty ? nil : role.selectedVariants)
        }
        roles = theme.roles.map(archiveRole)
        mapping = theme.mapping.map { Mapping(sources: $0.sources.map(archiveRole), bindings: $0.bindings, detailedNativeRoles: $0.detailedNativeRoles, importBindings: $0.importBindings) }
        if let cover = theme.coverFrame {
            coverFrame = imageKey(cover)
        } else { coverFrame = nil }
        images = pool
    }
    func theme() throws -> GalleryTheme {
        guard formatVersion == 2, images.count <= 12000, roles.count <= 80 else { throw ThemeError.invalid(L("主题资源数量无效。")) }
        func resolve(_ keys: [String]) throws -> [Data] {
            guard keys.count <= CursorClip.maximumFrames else { throw ThemeError.invalid(L("动画帧过多。")) }
            return try keys.map { key in
                guard let bytes = images[key] else { throw ThemeError.invalid(L("主题缺少帧图像。")) }
                return bytes
            }
        }
        func restore(_ clip: Clip) throws -> CursorClip {
            var result = CursorClip(frames: try resolve(clip.frames), frameDuration: clip.frameDuration, width: clip.width,
                                    height: clip.height, hotX: clip.hotX, hotY: clip.hotY, loopOverride: clip.loopOverride)
            result.originalFrames = try clip.originalFrames.map(resolve)
            result.frameNumbers = clip.frameNumbers
            result.lastAssignedFrameNumber = clip.lastAssignedFrameNumber
            return result
        }
        func restoreRole(_ role: Role) throws -> CursorRole {
            guard role.clips.count <= Motion.allCases.count, role.clips.keys.allSatisfy({ Motion(rawValue: $0) != nil }),
                  (role.variants ?? [:]).count <= Motion.allCases.count,
                  (role.variants ?? [:]).allSatisfy({ Motion(rawValue: $0.key) != nil && $0.value.count <= 32 }) else {
                throw ThemeError.invalid(L("素材选项或所选版本无效。"))
            }
            let clips = try role.clips.mapValues(restore)
            let variants = try (role.variants ?? [:]).mapValues { try $0.map { CursorVariant(id: $0.id, name: $0.name, clip: try restore($0.clip)) } }
            return CursorRole(id: role.id, name: role.name, clips: clips, splitClickAnimation: role.splitClickAnimation,
                              scale: role.scale ?? 1, usesNative: role.usesNative ?? false, sourceThemeName: role.sourceThemeName, idleDelayOverride: role.idleDelayOverride,
                              variants: variants, selectedVariants: role.selectedVariants ?? [:])
        }
        let decoded = try roles.map(restoreRole)
        var theme = GalleryTheme(name: name, author: author, roles: decoded)
        if let mapping {
            guard mapping.sources.count <= 80 else { throw ThemeError.invalid(L("主题资源数量无效。")) }
            theme.mapping = ThemeMapping(sources: try mapping.sources.map(restoreRole), bindings: mapping.bindings,
                                         detailedNativeRoles: mapping.detailedNativeRoles ?? false, importBindings: mapping.importBindings)
        }
        theme.pointerScale = pointerScale ?? 1
        theme.appearance = appearance ?? CursorAppearance()
        if let coverFrame {
            guard let cover = images[coverFrame] else { throw ThemeError.invalid(L("主题缺少封面图像。")) }
            theme.coverFrame = cover
        }
        theme.idleDelay = idleDelay; theme.idleEnabled = idleEnabled; theme.clickEnabled = clickEnabled
        theme.excludedBundleIDs = excludedBundleIDs
        try theme.validate(); return theme
    }
}

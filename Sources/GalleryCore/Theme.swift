import Foundation

public enum Motion: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal, idle, press, hold, release
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .normal: return L("常态")
        case .idle: return L("待机")
        case .press: return L("按下")
        case .hold: return L("按住")
        case .release: return L("松手")
        }
    }
    public var loops: Bool { self == .normal || self == .idle || self == .hold }
}

public struct FrameNumber: Codable, Hashable, Sendable {
    public let base: Int
    public let copy: Int
    public init(_ base: Int, copy: Int = 0) { self.base = base; self.copy = copy }
    public var label: String {
        let number = base < 10 ? "0\(base)" : String(base)
        return copy == 0 ? number : L("\(number)（\(copy)）")
    }
    public func nextCopy(in numbers: [FrameNumber]) -> FrameNumber {
        let last = numbers.lazy.filter { $0.base == base }.map(\.copy).max() ?? 0
        return FrameNumber(base, copy: last + 1)
    }
}

public struct CursorClip: Codable, Hashable, Sendable {
    /// The editor and archive share one limit. Native cursor strips and
    /// their frame rate have separate limits imposed by the renderer.
    public static let maximumFrames = 480
    public var frames: [Data]
    /// Each version keeps its first saved sequence, independently of the
    /// editable sequence. Old archives acquire a baseline on their first edit.
    public var originalFrames: [Data]?
    /// Nil is the initial 1...N numbering. Numbers identify occurrences,
    /// including distinct frames with exactly the same image data.
    public var frameNumbers: [FrameNumber]?
    /// Only needed when a formerly appended number no longer appears in
    /// the sequence. Old files still carry the original count and labels.
    public var lastAssignedFrameNumber: Int?
    public var highestFrameNumber: Int {
        max(lastAssignedFrameNumber ?? 0, originalFrames?.count ?? 0,
            frameNumbers?.lazy.map(\.base).max() ?? frames.count)
    }
    public func frameNumber(at index: Int) -> FrameNumber { frameNumbers?[index] ?? FrameNumber(index + 1) }
    public mutating func useStill(_ image: Data) {
        frames = [image]
        originalFrames = nil
        frameNumbers = nil
        lastAssignedFrameNumber = nil
    }
    public var frameDuration: Double
    /// Missing in older files. Keep the original state-specific defaults.
    public var loopOverride: Bool?
    public func loops(in motion: Motion) -> Bool { loopOverride ?? motion.loops }
    public var width: Double
    public var height: Double
    /// Logical points from the top-left; independent of the bitmap scale.
    public var hotX: Double
    public var hotY: Double
    public var duration: Double { Double(frames.count) * frameDuration }
    public init(frames: [Data], frameDuration: Double = 0.05, width: Double = 32,
                height: Double = 32, hotX: Double = 0, hotY: Double = 0, loopOverride: Bool? = nil) {
        self.loopOverride = loopOverride
        self.frames = frames; self.frameDuration = frameDuration
        self.width = width; self.height = height; self.hotX = hotX; self.hotY = hotY
    }
    public func validate() throws {
        func valid(_ sequence: [Data]) -> Bool {
            (1...Self.maximumFrames).contains(sequence.count) && sequence.allSatisfy { !$0.isEmpty && $0.count <= 8_000_000 }
        }
        if let lastAssignedFrameNumber, !(1...Int(Int32.max)).contains(lastAssignedFrameNumber) {
            throw ThemeError.invalid(L("动画帧编号无效。"))
        }
        if let frameNumbers {
            guard frameNumbers.count == frames.count, frameNumbers.count <= Self.maximumFrames,
                  frameNumbers.allSatisfy({ (1...Int(Int32.max)).contains($0.base) && (0...Int(Int32.max)).contains($0.copy) }),
                  Set(frameNumbers).count == frameNumbers.count else { throw ThemeError.invalid(L("动画帧编号无效。")) }
        }
        guard valid(frames), originalFrames.map(valid) ?? true,
              frameDuration.isFinite, (1.0 / 240...10).contains(frameDuration),
              width.isFinite, height.isFinite, (1...128).contains(width), (1...128).contains(height),
              hotX.isFinite, hotY.isFinite, hotX >= 0, hotY >= 0, hotX < width, hotY < height else {
            throw ThemeError.invalid(L("动画帧、大小或热点超出有效范围。"))
        }
    }
    /// Mousecape's existing path accepts at most 24 equally timed frames.
    /// Preserve total duration when resampling longer clips.
    public func sampled(limit: Int = 24) -> CursorClip {
        guard limit > 0, frames.count > limit else { return self }
        var result = self
        result.frames = (0..<limit).map { frames[$0 * frames.count / limit] }
        result.originalFrames = nil; result.frameNumbers = nil; result.lastAssignedFrameNumber = nil
        result.frameDuration = duration / Double(limit)
        return result
    }
    /// Scale logical geometry and hotspot together, without changing the
    /// system-wide accessibility pointer size or another app's custom cursor.
    public func scaled(by scale: Double) -> CursorClip {
        guard scale.isFinite, scale > 0 else { return self }
        let factor = max(1 / min(width, height), min(scale, 128 / max(width, height)))
        var result = self
        result.width = width * factor; result.height = height * factor
        result.hotX = hotX * factor; result.hotY = hotY * factor
        return result
    }
    /// Use one point/pixel grid for both registered resources and AppKit.
    /// WindowServer truncates fractional cursor hotspots while AppKit can
    /// round them. Keep that conversion at the display boundary; imported
    /// artwork and the editor's precise geometry remain unchanged.
    public func alignedToPixels() -> CursorClip {
        var result = self
        result.width = max(1, width.rounded()); result.height = max(1, height.rounded())
        result.hotX = min(result.width - 1, max(0, (hotX * result.width / width).rounded()))
        result.hotY = min(result.height - 1, max(0, (hotY * result.height / height).rounded()))
        return result
    }
    @discardableResult
    public mutating func duplicateFrame(at index: Int) throws -> Int {
        guard frames.indices.contains(index), frames.count < Self.maximumFrames else { throw ThemeError.invalid(L("最多支持 \(Self.maximumFrames) 帧。")) }
        var numbers = frameNumbers ?? frames.indices.map { FrameNumber($0 + 1) }
        let duplicate = numbers[index].nextCopy(in: numbers)
        numbers.insert(duplicate, at: index + 1)
        frameNumbers = numbers
        frames.insert(frames[index], at: index + 1)
        return index + 1
    }
}

public struct CursorVariant: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var clip: CursorClip
    public init(id: String, name: String, clip: CursorClip) { self.id = id; self.name = name; self.clip = clip }
}

public struct CursorRole: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var clips: [String: CursorClip]
    /// Presence of a hold clip is the interaction policy. Old serialized
    /// switches are accepted on import but no longer override the assets.
    public var splitClickAnimation: Bool { clip(.hold) != nil }
    public var scale: Double
    public var usesNative: Bool
    public var sourceThemeName: String?
    public var idleDelayOverride: Double?
    /// Alternatives are assets, not simultaneously running animations.
    public var variants: [String: [CursorVariant]]
    public var selectedVariants: [String: String]
    public init(id: String, name: String, clips: [String: CursorClip], splitClickAnimation: Bool? = nil,
                scale: Double = 1, usesNative: Bool = false, sourceThemeName: String? = nil, idleDelayOverride: Double? = nil,
                variants: [String: [CursorVariant]] = [:], selectedVariants: [String: String] = [:]) {
        self.id = id; self.name = name; self.clips = clips
        self.scale = scale; self.usesNative = usesNative; self.sourceThemeName = sourceThemeName
        self.idleDelayOverride = idleDelayOverride
        self.variants = variants; self.selectedVariants = selectedVariants
    }
    private enum CodingKeys: String, CodingKey { case id, name, clips, splitClickAnimation, scale, usesNative, sourceThemeName, idleDelayOverride, variants, selectedVariants }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        clips = try c.decode([String: CursorClip].self, forKey: .clips)
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        usesNative = try c.decodeIfPresent(Bool.self, forKey: .usesNative) ?? false
        sourceThemeName = try c.decodeIfPresent(String.self, forKey: .sourceThemeName)
        idleDelayOverride = try c.decodeIfPresent(Double.self, forKey: .idleDelayOverride)
        variants = try c.decodeIfPresent([String: [CursorVariant]].self, forKey: .variants) ?? [:]
        selectedVariants = try c.decodeIfPresent([String: String].self, forKey: .selectedVariants) ?? [:]
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(clips, forKey: .clips)
        // Keep the legacy key so older readers can still import new themes.
        try c.encode(splitClickAnimation, forKey: .splitClickAnimation)
        try c.encode(scale, forKey: .scale); try c.encode(usesNative, forKey: .usesNative)
        try c.encodeIfPresent(sourceThemeName, forKey: .sourceThemeName)
        try c.encodeIfPresent(idleDelayOverride, forKey: .idleDelayOverride)
        if !variants.isEmpty { try c.encode(variants, forKey: .variants) }
        if !selectedVariants.isEmpty { try c.encode(selectedVariants, forKey: .selectedVariants) }
    }
    public func clip(_ motion: Motion) -> CursorClip? { clips[motion.rawValue] }
    /// A thumbnail must not turn an interaction frame into a normal cursor.
    public var previewMotion: Motion? { Motion.allCases.first { clip($0) != nil } }
    public var previewClip: CursorClip? { previewMotion.flatMap { clip($0) } }
    public func idleDelay(default global: Double) -> Double { idleDelayOverride ?? global }
    /// Older imports can have a current clip without a selected version ID.
    /// Only count it separately if it is not already among the alternatives.
    public func currentVariantID(for motion: Motion) -> String? {
        let key = motion.rawValue
        if let selected = selectedVariants[key] { return selected }
        guard let current = clips[key] else { return nil }
        return variants[key]?.first(where: { $0.clip == current })?.id
    }
    public func hasMultipleVariants(for motion: Motion) -> Bool {
        guard let options = variants[motion.rawValue], !options.isEmpty else { return false }
        return options.count > 1 || (clip(motion) != nil && currentVariantID(for: motion) == nil)
    }

    @discardableResult public mutating func removeCurrentVariant(for motion: Motion) -> Bool {
        let key = motion.rawValue
        guard clips[key] != nil, hasMultipleVariants(for: motion), var options = variants[key] else { return false }
        var index = 0
        if let current = currentVariantID(for: motion) {
            guard let position = options.firstIndex(where: { $0.id == current }), options.count > 1 else { return false }
            options.remove(at: position)
            index = min(position, options.count - 1)
        }
        // selectVariant saves outgoing edits. A deletion must not reinsert
        // the version just removed, even if its current geometry was edited.
        let next = options[index]
        variants[key] = options
        clips[key] = next.clip
        selectedVariants[key] = next.id
        return true
    }
    public mutating func selectVariant(_ id: String, for motion: Motion) {
        let key = motion.rawValue
        guard selectedVariants[key] != id else { return }
        guard let variant = variants[key]?.first(where: { $0.id == id }) else { return }
        // Keep edits to the outgoing choice, including clips from old themes.
        if let current = clips[key] {
            if let oldID = selectedVariants[key], let index = variants[key]?.firstIndex(where: { $0.id == oldID }) {
                variants[key]?[index].clip = current
            } else if variants[key]?.contains(where: { $0.id != id && $0.clip == current }) != true {
                let saved = CursorVariant(id: UUID().uuidString, name: "原有素材", clip: current)
                variants[key, default: []].append(saved)
            }
        }
        clips[key] = variant.clip; selectedVariants[key] = id
    }
}

public struct GalleryTheme: Codable, Equatable, Sendable {
    public var formatVersion = 1
    public var name: String
    public var author: String
    public var roles: [CursorRole]
    /// Multiplies each role's size, independently for this theme.
    public var pointerScale: Double = 1
    public var appearance = CursorAppearance()
    /// A static cover snapshot, independent of animation editing and playback.
    public var coverFrame: Data?
    public var idleDelay: Double = 8
    public var idleEnabled = true
    public var clickEnabled = true
    public var excludedBundleIDs: [String] = []
    /// Source roles own the settings. Runtime slots retain their macOS IDs.
    public var mapping: ThemeMapping?
    /// Identity for native recognition, registration and motion clocks.
    public func roleFamily(_ id: String) -> String {
        mapping?.detailedNativeRoles == true ? NativeCursorCatalog.identity(id) : CursorCatalog.family(id)
    }
    public init(name: String, author: String = "", roles: [CursorRole]) {
        self.name = name; self.author = author; self.roles = roles
    }
    private enum CodingKeys: String, CodingKey {
        case formatVersion, name, author, roles, pointerScale, appearance, coverFrame, idleDelay, idleEnabled, clickEnabled, excludedBundleIDs, mapping
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        name = try c.decode(String.self, forKey: .name)
        author = try c.decode(String.self, forKey: .author)
        roles = try c.decode([CursorRole].self, forKey: .roles)
        pointerScale = try c.decodeIfPresent(Double.self, forKey: .pointerScale) ?? 1
        appearance = try c.decodeIfPresent(CursorAppearance.self, forKey: .appearance) ?? CursorAppearance()
        coverFrame = try c.decodeIfPresent(Data.self, forKey: .coverFrame)
        idleDelay = try c.decode(Double.self, forKey: .idleDelay)
        idleEnabled = try c.decode(Bool.self, forKey: .idleEnabled)
        clickEnabled = try c.decode(Bool.self, forKey: .clickEnabled)
        excludedBundleIDs = try c.decode([String].self, forKey: .excludedBundleIDs)
        mapping = try c.decodeIfPresent(ThemeMapping.self, forKey: .mapping)
    }
    public func validate() throws {
        guard formatVersion == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (!roles.isEmpty || (mapping?.detailedNativeRoles == true && mapping?.bindings.isEmpty == true)),
              roles.count <= 80, Set(roles.map(\.id)).count == roles.count,
              idleDelay.isFinite, (1...600).contains(idleDelay), pointerScale.isFinite, (0.25...3).contains(pointerScale) else {
            throw ThemeError.invalid(L("主题格式、角色或待机时间无效。"))
        }
        if let coverFrame, coverFrame.isEmpty || coverFrame.count > 8_000_000 { throw ThemeError.invalid(L("主题封面图像无效或过大。")) }
        for role in roles {
            try Self.validateRole(role)
        }
        try mapping?.validate()
    }
    static func validateRole(_ role: CursorRole) throws {
        if let delay = role.idleDelayOverride, !delay.isFinite || !(1...600).contains(delay) {
            throw ThemeError.invalid(L("角色待机等待时间应为 1–600 秒。"))
        }
        guard role.id.hasPrefix("com.apple."), role.id.utf8.count <= 256,
              role.id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0) }),
              !role.clips.isEmpty, role.scale.isFinite, (0.25...3).contains(role.scale),
              role.clips.keys.allSatisfy({ Motion(rawValue: $0) != nil }) else {
            throw ThemeError.invalid(L("每个光标需至少保留一个动画状态及有效的系统标识。"))
        }
        for clip in role.clips.values { try clip.validate() }
        guard role.variants.count <= Motion.allCases.count, role.variants.allSatisfy({ Motion(rawValue: $0.key) != nil && $0.value.count <= 32 }),
              role.selectedVariants.allSatisfy({ motion, id in role.variants[motion]?.contains(where: { $0.id == id }) == true }) else {
            throw ThemeError.invalid(L("素材选项或所选版本无效。"))
        }
        for variants in role.variants.values {
            guard Set(variants.map(\.id)).count == variants.count else { throw ThemeError.invalid(L("素材版本标识重复。")) }
            for variant in variants { try variant.clip.validate() }
        }
    }
}

public enum ThemeError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

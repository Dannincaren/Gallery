import SwiftUI
import GalleryCore

/// A still at the effective cursor size. The magnified hotspot editor is kept
/// independent so size changes remain visible without playing an animation.
struct RoleSizePreview: View {
    let clip: CursorClip?
    let scale: Double
    let appearance: CursorAppearance
    private struct Input: Equatable { let clip: CursorClip?; let appearance: CursorAppearance }
    @State private var rendered: (input: Input, clip: CursorClip)?
    private var source: CursorClip? {
        guard var clip, let first = clip.frames.first else { return nil }
        clip.useStill(first); return clip
    }
    var body: some View {
        let input = Input(clip: source, appearance: appearance)
        let still = rendered?.input == input ? rendered?.clip : input.clip
        let display = still?.scaled(by: scale)
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor).opacity(0.76))
                if let display, let data = display.frames.first, let image = EditorImageCache.image(data) {
                    Image(nsImage: image).resizable().interpolation(appearance.effectiveSmoothEdges ? .high : .none)
                        .frame(width: display.width, height: display.height)
                }
            }.frame(width: max(106, (display?.width ?? 0) + 16),
                    height: max(76, (display?.height ?? 0) + 16))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.07)))
                .clipped()
            if let display {
                HStack(spacing: 5) {
                    Text(L("\(Int(display.width.rounded())) × \(Int(display.height.rounded())) 点"))
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
        }
        .transaction { $0.animation = nil }
        .task(id: input) {
            let source = input.clip, appearance = input.appearance
            let result = await Task.detached(priority: .utility) {
                guard let source else { return Optional<CursorClip>.none }
                return autoreleasepool {
                    var renderer = CursorAppearanceRenderer(appearance)
                    return try? renderer.render(source)
                }
            }.value
            if !Task.isCancelled { rendered = result.map { (input, $0) } }
        }
        .accessibilityLabel(L("实际大小预览"))
    }
}

/// Both settings pages use the same effective-size calculation and entry limits.
struct SizeAdjustment: View {
    let title: String
    @Binding var value: Double
    let limits: CursorScaleLimits
    let clip: CursorClip?
    let baseScale: Double
    let appearance: CursorAppearance
    var onTrackingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 22) {
                NumericSlider(title: title, value: $value, range: limits.percentages, unit: "%", multiplier: 100,
                              showsLimits: true, onTrackingChanged: onTrackingChanged)
                Divider().frame(height: 76)
                RoleSizePreview(clip: clip, scale: baseScale * value, appearance: appearance)
            }
            if limits.conflicting {
                Text(L("部分素材的尺寸范围不兼容，请先单独调整角色或素材尺寸。"))
                    .font(.caption).foregroundStyle(.red)
            }
        }
    }
}

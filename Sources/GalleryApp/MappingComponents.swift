import GalleryCore
import SwiftUI

struct MappingArtworkContext {
    let frames: MappingFrameCache
    let natives: [String: CursorClip]
    let clips: [String: CursorClip]
    let prepared: [String: MappingMaterialPresentation]
    let appearance: CursorAppearance
    let running: Bool
}

private struct MappingArtworkKey: EnvironmentKey {
    static let defaultValue = MappingArtworkContext(
        frames: MappingFrameCache(), natives: [:], clips: [:],
        prepared: [:], appearance: CursorAppearance(), running: false)
}

extension EnvironmentValues {
    var mappingArtwork: MappingArtworkContext {
        get { self[MappingArtworkKey.self] }
        set { self[MappingArtworkKey.self] = newValue }
    }
}

struct MappingMaterialGlyph: View {
    @Environment(\.mappingArtwork) private var artwork
    let id: String
    let edge: CGFloat
    let playing: Bool

    var body: some View {
        // One reference size for the 2% scale groups, including the small
        // preview in the picker. Scale only the rendered image to fit its cell.
        MappingCursorPreview(
            clip: artwork.clips[id], appearance: artwork.appearance,
            running: playing && artwork.running, frames: artwork.frames, sizing: .material,
            prepared: artwork.prepared[id]
        )
        .frame(width: 78, height: 78)
        .scaleEffect(edge / 66)
        .frame(width: edge, height: edge)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct MappingPanelSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let selected: Bool
    let hover: Bool
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(scheme == .dark ? Color(white: 0.158) : .white)
                    .overlay(
                        shape.fill(
                            selected
                                ? Color.accentColor.opacity(scheme == .dark ? 0.16 : 0.065)
                                : Color.primary.opacity(hover ? 0.035 : 0))
                    )
                    .shadow(
                        color: .black.opacity(scheme == .dark ? 0.10 : 0.034), radius: hover ? 6 : 2, y: hover ? 3 : 1
                    )
                    .animation(.easeOut(duration: 0.12), value: selected)
            }
            .overlay {
                shape.strokeBorder(Color.primary.opacity(selected ? 0.16 : 0.105), lineWidth: 0.7).allowsHitTesting(
                    false
                ).animation(.easeOut(duration: 0.12), value: selected)
            }
    }
}
extension View {
    func mappingPanel(_ selected: Bool = false, hover: Bool = false, radius: CGFloat = 16) -> some View {
        modifier(MappingPanelSurface(selected: selected, hover: hover, radius: radius))
    }
}

struct MappingNativeIcon: View {
    @Environment(\.mappingArtwork) private var artwork
    let role: MappingNativeRole
    var size: CGFloat = 40
    var playing = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        ZStack {
            shape.fill(Color(white: 0.963))
            shape.strokeBorder(.black.opacity(0.09), lineWidth: 0.7)
            if let clip = artwork.natives[role.id] {
                MappingCursorPreview(
                    clip: clip, appearance: CursorAppearance(), running: playing && artwork.running,
                    frames: artwork.frames, sizing: .nativeMode(id: role.id, clips: artwork.natives)
                )
                .frame(width: size * 0.62 + 12, height: size * 0.62 + 12)
                .accessibilityHidden(true)
            } else if !artwork.natives.isEmpty {
                Image(systemName: "questionmark").foregroundStyle(.gray).help(L("系统图像暂不可用"))
            }
        }.frame(width: size, height: size)
    }
}

// The card and both thumbnail sizes get their backdrop from the same
// scheme. Do not tint, invert or replace any selected theme artwork.
struct MappingMaterialStage: View {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let colors = dark ? [Color(white: 0.212), Color(white: 0.173)] : [Color(white: 0.925), Color(white: 0.857)]
        shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(Color.primary.opacity(dark ? 0.04 : 0.06), lineWidth: 0.7))
    }
}

struct MappingMaterialIcon: View {
    let art: MappingMaterial
    var size: CGFloat = 40
    var playing = false
    var body: some View {
        ZStack {
            MappingMaterialStage(radius: size * 0.25)
            MappingMaterialGlyph(id: art.id, edge: size * 0.68, playing: playing)
                .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
        }.frame(width: size, height: size)
    }
}

/// A passive search control cannot become the window's initial text responder.
/// Create the editable field only when the user activates search.
struct MappingSearchBox: View {
    @Binding var text: String
    let prompt: String
    var active = true
    var close: (() -> Void)?
    @State private var editing = false
    @FocusState private var focused: Bool

    private var label: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            Text(text.isEmpty ? prompt : text)
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 31).contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing: 7) {
            if editing && active {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .accessibilityLabel(prompt)
                    .onAppear { focused = true }
                    .onChange(of: focused) { _, value in if !value { editing = false } }
                    .onExitCommand {
                        if !text.isEmpty {
                            text = ""
                        } else {
                            editing = false
                            close?()
                        }
                    }
            } else {
                Button {
                    editing = true
                } label: {
                    label
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel(prompt)
                .help(prompt + "  ⌘F")
                .disabled(!active)
            }
            if !text.isEmpty {
                Button {
                    text = ""
                    editing = true
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(L("清空搜索"))
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 11).frame(height: 31)
        .background(Color.primary.opacity(0.055), in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                focused && editing ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.07),
                lineWidth: focused && editing ? 1.5 : 0.7
            ).allowsHitTesting(false)
        }
        .onChange(of: active) { _, enabled in
            if !enabled {
                editing = false
                focused = false
            }
        }
        .onTapGesture { if active && !editing { editing = true } }
    }
}

struct MappingSmallControl: View {
    var icon: String
    var title: String
    var size: CGFloat = 26
    var enabled = true
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(hover || !enabled ? Color.primary : Color.secondary)
                .frame(width: size, height: size)
                .background(Color.primary.opacity(hover && enabled ? 0.09 : 0), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).disabled(!enabled)
            .accessibilityLabel(title).help(title).onHover { hover = $0 }
    }
}

struct MappingNoMatches: View {
    let action: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
            Text(L("没有匹配的项目")).foregroundStyle(.secondary)
            Button(L("清空搜索"), action: action).buttonStyle(.link)
        }.frame(maxWidth: .infinity, minHeight: 135)
    }
}

struct MappingIconZoom: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let highlighted: Bool
    func body(content: Content) -> some View {
        content.scaleEffect(highlighted && !reduceMotion ? 1.09 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: highlighted)
    }
}

struct MappingCursorPreview: View {
    let clip: CursorClip?
    let appearance: CursorAppearance
    let running: Bool
    let frames: MappingFrameCache
    var sizing = MappingPreviewSizing.fit
    var prepared: MappingMaterialPresentation?
    @State private var canvas: CGRect?
    @State private var image: CGImage?
    @State private var started = Date()
    @State private var pausedFrame = 0
    @State private var finished = false
    private var adaptive: Bool {
        if case .material = sizing { return true }
        return false
    }
    private var material: MappingMaterialPresentation? {
        guard adaptive, prepared?.clip == clip, prepared?.appearance == appearance else { return nil }
        return prepared
    }
    private struct CanvasRequest: Equatable {
        let clip: CursorClip?
        let appearance: CursorAppearance
        let adaptive: Bool
    }
    private struct Request: Equatable {
        let frame: Data?
        let appearance: CursorAppearance
        let width: Double
        let height: Double
    }
    var body: some View {
        let loops = clip?.loops(in: .normal) ?? true
        TimelineView(
            .animation(
                minimumInterval: max(1.0 / 30, clip?.frameDuration ?? 1),
                paused: !running || finished || (clip?.frames.count ?? 0) < 2)
        ) { context in
            let count = clip?.frames.count ?? 0
            let step = max(0, Int(context.date.timeIntervalSince(started) / (clip?.frameDuration ?? 1)))
            let index = running && count > 1
                ? (loops ? step % count : min(step, count - 1))
                : min(pausedFrame, max(0, count - 1))
            let data = count > 0 ? clip?.frames[index] : nil
            Group {
                if let image {
                    raster(image)
                } else if clip == nil {
                    Text(L("系统图像暂不可用")).font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: running && !loops && count > 1 && step >= count) { _, ended in
                    if ended { finished = true }
                }
                .task(
                    id: Request(frame: data, appearance: appearance, width: clip?.width ?? 0, height: clip?.height ?? 0)
                ) {
                    guard let clip, let data else {
                        image = nil
                        return
                    }
                    let result = await frames.image(data, clip: clip, appearance: appearance)
                    if !Task.isCancelled { image = result }
                }
        }
        .onChange(of: running) { _, playing in
            guard let clip, clip.frames.count > 1 else { return }
            finished = false
            if playing {
                started = Date().addingTimeInterval(-Double(pausedFrame) * clip.frameDuration)
            } else {
                pausedFrame = loops ? max(0, Int(Date().timeIntervalSince(started) / clip.frameDuration)) % clip.frames.count : 0
            }
        }
        .onChange(of: clip) { _, _ in
            canvas = nil
            finished = false
            started = Date()
            pausedFrame = 0
        }
        .onChange(of: appearance) { _, _ in canvas = nil }
        .task(id: CanvasRequest(clip: clip, appearance: appearance, adaptive: adaptive)) {
            guard adaptive, let clip else { return }
            let bounds = await frames.canvas(clip, appearance: appearance)
            if !Task.isCancelled { canvas = bounds }
        }
        .onDisappear { image = nil }
    }
    private func raster(_ image: CGImage) -> some View {
        let prepared = material
        let shown = cropped(image, bounds: prepared?.bounds ?? canvas)
        return GeometryReader { geometry in
            let size =
                prepared?.size
                ?? MappingPreviewSizing.size(
                    mode: sizing,
                    image: CGSize(width: shown.width, height: shown.height), available: geometry.size)
            Image(decorative: shown, scale: 1).resizable().interpolation(
                appearance.effectiveSmoothEdges ? .high : .none
            )
            .frame(width: size.width, height: size.height)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }
    private func cropped(_ image: CGImage, bounds: CGRect?) -> CGImage {
        guard let bounds else { return image }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let crop = CGRect(
            x: bounds.minX * width, y: bounds.minY * height,
            width: bounds.width * width, height: bounds.height * height
        ).integral
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        return image.cropping(to: crop.intersection(extent)) ?? image
    }
}

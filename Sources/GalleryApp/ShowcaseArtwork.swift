import CoreImage
import SwiftUI
import GalleryCore

struct ShowcaseStyle {
    static let selectedCard = CGSize(width: -1, height: -2)
    static let activeCard = CGSize(width: -2, height: -3.5)
    static let selectedShadow = CGSize(width: 8, height: 6)
    static let activeShadow = CGSize(width: 17.5, height: 11.5)
    static let textOffset = CGSize(width: -1.7, height: -2.7)
    static let light = Self(dark: false, feather: 3, selectedDepth: 0.27, activeDepth: 0.51,
                            textFeather: 6.5, brightness: 1, temperature: 1, glow: 1.28)
    static let dark = Self(dark: true, feather: 1.2, selectedDepth: 0.70, activeDepth: 0.65,
                           textFeather: 1, brightness: 0.97, temperature: 6.7, glow: 1.13)
    let dark: Bool
    let feather, selectedDepth, activeDepth, textFeather, brightness, temperature, glow: Double

    var ink: Color {
        let warmth = temperature / 10
        return Color(red: brightness, green: brightness * (0.98 - 0.035 * warmth),
                     blue: brightness * (0.92 - 0.09 * warmth))
    }
}

private struct ShowcaseStamp: View {
    let style: ShowcaseStyle
    var body: some View {
        Group {
            if GalleryLocalization.isEnglish {
                Text("I\nN\n \nU\nS\nE").font(.system(size: 10, weight: .heavy))
                    .multilineTextAlignment(.center).lineSpacing(3)
            } else {
                VStack(spacing: 3) {
                    ForEach(Array("正在使用"), id: \.self) { Text(String($0)) }
                }.font(GalleryStatusTypography.italic)
            }
        }
        .foregroundStyle(style.ink)
        .shadow(color: Color.white.opacity(0.72 * style.glow), radius: 1.2 * style.glow)
        .shadow(color: Color(red: 1, green: 0.97, blue: 0.87).opacity(0.48 * style.glow), radius: 3 * style.glow)
        .frame(width: 22).fixedSize()
    }
}

/// The backing has fixed corners and straight edges. Stretch only the
/// uniform regions. Neither mask depends on window width or the theme.
@MainActor private enum ShowcaseArtwork {
    private static let side: CGFloat = 176
    static let padding: CGFloat = 22
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 3 * 1024 * 1024
        cache.countLimit = 12
        return cache
    }()

    // Offset measured from the top trailing corner of the moving backing.
    static let labelOrigin: CGPoint = {
        let exposed = ShowcaseStyle.activeShadow.width - ShowcaseStyle.activeCard.width
        let shift = max(0, (22 - exposed) / 2) + ShowcaseStyle.textOffset.width
        return CGPoint(x: side - 22 + shift - padding, y: 27 + ShowcaseStyle.textOffset.height - padding)
    }()
    static var trailingOffset: CGSize {
        CGSize(width: labelOrigin.x + 22 + 2 * padding - side, height: labelOrigin.y)
    }

    private static func mask(feather: CGFloat, scale: CGFloat) -> CGImage? {
        let margin = ceil(feather * 3)
        let pixels = Int(ceil((side + 2 * margin) * scale))
        let space = CGColorSpaceCreateDeviceRGB()
        guard let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.scaleBy(x: scale, y: scale)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.addPath(RoundedRectangle(cornerRadius: 20).path(in: CGRect(x: margin, y: margin, width: side, height: side)).cgPath)
        canvas.fillPath()
        guard let input = canvas.makeImage() else { return nil }
        let image = CIImage(cgImage: input)
        let blurred = image.applyingGaussianBlur(sigma: feather * scale)
        return context.createCGImage(blurred, from: image.extent, format: .RGBA8, colorSpace: space)
    }

    static func image(style: ShowcaseStyle, scale: CGFloat, label: Bool) -> CGImage? {
        let key = "\(style.dark)/\(scale)/\(label)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = label ? lettering(style: style, scale: scale) : mask(feather: style.feather, scale: scale) else { return nil }
        cache.setObject(image, forKey: key, cost: image.height * image.bytesPerRow)
        return image
    }

    private static func lettering(style: ShowcaseStyle, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: ShowcaseStamp(style: style).padding(padding))
        renderer.scale = scale
        guard let stamp = renderer.cgImage else { return nil }
        guard let mask = mask(feather: style.textFeather, scale: scale) else { return stamp }
        let margin = ceil(style.textFeather * 3)
        let ink = CIImage(cgImage: stamp)
        // Sample the independent text mask at the final glyph position.
        // Squared coverage softens strokes progressively towards the edge.
        let field = CIImage(cgImage: mask).transformed(by: CGAffineTransform(
            translationX: -(labelOrigin.x + margin) * scale,
            y: (labelOrigin.y + margin) * scale + ink.extent.height - CGFloat(mask.height))).cropped(to: ink.extent)
        let detail = field.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: field])
        let soft = ink.applyingGaussianBlur(sigma: min(1.8, style.textFeather * 0.42) * scale).cropped(to: ink.extent)
        let combined = ink.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: soft, kCIInputMaskImageKey: detail])
        let faded = combined.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: field])
        return context.createCGImage(faded, from: ink.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? stamp
    }
}

struct ShowcaseBacking: View {
    let level: Int
    let showLabel: Bool
    let fade: Animation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    private var style: ShowcaseStyle { scheme == .dark ? .dark : .light }
    private var depth: Double { level == 2 ? style.activeDepth : style.selectedDepth }

    var body: some View {
        silhouette
            .shadow(color: .black.opacity(level == 2 ? 0.14 : level == 1 ? 0.08 : 0),
                    radius: level == 2 ? 8 : 4, x: level == 2 ? 3 : 1, y: level == 2 ? 5 : 2)
            .overlay(alignment: .topTrailing) {
                if level == 2 {
                    lettering.offset(ShowcaseArtwork.trailingOffset)
                        .opacity(showLabel ? 1 : 0).animation(fade, value: showLabel)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private var silhouette: some View {
        let color = Color(white: 1 - depth)
        if level > 0, let mask = ShowcaseArtwork.image(style: style, scale: scale, label: false) {
            let margin = ceil(style.feather * 3)
            let inset = 44 + margin
            Image(decorative: mask, scale: scale).renderingMode(.template)
                .resizable(capInsets: EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset))
                .foregroundStyle(color).padding(-margin)
        } else {
            RoundedRectangle(cornerRadius: 20).fill(color)
        }
    }

    @ViewBuilder private var lettering: some View {
        if let image = ShowcaseArtwork.image(style: style, scale: scale, label: true) {
            Image(decorative: image, scale: scale).fixedSize()
        } else {
            ShowcaseStamp(style: style).padding(ShowcaseArtwork.padding)
        }
    }
}

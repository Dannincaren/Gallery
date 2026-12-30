import SwiftUI

/// Keep the meaning of a confirmation visible even in an inactive window.
struct GalleryActionStyle: ButtonStyle {
    var height: CGFloat = 26
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let blue =
            scheme == .dark
            ? Color(red: 0.08, green: 0.44, blue: 0.89)
            : Color(red: 0.02, green: 0.40, blue: 0.85)
        let red = scheme == .dark ? Color(red: 0.90, green: 0.22, blue: 0.20)
                                   : Color(red: 0.82, green: 0.15, blue: 0.14)
        let color = configuration.role == .destructive ? red : blue
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minWidth: 72, minHeight: height)
            .background(color.opacity(enabled ? 1 : 0.48), in: Capsule())
            .overlay { Capsule().fill(.black.opacity(configuration.isPressed ? 0.12 : 0)) }
            .contentShape(Capsule())
    }
}

import SwiftUI
import GalleryCore

struct WarningTriangle: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.black.opacity(0.82), Color.yellow)
            .accessibilityLabel(L("警告"))
    }
}

struct PromptButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var expand = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body).foregroundStyle(tint == nil ? Color.primary : .white)
            .padding(.horizontal, 12)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: 28)
            .background(tint ?? Color.primary.opacity(0.09), in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
    }
}

/// Present compact decisions as sheets of the window that initiated them.
struct GalleryPrompt: View {
    enum Choice { case cancel, confirm, discard }
    let title: String
    let message: String
    let primary: String
    var cancel: String? = L("取消")
    var discard: String? = nil
    var continueEditing = false
    var destructive = false
    var preview: Data? = nil
    var smooth = true
    var detail: String? = nil
    var confirmID = "confirm-prompt"
    let completion: (Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if destructive { WarningTriangle() }
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            if let detail {
                HStack(spacing: 10) {
                    if let preview, let image = NSImage(data: preview) {
                        Image(nsImage: image).resizable().interpolation(smooth ? .high : .none).scaledToFit()
                            .padding(6).frame(width: 56, height: 56)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityLabel(detail).accessibilityIdentifier("delete-variant-preview")
                    }
                    Text(detail).fontWeight(.medium).lineLimit(3).truncationMode(.middle)
                }
            }
            Text(message).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if let cancel {
                        Button(cancel) { completion(continueEditing ? .discard : .cancel) }
                            .buttonStyle(PromptButtonStyle(expand: true))
                            .keyboardShortcut(continueEditing ? nil : .cancelAction)
                    }
                    if destructive {
                        Button(primary, role: .destructive) { completion(.confirm) }
                            .buttonStyle(PromptButtonStyle(tint: .red, expand: true))
                            .accessibilityIdentifier(confirmID)
                    } else {
                        Button(primary) { completion(.confirm) }
                            .buttonStyle(PromptButtonStyle(tint: .blue, expand: true))
                            .keyboardShortcut(.defaultAction)
                    }
                }
                if let discard {
                    Button(discard) { completion(.discard) }.buttonStyle(PromptButtonStyle(expand: true))
                }
            }.padding(.top, 2)
        }
        .padding(16).frame(width: destructive ? 342 : 276)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
    }
}

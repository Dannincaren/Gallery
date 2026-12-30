import SwiftUI

struct EditorVisibilityReader: NSViewRepresentable {
    @Binding var visible: Bool
    var onClose: (() -> Void)? = nil
    var attached: ((NSWindow) -> Void)? = nil
    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onClose = onClose
        view.attached = attached
        view.changed = { value in DispatchQueue.main.async { visible = value } }
        return view
    }
    func updateNSView(_ nsView: VisibilityView, context: Context) { nsView.onClose = onClose }
}

final class VisibilityView: NSView {
    var onClose: (() -> Void)?
    var attached: ((NSWindow) -> Void)?
    var changed: ((Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []
    override func viewDidMoveToWindow() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers.removeAll()
        guard let window else { changed?(false); return }
        attached?(window)
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] note in
                if note.name == NSWindow.willCloseNotification { self?.onClose?() }
                self?.changed?(note.name != NSWindow.willCloseNotification && (window?.occlusionState.contains(.visible) ?? false))
            })
        }
        changed?(window.occlusionState.contains(.visible))
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
}

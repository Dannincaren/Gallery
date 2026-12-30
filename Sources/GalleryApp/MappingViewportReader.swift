import AppKit
import SwiftUI

struct MappingScrollRequest: Equatable {
    let id = UUID()
    let centerY: Double
}

/// Animate the viewport center in the same transaction as the card offsets.
/// Between requests the actual clip bounds supply the next starting position.
struct MappingViewportReader: View, Animatable {
    @Binding var rect: CGRect
    @Binding var target: MappingScrollRequest?
    var animatableData: Double

    init(rect: Binding<CGRect>, target: Binding<MappingScrollRequest?>) {
        _rect = rect; _target = target
        animatableData = target.wrappedValue?.centerY ?? rect.wrappedValue.midY
    }
    var body: some View {
        MappingViewportBridge(rect: $rect, target: $target, centerY: animatableData)
    }
}

private struct MappingViewportBridge: NSViewRepresentable {
    @Binding var rect: CGRect
    @Binding var target: MappingScrollRequest?
    let centerY: Double

    func makeNSView(context: Context) -> MappingViewportProbe {
        let view = MappingViewportProbe()
        view.changed = { value in DispatchQueue.main.async { rect = value } }
        view.finished = { id in
            DispatchQueue.main.async { if target?.id == id { target = nil } }
        }
        return view
    }
    func updateNSView(_ nsView: MappingViewportProbe, context: Context) {
        if let target { nsView.follow(target, at: centerY) }
    }
}

/// Read the actual clip-view bounds. An offset GeometryReader in a SwiftUI
/// scroll document can report the document's coordinate space instead of its
/// viewport, leaving every card below the first screen marked offscreen.
final class MappingViewportProbe: NSView {
    var changed: ((CGRect) -> Void)?
    var finished: ((UUID) -> Void)?
    private weak var observedScroll: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var lastRect: CGRect?
    private var lastRequest: UUID?
    private var activeRequest: UUID?
    private var pendingFollow: (request: MappingScrollRequest, centerY: Double)?
    func follow(_ request: MappingScrollRequest, at centerY: Double) {
        guard request.id != lastRequest else { return }
        activeRequest = request.id
        pendingFollow = (request, centerY)
        move()
    }
    private func move() {
        guard let (request, centerY) = pendingFollow, let scroll = observedScroll, let document = scroll.documentView,
              document.bounds.height > 0, scroll.documentVisibleRect.height > 0 else { return }
        pendingFollow = nil
        let clip = scroll.contentView
        let height = scroll.documentVisibleRect.height
        let top = min(max(0, centerY - height / 2), max(0, document.bounds.height - height))
        let targetY = document.isFlipped ? document.bounds.minY + top : document.bounds.maxY - top - height
        if abs(targetY - clip.bounds.minY) > 0.01 {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: targetY))
            scroll.reflectScrolledClipView(clip)
        }
        if centerY == request.centerY { finish() }
    }
    private func finish() {
        guard let id = activeRequest else { return }
        // Ignore the remaining animation frames if a live scroll interrupted it.
        lastRequest = id; activeRequest = nil; pendingFollow = nil
        finished?(id)
    }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); connectSoon() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); connectSoon() }
    private func connectSoon() {
        DispatchQueue.main.async { [weak self] in self?.connect() }
    }
    private func connect() {
        guard let scroll = enclosingScrollView else { return }
        if observedScroll !== scroll {
            observers.forEach { NotificationCenter.default.removeObserver($0) }; observers.removeAll()
            observedScroll = scroll
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true; clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: .main) { [weak self] _ in self?.publish() })
            }
            observers.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
                self?.finish()
            })
        }
        publish()
    }
    private func publish() {
        guard let scroll = observedScroll, let document = scroll.documentView else { return }
        let visible = scroll.documentVisibleRect
        let top = document.isFlipped ? visible.minY - document.bounds.minY : document.bounds.maxY - visible.maxY
        let value = CGRect(x: 0, y: max(0, top), width: visible.width, height: visible.height)
        if value != lastRect { lastRect = value; changed?(value) }
        if pendingFollow != nil { move() }
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
}

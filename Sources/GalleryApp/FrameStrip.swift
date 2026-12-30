import SwiftUI
import GalleryCore

/// Keep AppKit in charge of scrolling, including trackpad momentum. Only the
/// thumb observes offsets, so scrolling doesn't invalidate the clip editor.
@MainActor
final class FrameStripPosition: ObservableObject {
    struct Metrics: Equatable {
        var fraction: CGFloat = 1
        var progress: CGFloat = 0
    }
    @Published private(set) var metrics = Metrics()
    private weak var scroll: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    func connect(_ view: NSScrollView) {
        // With "Always" selected in macOS, a hidden legacy scroller
        // can still reserve 17 points and crop the frame borders.
        if view.hasHorizontalScroller { view.hasHorizontalScroller = false }
        if scroll !== view {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            scroll = view
            let clip = view.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            var events = [(NSView.boundsDidChangeNotification, clip as NSView),
                          (NSView.frameDidChangeNotification, clip as NSView)]
            if let document = view.documentView {
                document.postsFrameChangedNotifications = true
                events.append((NSView.frameDidChangeNotification, document))
            }
            for (name, owner) in events {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: owner, queue: .main) { [weak self] _ in
                    DispatchQueue.main.async { self?.refresh() }
                })
            }
        }
        refresh()
    }
    private func refresh() {
        guard let scroll, let doc = scroll.documentView, doc.bounds.width > 0 else { return }
        let clip = scroll.contentView.bounds
        let distance = doc.bounds.width - clip.width
        let value = distance > 0.5
            ? Metrics(fraction: clip.width / doc.bounds.width, progress: min(1, max(0, (clip.minX - doc.bounds.minX) / distance)))
            : Metrics()
        if value != metrics { metrics = value }
    }
    func seek(_ progress: CGFloat) {
        guard let scroll, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        let distance = max(0, doc.bounds.width - clip.bounds.width)
        let x = doc.bounds.minX + min(1, max(0, progress)) * distance
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
        refresh()
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
}

struct FrameStripProbe: NSViewRepresentable {
    let position: FrameStripPosition
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            if let scroll = view?.enclosingScrollView { position.connect(scroll) }
        }
    }
}

struct FrameStripScroller: View {
    @ObservedObject var position: FrameStripPosition
    @State private var grabOffset: CGFloat?
    @State private var hovered = false
    var body: some View {
        GeometryReader { proxy in
            let metrics = position.metrics
            if metrics.fraction < 1 {
                let width = max(0, min(proxy.size.width - 1, max(30, proxy.size.width * metrics.fraction)))
                let travel = max(1, proxy.size.width - width)
                let offset = metrics.progress * travel
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.045)).frame(height: 10)
                    Capsule().fill(.primary.opacity(hovered || grabOffset != nil ? 0.59 : 0.39))
                        .frame(width: width, height: 10).offset(x: offset)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    let hit = event.startLocation.x - offset
                    let grab = grabOffset ?? ((0...width).contains(hit) ? hit : width / 2)
                    grabOffset = grab
                    position.seek((event.location.x - grab) / travel)
                }.onEnded { _ in grabOffset = nil })
                .accessibilityElement()
                .accessibilityLabel(L("滚动帧序列"))
                .accessibilityValue(Text(metrics.progress, format: .percent.precision(.fractionLength(0))))
                .accessibilityAdjustableAction { direction in
                    position.seek(metrics.progress + (direction == .increment ? 0.1 : -0.1))
                }
            }
        }.frame(height: position.metrics.fraction < 1 ? 18 : 0).padding(.horizontal, 3)
    }
}

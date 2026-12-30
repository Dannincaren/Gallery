import AppKit
import GalleryCore
import SwiftUI

struct MappingAssignmentPicker: View {
    @EnvironmentObject var model: ThemeMappingDraft
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let art: MappingMaterial
    let height: CGFloat
    @State private var query = ""
    @State private var hoveredID: String?
    private var hint: String {
        if let id = hoveredID, let source = model.mapping.bindings[id]?.sourceID, source != art.id {
            return L("点按将从「\(model.title(source))」移至「\(art.title)」")
        }
        return L("已配对的光标会从原分组移到这里。")
    }
    private var selectedCount: Int { model.roles(art).count }
    private var header: some View {
        HStack(spacing: 11) {
            MappingMaterialIcon(art: art, size: 42, playing: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(art.title).font(.system(size: 16, weight: .semibold)).lineLimit(1).help(art.title)
                Text(hint).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.83)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                MappingSmallControl(icon: "arrow.uturn.backward", title: L("撤回"), enabled: model.canUndo) {
                    model.undo()
                }
                MappingSmallControl(icon: "arrow.uturn.forward", title: L("重做"), enabled: model.canRedo) {
                    model.redo()
                }
            }
            Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
        }
    }
    private func selectedSection(_ selection: [MappingNativeRole]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Text(L("已选光标")).fontWeight(.semibold)
                Text(query.isEmpty ? "\(selectedCount)" : "\(selection.count) / \(selectedCount)")
                    .monospacedDigit().foregroundStyle(.secondary)
            }.font(.system(size: 12))
            if selection.isEmpty {
                Text(L("从下方选择光标")).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible())], spacing: 6) {
                    ForEach(selection) { role in
                        AssignmentRow(role: role, art: art, selected: true, hoveredID: $hoveredID)
                            .transition(reduceMotion ? .identity : .scale(scale: 0.84).combined(with: .opacity))
                    }
                }
            }
        }
    }
    private func list(_ items: MappingChoices) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !items.selected.isEmpty || query.isEmpty {
                    selectedSection(items.selected)
                    if !items.remaining.isEmpty { Divider() }
                }
                ForEach(items.remaining) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary).padding(.leading, 1).padding(.bottom, 4)
                        ForEach(group.items) { role in
                            AssignmentRow(role: role, art: art, selected: false, hoveredID: $hoveredID)
                        }
                    }
                }
                if items.remaining.isEmpty && items.selected.isEmpty { MappingNoMatches { query = "" } }
            }.padding(.trailing, 10).padding(.vertical, 3)
        }
        // Only a new search should return to the start, never selecting an item.
        .id(query)
    }
    var body: some View {
        let items = model.choices(art, MappingQuery(query))
        VStack(spacing: 13) {
            header
            MappingSearchBox(text: $query, prompt: L("搜索光标名称、用途或拼音"), close: dismiss)
            list(items)
        }
        .padding(18).frame(width: 464, height: height)
        .accessibilityIdentifier("mapping-assignment-picker")
        .onChange(of: query) { _, _ in hoveredID = nil }
        .onExitCommand(perform: dismiss)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.mapping.bindings)
    }
}

private struct AssignmentRow: View {
    @EnvironmentObject var model: ThemeMappingDraft
    let role: MappingNativeRole
    let art: MappingMaterial
    let selected: Bool
    @Binding var hoveredID: String?
    @State private var hover = false
    private var current: String? { model.mapping.bindings[role.id]?.sourceID }
    private var rowColor: Color {
        if selected { return Color.accentColor.opacity(hover ? 0.205 : 0.125) }
        return Color.primary.opacity(hover ? 0.06 : 0.001)
    }
    private var name: some View {
        let pointSize: CGFloat = selected ? 12.5 : 13
        return Text(role.title).font(.system(size: pointSize, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.77).allowsTightening(true)
    }
    private var status: String {
        if let source = current { return L("已配对 · \(model.title(source))") }
        return L("系统默认")
    }
    private var tip: String {
        let reference = role.systemName
        if selected { return reference + " · " + L("取消选择后沿用系统光标") }
        if let source = current { return reference + " · " + L("从「\(model.title(source))」移至「\(art.title)」") }
        return reference + " · " + L("改用「\(art.title)」")
    }
    private var row: some View {
        let color: Color = selected ? Color.accentColor : Color.secondary.opacity(hover ? 0.95 : 0.48)
        return HStack(spacing: selected ? 7 : 10) {
            MappingNativeIcon(role: role, size: selected ? 25 : 28, playing: hover)
                .modifier(MappingIconZoom(highlighted: hover))
            name
            Spacer(minLength: 1)
            if !selected {
                Text(status).lineLimit(1).font(.system(size: 11.5))
                    .foregroundStyle(current != nil ? Color.blue : Color.secondary)
                    .truncationMode(.tail).layoutPriority(1)
                    .frame(maxWidth: 186, alignment: .trailing)
            }
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16)).foregroundStyle(color)
        }.padding(.horizontal, 8).frame(height: selected ? 38 : 39)
            .background(rowColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
    }
    var body: some View {
        return Button {
            hoveredID = nil
            model.toggle(role, in: art)
        } label: {
            row
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { active in
            hover = active
            if active { hoveredID = role.id } else if hoveredID == role.id { hoveredID = nil }
        }
        .onDisappear {
            hover = false
            if hoveredID == role.id { hoveredID = nil }
        }
        .help(tip)
        .accessibilityLabel(selected ? L("取消选择\(role.title)") : L("选择\(role.title)"))
        .accessibilityValue(status)
        .accessibilityIdentifier("toggle-" + role.short)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MappingCardAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

// Keep the source card visible whenever possible. Resolve in window space, so
// narrowing, scrolling or moving the window cannot put controls off screen.
struct MappingDetailSurface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let art: MappingMaterial
    let anchor: Anchor<CGRect>?
    let shown: Bool
    let close: () -> Void
    private func center(in geo: GeometryProxy, height: CGFloat) -> CGPoint {
        let mid = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
        guard let anchor else { return mid }
        let card = geo[anchor]
        let half: CGFloat = 232
        let margin: CGFloat = 17
        let x: CGFloat = card.midX > mid.x ? card.minX - 15 - half : card.maxX + 15 + half
        return CGPoint(
            x: min(max(margin + half, x), geo.size.width - margin - half),
            y: min(max(margin + height / 2, card.midY), geo.size.height - margin - height / 2))
    }
    var body: some View {
        GeometryReader { geo in
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            let height = min(576, geo.size.height - 36)
            let panelCenter = center(in: geo, height: height)
            let cardCenter = anchor.map { geo[$0].midX } ?? panelCenter.x
            let towardRight = cardCenter > panelCenter.x
            let still = shown || reduceMotion
            ZStack(alignment: .topLeading) {
                Color.black.opacity(shown ? (scheme == .dark ? 0.13 : 0.045) : 0)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                MappingAssignmentPicker(dismiss: close, art: art, height: height).id(art.id)
                    .background {
                        shape.fill(.regularMaterial)
                            .overlay(
                                shape.fill(scheme == .dark ? Color(white: 0.185).opacity(0.91) : .white.opacity(0.9))
                            )
                            .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.12), radius: 23, y: 9)
                            .shadow(color: .black.opacity(0.10), radius: 3, y: 2)
                    }
                    .overlay {
                        shape.strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.75).allowsHitTesting(false)
                    }
                    .contentShape(shape)
                    .scaleEffect(still ? 1 : 0.967, anchor: towardRight ? .trailing : .leading)
                    .offset(x: still ? 0 : (towardRight ? 7 : -7))
                    .opacity(shown ? 1 : 0)
                    .position(panelCenter)
            }
        }
    }
}

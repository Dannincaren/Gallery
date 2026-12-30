import GalleryCore
import SwiftUI

// The only interactive destination on a material is its assignment popover.
// Freeze the filter results while editing so a card cannot remove its own anchor.
struct MappingMaterialGrid: View {
    @EnvironmentObject var model: ThemeMappingDraft
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var query: String
    @Binding var detail: MappingMaterial?
    @State private var pinned = [MappingMaterial]()
    @State private var visible = Set<String>()
    var body: some View {
        GeometryReader { frame in
            let gap: CGFloat = 16
            let columns = max(3, min(6, Int((frame.size.width + gap - 6) / 224)))
            let width = (frame.size.width - 6 - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let height = max(197, min(246, width * 0.99))
            let items = detail == nil ? model.visible(MappingQuery(query)) : pinned
            ScrollViewReader { reader in
                ScrollView {
                    if items.isEmpty {
                        MappingNoMatches { query = "" }.padding(.top, 85)
                    } else {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap
                        ) {
                            ForEach(items) { art in
                                MaterialCard(art: art, height: height, opened: detail?.id == art.id) {
                                    pinned = items
                                    detail = art
                                }
                                .anchorPreference(key: MappingCardAnchor.self, value: .bounds) {
                                    detail?.id == art.id ? $0 : nil
                                }
                                .id(art.id)
                                .onAppear { visible.insert(art.id) }
                                .onDisappear { visible.remove(art.id) }
                            }
                        }.padding(.horizontal, 3).padding(.top, 3).padding(.bottom, 14)
                    }
                }
                .task(id: model.focusRequest) {
                    guard let request = model.focusRequest,
                        let art = model.arts.first(where: { $0.id == request.sourceID })
                    else { return }
                    query = ""
                    pinned = model.arts
                    detail = art
                    await Task.yield()
                    if !Task.isCancelled { reader.scrollTo(art.id, anchor: .center) }
                }
                .onChange(of: query) { _, _ in
                    if detail == nil, let first = model.visible(MappingQuery(query)).first {
                        reader.scrollTo(first.id, anchor: .top)
                    }
                }
                .onChange(of: model.notice?.id) { _, _ in
                    guard detail == nil, let event = model.notice, event.fromHistory,
                        let id = event.focus, items.contains(where: { $0.id == id }),
                        ![event.old, event.new].compactMap({ $0 }).contains(where: visible.contains)
                    else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.21)) {
                        reader.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }
}

private struct MaterialCard: View {
    @EnvironmentObject var model: ThemeMappingDraft
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let art: MappingMaterial
    let height: CGFloat
    let opened: Bool
    let open: () -> Void
    @State private var hover = false
    @State private var pulse = false
    private var roles: [MappingNativeRole] { model.roles(art) }
    private var hint: String { L("为「\(art.title)」分配原生光标") }
    private var historyEvent: MappingNotice? {
        guard let event = model.notice, event.fromHistory, event.old == art.id || event.new == art.id else {
            return nil
        }
        return event
    }
    private var preview: some View {
        ZStack {
            MappingMaterialStage(radius: 13)
            MappingMaterialGlyph(id: art.id, edge: min(66, height * 0.29), playing: hover && !opened)
                .shadow(color: .black.opacity(0.14), radius: 3, y: 3)
                .scaleEffect(hover && !reduceMotion ? 1.058 : 1)
                .animation(.easeOut(duration: 0.16), value: hover)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var artwork: some View {
        Button(action: open) {
            VStack(spacing: 11) {
                preview
                HStack(spacing: 4) {
                    Text(art.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 1)
                    Text(roles.isEmpty ? L("未使用") : L("\(roles.count) 个光标"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                }.padding(.horizontal, 2)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(hint)
            .accessibilityValue(L("\(roles.count) 个光标")).accessibilityIdentifier("group-" + art.id)
    }
    var body: some View {
        VStack(spacing: 11) {
            artwork
            GeometryReader { geo in
                RoleStrip(art: art, roles: roles, width: geo.size.width, history: historyEvent, open: open)
            }.frame(height: 32).padding(.horizontal, 2)
        }
        .padding(14).frame(maxWidth: .infinity).frame(height: height)
        .mappingPanel(opened, hover: hover, radius: 19)
        .background(Color.primary.opacity(0.001), in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(pulse ? 0.80 : 0), lineWidth: 1.6)
                .allowsHitTesting(false)
        }
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .onDisappear { hover = false }
        .task(id: historyEvent?.id) {
            guard historyEvent != nil else {
                pulse = false
                return
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.10)) { pulse = true }
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.40)) { pulse = false }
        }
    }
}

private struct RoleStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let art: MappingMaterial
    let roles: [MappingNativeRole]
    let width: CGFloat
    let history: MappingNotice?
    let open: () -> Void
    private var motion: AnyTransition {
        .asymmetric(
            insertion: .offset(y: -14).combined(with: .scale(scale: 0.52)).combined(with: .opacity),
            removal: .offset(y: -15).combined(with: .scale(scale: 0.57)).combined(with: .opacity))
    }
    var body: some View {
        let gap: CGFloat = 6
        let capacity = max(2, min(6, Int(width / 38) - 1))
        let limit = roles.count <= capacity ? capacity : capacity - 1
        let count = roles.count
        HStack(spacing: gap) {
            ForEach(roles.prefix(limit)) { role in
                RoleChip(role: role, art: art, open: open)
                    .transition(reduceMotion ? .identity : motion)
            }
            if count > limit {
                Button(action: open) {
                    Text("+\(count-limit)").font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 32, height: 32).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        .contentTransition(.numericText())
                }.buttonStyle(.plain).help(L("查看全部 \(count) 个光标"))
                    .accessibilityLabel(L("查看全部 \(count) 个光标"))
            }
            Spacer(minLength: 0)
            Button(action: open) {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(
                            .secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(L("管理原生光标")).accessibilityLabel(L("管理「\(art.title)」的光标"))
        }
        .animation(
            reduceMotion ? nil : .spring(duration: history == nil ? 0.24 : 0.39, bounce: 0.15), value: roles.map(\.id)
        )
        .overlay(alignment: .topTrailing) {
            // A restored role past the visible strip would otherwise only change
            // the "+N" counter. Briefly reveal that exact icon above the counter.
            if let change = history, let role = change.role,
                count > capacity || (change.old == art.id && count == capacity)
            {
                OverflowMotion(role: role, entering: change.new == art.id)
                    .id(change.id).offset(x: -4, y: -73).allowsHitTesting(false)
            }
        }
    }
}

private struct RoleChip: View {
    let role: MappingNativeRole
    let art: MappingMaterial
    let open: () -> Void
    @State private var hover = false
    var body: some View {
        let label: String = L("从「\(role.title)」打开「\(art.title)」详情")
        let tip: String = role.title + " · " + L("查看分组")
        let identifier: String = "chip-" + role.short
        return Button(action: open) {
            MappingNativeIcon(role: role, size: 32)
                .modifier(MappingIconZoom(highlighted: hover))
        }.buttonStyle(ChipStyle()).focusEffectDisabled().help(tip)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
            .onHover { hover = $0 }
    }
}
private struct ChipStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 1.035 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

private struct OverflowMotion: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let role: MappingNativeRole
    let entering: Bool
    @State private var phase = 0
    var body: some View {
        MappingNativeIcon(role: role, size: 31)
            .overlay(alignment: .topTrailing) {
                Image(systemName: entering ? "plus.circle.fill" : "minus.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor).offset(x: 5, y: -5)
            }
            .opacity(phase == 1 ? 1 : 0)
            .offset(y: reduceMotion || phase == 1 ? 0 : CGFloat(entering ? 1 : -1) * CGFloat(phase == 0 ? -10 : 14))
            .task {
                withAnimation(.easeOut(duration: 0.16)) { phase = 1 }
                try? await Task.sleep(for: .milliseconds(620))
                withAnimation(.easeIn(duration: 0.19)) { phase = 2 }
            }
    }
}

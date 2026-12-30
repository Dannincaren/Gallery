import SwiftUI
import GalleryCore

/// The gallery only displays cached stills. No frame clocks or animation
/// resources are created for cards, including while hovering.
struct ThemeGallery<Actions: View>: View {
    @ObservedObject var store: GalleryStore
    @ObservedObject var runtime: CursorRuntime
    @Binding var selection: String?
    let open: (String) -> Void
    let importTheme: () -> Void
    @ViewBuilder var actions: (LibraryTheme) -> Actions
    @State private var query = ""
    @State private var reordering = false
    @State private var draggingID: String?
    @State private var dragOrder: [String]?
    @State private var dragEndTimer: Timer?
    @State private var dragSessionID: UUID?
    @State private var lastMovePoint: CGPoint?
    @State private var lastMoveTime = -Double.infinity
    private let columns = [GridItem(.adaptive(minimum: 208, maximum: 280), spacing: 22)]
    private var themes: [LibraryTheme] {
        let rows: [LibraryTheme]
        if let dragOrder {
            let entries = Dictionary(uniqueKeysWithValues: store.library.map { ($0.id, $0) })
            rows = dragOrder.compactMap { entries[$0] }
        } else { rows = store.library }
        return query.isEmpty ? rows : rows.filter { $0.localizedName.localizedStandardContains(query) }
    }
    var body: some View {
        GeometryReader { viewport in
            gallery(minHeight: viewport.size.height)
        }
    }
    private func gallery(minHeight: CGFloat) -> some View {
        let visibleThemes = themes
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .center) {
                    Text("Gallery").font(GalleryWordmark.font).frame(height: 88, alignment: .leading)
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(L("搜索主题"), text: $query).textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 13).padding(.vertical, 10)
                        .background(.quaternary.opacity(0.3), in: Capsule()).frame(width: 230)
                }
                HStack {
                    Text(L("主题目录")).font(.title3.weight(.semibold))
                    Text("\(store.library.count)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary.opacity(0.45), in: Capsule())
                    Button {
                        reordering.toggle()
                        clearDrag()
                    } label: {
                        Label(reordering ? L("完成排序") : L("调整顺序"), systemImage: reordering ? "checkmark" : "arrow.up.arrow.down")
                    }.buttonStyle(.borderless).font(.callout)
                        .disabled(store.importing || !query.isEmpty || store.library.count < 2)
                        .help(query.isEmpty ? L("直接拖动卡片调整顺序") : L("清空搜索后调整主题顺序"))
                        .accessibilityIdentifier("reorder-themes")
                    Spacer()
                }
                if reordering {
                    Text(L("直接拖动卡片调整顺序，松手后自动保存。"))
                        .font(.callout).foregroundStyle(.secondary).padding(.top, -15)
                }
                if visibleThemes.isEmpty {
                    ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(visibleThemes) { theme in
                            showcase(theme)
                        }
                        if query.isEmpty { importCard }
                    }
                }
            }.padding(.horizontal, 38).padding(.top, 28).padding(.bottom, 36)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .background {
                    Button {
                        guard selection != nil, draggingID == nil else { return }
                        selection = nil
                        store.cancelThemePreparation()
                    } label: {
                        Color.clear.contentShape(Rectangle())
                    }.buttonStyle(.plain).focusable(false).accessibilityHidden(true)
                }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: query) { _, _ in reordering = false; clearDrag(); store.cancelThemePreparation() }
        .onChange(of: store.importing) { _, importing in if importing { reordering = false; clearDrag() } }
        .onExitCommand { clearDrag() }
        .onDisappear { clearDrag(); store.cancelThemePreparation() }
    }
    private func clearDrag() {
        dragEndTimer?.invalidate(); dragEndTimer = nil; dragSessionID = nil
        lastMovePoint = nil; lastMoveTime = -.infinity
        withAnimation(.easeOut(duration: 0.16)) { draggingID = nil; dragOrder = nil }
    }
    private func beginDrag(_ sourceID: String) {
        guard store.library.contains(where: { $0.id == sourceID }) else { return }
        dragEndTimer?.invalidate()
        draggingID = sourceID; dragOrder = store.library.map(\.id)
        lastMovePoint = nil; lastMoveTime = -.infinity
        let token = UUID(); dragSessionID = token
        // A single cheap watcher exists only for this UI gesture. It cleans up
        // a cancelled/outside drop, which SwiftUI's onDrag doesn't report.
        let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    timer.invalidate()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        if dragSessionID == token { clearDrag() }
                    }
                }
            }
        }
        timer.tolerance = 0.01; dragEndTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func showcase(_ theme: LibraryTheme) -> some View {
        return ThemeShowcaseCard(theme: theme, active: store.isActiveTheme(theme.id), selected: selection == theme.id, reordering: reordering,
            placeholder: draggingID == theme.id,
            open: {
                guard !reordering, !store.importing else { return }
                if store.isActiveTheme(theme.id) || selection == theme.id { open(theme.id) }
                else { selection = theme.id; store.prepareTheme(theme.id) }
            }) {
                actions(theme)
            }.modifier(ThemeOrderSource(enabled: reordering && !store.importing && query.isEmpty, theme: theme, began: beginDrag))
                .onDrop(of: [.galleryThemeOrder], delegate: ThemeOrderDropDelegate(targetID: theme.id,
                    enabled: reordering && !store.importing && query.isEmpty, store: store, draggingID: $draggingID, order: $dragOrder,
                    lastMovePoint: $lastMovePoint, lastMoveTime: $lastMoveTime, finished: clearDrag))
                .onAppear { store.ensureThumbnails(theme.id) }
    }
    private var importCard: some View {
        Button(action: importTheme) {
            VStack(spacing: 13) {
                Image(systemName: "plus").font(.system(size: 24, weight: .light))
                    .frame(width: 52, height: 52).background(.quaternary.opacity(0.25), in: Circle())
                Text(L("导入主题")).font(.headline)
                Text(L("EXE · 文件夹 · ZIP · Gallery")).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain).aspectRatio(1, contentMode: .fit)
            .background(RoundedRectangle(cornerRadius: 20).strokeBorder(.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
            .padding(EdgeInsets(top: 6, leading: 4, bottom: 26, trailing: 28)).aspectRatio(1, contentMode: .fit)
            .accessibilityIdentifier("import-theme-card").disabled(store.importing)
    }
}

struct ThemeShowcaseCard<Actions: View>: View {
    let theme: LibraryTheme
    let active: Bool
    var selected = false
    var reordering = false
    var placeholder = false
    let open: () -> Void
    @ViewBuilder var actions: () -> Actions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var showActiveLabel = false
    @State private var presentedElevation: Int?
    @State private var presentationGeneration = UUID()
    private var elevationDuration: Double { reduceMotion ? 0.12 : 0.2 }
    private var labelFadeOutDuration: Double { reduceMotion ? 0.08 : 0.16 }
    private var elevation: Int { active ? 2 : selected ? 1 : 0 }
    private var visibleElevation: Int { presentedElevation ?? elevation }
    private var lift: CGSize {
        visibleElevation == 2 ? ShowcaseStyle.activeCard : visibleElevation == 1 ? ShowcaseStyle.selectedCard : .zero
    }
    private var depth: CGSize {
        visibleElevation == 2 ? ShowcaseStyle.activeShadow : visibleElevation == 1 ? ShowcaseStyle.selectedShadow : .zero
    }
    var body: some View {
        Button(action: open) {
            ZStack {
                ShowcaseBacking(level: visibleElevation, showLabel: active && showActiveLabel,
                    fade: active ? .easeOut(duration: 0.14) : .easeInOut(duration: labelFadeOutDuration))
                    .offset(depth)
                face.offset(lift)
            }
            // Padding reserves space for elevation. Leave the gaps between
            // cards available to the gallery's background deselection control.
            .contentShape(RoundedRectangle(cornerRadius: 20))
            .padding(EdgeInsets(top: 6, leading: 4, bottom: 26, trailing: 28))
            .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(ShowcaseCardButtonStyle())
        .accessibilityLabel("\(reordering ? L("移动主题") : (active || selected ? L("打开主题") : L("选择主题")))：\(theme.localizedName)")
        .accessibilityValue(active ? L("正在使用") : selected ? L("已选中") : L("未选中"))
        .accessibilityIdentifier("theme-card-\(theme.id)")
        .overlay(alignment: .bottomTrailing) {
            Menu { actions() } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .frame(width: 29, height: 29).background(.regularMaterial, in: Circle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.trailing, 43).padding(.bottom, 44).offset(lift)
            .help(L("\(theme.localizedName)的主题操作")).accessibilityLabel(L("\(theme.localizedName)的主题操作"))
            .accessibilityIdentifier("theme-menu-\(theme.id)")
        }
        .opacity(placeholder ? 0.28 : 1)
        .onHover { hovering = $0 }
        .contextMenu { actions() }
        .onAppear { presentedElevation = elevation; showActiveLabel = active }
        .onDisappear { presentationGeneration = UUID() }
        .onChange(of: elevation) { previous, next in
            // Let the label fade finish before retracting its backing.
            // Hover styling has its own local animation, so entering the card
            // while clicking cannot shorten this transition.
            let delay = previous == 2 && next != 2 ? labelFadeOutDuration + 0.02 : 0
            let generation = UUID(); presentationGeneration = generation
            showActiveLabel = false
            withAnimation(.easeInOut(duration: elevationDuration).delay(delay), completionCriteria: .logicallyComplete) {
                presentedElevation = next
            } completion: {
                guard presentationGeneration == generation, next == 2 else { return }
                showActiveLabel = true
            }
        }
    }
    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 13)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.025))
                if let cover = theme.displayCover, let image = EditorImageCache.image(cover) {
                    Image(nsImage: image).resizable().interpolation(theme.appearance?.effectiveSmoothEdges == false ? .none : .high).scaledToFit()
                        .frame(width: 80, height: 80).shadow(color: .black.opacity(0.09), radius: 4, y: 4)
                } else {
                    Image(systemName: "cursorarrow").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(.tertiary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 5) {
                Text(theme.localizedName).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(L("\(theme.roles.count) 个角色")).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.top, 14).padding(.trailing, 34)
        }
        .padding(17).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(hovering ? 0.16 : 0.07), lineWidth: 1)
                .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.08 : 0.025), radius: 3, y: 1)
    }
}

// Keep the opaque card face during a short navigation load. The loading
// overlay already communicates that controls are temporarily unavailable.
private struct ShowcaseCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct ThemeRenameSheet: View {
    let theme: LibraryTheme
    let save: (String) -> Void
    @State private var name: String
    @Environment(\.dismiss) private var dismiss
    init(theme: LibraryTheme, save: @escaping (String) -> Void) {
        self.theme = theme; self.save = save; _name = State(initialValue: theme.name)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(L("重命名主题")).font(.title2.bold())
            TextField(L("主题名称"), text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(PromptButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("保存名称")) { save(name); dismiss() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(PromptButtonStyle(tint: .blue)).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(26).frame(width: 380)
    }
}

struct ThemeDeleteSheet: View {
    let theme: LibraryTheme
    let message: String
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        GalleryPrompt(title: L("删除这个主题？"), message: message, primary: L("移入废纸篓"),
                      destructive: true, preview: theme.displayCover, smooth: false, detail: theme.localizedName) { choice in
            if choice == .confirm { confirm() } else { dismiss() }
        }
    }
}

import GalleryCore
import SwiftUI

@MainActor
final class ThemeMappingWindowPresenter: NSObject, NSWindowDelegate {
    private var controller: NSWindowController?
    private var themeID: String?
    private var draft: ThemeMappingDraft?
    private weak var store: GalleryStore?
    private let sessionID = UUID()
    func show(for store: GalleryStore, sourceID: String? = nil) {
        guard store.canEditMapping else { return }
        if store.hasFrameChanges {
            store.confirmFrameChanges { [weak self, weak store] in
                if let store { self?.show(for: store, sourceID: sourceID) }
            }
            return
        }
        if themeID == store.selectedThemeID, let window = controller?.window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            if let sourceID {
                if let source = store.theme.mapping?.sources.first(where: { $0.id == sourceID }) {
                    draft?.includeImportedSource(source)
                }
                draft?.focus(sourceID)
            }
            return
        }
        if let window = controller?.window {
            guard windowShouldClose(window) else { return }
            window.close()
        }
        let draft = ThemeMappingDraft(theme: store.theme)
        guard store.beginMappingEditor(sessionID) else { return }
        self.store = store
        if let sourceID { draft.focus(sourceID) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.title = L("自定义映射") + " · " + store.theme.localizedName
        window.minSize = NSSize(width: 768, height: 600)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.identifier = NSUserInterfaceItemIdentifier("theme-mapping-window")
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingView(
            rootView: ThemeMappingEditor(
                store: store, draft: draft,
                themeID: store.selectedThemeID, appearance: store.theme.appearance,
                finished: { [weak window] in window?.close() }))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        let available = window.screen?.visibleFrame.size ?? NSSize(width: 1000, height: 760)
        window.setContentSize(NSSize(width: min(1000, available.width), height: min(760, available.height)))
        self.draft = draft
        themeID = store.selectedThemeID
        controller = NSWindowController(window: window)
        window.center()
        controller?.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let draft, draft.hasChanges else { return true }
        if sender.attachedSheet == nil { draft.showingDiscardDecision = true }
        return false
    }
    func windowWillClose(_ notification: Notification) {
        store?.endMappingEditor(sessionID)
        store = nil
        controller = nil
        draft = nil
        themeID = nil
    }
}

struct ThemeMappingEditor: View {
    @ObservedObject var store: GalleryStore
    @ObservedObject var draft: ThemeMappingDraft
    let themeID: String
    let appearance: CursorAppearance
    let finished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var controlState
    @AppStorage("hasSeenMappingGuide") private var hasSeenGuide = false
    @State private var showGuide = false
    @State private var query = ""
    @State private var detail: MappingMaterial?
    @State private var panelShown = false
    @State private var panelClosing = false
    @State private var nativeClips: [String: CursorClip] = [:]
    @State private var active = NSApp.isActive
    @State private var visible = false
    @State private var prompt: MappingSavePrompt?
    private enum SaveContinuation {
        case reviewUnused
        case commit(deleteUnused: Bool)
    }
    @State private var continuation: SaveContinuation?
    @State private var confirmDeletion = false
    @State private var discardOnDismiss = false
    @State private var error: String?
    @State private var frames = MappingFrameCache()
    @State private var materialPresentations: [String: MappingMaterialPresentation] = [:]
    @State private var showRestore = false
    private var editable: Bool { store.selectedThemeID == themeID && store.canEditMapping }
    private var mapping: ThemeMapping {
        store.selectedThemeID == themeID ? draft.resolved(for: store.theme) : draft.mapping
    }
    private var materialAppearance: CursorAppearance {
        store.selectedThemeID == themeID ? store.theme.appearance : appearance
    }
    private var total: Int { ThemeMapping.nativeRoles.count }
    private var count: Int { draft.mapping.bindings.count }
    private var saveHelp: String {
        guard draft.hasChanges else { return L("尚未更改配对") }
        return count == 0 ? L("请至少绑定一个系统角色。") : L("保存") + "  ⌘S"
    }

    private struct MaterialRequest: Equatable {
        let assets: [MappingMaterialAsset]
        let appearance: CursorAppearance
    }

    private var materialRequest: MaterialRequest {
        let assets = mapping.sources.compactMap { source in
            source.previewClip.map { MappingMaterialAsset(id: source.id, clip: $0) }
        }
        return MaterialRequest(assets: assets, appearance: materialAppearance)
    }

    var body: some View {
        let request = materialRequest
        let artwork = MappingArtworkContext(
            frames: frames, natives: nativeClips,
            clips: Dictionary(uniqueKeysWithValues: request.assets.map { ($0.id, $0.clip) }),
            prepared: materialPresentations, appearance: request.appearance,
            running: active && visible && controlState != .inactive && !reduceMotion && !showGuide && !showRestore
                && prompt == nil)
        VStack(spacing: 0) {
            actions
            workspace
        }
        .environmentObject(draft)
        .environment(\.mappingArtwork, artwork)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .background(EditorVisibilityReader(visible: $visible).frame(width: 0, height: 0))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            active = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            active = false
        }
        .onChange(of: visible) { _, shown in
            if shown && !hasSeenGuide && draft.focusRequest == nil { showGuide = true }
        }
        .sheet(isPresented: $draft.showingDiscardDecision, onDismiss: {
            if discardOnDismiss { discardOnDismiss = false; finished() }
        }) {
            GalleryPrompt(title: L("放弃未保存的映射？"), message: L("尚未保存，主题中的原有角色不会改变。"),
                          primary: L("继续编辑"), cancel: L("放弃更改"), continueEditing: true) { choice in
                discardOnDismiss = choice == .discard
                draft.showingDiscardDecision = false
            }
        }
        .sheet(isPresented: $showRestore) {
            GalleryPrompt(title: L("恢复默认设置？"),
                          message: L("恢复保留素材在导入时的配对。已删除的素材无法找回，主题角色的设置保持不变。此操作可以撤回。"),
                          primary: L("恢复")) { choice in
                showRestore = false
                if choice == .confirm { query = ""; draft.restoreImportDefaults() }
            }
        }
        .task { nativeClips = await NativeMappingArtwork.load() }
        .task(id: request) {
            let prepared = await frames.materials(
                request.assets, appearance: request.appearance,
                available: CGSize(width: 78, height: 78))
            if !Task.isCancelled { materialPresentations = prepared }
        }
        .onDisappear {
            visible = false
            Task { await frames.clear() }
        }
        .sheet(isPresented: $showGuide, onDismiss: { hasSeenGuide = true }) { MappingGuideSheet() }
        .sheet(item: $prompt, onDismiss: advanceSave) { step in saveSheet(step) }
        .accessibilityIdentifier("theme-mapping-editor")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 98)
            HStack(spacing: 0) {
                MappingSmallControl(
                    icon: "arrow.uturn.backward", title: L("撤回") + "  ⌘Z", size: 32,
                    enabled: draft.canUndo, action: draft.undo
                ).keyboardShortcut("z", modifiers: .command)
                MappingSmallControl(
                    icon: "arrow.uturn.forward", title: L("重做") + "  ⇧⌘Z", size: 32,
                    enabled: draft.canRedo, action: draft.redo
                ).keyboardShortcut("z", modifiers: [.command, .shift])
            }
            .padding(.horizontal, 6).modifier(MappingActionSurface())
            Button {
                dismissDetail { showRestore = true }
            } label: {
                Text(L("恢复默认设置")).fontWeight(.medium).padding(.horizontal, 14).frame(height: 32).contentShape(Capsule())
            }
            .buttonStyle(.plain).modifier(MappingActionSurface())
            .disabled(!draft.canRestore)
            .help(L("恢复保留素材在导入时的配对，可以撤回"))
            Button(action: beginSave) {
                Text(L("保存"))
            }
            .buttonStyle(GalleryActionStyle(height: 34))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!draft.canSave)
            .help(saveHelp)
            .accessibilityIdentifier("finish-theme-mapping")
        }
        .padding(.trailing, 22).frame(height: 54)
        // A closing picker must not briefly dim and re-enable the toolbar.
        .allowsHitTesting(!panelClosing)
        .disabled(!editable || prompt != nil || showGuide || showRestore)
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            header
            MappingMaterialGrid(query: $query, detail: $detail)
                .padding(.horizontal, 26).padding(.bottom, 7)
            Divider()
            footer
        }
        .allowsHitTesting(detail == nil)
        .accessibilityHidden(detail != nil)
        .overlayPreferenceValue(MappingCardAnchor.self) { anchor in
            if let art = detail {
                MappingDetailSurface(art: art, anchor: anchor, shown: panelShown) { dismissDetail() }
                    .allowsHitTesting(!panelClosing)
                    .task(id: art.id) {
                        await Task.yield()
                        guard !Task.isCancelled, !panelClosing, detail?.id == art.id else { return }
                        withAnimation(.easeOut(duration: reduceMotion ? 0.09 : 0.16)) { panelShown = true }
                    }
            }
        }
        .disabled(!editable)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(L("自定义映射")).font(.system(size: 23, weight: .bold))
                    Button {
                        showGuide = true
                    } label: {
                        Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(.secondary)
                    }.buttonStyle(.plain).help(L("查看映射说明")).accessibilityLabel(L("查看映射说明"))
                        .accessibilityIdentifier("mapping-guide-button")
                    Text(store.theme.localizedName).font(.system(size: 13, weight: .medium))
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else if !editable {
                    Text(store.selectedThemeID != themeID ? L("浏览的主题已改变，请重新打开映射窗口。") : L("请先停用主题，再编辑映射。"))
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(L("点按素材或下方的小图标，查看和调整已选光标。"))
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            MappingSearchBox(text: $query, prompt: L("搜索素材或已配对的光标"), active: detail == nil)
                .frame(width: 234).accessibilityIdentifier("mapping-material-search")
        }.padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 18)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "link").font(.system(size: 12, weight: .medium))
                Text(L("已配对 \(count) / \(total)")).monospacedDigit()
            }
            Divider().frame(height: 11)
            Text(L("\(total-count) 个沿用系统光标"))
            Spacer(minLength: 2)
            if let event = draft.notice {
                HStack(spacing: 7) {
                    if let role = event.role { MappingNativeIcon(role: role, size: 22) }
                    Text(event.text).lineLimit(1).minimumScaleFactor(0.8)
                }.foregroundStyle(.primary).id(event.id).transition(.opacity)
            } else if draft.hasChanges {
                Label(L("尚未保存"), systemImage: "pencil")
            }
        }
        .animation(.easeInOut(duration: 0.14), value: draft.notice?.id)
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 29).frame(height: 44).background(.bar)
    }

    private func dismissDetail(then next: @escaping () -> Void = {}) {
        guard detail != nil else {
            next()
            return
        }
        guard !panelClosing else { return }
        panelClosing = true
        withAnimation(.easeIn(duration: reduceMotion ? 0.08 : 0.115), completionCriteria: .removed) {
            panelShown = false
        } completion: {
            detail = nil
            panelClosing = false
            next()
        }
    }

    private func beginSave() {
        guard editable, draft.canSave else { return }
        dismissDetail {
            guard editable, draft.canSave else { return }
            error = nil
            if let first = MappingSavePrompt.first(for: mapping) { prompt = first } else { save(deleteUnused: false) }
        }
    }
    @ViewBuilder private func saveSheet(_ step: MappingSavePrompt) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if step == .native {
                Text(L("未配对角色使用系统光标？")).font(.headline)
                Text(L("以下 \(total - mapping.bindings.count) 个原生角色尚未配对，应用主题时会保留 macOS 原生光标。是否继续？"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                confirmationList(native: true)
                HStack {
                    Button(L("返回调整")) { prompt = nil }.buttonStyle(PromptButtonStyle())
                    Spacer()
                    Button(L("使用系统光标并继续")) {
                        continuation = MappingSavePrompt.afterNative(for: mapping) == .unused
                            ? .reviewUnused : .commit(deleteUnused: false)
                        prompt = nil
                    }.buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    WarningTriangle()
                    Text(L("删除未使用的主题素材？")).font(.headline)
                }
                Text(
                    L("以下 \(mapping.unusedSources.count) 个主题角色未用于映射。删除会从当前主题的本地存档中移除这些素材及不再引用的图像，以节省空间；仍被其他角色使用的图像会保留。")
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                confirmationList(native: false)
                HStack(spacing: 12) {
                    Button(L("返回调整")) { prompt = nil }.buttonStyle(PromptButtonStyle())
                    Spacer()
                    Button(L("删除并保存")) { confirmDeletion = true }
                        .buttonStyle(PromptButtonStyle())
                        .accessibilityIdentifier("review-unused-deletion")
                    Button(L("保留并保存")) {
                        continuation = .commit(deleteUnused: false)
                        prompt = nil
                    }
                    .buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                }
                .sheet(isPresented: $confirmDeletion, onDismiss: {
                    if case .commit(true) = continuation { prompt = nil }
                }) {
                    GalleryPrompt(title: L("确定删除 \(mapping.unusedSources.count) 份未使用的素材并保存？"),
                                  message: L("删除后无法撤回，也无法通过「恢复默认设置」找回。这只影响当前主题的本地副本，原始文件和其他主题不受影响。"),
                                  primary: L("确认删除并保存"), destructive: true) { choice in
                        if choice == .confirm { continuation = .commit(deleteUnused: true) }
                        confirmDeletion = false
                    }
                }
            }
        }.padding(26).frame(width: 600, height: 540)
    }
    private func confirmationList(native: Bool) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if native {
                    ForEach(ThemeMapping.nativeRoles.filter { mapping.bindings[$0.id] == nil }, id: \.id) { item in
                        confirmationRow(
                            title: NativeCursorCatalog.displayName(item.id), detail: L("使用 macOS 原生光标"),
                            clip: nativeClips[item.id], native: true)
                    }
                } else {
                    ForEach(mapping.unusedSources) { item in
                        confirmationRow(
                            title: item.localizedName, detail: L("未用于任何原生角色"), clip: item.previewClip, native: false)
                    }
                }
            }.padding(10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
    }
    private func confirmationRow(title: String, detail: String, clip: CursorClip?, native: Bool) -> some View {
        HStack(spacing: 18) {
            MappingCursorPreview(
                clip: clip, appearance: native ? CursorAppearance() : materialAppearance, running: false,
                frames: frames, sizing: native ? .fit : .material
            )
            .frame(width: 64, height: 64).background(
                native ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 8)
            )
            .environment(\.colorScheme, native ? .light : colorScheme)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func advanceSave() {
        let next = continuation
        continuation = nil
        confirmDeletion = false
        switch next {
        case .reviewUnused: prompt = .unused
        case .commit(let deleteUnused): save(deleteUnused: deleteUnused)
        case nil: break
        }
    }
    private func save(deleteUnused: Bool) {
        do {
            try store.applyMapping(mapping, to: themeID, deleteUnused: deleteUnused)
            finished()
        } catch { self.error = error.localizedDescription }
    }
}

private struct MappingActionSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(0.055), in: Capsule())
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.7).allowsHitTesting(false) }
    }
}

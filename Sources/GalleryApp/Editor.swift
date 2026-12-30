import SwiftUI
import GalleryCore

private struct ThemeToolbarSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
        }
    }
}

struct GalleryEditor: View {
    @ObservedObject var store: GalleryStore
    @ObservedObject var runtime: CursorRuntime
    @ObservedObject var preferences: AppPreferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @State private var playing = true
    @State private var selectedFrame = 0
    @State private var confirmFrameRestore = false
    @State private var frameScroll = FrameStripPosition()
    @State private var previewStart = Date()
    @State private var showSettings = false
    @State private var settingsHeight: CGFloat = 600
    @State private var adjustingSize = false
    @State private var showImport = false
    @State private var showRoleSource = false
    @State private var showNewRole = false
    @State private var pendingRole: String?
    @State private var themeToDelete: LibraryTheme?
    @State private var animationToDelete: GalleryStore.AnimationDeletion?
    @State private var showingTheme = false
    @State private var selectedGalleryThemeID: String?
    @State private var showLoadingProgress = false
    @State private var extraStartSlotExpanded = false
    @State private var extraStartIconVisible = false
    @State private var toolbarPresentationGeneration = UUID()
    @State private var openingThemeID: String?
    @State private var deletingThemeID: String?
    @State private var themeToRename: LibraryTheme?
    @State private var editorActive = NSApp.isActive
    @State private var editorVisible = true
    @State private var showingThemeControls = true
    @State private var mappingWindow = ThemeMappingWindowPresenter()
    init(store: GalleryStore, startInTheme: Bool = false, mappingWindow: ThemeMappingWindowPresenter? = nil) {
        self.store = store; self.runtime = store.runtime; self.preferences = store.preferences
        _showingTheme = State(initialValue: startInTheme)
        _mappingWindow = State(initialValue: mappingWindow ?? ThemeMappingWindowPresenter())
    }
    var body: some View {
        Group {
            if showingTheme {
                let groups = store.theme.editorRoleGroups
                let family = store.theme.roleFamily(store.selectedRole)
                let selected = groups.first { group in
                    group.destinations.contains { store.theme.roleFamily($0.id) == family }
                }
                NavigationSplitView {
                    sidebar(groups, selection: selected?.id)
                } detail: {
                    editorDetail(selected)
                }
            } else {
                ThemeGallery(store: store, runtime: runtime, selection: $selectedGalleryThemeID, open: openTheme, importTheme: { showImport = true }) { folder in
                    themeActions(folder)
                }
            }
        }
        .toolbar { themeToolbar }
        .sheet(isPresented: $store.showingFrameDecision, onDismiss: store.finishFrameDecision) {
            if let request = store.frameDecision {
                GalleryPrompt(title: request.leaving ? L("是否保存帧序列的更改？") : L("保存帧序列？"),
                              message: L("保存后会清空撤回和重做记录。原始帧仍可通过「恢复默认」找回。"),
                              primary: L("保存"), cancel: request.leaving ? L("继续编辑") : L("取消"),
                              discard: request.leaving ? L("不保存") : nil, completion: store.chooseFrameAction)
            }
        }
        .sheet(item: $animationToDelete) { target in
            AnimationDeleteSheet(target: target, appearance: store.theme.appearance) {
                if store.confirmDeletion(target) {
                    resetRolePreview()
                    if target.removesRole { showingThemeControls = true }
                }
                animationToDelete = nil
            }
        }
        .sheet(item: $themeToDelete) { folder in
            ThemeDeleteSheet(theme: folder, message: deletionMessage(folder)) {
                deletingThemeID = folder.id; store.deleteTheme(folder.id); themeToDelete = nil
            }
        }
        .disabled(store.importing && showingTheme)
        .allowsHitTesting(!store.importing)
        // Leave room for the toolbar and sheet margins so AppKit never needs
        // to move the parent window to accommodate the scrollable settings.
        .onGeometryChange(for: CGFloat.self) { min(790, max(440, $0.size.height.rounded(.down) - 88)) } action: {
            settingsHeight = $0
        }
        .sheet(isPresented: $showSettings) {
            InteractionSettings(store: store, runtime: runtime).frame(width: 590, height: settingsHeight)
        }
        .sheet(isPresented: $showImport) { ImportThemePanel(store: store) }
        .sheet(item: $store.importReview, onDismiss: { store.cancelImportReview() }) { review in ImportReviewSheet(store: store, review: review) }
        .dropDestination(for: URL.self) { urls, _ in
            guard !store.importing, let url = urls.first else { return false }
            store.importURL(url); return true
        }
        .sheet(isPresented: Binding(get: { store.message != nil || runtime.error != nil }, set: { if !$0 { store.message = nil; runtime.error = nil } })) {
            GalleryPrompt(title: "Gallery", message: runtime.error ?? store.message ?? "", primary: L("好"), cancel: nil) { _ in
                store.message = nil
                runtime.error = nil
            }
        }
        .onChange(of: store.selectedRole) { _, _ in selectedFrame = 0; previewStart = Date() }
        .onChange(of: store.selectedMotion) { _, _ in selectedFrame = 0; previewStart = Date() }
        .onAppear {
            editorActive = NSApp.isActive
            if store.hasFrameChanges { showingTheme = true; showingThemeControls = false }
        }
        .background(EditorVisibilityReader(visible: $editorVisible, onClose: closeEditor, attached: { store.editorWindow = $0 }).frame(width: 0, height: 0))
        .onChange(of: store.selectedThemeID) { _, id in
            if editorVisible || openingThemeID == id { selectedGalleryThemeID = id }
            if openingThemeID == id { showingTheme = true; openingThemeID = nil }
            selectedFrame = 0; previewStart = Date()
        }
        .onChange(of: store.library.map(\.id)) { _, ids in
            if let selectedGalleryThemeID, !ids.contains(selectedGalleryThemeID) { self.selectedGalleryThemeID = nil }
        }
        .onChange(of: store.importing) { _, busy in
            guard !busy else { return }
            if let id = openingThemeID {
                showingTheme = store.selectedThemeID == id; openingThemeID = nil
            }
            if let id = deletingThemeID {
                if !store.library.contains(where: { $0.id == id }) { showGallery() }
                deletingThemeID = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in editorActive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in editorActive = false }
        .sheet(item: $themeToRename) { folder in
            ThemeRenameSheet(theme: folder) { store.renameTheme(folder.id, to: $0) }
        }
        .task(id: store.importing) {
            showLoadingProgress = false
            guard store.importing else { return }
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled, store.importing else { return }
            showLoadingProgress = true
        }
        .overlay(alignment: .topTrailing) {
            if store.importing && showLoadingProgress {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(openingThemeID == nil ? L("正在处理主题…") : L("正在打开主题…")).font(.callout)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(16).allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showRoleSource) { RoleSourcePicker(store: store, didAdd: resetRolePreview) }
        .sheet(isPresented: $showNewRole, onDismiss: {
            guard let source = pendingRole else { return }
            pendingRole = nil
            mappingWindow.show(for: store, sourceID: source)
        }) {
            NewRoleSheet(store: store, themeID: store.selectedThemeID) { pendingRole = $0 }
        }
        .frame(minWidth: 960, minHeight: 700)
        .background(Color(nsColor: .windowBackgroundColor))
    }
    private func editorDetail(_ selectedThemeRoleGroup: ThemeRoleGroup?) -> some View {
        VStack(spacing: 0) {
            statusBar
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if showingThemeControls {
                        ThemeOverview(store: store, runtime: runtime, addRole: { showNewRole = true }, rename: {
                            themeToRename = store.library.first { $0.id == store.selectedThemeID }
                        }, delete: {
                            themeToDelete = store.library.first { $0.id == store.selectedThemeID }
                        }, mapping: { mappingWindow.show(for: store) })
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(selectedThemeRoleGroup?.source.localizedName ?? L("光标")).font(.largeTitle.bold())
                            }
                            Spacer()
                            if store.editingActiveTheme { Button(L("暂停并编辑")) { store.stopTheme() }.disabled(!store.canSwitchTheme) }

                        }
                        if store.importing {
                            HStack { ProgressView().controlSize(.small); Text(L("正在转换和整理动画，请稍候…")) }
                        }
                        if let index = store.roleIndex {
                            roleControls(store.theme.roles[index])
                            animationControls(store.theme.roles[index])
                        }
                        if let clip = store.framePreviewClip {
                            clipEditor(clip)
                        } else {
                            let canCopy = store.roleIndex.map { store.theme.roles[$0].clip(.normal) != nil } ?? false
                            ContentUnavailableView {
                                Label(L("尚未设置\(store.selectedMotion.title)动画"), systemImage: "film.stack")
                            } description: {
                                if store.selectedMotion == .normal {
                                    Text(L("常态使用系统原生光标，其他状态的动画仍会播放。"))
                                } else if canCopy {
                                    Text(L("可以复制常态开始编辑，或直接导入动画文件。未设置时使用常态光标。"))
                                } else {
                                    Text(L("导入动画后即可编辑此状态。"))
                                }
                            } actions: {
                                if canCopy { Button(L("从常态复制")) { store.createClip() } }
                                Button(L("导入动画")) { store.importFrames() }.buttonStyle(.borderedProminent)
                            }.frame(minHeight: 360).disabled(store.editingActiveTheme)
                        }
                    }
                }.padding(28)
            }
            HStack {
                Circle().fill(!store.hasFrameChanges && store.saveStatus == L("已保存在本机") ? .green : .orange).frame(width: 5, height: 5)
                Text(store.hasFrameChanges ? L("帧序列尚未保存") : store.saveStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(L("Gallery \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? L("开发版")) · 基于 Mousecape")).font(.caption).foregroundStyle(.tertiary)
            }.padding(.horizontal, 22).padding(.vertical, 12).background(.bar)
        }
    }
    private var themeControlID: String? {
        let id = showingTheme ? store.selectedThemeID : selectedGalleryThemeID
        return id.flatMap { candidate in store.library.contains(where: { $0.id == candidate }) ? candidate : nil }
    }
    private var showsAdditionalStartControl: Bool {
        runtime.enabled && themeControlID.map { !store.isActiveTheme($0) } == true
    }
    @ToolbarContentBuilder private var themeToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if showingTheme {
                Button(action: showGallery) { Label(L("主题橱窗"), systemImage: "chevron.left") }.help(L("返回主题橱窗"))
            }
        }
        if #available(macOS 26.0, *) {
            ToolbarItem(id: "gallery-theme-controls") { themeToolbarCapsule }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(id: "gallery-theme-controls") { themeToolbarCapsule }
        }
    }
    private var themeToolbarCapsule: some View {
        HStack(spacing: 0) {
            // Keep one native toolbar item at its maximum width. Only this
            // internal slot changes width, so AppKit never relays out the
            // title-bar capsule or shifts its right-hand controls.
            ToolbarIconButton(title: L("使用选中主题"), symbol: "play.circle",
                tooltip: showsAdditionalStartControl && extraStartIconVisible ? L("开始使用选中的主题") : nil,
                identifier: "start-selected-theme", enabled: store.canSwitchTheme && themeControlID != nil && showsAdditionalStartControl,
                action: startSelectedTheme)
                .frame(width: 34, height: 30)
                .frame(width: extraStartSlotExpanded ? 34 : 0, alignment: .trailing)
                .clipped().opacity(extraStartIconVisible ? 1 : 0)
                .allowsHitTesting(showsAdditionalStartControl && extraStartIconVisible)
                .accessibilityHidden(!showsAdditionalStartControl || !extraStartIconVisible)
            ToolbarIconButton(title: runtime.enabled ? L("停用并恢复") : (showingTheme ? L("使用此主题") : L("使用选中主题")),
                symbol: runtime.enabled ? "pause.circle" : "play.circle",
                tooltip: runtime.enabled ? L("停用并恢复光标") : (themeControlID == nil ? L("先选择一张主题卡片") : L("开始使用选中的主题")),
                identifier: runtime.enabled ? "stop-gallery-theme" : "start-selected-theme",
                enabled: store.canSwitchTheme && (runtime.enabled || themeControlID != nil)) {
                if runtime.enabled {
                    if !showingTheme && selectedGalleryThemeID == nil { selectedGalleryThemeID = store.activeThemeID }
                    store.stopTheme()
                } else { startSelectedTheme() }
            }
                .frame(width: 34, height: 30)
            ToolbarIconButton(title: L("导入主题"), symbol: "plus", tooltip: L("导入主题"), identifier: "import-theme", enabled: !store.importing) {
                store.confirmFrameChanges { showImport = true }
            }
                .frame(width: 34, height: 30)
            ToolbarIconButton(title: L("交互与应用设置"), symbol: "slider.horizontal.3", tooltip: L("交互与应用设置"), identifier: "gallery-settings", enabled: !store.importing) { showSettings = true }
                .frame(width: 34, height: 30)
        }
        .labelStyle(.iconOnly).font(.system(size: 18)).buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .modifier(ThemeToolbarSurface())
        .frame(width: 148, height: 38, alignment: .trailing)
        .onAppear {
            extraStartSlotExpanded = showsAdditionalStartControl
            extraStartIconVisible = showsAdditionalStartControl
        }
        .onDisappear { toolbarPresentationGeneration = UUID() }
        .onChange(of: showsAdditionalStartControl) { _, expanded in updateToolbarExpansion(expanded) }
    }
    private func updateToolbarExpansion(_ expanded: Bool) {
        let generation = UUID(); toolbarPresentationGeneration = generation
        let resize = Animation.easeInOut(duration: reduceMotion ? 0.12 : 0.2)
        let fade = Animation.easeOut(duration: reduceMotion ? 0.06 : 0.1)
        if expanded {
            withAnimation(resize, completionCriteria: .logicallyComplete) {
                extraStartSlotExpanded = true
            } completion: {
                guard toolbarPresentationGeneration == generation else { return }
                withAnimation(fade) { extraStartIconVisible = true }
            }
        } else {
            // Never clip a visible symbol against a moving capsule edge.
            withAnimation(fade, completionCriteria: .logicallyComplete) {
                extraStartIconVisible = false
            } completion: {
                guard toolbarPresentationGeneration == generation else { return }
                withAnimation(resize) { extraStartSlotExpanded = false }
            }
        }
    }
    private func startSelectedTheme() {
        if let id = themeControlID { store.selectTheme(id, activate: true) }
    }
    private func openTheme(_ id: String) {
        guard !store.importing else { return }
        selectedGalleryThemeID = id
        showingThemeControls = true
        playing = true; previewStart = Date(); openingThemeID = id
        store.selectTheme(id)
        if store.selectedThemeID == id { showingTheme = true; openingThemeID = nil }
    }
    private func showGallery() {
        store.confirmFrameChanges {
            playing = false; showingTheme = false; openingThemeID = nil
            selectedGalleryThemeID = store.editingActiveTheme ? nil : store.selectedThemeID
            store.saveIfNeeded()
        }
    }
    // Closing this window ends the browsing session. Minimizing, switching
    // Spaces and closing a sheet must leave the current selection alone.
    private func closeEditor() {
        if store.hasFrameChanges {
            // SwiftUI owns the window delegate. Reattach the editor before
            // asking for a decision, and only close after it succeeds.
            DispatchQueue.main.async {
                openWindow(id: "editor")
                DispatchQueue.main.async {
                    store.confirmFrameChanges { [weak store] in store?.editorWindow?.performClose(nil) }
                }
            }
            return
        }
        if store.frameDraft != nil { store.discardFrameChanges() }
        playing = false; showingTheme = false; openingThemeID = nil
        selectedGalleryThemeID = nil
        store.cancelThemePreparation()
        store.saveIfNeeded()
    }
    @ViewBuilder private func themeActions(_ folder: LibraryTheme) -> some View {
        Button(L("打开主题")) { openTheme(folder.id) }.disabled(store.importing)
        if store.isActiveTheme(folder.id) {
            Button(L("停用并恢复光标")) { store.stopTheme() }.disabled(!store.canSwitchTheme)
        } else {
            Button(L("使用此主题")) { store.selectTheme(folder.id, activate: true) }.disabled(!store.canSwitchTheme)
        }
        Divider()
        Button(L("重命名")) { themeToRename = folder }.disabled(store.importing)
        Button(L("导出 Gallery 主题")) { store.exportTheme(folder.id) }.disabled(store.importing)
        Button(L("导出常态 Mousecape 主题")) { store.exportTheme(folder.id, cape: true) }.disabled(store.importing)
        Divider()
        Button(L("删除整个主题"), role: .destructive) { themeToDelete = folder }.disabled(store.importing)
    }
    private func deletionMessage(_ folder: LibraryTheme) -> String {
        var text = L("将删除「\(folder.localizedName)」的全部角色与动画。")
        if store.isActiveTheme(folder.id) { text += L("该主题正在使用，会先停用并恢复光标。") }
        text += L("原始安装包不受影响；主题文件可从废纸篓找回。")
        if store.library.count == 1 { text += L("删除后回到内置主题。") }
        return text
    }
    private var sidebarText: Color { colorScheme == .dark ? .white : .black }
    private func sidebar(_ groups: [ThemeRoleGroup], selection: String?) -> some View {
        let entry = store.library.first { $0.id == store.selectedThemeID }
        return VStack(alignment: .leading, spacing: 20) {
            SidebarGalleryWordmark().padding(.top, 16).padding(.horizontal, 18)
            Button { store.confirmFrameChanges { showingThemeControls = true } } label: {
            HStack(alignment: .center, spacing: 12) {
                if let data = entry?.displayCover, let image = EditorImageCache.image(data) {
                    Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.theme.localizedName).font(.headline).lineLimit(3).foregroundStyle(sidebarText)
                    Text(L("主题总调节")).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(14).contentShape(RoundedRectangle(cornerRadius: 12))
                .background(showingThemeControls ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).padding(.horizontal, 12).help(L("主题总调节")).accessibilityIdentifier("show-theme-overview")
            List {
                Section {
                    ForEach(groups) { group in
                        roleRow(group, entry: entry, selected: !showingThemeControls && selection == group.id)
                    }
                } header: { Text(L("光标角色")).foregroundStyle(sidebarText.opacity(0.65)) }
            }.listStyle(.sidebar)
        }.navigationSplitViewColumnWidth(min: 220, ideal: 246, max: 300)
    }
    private func roleRow(_ group: ThemeRoleGroup, entry: LibraryTheme?, selected: Bool) -> some View {
        let role = group.destinations.first ?? group.source
        let summary = entry?.roles.first(where: { $0.id == role.id })
        let thumbnail = group.destinations.isEmpty ? group.source.previewClip?.frames.first : summary?.thumbnail
        return Button {
            guard !selected else { return }
            store.confirmFrameChanges {
                if group.destinations.isEmpty { mappingWindow.show(for: store, sourceID: group.id) }
                else { showingThemeControls = false; store.selectedRole = role.id }
            }
        } label: {
            HStack(spacing: 11) {
                Group {
                    if let data = thumbnail, let image = EditorImageCache.image(data) {
                        Image(nsImage: image).resizable().interpolation(.none).scaledToFit()
                    } else { Image(systemName: "cursorarrow").foregroundStyle(sidebarText.opacity(0.6)) }
                }.frame(width: 28, height: 28).padding(5).background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.source.localizedName).font(.callout.weight(selected ? .semibold : .regular)).foregroundStyle(sidebarText)
                    Text(group.destinations.isEmpty ? (store.canEditMapping ? L("尚未映射 · 点击分配") : L("尚未映射 · 停用后分配")) : roleSubtitle(LibraryRole(role))).font(.caption2).foregroundStyle(sidebarText.opacity(0.6))
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 5).padding(.horizontal, 6).contentShape(RoundedRectangle(cornerRadius: 8))
                .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
            .disabled(group.destinations.isEmpty && !store.canEditMapping)
            .help(group.destinations.isEmpty && !store.canEditMapping ? L("请先停用主题，再编辑映射。") : group.source.localizedName)
    }
    private func roleSubtitle(_ role: LibraryRole) -> String {
        if role.id.hasPrefix("com.apple.gallery.Imported.") { return L("未分类素材 · 可混用") }
        if CursorCatalog.assetOnly(role.id) { return L("应用自定义 · 可编辑素材") }
        return L("\(role.motionCount) 个动画状态")
    }
    private func idleTiming(_ role: CursorRole) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label(L("待机等待"), systemImage: "moon.zzz").font(.headline)
                Spacer()
                Picker(L("等待方式"), selection: Binding(get: { role.idleDelayOverride != nil }, set: {
                    store.setRoleIdleDelay($0 ? store.theme.idleDelay : nil, for: role.id)
                })) {
                    Text(L("跟随全局")).tag(false)
                    Text(L("单独设置")).tag(true)
                }.pickerStyle(.segmented).frame(width: 220)
            }
            if role.idleDelayOverride != nil {
                NumericSlider(title: L("静止后播放"), value: Binding(get: { store.theme.roles.first { $0.id == role.id }?.idleDelay(default: store.theme.idleDelay) ?? store.theme.idleDelay }, set: {
                    store.setRoleIdleDelay($0, for: role.id)
                }), range: 1...60, unit: L("秒"), inputRange: 1...600, updatesWhileDragging: false).id(role.id + ":idle")
                Text(L("拖动调整 1–60 秒，也可直接输入至 600 秒。")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("使用全局默认：\(Int(store.theme.idleDelay)) 秒。仅此角色可单独覆盖。")).font(.callout).foregroundStyle(.secondary)
            }
            if !store.theme.idleEnabled { Text(L("全局待机动画已关闭，可在「交互与应用设置」中开启。")).font(.caption).foregroundStyle(.secondary) }
        }.padding(16).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private func resetRolePreview() {
        selectedFrame = 0
        previewStart = Date()
    }
    private func animationControls(_ role: CursorRole) -> some View {
        let motion = store.selectedMotion
        let variants = role.variants[motion.rawValue] ?? []
        let selected = role.currentVariantID(for: motion)
        let multiple = role.hasMultipleVariants(for: motion)
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 14) {
            GridRow {
                Text(L("动画状态")).font(.body).fixedSize()
                HStack(spacing: 10) {
                    Picker(L("动画状态"), selection: Binding(get: { store.selectedMotion }, set: { value in
                        if value != store.selectedMotion { store.confirmFrameChanges { store.selectedMotion = value } }
                    })) {
                        ForEach(Motion.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented)
                    Spacer(minLength: 0)
                }
            }
            if motion == .idle { idleTiming(role).gridCellColumns(2) }
            GridRow {
                Text(L("素材版本")).font(.body).fixedSize()
                    .foregroundStyle(multiple ? Color.primary : Color.secondary)
                HStack(spacing: 12) {
                    if multiple {
                        Picker(L("素材版本"), selection: Binding(get: { selected ?? "" }, set: { value in
                            store.confirmFrameChanges {
                                if store.selectVariant(value, for: motion) { resetRolePreview() }
                            }
                        })) {
                            if selected == nil { Text(L("当前素材")).tag("") }
                            ForEach(variants) { variant in Text(variant.localizedName).tag(variant.id) }
                        }
                        .labelsHidden().frame(maxWidth: 300, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    if multiple, role.clip(motion) != nil {
                        Button(L("删除当前版本"), role: .destructive) {
                            store.confirmFrameChanges {
                                guard let current = store.clip else { return }
                                animationToDelete = store.requestVariantDeletion(frame: displayedFrame(in: current))
                            }
                        }
                        .fixedSize().disabled(store.mappingEditorOpen)
                        .accessibilityIdentifier("delete-role-variant")
                    }
                    Menu(L("添加其他版本")) {
                        Button(L("从文件添加版本"), systemImage: "doc.badge.plus") {
                            store.confirmFrameChanges { if store.importVariant() { resetRolePreview() } }
                        }
                        Button(L("从其他主题添加版本"), systemImage: "arrow.triangle.2.circlepath") {
                            store.confirmFrameChanges { showRoleSource = true }
                        }
                    }
                    .menuStyle(.button).menuIndicator(.visible).fixedSize()
                    .accessibilityIdentifier("add-role-variant")
                }.disabled(store.editingActiveTheme)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var statusBar: some View {
        HStack(spacing: 9) {
            Image(systemName: runtime.enabled ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(runtime.enabled ? .green : .secondary)
            ThemeStatusSummary(
                active: store.activeThemeName.map { L("正在使用：") + $0 } ?? (runtime.enabled ? L("自定义光标已启用") : L("自定义光标已停用")),
                browsing: runtime.enabled && !store.isActiveTheme(store.selectedThemeID) ? L("浏览：\(store.theme.localizedName)") : nil,
                detail: runtime.statusDisplay)
            Spacer()
            if runtime.hasRecovery && !runtime.enabled { Button(L("恢复上次光标")) { runtime.recover() } }
        }.padding(.horizontal, 24).padding(.vertical, 13).background(.quaternary.opacity(0.35))
    }
    private func displayedFrame(in clip: CursorClip) -> Int {
        let step = playing ? Int(max(0, Date().timeIntervalSince(previewStart)) / clip.frameDuration) : selectedFrame
        return playing && clip.loops(in: store.selectedMotion) ? step % clip.frames.count : min(step, clip.frames.count - 1)
    }
    @ViewBuilder private func clipEditor(_ clip: CursorClip) -> some View {
        let looping = clip.loops(in: store.selectedMotion)
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 12) {
                TimelineView(.animation(minimumInterval: max(1.0 / 60, clip.frameDuration), paused: !playing || clip.frames.count < 2 || !editorActive || !editorVisible || store.editingActiveTheme || adjustingSize || confirmFrameRestore || store.showingFrameDecision || showSettings || showImport || store.importReview != nil || showRoleSource || animationToDelete != nil || themeToRename != nil || themeToDelete != nil)) { context in
                    let elapsed = max(0, context.date.timeIntervalSince(previewStart))
                    let n = playing ? Int(elapsed / clip.frameDuration) : selectedFrame
                    let index = playing && !looping ? min(n, clip.frames.count - 1) : n % clip.frames.count
                    HotspotPreview(clip: clip, frame: max(0, min(index, clip.frames.count - 1)), appearance: store.theme.appearance, editable: !store.editingActiveTheme) { x, y in
                        store.edit { $0.hotX = x; $0.hotY = y }
                    }
                    .onChange(of: playing && !looping && elapsed >= clip.duration) { _, finished in
                        if finished && playing { selectedFrame = clip.frames.count - 1; playing = false }
                    }
                }.frame(minWidth: 320, minHeight: 300).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
                HStack {
                    Button {
                        if playing {
                            selectedFrame = displayedFrame(in: clip)
                            playing = false
                        } else {
                            let start = !looping && selectedFrame >= clip.frames.count - 1 ? 0 : selectedFrame
                            previewStart = Date().addingTimeInterval(-Double(start) * clip.frameDuration)
                            playing = true
                        }
                    } label: {
                        Label(store.editingActiveTheme ? L("预览已暂停") : (clip.frames.count < 2 ? L("静态预览") : (playing ? L("暂停预览") : L("播放预览"))), systemImage: playing ? "pause.fill" : "play.fill")
                    }.disabled(store.editingActiveTheme || clip.frames.count < 2)
                        .help(store.editingActiveTheme ? L("先暂停此主题，再播放编辑器预览。") : L("播放或暂停预览"))
                    Button { previewStart = Date(); playing = true } label: { Image(systemName: "backward.end.fill") }
                        .help(L("重新播放")).disabled(store.editingActiveTheme || clip.frames.count < 2)
                    Spacer()
                    if clip.frames.count > 1 {
                        Text(L("\(clip.frames.count) 帧 · \(clip.duration, specifier: "%.2f") 秒"))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("热点与尺寸")).font(.headline)
                    Spacer()
                    Button { store.undoGeometry() } label: {
                        Image(systemName: "arrow.uturn.backward").frame(width: 22, height: 18)
                    }
                    .buttonStyle(.borderless).disabled(!store.canUndoGeometry)
                    .accessibilityLabel(L("撤回")).help(L("撤回热点或尺寸调整"))
                    .accessibilityIdentifier("undo-geometry")
                }
                number(L("热点 X"), value: clip.hotX, range: 0...max(0, clip.width - 0.01)) { v in store.edit { $0.hotX = v } }
                number(L("热点 Y"), value: clip.hotY, range: 0...max(0, clip.height - 0.01)) { v in store.edit { $0.hotY = v } }
                number(L("宽度"), value: clip.width, range: 1...128) { v in store.edit { $0.width = v; $0.hotX = min($0.hotX, v - 0.01) } }
                number(L("高度"), value: clip.height, range: 1...128) { v in store.edit { $0.height = v; $0.hotY = min($0.hotY, v - 0.01) } }
                if clip.frames.count > 1 {
                    Divider().padding(.vertical, 4)
                    number(L("每秒帧数"), value: 1 / clip.frameDuration, range: 0.1...240) { v in store.edit { $0.frameDuration = 1 / v } }
                    Toggle(L("循环播放"), isOn: Binding(get: { looping }, set: { enabled in
                        let motion = store.selectedMotion
                        store.edit { $0.loopOverride = enabled == motion.loops ? nil : enabled }
                        resetRolePreview()
                        playing = true
                    }))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("loop-clip")
                }
            }
            .padding(16).frame(width: 232)
            .background(.quaternary.opacity(0.20), in: RoundedRectangle(cornerRadius: 14))
            .disabled(store.editingActiveTheme)
        }
        frameSequence(clip)
    }

    private struct FrameItem: Identifiable {
        let id: FrameNumber
        let index: Int
    }

    private func frameSequence(_ clip: CursorClip) -> some View {
        let current = max(0, min(selectedFrame, clip.frames.count - 1))
        let atLimit = clip.frames.count >= CursorClip.maximumFrames
        let items = clip.frames.indices.lazy.map { FrameItem(id: clip.frameNumber(at: $0), index: $0) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(L("帧序列")).font(.headline)
                if atLimit {
                    Text(L("已达 \(CursorClip.maximumFrames) 帧上限")).font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button { performFrameEdit(.undo, at: current) } label: {
                        Image(systemName: "arrow.uturn.backward").frame(width: 22, height: 18)
                    }.buttonStyle(.borderless)
                    .help(L("后退一步")).accessibilityLabel(L("后退一步"))
                    .disabled(store.frameDraft?.canUndo != true)
                    Button { performFrameEdit(.redo, at: current) } label: {
                        Image(systemName: "arrow.uturn.forward").frame(width: 22, height: 18)
                    }.buttonStyle(.borderless)
                    .help(L("前进一步")).accessibilityLabel(L("前进一步"))
                    .disabled(store.frameDraft?.canRedo != true)
                    Button(L("恢复默认")) { confirmFrameRestore = true }
                        .help(L("恢复此版本的原始帧序列")).disabled(!store.canRestoreFrames)
                }.controlSize(.regular).disabled(!store.canEditFrames)
                .sheet(isPresented: $confirmFrameRestore) {
                    GalleryPrompt(title: L("恢复默认帧序列？"),
                                  message: L("将恢复此版本的原始帧和编号。此操作可以撤回，保存后生效。"),
                                  primary: L("恢复")) { choice in
                        confirmFrameRestore = false
                        if choice == .confirm { performFrameEdit(.restore, at: current) }
                    }
                }
                Divider().frame(height: 14)
                Text(L("当前帧 \(current + 1) / \(clip.frames.count)"))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 9) {
                            ForEach(items) { item in
                                let index = item.index
                                let data = clip.frames[index]
                                Button { selectedFrame = index; playing = false } label: {
                                    VStack(spacing: 5) {
                                        if let image = EditorImageCache.image(data) { Image(nsImage: image).resizable().interpolation(store.theme.appearance.effectiveSmoothEdges ? .high : .none).scaledToFit().frame(width: 44, height: 44) }
                                        Text(item.id.label)
                                            .font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                                            .frame(minWidth: 44)
                                    }.padding(8).background(selectedFrame == index ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selectedFrame == index ? Color.accentColor : .clear, lineWidth: 1))
                                }.buttonStyle(.plain).contextMenu {
                                    Button(L("复制当前帧")) { performFrameEdit(.duplicate, at: index) }
                                        .disabled(!store.canEditFrames || atLimit)
                                    Button(L("设为主题封面")) { selectedFrame = index; playing = false; store.setThemeCover(at: index) }
                                }
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            }
                        }
                        .animation(reduceMotion || store.frameDraft == nil ? nil : .easeInOut(duration: 0.17),
                                   value: store.frameDraft?.animatedRevision ?? 0)
                        .padding(3)
                        .background(FrameStripProbe(position: frameScroll).frame(width: 0, height: 0))
                    }
                    .scrollIndicators(.never, axes: .horizontal)
                    .frame(height: 90)
                    .onChange(of: current) { _, value in
                        if items.indices.contains(value) { proxy.scrollTo(items[value].id) }
                    }
                }
                FrameStripScroller(position: frameScroll)
            }
            HStack {
                Button { performFrameEdit(.move(-1), at: current) } label: { Label(L("前移"), systemImage: "arrow.left") }.disabled(selectedFrame <= 0)
                Button { performFrameEdit(.move(1), at: current) } label: { Label(L("后移"), systemImage: "arrow.right") }.disabled(selectedFrame >= clip.frames.count - 1)
                Button { performFrameEdit(.duplicate, at: current) } label: { Label(L("复制当前帧"), systemImage: "doc.on.doc") }
                    .disabled(atLimit)
                Button(L("删除当前帧"), role: .destructive) {
                    performFrameEdit(.remove, at: current)
                }.disabled(clip.frames.count <= 1)
                Spacer()
                Button {
                    if let next = store.importFrames(appendingAt: current) { selectedFrame = next; playing = false }
                } label: { Label(L("追加帧"), systemImage: "plus") }
                    .disabled(atLimit)
                    .help(L("支持 PNG 序列、GIF、Windows CUR / ANI"))
            }.disabled(!store.canEditFrames)
            HStack {
                Button {
                    playing = false; store.setThemeCover(at: current)
                } label: {
                    Label(store.theme.coverFrame == clip.frames[current] ? L("已设为主题封面") : L("设为主题封面"), systemImage: "photo")
                }.disabled(store.importing || store.theme.coverFrame == clip.frames[current])
                Button(L("移除此状态"), role: .destructive) {
                    animationToDelete = store.requestStateRemoval(frame: displayedFrame(in: clip))
                }.disabled(!store.canEditFrames)
                Spacer()
                if store.hasFrameChanges {
                    Button {
                        store.confirmFrameChanges(leaving: false)
                    } label: { Text(L("保存")) }
                    .buttonStyle(GalleryActionStyle())
                    .disabled(!store.canEditFrames).accessibilityIdentifier("save-frame-sequence")
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                }
            }.frame(minHeight: 26)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: store.hasFrameChanges)
        }.padding(18).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }
    private func performFrameEdit(_ action: FrameSequenceDraft.Action, at index: Int) {
        if let next = store.editFrames(action, at: index) {
            selectedFrame = next
            playing = false
        }
    }
    private func roleControls(_ role: CursorRole) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SizeAdjustment(title: L("此角色大小"),
                value: Binding(get: { store.theme.roles.first { $0.id == role.id }?.scale ?? role.scale },
                               set: { store.setRoleScale($0, for: role.id) }),
                limits: store.roleScaleLimits(role.id), clip: role.previewClip, baseScale: store.theme.pointerScale,
                appearance: store.theme.appearance, onTrackingChanged: { adjustingSize = $0 })
                .id(store.selectedThemeID + role.id + ":size")
                .disabled(!store.canEditSize)
                .padding(.horizontal, 18).padding(.vertical, 14)
                .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 16))
                .help(L("预览按主题与角色的叠加比例显示实际大小。"))
            if let name = role.sourceThemeName {
                Text(L("素材来自：\(name)")).font(.caption).foregroundStyle(.secondary)
            }
            if store.editingActiveTheme { Text(L("暂停此主题后可调整角色大小或添加素材版本。")).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func number(_ title: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer()
            TextField(title, value: Binding(get: { value }, set: { if $0.isFinite { set(min(range.upperBound, max(range.lowerBound, $0))) } }), format: .number.precision(.fractionLength(0...2)))
                .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 75)
        }
    }
}

struct ImportThemePanel: View {
    @ObservedObject var store: GalleryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hasSeenImportGuide") private var hasSeenImportGuide = false
    @State private var showGuide = false
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Label(L("导入主题"), systemImage: "square.and.arrow.down").font(.title2.bold())
                Button { showGuide = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 19)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).help(L("查看导入说明")).accessibilityLabel(L("查看导入说明"))
                    .accessibilityIdentifier("import-guide-button")
                Spacer()
            }
            Text(L("选择文件或文件夹，也可以直接拖入 Gallery。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 16) {
                formatRow(L("已整理好的主题"), details: ".gallery · .cape", icon: "photo.stack")
                Divider()
                formatRow(L("Windows 光标素材"), details: L("CUR · ANI · INF · EXE · ZIP · 文件夹"), icon: "shippingbox")
            }.padding(18).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
            Text(L("仅提取光标素材，不运行 Windows 程序。多套素材可在下一步选择。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("载入内置主题")) { dismiss(); store.resetDemo() }.buttonStyle(PromptButtonStyle())
                Spacer()
                Button(L("取消")) { dismiss() }.buttonStyle(PromptButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("选择文件或文件夹")) {
                    dismiss(); DispatchQueue.main.async { store.openTheme() }
                }.buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 540)
        .sheet(isPresented: $showGuide, onDismiss: { hasSeenImportGuide = true }) { ImportGuideSheet() }
        .onAppear { if !hasSeenImportGuide { showGuide = true } }
    }
    private func formatRow(_ title: String, details: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(details).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ImportGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "info.circle").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(.secondary)
                Text(L("导入说明")).font(.title2.bold())
                Text(L("先准备素材，再选择与应用主题。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("GALLERY").font(.system(size: 10, weight: .medium)).kerning(2.5).foregroundStyle(.tertiary)
            }.padding(24).frame(width: 168, alignment: .leading).frame(maxHeight: .infinity)
                .background(.quaternary.opacity(0.3))
            Divider()
            VStack(alignment: .leading, spacing: 20) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text(L("支持的文件")).font(.title3.bold())
                        formatSection("square.stack", title: L("完整主题"), formats: ".gallery · .cape") {
                            Text(L(".gallery 保留角色、热点、各阶段动画、大小与外观设置。.cape 是 Mousecape 主题，包含常态光标；导入后可在 Gallery 补充交互动画。"))
                        }
                        formatSection("cursorarrow", title: L("Windows 光标与素材文件夹"), formats: "CUR · ANI · INF") {
                            Text(L("CUR 是静态光标，ANI 是动态光标。可直接选择文件，或选择包含它们的文件夹。INF 用于映射角色，请将它与原来的素材目录一起保留。"))
                        }
                        formatSection("shippingbox", title: L("安装包与压缩包"), formats: "EXE · ZIP") {
                            Text(L("支持包含光标资源的 .NET、.NET 单文件与 Inno Setup 安装包，以及包含可用素材的 ZIP。单个包最大 2 GB；仅读取光标，不运行 Windows 程序，壁纸、应用图标与其他内容会跳过。"))
                            Text(L("并非所有 EXE 都内含可提取的素材。快捷安装入口、加密或其他不支持的封装导入失败时，请改用解压后的 CUR／ANI 文件夹。原文件不会修改。"))
                        }
                        Text(L("Windows 素材可能只包含常态动画。按下、按住与松手需要对应素材，可在导入后补充；已有主题缺少的其他版本也可在角色页添加。"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Divider().padding(.vertical, 2)
                        Text(L("导入与使用")).font(.title3.bold())
                        guideStep("1", title: L("选择文件或文件夹"), detail: L("拖入 Gallery 窗口，或在导入面板点「选择文件或文件夹」。多套主题与同角色的多个版本会显示选择页，可先预览并勾选需要保留的内容。"))
                        guideStep("2", title: L("选中并开始使用"), detail: L("单击橱窗卡片选中主题，再点右上角开始按钮。若已有另一主题启用，会将其替换。"))
                        guideStep("3", title: L("进入编辑"), detail: L("再次单击已选中的卡片，或直接打开使用中的主题。可编辑角色素材、热点、帧序列与大小；使用中的主题需先停止，其他主题可继续编辑。"))
                        guideStep("4", title: L("停止或退出"), detail: L("停止按钮会恢复系统光标。关闭窗口后仍在后台运行，可从菜单栏重开；也可在设置中点「退出 Gallery」，保存并恢复光标后退出。"))
                    }.padding(.trailing, 12).padding(.vertical, 2)
                }
                Divider()
                HStack(alignment: .center, spacing: 18) {
                    Text(L("以后可通过导入标题旁的 ⓘ 再次查看。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L("知道了")) { dismiss() }.buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                }
            }.padding(28)
        }.frame(width: 780, height: 720)
    }
    private func formatSection<Content: View>(_ symbol: String, title: String, formats: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: symbol).font(.headline)
            Text(formats).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 9, content: content)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func guideStep(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24).background(.quaternary, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnimationDeleteSheet: View {
    let target: GalleryStore.AnimationDeletion
    let appearance: CursorAppearance
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    private var message: String {
        if target.removesRole {
            return L("这是该角色最后一个有素材的状态。移除后将删除此角色及其全部配对，未保存的帧修改也会丢失。此操作无法撤销。")
        }
        if !target.wholeState { return L("将切换到剩余版本。其他版本和动画状态会保留，此操作无法撤销。") }
        if target.motion == .normal {
            return L("移除常态的所有版本和未保存的修改后，将使用系统原生光标。其他动画会保留，此操作无法撤销。")
        }
        return L("将移除此状态的所有版本和未保存的帧修改。其他状态不受影响。此操作无法撤销。")
    }
    var body: some View {
        let title = target.removesRole ? L("删除此角色？") : (target.wholeState ? L("移除此状态？") : L("删除当前版本？"))
        let action = target.removesRole ? L("删除角色") : (target.wholeState ? L("移除此状态") : L("删除当前版本"))
        let detail = target.role.localizedName + " · " + target.motion.title + (target.wholeState ? "" : " · " + target.name)
        GalleryPrompt(title: title, message: message, primary: action, destructive: true,
                      preview: target.preview, smooth: appearance.effectiveSmoothEdges,
                      detail: detail, confirmID: "confirm-delete-variant") { choice in
            if choice == .confirm { confirm() } else { dismiss() }
        }
    }
}

private struct PreviewCheckerboard: View, Equatable {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 16
            var squares = Path()
            for y in stride(from: CGFloat.zero, to: size.height, by: step) {
                let start = Int(y / step).isMultiple(of: 2) ? 0 : step
                for x in stride(from: start, to: size.width, by: 2 * step) {
                    squares.addRect(CGRect(x: x, y: y, width: step, height: step))
                }
            }
            context.fill(squares, with: .color(.secondary.opacity(0.06)))
        }.clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct HotspotPreview: View {
    let clip: CursorClip
    let frame: Int
    let appearance: CursorAppearance
    let editable: Bool
    let set: (Double, Double) -> Void
    var body: some View {
        GeometryReader { geometry in
            let scale = min((geometry.size.width - 48) / clip.width, (geometry.size.height - 48) / clip.height)
            let width = clip.width * scale, height = clip.height * scale
            let origin = CGPoint(x: (geometry.size.width - width) / 2, y: (geometry.size.height - height) / 2)
            ZStack(alignment: .topLeading) {
                PreviewCheckerboard().equatable()
                if let image = EditorImageCache.image(clip.frames[frame]) {
                    Image(nsImage: image).resizable().interpolation(appearance.effectiveSmoothEdges ? .high : .none)
                        .shadow(color: .black.opacity(appearance.shadow ? 0.32 : 0), radius: 1.5 * scale, x: 0, y: scale)
                        .frame(width: width, height: height).position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                Path { p in
                    let x = origin.x + clip.hotX * scale, y = origin.y + clip.hotY * scale
                    p.move(to: CGPoint(x: x - 10, y: y)); p.addLine(to: CGPoint(x: x + 10, y: y))
                    p.move(to: CGPoint(x: x, y: y - 10)); p.addLine(to: CGPoint(x: x, y: y + 10))
                }.stroke(.red, lineWidth: 1.5)
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onEnded { event in
                guard editable else { return }
                set(min(clip.width - 0.01, max(0, (event.location.x - origin.x) / scale)),
                    min(clip.height - 0.01, max(0, (event.location.y - origin.y) / scale)))
            })
            .overlay(alignment: .topTrailing) {
                Text(clip.frameNumber(at: frame).label)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.thinMaterial, in: Capsule()).padding(10)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct InteractionSettings: View {
    @ObservedObject var store: GalleryStore
    @ObservedObject var runtime: CursorRuntime
    @ObservedObject var preferences: AppPreferences
    init(store: GalleryStore, runtime: CursorRuntime) {
        self.store = store; self.runtime = runtime; self.preferences = store.preferences
    }
    @Environment(\.dismiss) var dismiss
    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("交互与应用")).font(.title2.bold())
            GroupBox(L("启动")) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(L("开机自启动（登录后运行）"), isOn: Binding(get: { preferences.launchAtLogin || preferences.needsApproval }, set: { preferences.setLaunchAtLogin($0) }))
                    if preferences.needsApproval {
                        HStack {
                            Text(L("请在系统登录项中允许 Gallery。"))
                            Button(L("打开登录项设置")) { preferences.openLoginSettings() }
                        }.font(.caption)
                    }
                    Toggle(L("启动后自动启用上次使用的主题"), isOn: $preferences.applyAtLaunch)
                    Toggle(L("启用主题时隐藏 Dock 图标"), isOn: $preferences.hideDockIconWhileRunning)
                    Text(runtime.enabled && preferences.hideDockIconWhileRunning
                         ? (NSApp.activationPolicy() == .accessory ? L("Dock 图标已隐藏，可从菜单栏重新打开 Gallery。") : L("正在隐藏 Dock 图标…"))
                         : L("隐藏后可从菜单栏重新打开 Gallery；停用主题后恢复 Dock 图标。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(L("请将应用放入「应用程序」后开启。没有可用的上次主题或存在待恢复记录时，不会自动启用。"))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(L("光标外观 · 当前主题")) {
                  VStack(alignment: .leading, spacing: 12) {
                    Toggle(L("抗锯齿（平滑缩放）"), isOn: Binding(get: { store.theme.appearance.smoothEdges }, set: {
                        var appearance = store.theme.appearance; appearance.smoothEdges = $0; store.setAppearance(appearance)
                    }))
                    if store.theme.appearance.pixelArt {
                        Text(L("此主题使用像素风格；抗锯齿设置会在关闭像素风格后生效。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle(L("添加柔和阴影"), isOn: Binding(get: { store.theme.appearance.shadow }, set: {
                        var appearance = store.theme.appearance; appearance.shadow = $0; store.setAppearance(appearance)
                    }))
                    Text(L("阴影在应用主题时预先生成并缓存，会增加准备时间和部分缓存；移动时不实时计算阴影。"))
                        .font(.caption).foregroundStyle(.secondary)
                  }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }.disabled(!store.canEditThemeDefaults)
                if runtime.enabled {
                    Text(L("请先停用正在运行的主题，再更改外观、交互动画或应用排除列表。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox(L("交互动画")) {
                  VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(L("启用待机动画"), isOn: Binding(get: { store.theme.idleEnabled }, set: store.setIdleEnabled))
                        NumericSlider(title: L("默认等待"), value: Binding(get: { store.theme.idleDelay }, set: { store.setDefaultIdleDelay($0) }), range: 1...60, unit: L("秒"), inputRange: 1...600, updatesWhileDragging: false)
                        Text(L("各角色可在「待机」页单独设置，未设置时使用此默认值。")).font(.caption).foregroundStyle(.secondary)
                        Toggle(L("启用点按动画"), isOn: Binding(get: { store.theme.clickEnabled }, set: store.setClickEnabled))
                    }.disabled(!store.canEditThemeDefaults)
                    Toggle(isOn: $preferences.fastClickFeedback) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("加快点按反馈"))
                            Text(L("按下或松手时，加快播放开头变化细微的几帧。适用于所有主题。"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityIdentifier("fast-click-feedback")
                    Toggle(isOn: $preferences.shakeToLocate) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("摇动鼠标指针以定位"))
                            Text(L("系统定位关闭时，由 Gallery 识别快速大幅往返。")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .help(L("优先使用 macOS 摇动定位。此开关只控制 Gallery 的备用放大效果。"))
                  }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox(L("在这些应用中暂停交互动画")) {
                  VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.theme.excludedBundleIDs, id: \.self) { id in
                        HStack { Text(id).font(.caption); Spacer(); Button(L("移除")) { store.setAppExcluded(id, excluded: false) } }
                    }
                    Menu(L("添加正在运行的应用")) {
                        ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }, id: \.processIdentifier) { app in
                            if let id = app.bundleIdentifier {
                                Button(app.localizedName ?? id) { store.setAppExcluded(id, excluded: true) }
                            }
                        }
                    }
                    Text(L("暂停交互时仍保留常态主题。游戏或使用自定义光标的应用可以加入此列表。")).font(.caption).foregroundStyle(.secondary)
                  }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }.disabled(!store.canEditThemeDefaults)
            }.padding(.vertical, 2)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("界面语言")).font(.callout)
                    Text(L("重新打开 Gallery 后生效。")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker(L("界面语言"), selection: Binding(get: { preferences.interfaceLanguage }, set: { preferences.setInterfaceLanguage($0) })) {
                    ForEach(InterfaceLanguage.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.menu).fixedSize().frame(width: 170, alignment: .trailing).accessibilityIdentifier("interface-language")
            }.padding(.leading, 10).padding(.trailing, 16)
            UpdateSettingsSection()
            if !runtime.unsupportedRoles.isEmpty {
                GroupBox(L("系统兼容性")) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(runtime.unsupportedRoles.keys.sorted(), id: \.self) { id in
                            Text(NativeCursorCatalog.displayName(id) + "：" + runtime.unsupportedRoles[id]!)
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Button(L("检查输入监控授权")) { runtime.requestInputAccess() }
                Button(L("打开隐私设置")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!) }
            }
            Text(L("Gallery 只观察鼠标，不拦截点击、不记录键盘。锁屏、休眠时尽量恢复常态。请先退出 Mousecape 的自动重应用助手，避免两个工具同时修改主题。"))
                .font(.caption).foregroundStyle(.secondary)
            Text(runtime.diagnostics).font(.caption2.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
            HStack {
                Button(L("退出 Gallery")) { NSApp.terminate(nil) }
                    .help(L("保存修改并恢复系统光标后退出。"))
                    .accessibilityIdentifier("quit-gallery")
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
      }
        .onAppear { preferences.refreshLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in preferences.refreshLoginStatus() }
        .sheet(isPresented: Binding(get: { preferences.error != nil }, set: { if !$0 { preferences.error = nil } })) {
            GalleryPrompt(title: L("启动设置"), message: preferences.error ?? "", primary: L("好"), cancel: nil) { _ in
                preferences.error = nil
            }
        }
    }
}

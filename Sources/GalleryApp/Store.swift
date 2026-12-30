import AppKit
import Combine
import GalleryCore
import UniformTypeIdentifiers

struct ThemeImportReview: Identifiable {
    let id = UUID()
    let themes: [GalleryTheme]
}

@MainActor
final class GalleryStore: ObservableObject {
    @Published var theme: GalleryTheme
    @Published var selectedRole = ""
    @Published var selectedMotion: Motion = .normal
    @Published var frameDraft: FrameSequenceDraft?
    @Published var showingFrameDecision = false
    var frameDecision: FrameDecision?
    weak var editorWindow: NSWindow?
    @Published var message: String?
    @Published var importReview: ThemeImportReview?
    @Published private(set) var importing = false
    @Published private(set) var saveStatus = L("已保存在本机")
    @Published private(set) var library: [LibraryTheme] = []
    @Published private(set) var selectedThemeID: String
    @Published private(set) var activeThemeID: String?
    @Published private(set) var lastAppliedThemeID: String?
    @Published private(set) var switchingTheme = false
    @Published private(set) var mappingEditorOpen = false
    private var mappingEditors = Set<UUID>()
    private var switchCooldown = ThemeSwitchCooldown()
    private var pendingSwitchUnlock: DispatchWorkItem?
    let runtime: CursorRuntime
    let preferences = AppPreferences()
    private let root: URL
    private let preview: Bool
    private let selectionDefaults: Bool
    private let loadStoredTheme: @Sendable (URL) throws -> GalleryTheme
    private let themeReads = ThemeReadCache()
    private var pendingThemePreparation: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "Gallery.theme-files", qos: .utility)
    private var handledLaunch = false
    private var pendingSave: DispatchWorkItem?
    private var revision = 0
    private var thumbnailJobs = Set<String>()
    private var libraryRevision = 0
    private var orderRevision = 0
    private var deletingTheme = false
    private let trashThemeFile: (URL) throws -> URL
    private var subscriptions = Set<AnyCancellable>()
    private var pendingDockRefresh: DispatchWorkItem?
    private var indexURL: URL { root.appendingPathComponent("themes.json") }
    private func themeURL(_ id: String) -> URL { root.appendingPathComponent("Themes/" + id + ".gallery") }
    init(preview: Bool = false, rootURL: URL? = nil, legacyPointerScale: Double? = nil, runtime: CursorRuntime? = nil, manageApplicationLifecycle: Bool? = nil, trashThemeFile: ((URL) throws -> URL)? = nil) {
        self.runtime = runtime ?? CursorRuntime()
        let savedScale = legacyPointerScale ?? (rootURL == nil && !preview ? UserDefaults.standard.double(forKey: "pointerScale") : 1)
        let inheritedScale = savedScale.isFinite && (0.25...3).contains(savedScale) ? savedScale : 1
        let read: @Sendable (URL) throws -> GalleryTheme = { try ThemeFiles.load($0, legacyPointerScale: inheritedScale) }
        loadStoredTheme = read
        self.trashThemeFile = trashThemeFile ?? { url in
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            guard let result = trashed as URL? else { throw ThemeError.invalid(L("主题已移入废纸篓，但未能获取恢复位置。")) }
            return result
        }
        self.preview = preview
        // Custom libraries normally leave app preferences and Dock visibility
        // alone; isolated startup checks can explicitly exercise that lifecycle.
        selectionDefaults = !preview && (manageApplicationLifecycle ?? (rootURL == nil))
        root = rootURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Gallery")
        var loaded = Demo.makeTheme(), rows: [LibraryTheme] = [], selected = UUID().uuidString
        if !preview {
            if let index = try? ThemeLibrary.loadIndex(at: root.appendingPathComponent("themes.json")) { rows = index }
            if !rows.isEmpty {
                selected = rows.first(where: { $0.id == UserDefaults.standard.string(forKey: "currentThemeID") })?.id ?? rows[0].id
                if let saved = try? read(root.appendingPathComponent("Themes/" + selected + ".gallery")) { loaded = saved }
                else {
                    // Keep a damaged archive intact; opening the editor must
                    // never silently overwrite that user's only copy.
                    selected = UUID().uuidString; rows.append(LibraryTheme(id: selected, theme: loaded))
                }
            } else if let saved = try? read(root.appendingPathComponent("current.gallery")) { loaded = saved }
        }
        theme = loaded; selectedThemeID = selected; selectedRole = loaded.roles.first?.id ?? ""
        if rows.isEmpty { rows = [LibraryTheme(id: selected, theme: loaded)] }
        library = rows
        if selectionDefaults, let saved = UserDefaults.standard.string(forKey: "lastAppliedThemeID"),
           rows.contains(where: { $0.id == saved }) { lastAppliedThemeID = saved }
        if !preview { saveNow() }
    }
    func setPreviewTheme(_ theme: GalleryTheme) {
        self.theme = theme; selectedRole = theme.roles.first?.id ?? ""
        library = [ThemeLibrary.thumbnails(id: selectedThemeID, theme: theme, previous: nil)]
    }
    func handleLaunch() {
        guard !handledLaunch else { return }; handledLaunch = true
        runtime.setShakeEnabled(preferences.shakeToLocate)
        preferences.$fastClickFeedback.removeDuplicates().sink { [weak self] value in
            self?.runtime.setFastClickFeedback(value)
        }.store(in: &subscriptions)
        if selectionDefaults {
            runtime.$enabled.combineLatest(preferences.$hideDockIconWhileRunning)
                .map { $0 && $1 }.removeDuplicates().sink { [weak self] _ in
                    self?.refreshDockVisibility()
                }.store(in: &subscriptions)
            preferences.$shakeToLocate.removeDuplicates().sink { [weak self] value in
                self?.runtime.setShakeEnabled(value)
            }.store(in: &subscriptions)
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didUnhideNotification, NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                    self?.refreshDockVisibility()
                }.store(in: &subscriptions)
            }
        }
        if preferences.applyAtLaunch { applyLastUsedTheme() }
    }
    func refreshDockVisibility() {
        guard selectionDefaults else { return }
        // SwiftUI can restore the regular activation policy when reopening a
        // window. Reapply after that transaction, without a polling timer.
        let apply: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            let policy: NSApplication.ActivationPolicy = self.runtime.enabled && self.preferences.hideDockIconWhileRunning ? .accessory : .regular
            if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
            self.preferences.recordDockVisibility(hidden: NSApp.activationPolicy() == .accessory)
        }
        DispatchQueue.main.async(execute: apply)
        pendingDockRefresh?.cancel()
        let settled = DispatchWorkItem(block: apply); pendingDockRefresh = settled
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: settled)
    }
    var activeThemeName: String? {
        guard runtime.enabled, let activeThemeID else { return nil }
        return library.first(where: { $0.id == activeThemeID })?.localizedName
    }
    func isActiveTheme(_ id: String) -> Bool { runtime.enabled && activeThemeID == id }
    var editingActiveTheme: Bool { isActiveTheme(selectedThemeID) }
    // The settings sheet is shared by the gallery and every theme editor.
    // Browsing another theme must not lift its running-session lock.
    var canEditThemeDefaults: Bool { !runtime.enabled && !importing }
    var canEditSize: Bool { !editingActiveTheme && !importing }
    var canEditMapping: Bool { !editingActiveTheme && !importing }
    var canSwitchTheme: Bool { !switchingTheme && !mappingEditorOpen && !importing }
    func beginMappingEditor(_ id: UUID) -> Bool {
        guard canEditMapping, !hasFrameChanges else { return false }
        mappingEditors.insert(id); mappingEditorOpen = true; return true
    }
    func endMappingEditor(_ id: UUID) { mappingEditors.remove(id); mappingEditorOpen = !mappingEditors.isEmpty }
    private func beginThemeSwitch(_ action: ThemeSwitchCooldown.Action) -> Bool {
        let time = ProcessInfo.processInfo.systemUptime
        guard canSwitchTheme, switchCooldown.begin(action, at: time) else { return false }
        switchingTheme = true
        pendingSwitchUnlock?.cancel()
        let unlock = DispatchWorkItem { [weak self] in self?.switchingTheme = false }
        pendingSwitchUnlock = unlock; DispatchQueue.main.asyncAfter(deadline: .now() + max(0, switchCooldown.deadline - time), execute: unlock)
        return true
    }
    func stopTheme() {
        guard runtime.enabled, beginThemeSwitch(.deactivate) else { return }
        _ = runtime.stop()
    }
    func applyCurrentTheme() {
        guard canSwitchTheme else { return }
        if hasFrameChanges {
            confirmFrameChanges { [weak self] in self?.applyCurrentTheme() }
            return
        }
        if frameDraft != nil { discardFrameChanges() }
        saveNow(wait: true)
        guard saveStatus == L("已保存在本机") else { return }
        activate(theme, id: selectedThemeID)
    }
    func applyLastUsedTheme() {
        guard !runtime.enabled, canSwitchTheme, !runtime.hasRecovery,
              let id = lastAppliedThemeID, library.contains(where: { $0.id == id }) else { return }
        if id == selectedThemeID { applyCurrentTheme(); return }
        // The menu can resume A while the user is editing B. Do not navigate
        // the editor, change the current archive, or discard the current edit.
        importing = true
        loadLibraryTheme(id) { [weak self] result in
            guard let self else { return }
            self.importing = false
            guard !self.runtime.enabled, id == self.lastAppliedThemeID else { return }
            switch result {
            case .success(let saved): self.activate(saved, id: id)
            case .failure(let error): self.message = error.localizedDescription
            }
        }
    }
    private func activate(_ value: GalleryTheme, id: String) {
        guard !value.roles.isEmpty else { message = L("请先添加角色并完成配对。"); return }
        guard beginThemeSwitch(.activate), runtime.stop() else { return }
        runtime.start(value)
        activeThemeID = runtime.enabled ? id : nil
        guard runtime.enabled else { return }
        lastAppliedThemeID = id
        if selectionDefaults { UserDefaults.standard.set(id, forKey: "lastAppliedThemeID") }
    }
    var visibleRoles: [CursorRole] {
        var seen = Set<String>()
        return theme.roles.filter { seen.insert(theme.settingsFamily($0.id)).inserted }
    }
    var roleIndex: Int? { theme.roles.firstIndex { $0.id == selectedRole } }
    var clip: CursorClip? { roleIndex.flatMap { theme.roles[$0].clip(selectedMotion) } }
    private struct Geometry: Equatable {
        let hotX, hotY, width, height: Double
        init(_ clip: CursorClip) {
            hotX = clip.hotX; hotY = clip.hotY
            width = clip.width; height = clip.height
        }
        func restore(_ clip: inout CursorClip) {
            clip.hotX = hotX; clip.hotY = hotY
            clip.width = width; clip.height = height
        }
    }
    private struct GeometryTarget: Equatable {
        let theme, source: String
        let motion: Motion
        let variant: String?
    }
    private var geometryTarget: GeometryTarget? {
        guard let index = roleIndex else { return nil }
        return GeometryTarget(theme: selectedThemeID, source: theme.settingsFamily(selectedRole), motion: selectedMotion,
                              variant: theme.roles[index].selectedVariants[selectedMotion.rawValue])
    }
    private var geometryHistory: [(target: GeometryTarget, before: Geometry, after: Geometry)] = []
    var canUndoGeometry: Bool {
        guard !editingActiveTheme, let last = geometryHistory.last, let clip else { return false }
        return last.target == geometryTarget && last.after == Geometry(clip)
    }
    func undoGeometry() {
        guard canUndoGeometry, let last = geometryHistory.popLast() else { return }
        edit(recordGeometry: false) { last.before.restore(&$0) }
    }
    func edit(recordGeometry: Bool = true, _ action: (inout CursorClip) -> Void) {
        guard !editingActiveTheme, let index = roleIndex, var clip else { return }
        let before = Geometry(clip)
        action(&clip)
        if recordGeometry, before != Geometry(clip), let target = geometryTarget {
            if !canUndoGeometry { geometryHistory.removeAll() }
            geometryHistory.append((target, before, Geometry(clip)))
            if geometryHistory.count > 32 { geometryHistory.removeFirst() }
        }
        let key = selectedMotion.rawValue
        let role = theme.roles[index]
        let implicit = role.selectedVariants[key] == nil ? role.currentVariantID(for: selectedMotion) : nil
        theme.updateRoleSettings(for: role.id) { item in
            item.clips[key] = clip
            // Keep old imports without explicit IDs on the same version when
            // adjusting geometry while a frame draft is open.
            if let implicit, let index = item.variants[key]?.firstIndex(where: { $0.id == implicit }) {
                item.variants[key]?[index].clip = clip
            }
        }
        changed()
    }
    func setThemeCover(at index: Int) {
        guard !preview, !importing, let clip = framePreviewClip, clip.frames.indices.contains(index), theme.coverFrame != clip.frames[index] else { return }
        theme.coverFrame = clip.frames[index]; changed(); saveNow()
    }
    func resetThemeCover() {
        guard !preview, !importing, theme.coverFrame != nil else { return }
        theme.coverFrame = nil; changed(); saveNow()
    }
    @discardableResult func selectVariant(_ id: String, for motion: Motion) -> Bool {
        guard !editingActiveTheme, !hasFrameChanges, let index = roleIndex else { return false }
        discardFrameChanges()
        var role = theme.roles[index]; role.selectVariant(id, for: motion)
        copyVariants(role, motion: motion)
        changed()
        return true
    }
    struct AnimationDeletion: Identifiable {
        let id = UUID()
        let themeID: String
        let role: CursorRole
        let motion: Motion
        let preview: Data
        let wholeState: Bool
        var removesRole: Bool { wholeState && role.clips.count == 1 }
        var name: String {
            let selected = role.currentVariantID(for: motion)
            return role.variants[motion.rawValue]?.first { $0.id == selected }?.localizedName ?? L("当前素材")
        }
    }
    func requestVariantDeletion(frame: Int = 0) -> AnimationDeletion? {
        guard canEditFrames, !hasFrameChanges, let index = roleIndex, let clip,
              clip.frames.indices.contains(frame), theme.roles[index].hasMultipleVariants(for: selectedMotion) else { return nil }
        return AnimationDeletion(themeID: selectedThemeID, role: theme.roles[index], motion: selectedMotion,
                                 preview: clip.frames[frame], wholeState: false)
    }
    func requestStateRemoval(frame: Int) -> AnimationDeletion? {
        guard canEditFrames, let index = roleIndex, let clip = framePreviewClip,
              clip.frames.indices.contains(frame) else { return nil }
        return AnimationDeletion(themeID: selectedThemeID, role: theme.roles[index], motion: selectedMotion,
                                 preview: clip.frames[frame], wholeState: true)
    }
    @discardableResult func confirmDeletion(_ target: AnimationDeletion) -> Bool {
        if !target.wholeState { return deleteVariant(target) }
        guard let current = requestStateRemoval(frame: 0), current.themeID == target.themeID,
              current.motion == target.motion, current.role == target.role else { return false }
        return removeClip()
    }
    @discardableResult func deleteVariant(_ target: AnimationDeletion) -> Bool {
        guard !target.wholeState, let current = requestVariantDeletion(), current.themeID == target.themeID,
              current.motion == target.motion, current.role == target.role else { return false }
        var role = current.role
        guard role.removeCurrentVariant(for: current.motion) else { return false }
        copyVariants(role, motion: current.motion)
        discardFrameChanges()
        geometryHistory.removeAll()
        changed()
        return true
    }
    private func copyVariants(_ role: CursorRole, motion: Motion) {
        let key = motion.rawValue
        theme.updateRoleSettings(for: role.id) {
            $0.clips[key] = role.clips[key]
            $0.variants[key] = role.variants[key]
            $0.selectedVariants[key] = role.selectedVariants[key]
        }
    }
    @discardableResult
    func addVariant(_ clip: CursorClip, name: String, for motion: Motion) throws -> Bool {
        guard !editingActiveTheme, !importing, !hasFrameChanges else { return false }
        try ThemeLibrary.addVariant(clip, name: name, for: motion, to: selectedRole, in: &theme)
        changed()
        return true
    }
    func importVariant() -> Bool {
        guard !editingActiveTheme else { return false }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image, .data]; panel.allowsMultipleSelection = false
        panel.message = L("为「\(selectedMotion.title)」添加另一套素材，保留已有版本。支持 PNG、GIF、CUR、ANI。")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            return try addVariant(AnimationImport.read(url), name: url.lastPathComponent, for: selectedMotion)
        } catch {
            message = error.localizedDescription
            return false
        }
    }
    func createClip() {
        guard !editingActiveTheme, selectedMotion != .normal, let index = roleIndex,
              var normal = theme.roles[index].clip(.normal) else { return }
        // A newly created animation owns its own baseline.
        normal.originalFrames = nil
        normal.frameNumbers = nil
        normal.lastAssignedFrameNumber = nil
        let key = selectedMotion.rawValue
        theme.updateRoleSettings(for: theme.roles[index].id) { $0.clips[key] = normal }
        changed()
    }
    @discardableResult func removeClip() -> Bool {
        guard canEditFrames, clip != nil else { return false }
        var candidate = theme
        do {
            let removed = try candidate.removeState(selectedMotion, from: selectedRole)
            guard commitFrameTheme(candidate) else { return false }
            discardFrameChanges()
            geometryHistory.removeAll()
            if removed {
                selectedRole = theme.roles.first?.id ?? ""
                selectedMotion = .normal
            }
            return true
        } catch { message = error.localizedDescription; return false }
    }
    private func refreshEntry() {
        if let index = library.firstIndex(where: { $0.id == selectedThemeID }) {
            let old = library[index]
            var updated = LibraryTheme(id: selectedThemeID, theme: theme)
            updated.cover = old.cover; updated.coverKey = old.coverKey
            for i in updated.roles.indices {
                if let previous = old.roles.first(where: { $0.id == updated.roles[i].id }) {
                    updated.roles[i].thumbnail = previous.thumbnail; updated.roles[i].thumbnailKey = previous.thumbnailKey
                }
            }
            if updated != old { library[index] = updated }
        }
    }
    func changed() {
        revision += 1; refreshEntry(); pendingSave?.cancel()
        if saveStatus != L("正在保存…") { saveStatus = L("正在保存…") }
        let task = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        pendingSave = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: task)
    }
    func saveIfNeeded() {
        if pendingSave != nil || saveStatus != L("已保存在本机") { saveNow() }
    }
    func prepareTheme(_ id: String) {
        cancelThemePreparation()
        guard id != selectedThemeID, library.contains(where: { $0.id == id }) else { return }
        let url = themeURL(id), read = loadStoredTheme, cache = themeReads
        let task = DispatchWorkItem {
            guard cache.canPrepare(url) else { return }
            _ = try? cache.load(url, read: read)
        }
        pendingThemePreparation = task
        saveQueue.asyncAfter(deadline: .now() + 0.08, execute: task)
    }
    func cancelThemePreparation() { pendingThemePreparation?.cancel(); pendingThemePreparation = nil }
    func saveNow(wait: Bool = false) { persist(wait: wait, frameCandidate: nil) }
    func commitFrameTheme(_ candidate: GalleryTheme) -> Bool {
        if preview { theme = candidate; return true }
        persist(wait: true, frameCandidate: candidate)
        return saveStatus == L("已保存在本机")
    }
    private func persist(wait: Bool, frameCandidate: GalleryTheme?) {
        guard !preview, !deletingTheme else { return }
        pendingSave?.cancel(); pendingSave = nil; refreshEntry(); revision += 1
        let version = revision, snapshot = frameCandidate ?? theme, rows = library, id = selectedThemeID
        let destination = themeURL(id), root = self.root, cache = themeReads
        if selectionDefaults { UserDefaults.standard.set(id, forKey: "currentThemeID") }
        let write = {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if frameCandidate != nil { try CursorImages.validateResources(snapshot) }
            let bytes = try ThemeFiles.encoded(snapshot)
            let row = ThemeLibrary.thumbnails(id: id, theme: snapshot, previous: rows.first { $0.id == id })
            var updatedRows = rows
            if let index = updatedRows.firstIndex(where: { $0.id == id }) { updatedRows[index] = row }
            let index = root.appendingPathComponent("themes.json")
            let compatibility = root.appendingPathComponent("current.gallery")
            if frameCandidate != nil {
                // The theme file is the commit point. A failed write must
                // leave the saved sequence and the editable draft intact.
                let priorIndex = try ThemeFiles.libraryData(at: index)
                let priorCopy = try ThemeFiles.libraryData(at: compatibility)
                try ThemeLibrary.saveIndex(updatedRows, at: index)
                do {
                    try bytes.write(to: compatibility, options: .atomic)
                    try bytes.write(to: destination, options: .atomic)
                } catch {
                    try? priorIndex.write(to: index, options: .atomic)
                    try? priorCopy.write(to: compatibility, options: .atomic)
                    throw error
                }
            } else {
                try bytes.write(to: destination, options: .atomic)
                try ThemeLibrary.saveIndex(updatedRows, at: index)
                try bytes.write(to: compatibility, options: .atomic)
            }
            cache.remember(snapshot, at: destination)
            return row
        }
        if wait {
            do {
                let row = try saveQueue.sync(execute: write)
                if let frameCandidate { theme = frameCandidate; refreshEntry() }
                mergeThumbnails(row); saveStatus = L("已保存在本机")
            }
            catch { saveStatus = L("保存失败"); message = error.localizedDescription }
        } else {
            saveQueue.async { [weak self] in
                let result = Result { try write() }
                DispatchQueue.main.async {
                    guard let self, self.revision == version else { return }
                    switch result {
                    case .success(let row): self.mergeThumbnails(row); self.saveStatus = L("已保存在本机")
                    case .failure(let error): self.saveStatus = L("保存失败"); self.message = error.localizedDescription
                    }
                }
            }
        }
    }
    private func mergeThumbnails(_ row: LibraryTheme) {
        guard let index = library.firstIndex(where: { $0.id == row.id }) else { return }
        var updated = library[index]
        updated.appearance = row.appearance
        updated.cover = row.cover; updated.coverKey = row.coverKey
        for i in updated.roles.indices {
            if let source = row.roles.first(where: { $0.id == updated.roles[i].id }) {
                updated.roles[i].thumbnail = source.thumbnail
                updated.roles[i].thumbnailKey = source.thumbnailKey
            }
        }
        if library[index] != updated { library[index] = updated }
    }
    func ensureThumbnails(_ id: String) {
        guard !preview, let entry = library.first(where: { $0.id == id }), ThemeLibrary.needsThumbnails(entry), !thumbnailJobs.contains(id) else { return }
        if id == selectedThemeID { saveNow(); return }
        thumbnailJobs.insert(id)
        let url = themeURL(id), capturedLibrary = libraryRevision, capturedRevision = revision, read = loadStoredTheme
        saveQueue.async { [weak self] in
            let row = (try? read(url)).map { ThemeLibrary.thumbnails(id: id, theme: $0, previous: entry) }
            DispatchQueue.main.async {
                guard let self else { return }; self.thumbnailJobs.remove(id)
                guard capturedLibrary == self.libraryRevision, self.library.contains(where: { $0.id == id }) else { return }
                guard id != self.selectedThemeID || capturedRevision == self.revision else { return }
                if let row {
                    self.mergeThumbnails(row)
                    let rows = self.library, url = self.indexURL
                    self.saveQueue.async { try? ThemeLibrary.saveIndex(rows, at: url) }
                }
            }
        }
    }
    /// The array order is the persisted gallery order. Do not reload/apply a
    /// theme or rewrite its animation archive just to move a card.
    func moveTheme(_ id: String, to destination: Int) {
        guard !preview, !importing, library.indices.contains(destination),
              let source = library.firstIndex(where: { $0.id == id }), source != destination else { return }
        var ids = library.map(\.id)
        let moved = ids.remove(at: source)
        ids.insert(moved, at: destination)
        reorderThemes(ids)
    }
    func reorderThemes(_ ids: [String]) {
        let previousIDs = library.map(\.id)
        guard !preview, !importing, ids != previousIDs, ids.count == library.count,
              Set(ids).count == ids.count, Set(ids) == Set(previousIDs) else { return }
        let entries = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        let rows = ids.compactMap { entries[$0] }
        library = rows; orderRevision += 1
        let snapshot = rows, version = orderRevision, index = indexURL
        saveQueue.async { [weak self] in
            let result = Result { try ThemeLibrary.saveIndex(snapshot, at: index) }
            DispatchQueue.main.async {
                guard let self, self.orderRevision == version else { return }
                if case .failure(let error) = result {
                    if self.library.map(\.id) == snapshot.map(\.id) {
                        let positions = Dictionary(uniqueKeysWithValues: previousIDs.enumerated().map { ($0.element, $0.offset) })
                        self.library.sort { (positions[$0.id] ?? Int.max) < (positions[$1.id] ?? Int.max) }
                    }
                    self.message = L("主题顺序保存失败：\(error.localizedDescription)")
                }
            }
        }
    }
    func selectTheme(_ id: String, role: String? = nil, activate: Bool = false) {
        guard !importing, !activate || canSwitchTheme else { return }
        if id != selectedThemeID || role != nil {
            if hasFrameChanges {
                confirmFrameChanges { [weak self] in self?.selectTheme(id, role: role, activate: activate) }
                return
            }
            if frameDraft != nil { discardFrameChanges() }
        }
        if id == selectedThemeID {
            if let role { selectedRole = role }
            if activate { applyCurrentTheme() }; return
        }
        guard !importing, library.contains(where: { $0.id == id }) else { return }
        cancelThemePreparation(); saveIfNeeded(); importing = true
        let url = themeURL(id), read = loadStoredTheme, cache = themeReads, compatibility = root.appendingPathComponent("current.gallery")
        saveQueue.async(qos: .userInitiated) { [weak self] in
            let result = Result {
                let theme = try cache.load(url, read: read)
                // Preserve the legacy current-theme file without re-encoding
                // all images and aliases when navigation did not edit them.
                try ThemeFiles.libraryData(at: url).write(to: compatibility, options: .atomic)
                return theme
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.importing = false
                // The save and load use the same serial queue; its save-result
                // callback reaches the main queue before this callback.
                guard self.saveStatus == L("已保存在本机") else { return }
                switch result {
                case .success(let theme):
                    self.theme = theme; self.selectedThemeID = id
                    self.selectedRole = role ?? theme.roles.first?.id ?? ""; self.selectedMotion = .normal
                    if self.selectionDefaults { UserDefaults.standard.set(id, forKey: "currentThemeID") }
                    if activate { self.applyCurrentTheme() }
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
    func loadLibraryTheme(_ id: String, completion: @escaping (Result<GalleryTheme, Error>) -> Void) {
        guard library.contains(where: { $0.id == id }) else {
            completion(.failure(ThemeError.invalid(L("找不到目标主题。")))); return
        }
        if id == selectedThemeID { completion(.success(theme)); return }
        let url = themeURL(id), read = loadStoredTheme, cache = themeReads
        saveQueue.async {
            let result = Result { try cache.load(url, read: read) }
            DispatchQueue.main.async { completion(result) }
        }
    }
    func deleteTheme(_ id: String) {
        guard !preview, !importing, let removed = library.first(where: { $0.id == id }) else { return }
        saveNow(wait: true)
        guard saveStatus == L("已保存在本机") else { return }
        if isActiveTheme(id), !runtime.stop() { return }
        if activeThemeID == id { activeThemeID = nil }
        // Drain previous writes before taking the file out of the library.
        // Invalidate delayed thumbnail callbacks so none can restore an old
        // directory index after the deletion commits.
        libraryRevision += 1; revision += 1; importing = true; deletingTheme = true
        let previousRows = library, previousTheme = theme, previousID = selectedThemeID
        let root = self.root, source = themeURL(id), trash = trashThemeFile, read = loadStoredTheme
        saveQueue.async { [weak self] in
            let result = Result { () -> (GalleryTheme, String, [LibraryTheme]) in
                var rows = previousRows.filter { $0.id != id }
                let selected: String, next: GalleryTheme
                if previousID != id { selected = previousID; next = previousTheme }
                else if let first = rows.first {
                    selected = first.id
                    next = try read(root.appendingPathComponent("Themes/" + first.id + ".gallery"))
                } else {
                    next = Demo.makeTheme()
                    let row = ThemeLibrary.thumbnails(id: UUID().uuidString, theme: next, previous: nil)
                    selected = row.id; rows = [row]
                }
                let index = root.appendingPathComponent("themes.json"), compatibility = root.appendingPathComponent("current.gallery")
                let oldIndex = try ThemeFiles.libraryData(at: index), oldCompatibility = try ThemeFiles.libraryData(at: compatibility)
                let fallbackURL = root.appendingPathComponent("Themes/" + selected + ".gallery")
                let createsFallback = !FileManager.default.fileExists(atPath: fallbackURL.path)
                // Trash is recoverable through Finder. Keep its returned URL
                // so a failed index write can also roll back the move.
                let trashed = try trash(source)
                do {
                    let bytes = try ThemeFiles.encoded(next)
                    if createsFallback { try bytes.write(to: fallbackURL, options: .atomic) }
                    try bytes.write(to: compatibility, options: .atomic)
                    try ThemeLibrary.saveIndex(rows, at: index)
                } catch {
                    try? oldIndex.write(to: index, options: .atomic)
                    try? oldCompatibility.write(to: compatibility, options: .atomic)
                    if createsFallback { try? FileManager.default.removeItem(at: fallbackURL) }
                    do { try FileManager.default.moveItem(at: trashed, to: source) }
                    catch { throw ThemeError.invalid(L("删除未完成，主题备份位于废纸篓：\(trashed.lastPathComponent)。请重新导入该文件。")) }
                    throw error
                }
                return (next, selected, rows)
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.deletingTheme = false; self.importing = false
                switch result {
                case .success(let (next, selected, rows)):
                    self.library = rows; self.theme = next; self.selectedThemeID = selected
                    if previousID == id { self.selectedRole = next.roles.first?.id ?? ""; self.selectedMotion = .normal }
                    if self.lastAppliedThemeID == id { self.lastAppliedThemeID = nil }
                    if self.selectionDefaults {
                        UserDefaults.standard.set(selected, forKey: "currentThemeID")
                        if UserDefaults.standard.string(forKey: "lastAppliedThemeID") == id { UserDefaults.standard.removeObject(forKey: "lastAppliedThemeID") }
                    }
                    self.saveStatus = L("已保存在本机")
                    self.message = L("已删除「\(removed.name)」并移入废纸篓。需要找回时，可取出 .gallery 文件重新导入。")
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
    private func installTheme(_ input: GalleryTheme) {
        saveNow()
        var theme = input
        let existing = Set(library.map(\.name)); var suffix = 2
        while existing.contains(theme.name) { theme.name = input.name + " (\(suffix))"; suffix += 1 }
        let row = LibraryTheme(theme: theme)
        libraryRevision += 1
        library.append(row); self.theme = theme; selectedThemeID = row.id
        selectedRole = theme.roles.first?.id ?? ""; selectedMotion = .normal; changed()
    }
    func openTheme() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.item]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = true
        panel.message = L("支持最高 2 GB 的 ZIP、含光标的 .NET／单文件／Inno Setup EXE，以及 CUR、ANI、光标文件夹、INF、Gallery／Mousecape 主题。多套素材可先勾选；仅提取光标，原文件不会改动。"); panel.prompt = L("导入")
        guard panel.runModal() == .OK, let url = panel.url else { return }; importURL(url)
    }
    func importURL(_ url: URL) {
        guard !importing, importReview == nil else { return }
        if hasFrameChanges {
            confirmFrameChanges { [weak self] in self?.importURL(url) }
            return
        }
        if frameDraft != nil { discardFrameChanges() }
        let ext = url.pathExtension.lowercased()
        let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        guard directory || ["gallery", "cape", "zip", "exe", "inf", "cur", "ani"].contains(ext) else { message = L("请选择主题文件、CUR／ANI 光标、素材文件夹、INF、ZIP 或 EXE 安装器。"); return }
        importing = true; saveStatus = L("正在导入主题…")
        let scoped = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () -> [GalleryTheme] in
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return !directory && (ext == "gallery" || ext == "cape") ? [try ThemeFiles.load(url)] : try WindowsThemeImport.candidates(url)
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.importing = false
                switch result {
                case .success(let imported):
                    if imported.count > 1 || imported.contains(where: ImportSelection.hasAlternatives) {
                        self.importReview = ThemeImportReview(themes: imported); self.saveStatus = L("等待选择导入素材")
                    } else if let theme = imported.first {
                        self.installTheme(theme)
                        self.message = L("已加入主题橱窗。打开卡片可编辑角色；在主题菜单中选择「使用此主题」启用。")
                    }
                case .failure(let error): self.message = error.localizedDescription; self.saveStatus = L("导入失败")
                }
            }
        }
    }
    func cancelImportReview() {
        importReview = nil
        if saveStatus == L("等待选择导入素材") { saveStatus = L("已保存在本机") }
    }
    func confirmImportReview(_ inputs: [GalleryTheme]) {
        guard !importing, !inputs.isEmpty, library.count + inputs.count <= 200 else {
            message = L("请至少选择一套主题；主题目录最多保留 200 套。"); return
        }
        saveNow(); importReview = nil; importing = true; libraryRevision += 1
        var names = Set(library.map(\.name))
        let imports = inputs.map { input -> (GalleryTheme, LibraryTheme) in
            var value = input, suffix = 2
            while names.contains(value.name) { value.name = input.name + " (\(suffix))"; suffix += 1 }
            names.insert(value.name); return (value, LibraryTheme(theme: value))
        }
        let rows = library, root = self.root, index = indexURL
        saveQueue.async { [weak self] in
            let result = Result { () -> [LibraryTheme] in
                let oldIndex = try ThemeFiles.libraryData(at: index)
                let compatibility = root.appendingPathComponent("current.gallery")
                let oldCurrent = try? ThemeFiles.libraryData(at: compatibility)
                var created: [URL] = [], added: [LibraryTheme] = []
                do {
                    for (theme, row) in imports {
                        let url = root.appendingPathComponent("Themes/" + row.id + ".gallery")
                        try ThemeFiles.save(theme, to: url); created.append(url)
                        added.append(ThemeLibrary.thumbnails(id: row.id, theme: theme, previous: nil))
                    }
                    try ThemeLibrary.saveIndex(rows + added, at: index)
                    try ThemeFiles.libraryData(at: created[0]).write(to: compatibility, options: .atomic)
                    return added
                } catch {
                    for url in created { try? FileManager.default.removeItem(at: url) }
                    try? oldIndex.write(to: index, options: .atomic)
                    if let oldCurrent { try? oldCurrent.write(to: compatibility, options: .atomic) }
                    throw error
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.importing = false
                switch result {
                case .success(let added):
                    self.library = rows + added; self.theme = imports[0].0; self.selectedThemeID = added[0].id
                    self.selectedRole = self.theme.roles.first?.id ?? ""; self.selectedMotion = .normal; self.saveStatus = L("已保存在本机")
                    if self.selectionDefaults { UserDefaults.standard.set(added[0].id, forKey: "currentThemeID") }
                    self.message = L("已导入所选 \(added.count) 套主题。")
                case .failure(let error): self.message = error.localizedDescription; self.saveStatus = L("导入失败")
                }
            }
        }
    }
    func setThemeScale(_ value: Double) {
        guard canEditSize, value.isFinite else { return }
        let value = themeScaleLimits.clamp(value)
        guard theme.pointerScale != value else { return }
        theme.pointerScale = value
        changed()
    }
    var themeScaleLimits: CursorScaleLimits { CursorScaleLimits(roles: theme.roles, appearance: theme.appearance, themeScale: theme.pointerScale) }
    func roleScaleLimits(_ id: String) -> CursorScaleLimits {
        CursorScaleLimits(roles: theme.roles, appearance: theme.appearance, themeScale: theme.pointerScale, roleID: id)
    }
    func addRole(name: String, clips: [Motion: CursorClip], to themeID: String) throws -> String {
        guard selectedThemeID == themeID, !importing else {
            throw ThemeError.invalid(L("浏览的主题已改变，请重新打开映射窗口。"))
        }
        guard canEditMapping else { throw ThemeError.invalid(L("请先停用主题，再编辑映射。")) }
        let id = try theme.addUnassignedRole(name: name, clips: clips)
        saveNow()
        return id
    }
    func applyMapping(_ mapping: ThemeMapping, to themeID: String, deleteUnused: Bool) throws {
        guard selectedThemeID == themeID, !importing else {
            throw ThemeError.invalid(L("浏览的主题已改变，请重新打开映射窗口。"))
        }
        guard canEditMapping else { throw ThemeError.invalid(L("请先停用主题，再编辑映射。")) }
        let updated = try mapping.applying(to: theme, deleteUnused: deleteUnused)
        guard updated != theme else { return }
        let material = theme.settingsFamily(selectedRole)
        theme = updated
        selectedRole = theme.roles.first(where: { theme.settingsFamily($0.id) == material })?.id ?? theme.roles.first?.id ?? ""
        changed(); saveNow()
    }
    func setRoleScale(_ value: Double, for identifier: String? = nil) {
        guard canEditSize, value.isFinite, let index = theme.roles.firstIndex(where: { $0.id == (identifier ?? selectedRole) }) else { return }
        let family = theme.settingsFamily(theme.roles[index].id), value = roleScaleLimits(theme.roles[index].id).clamp(value)
        guard theme.roles.contains(where: { theme.settingsFamily($0.id) == family && $0.scale != value }) else { return }
        theme.updateRoleSettings(for: theme.roles[index].id) { $0.scale = value }
        changed()
    }
    func setRoleIdleDelay(_ value: Double?, for identifier: String) {
        guard value == nil || (value!.isFinite && (1...600).contains(value!)) else { return }
        let family = theme.settingsFamily(identifier)
        guard theme.roles.contains(where: { theme.settingsFamily($0.id) == family && $0.idleDelayOverride != value }) else { return }
        theme.updateRoleSettings(for: identifier) { $0.idleDelayOverride = value }
        if activeThemeID == selectedThemeID { runtime.setRoleIdleDelay(value, for: identifier) }
        changed()
    }
    func setDefaultIdleDelay(_ value: Double) {
        guard canEditThemeDefaults, value.isFinite else { return }
        let delay = min(600, max(1, value.rounded()))
        guard theme.idleDelay != delay else { return }
        theme.idleDelay = delay; changed()
    }
    func setAppearance(_ value: CursorAppearance) {
        guard canEditThemeDefaults, theme.appearance != value else { return }
        theme.appearance = value; changed()
    }
    func setIdleEnabled(_ value: Bool) {
        guard canEditThemeDefaults, theme.idleEnabled != value else { return }
        theme.idleEnabled = value; changed()
    }
    func setClickEnabled(_ value: Bool) {
        guard canEditThemeDefaults, theme.clickEnabled != value else { return }
        theme.clickEnabled = value; changed()
    }
    func setAppExcluded(_ id: String, excluded: Bool) {
        guard canEditThemeDefaults, theme.excludedBundleIDs.contains(id) != excluded else { return }
        if excluded { theme.excludedBundleIDs.append(id) }
        else { theme.excludedBundleIDs.removeAll { $0 == id } }
        changed()
    }
    func setPixelArt(_ value: Bool) {
        guard !editingActiveTheme, theme.appearance.pixelArt != value else { return }
        theme.appearance.pixelArt = value; changed()
    }
    func exportTheme(cape: Bool = false) { exportTheme(selectedThemeID, cape: cape) }
    func exportTheme(_ id: String, cape: Bool = false) {
        guard !importing else { return }
        loadLibraryTheme(id) { [weak self] result in
            guard let self else { return }
            do {
                let snapshot = try result.get()
                let panel = NSSavePanel()
                panel.nameFieldStringValue = snapshot.name + (cape ? ".cape" : ".gallery")
                panel.message = cape ? L("导出常态光标供 Mousecape 使用；交互动画请保存为 Gallery 主题。") : L("保存包含全部动画和交互设置的主题。")
                guard panel.runModal() == .OK, let url = panel.url else { return }
                if cape { try ThemeFiles.exportCape(snapshot, to: url) } else { try ThemeFiles.save(snapshot, to: url) }
            } catch { self.message = error.localizedDescription }
        }
    }
    func renameTheme(_ id: String, to input: String) {
        guard !importing, library.contains(where: { $0.id == id }) else { return }
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { message = L("主题名称不能为空。"); return }
        if id == selectedThemeID { theme.name = name; changed(); return }
        saveNow(); libraryRevision += 1; revision += 1; importing = true
        let rows = library, destination = themeURL(id), index = indexURL, read = loadStoredTheme
        saveQueue.async { [weak self] in
            let result = Result { () -> LibraryTheme in
                let original = try ThemeFiles.libraryData(at: destination), originalIndex = try ThemeFiles.libraryData(at: index)
                var theme = try read(destination); theme.name = name
                let row = ThemeLibrary.thumbnails(id: id, theme: theme, previous: rows.first { $0.id == id })
                var updated = rows
                if let i = updated.firstIndex(where: { $0.id == id }) { updated[i] = row }
                do {
                    try ThemeFiles.save(theme, to: destination)
                    try ThemeLibrary.saveIndex(updated, at: index)
                } catch {
                    try? original.write(to: destination, options: .atomic)
                    try? originalIndex.write(to: index, options: .atomic)
                    throw error
                }
                return row
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.importing = false
                switch result {
                case .success(let row):
                    if let i = self.library.firstIndex(where: { $0.id == id }) { self.library[i] = row }
                    self.saveStatus = L("已保存在本机")
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
    @discardableResult
    func importFrames(appendingAt selected: Int? = nil) -> Int? {
        guard canEditFrames else { return nil }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image, .data]; panel.allowsMultipleSelection = true
        panel.message = L("选择 PNG 帧序列、GIF、CUR 或 ANI；多文件按文件名排序。")
        guard panel.runModal() == .OK else { return nil }
        do {
            guard let index = roleIndex else { return nil }
            if let selected, let existing = framePreviewClip {
                let result = try AnimationImport.sequence(panel.urls, appendingTo: existing)
                return editFrames(.append(Array(result.frames.dropFirst(existing.frames.count))), at: selected)
            }
            guard selected == nil, clip == nil else { return nil }
            var result = try AnimationImport.sequence(panel.urls)
            let firstURL = panel.urls.min { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let cursor = ["cur", "ani"].contains(firstURL?.pathExtension.lowercased() ?? "")
            if let normal = theme.roles[index].clip(.normal) {
                result.hotX = cursor ? result.hotX / result.width * normal.width : normal.hotX
                result.hotY = cursor ? result.hotY / result.height * normal.height : normal.hotY
                result.width = normal.width
                result.height = normal.height
            }
            try result.validate()
            let key = selectedMotion.rawValue
            theme.updateRoleSettings(for: theme.roles[index].id) { $0.clips[key] = result }
            changed()
            return 0
        } catch { message = error.localizedDescription; return nil }
    }
    func resetDemo() { installTheme(Demo.makeTheme()) }
}

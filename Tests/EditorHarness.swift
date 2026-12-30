import AppKit
import GalleryCore

@main @MainActor
struct EditorHarness {
    static func verify(_ value: Bool, _ reason: String) throws {
        if !value { throw ThemeError.invalid(reason) }
    }
    static func waitFor(_ store: GalleryStore) throws {
        let end = Date().addingTimeInterval(10)
        while store.importing && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try verify(!store.importing, "目录操作超时")
    }
    static func checkPixelAppearance(at root: URL, role: CursorRole) throws {
        let folder = root.appendingPathComponent("Themes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let themes = ["Pixel A", "Smooth B"].map { GalleryTheme(name: $0, roles: [role]) }
        let rows = themes.map { ThemeLibrary.thumbnails(id: UUID().uuidString, theme: $0, previous: nil) }
        for (theme, row) in zip(themes, rows) { try ThemeFiles.save(theme, to: folder.appendingPathComponent(row.id + ".gallery")) }
        try ThemeLibrary.saveIndex(rows, at: root.appendingPathComponent("themes.json"))
        let store = GalleryStore(rootURL: root); store.saveNow(wait: true)
        let original = store.theme.roles
        store.setPixelArt(true); store.saveNow(wait: true)
        let saved = try ThemeFiles.load(folder.appendingPathComponent(rows[0].id + ".gallery"))
        let index = try ThemeLibrary.loadIndex(at: root.appendingPathComponent("themes.json"))
        try verify(saved.appearance.pixelArt && saved.appearance.smoothEdges && !saved.appearance.effectiveSmoothEdges && saved.roles == original,
            "像素开关未保存、改变了源素材或清除了原来的平滑选择")
        try verify(index[0].appearance == saved.appearance && index[0].coverKey != rows[0].coverKey && index[0].roles[0].thumbnailKey != rows[0].roles[0].thumbnailKey,
            "像素开关未刷新封面、角色预览或目录的渲染规则")
        store.selectTheme(rows[1].id); try waitFor(store)
        try verify(!store.theme.appearance.pixelArt && store.theme.appearance.effectiveSmoothEdges, "像素规则串到另一个主题")
        store.selectTheme(rows[0].id); try waitFor(store)
        try verify(store.theme.appearance == saved.appearance, "切换主题丢失像素设置")
        store.setPixelArt(false); store.saveNow(wait: true)
        try verify(store.library[0].coverKey == rows[0].coverKey, "关闭像素风格后未恢复原来的平滑预览")
        // Exercise the actual deferred UI save, rather than just saveNow(wait:).
        store.setPixelArt(true)
        let until = Date().addingTimeInterval(5)
        while store.saveStatus != L("已保存在本机") && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try verify(store.saveStatus == L("已保存在本机") && store.library[0].coverKey == index[0].coverKey && store.library[0].roles[0].thumbnailKey == index[0].roles[0].thumbnailKey,
            "自动保存后橱窗或角色预览没有及时刷新")
        store.setPixelArt(false); store.saveIfNeeded()
        store.selectTheme(rows[1].id); try waitFor(store)
        let latest = try ThemeLibrary.loadIndex(at: root.appendingPathComponent("themes.json"))
        try verify(store.library[0].coverKey == rows[0].coverKey && latest[0].coverKey == rows[0].coverKey && latest[0].appearance?.pixelArt == false,
            "更改后立即返回目录或切换主题丢失了刚保存的预览")
        print("PASS per-theme pixel persistence, source isolation, deferred preview refresh and immediate navigation")
    }
    static func checkThemeSizes(at root: URL, role: CursorRole) throws {
        let themes = root.appendingPathComponent("Themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        let a = GalleryTheme(name: "A", roles: [role]), b = GalleryTheme(name: "B", roles: [role])
        let rows = [LibraryTheme(theme: a), LibraryTheme(theme: b)]
        func legacyFile(_ theme: GalleryTheme, at url: URL) throws {
            try ThemeFiles.save(theme, to: url)
            var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            json.removeValue(forKey: "pointerScale")
            try JSONSerialization.data(withJSONObject: json).write(to: url)
        }
        for (theme, row) in zip([a, b], rows) { try legacyFile(theme, at: themes.appendingPathComponent(row.id + ".gallery")) }
        try ThemeLibrary.saveIndex(rows, at: root.appendingPathComponent("themes.json"))
        let store = GalleryStore(rootURL: root, legacyPointerScale: 1.86); store.saveNow(wait: true)
        try verify(store.theme.pointerScale == 1.86, "旧全局大小未初始化当前主题")
        store.setThemeScale(1.4); store.saveNow(wait: true)
        store.selectTheme(rows[1].id); try waitFor(store)
        try verify(store.theme.pointerScale == 1.86, "未打开旧主题的初始大小随其他主题改变")
        store.setThemeScale(0.8); store.saveNow(wait: true)
        store.selectTheme(rows[0].id); try waitFor(store)
        try verify(store.theme.pointerScale == 1.4 && store.theme.roles == a.roles, "切换主题丢失整体大小或改变了角色素材")
        store.setThemeScale(1); store.saveNow(wait: true)
        store.selectTheme(rows[1].id); try waitFor(store)
        store.setThemeScale(.nan)
        try verify(store.theme.pointerScale == 0.8, "还原或非法值改变了另一主题的大小")
        let oldImport = root.appendingPathComponent("external.gallery")
        try legacyFile(a, at: oldImport)
        store.importURL(oldImport); try waitFor(store); store.saveNow(wait: true)
        try verify(store.theme.pointerScale == 1, "新导入的无大小主题继承了旧全局大小")
        store.setThemeScale(2.3); store.saveNow(wait: true)
        let importedID = store.selectedThemeID
        let reopened = GalleryStore(rootURL: root, legacyPointerScale: 2.9); reopened.saveNow(wait: true)
        for (id, value) in [(rows[0].id, 1.0), (rows[1].id, 0.8), (importedID, 2.3)] {
            reopened.selectTheme(id); try waitFor(reopened)
            try verify(reopened.theme.pointerScale == value, "重新打开主题后大小未独立保存")
        }
        reopened.setThemeScale(0.25); reopened.setRoleScale(0.25); reopened.saveNow(wait: true)
        let smallest = try ThemeFiles.load(root.appendingPathComponent("Themes/" + reopened.selectedThemeID + ".gallery"))
        try verify(smallest.pointerScale == 0.25 && smallest.roles[0].scale == 0.25, "25% 大小未独立保存")
        print("PASS independent theme size, 25% bounds, reset, legacy migration and external import")
    }
    static func checkThemeOrder(at root: URL, role: CursorRole) throws {
        let folder = root.appendingPathComponent("Themes"), index = root.appendingPathComponent("themes.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let themes = ["A", "B", "C"].map { GalleryTheme(name: $0, roles: [role]) }
        let rows = themes.map { LibraryTheme(theme: $0) }, ids = rows.map(\.id)
        for (theme, row) in zip(themes, rows) { try ThemeFiles.save(theme, to: folder.appendingPathComponent(row.id + ".gallery")) }
        try ThemeLibrary.saveIndex(rows, at: index)
        let store = GalleryStore(rootURL: root); store.saveNow(wait: true)
        let selected = store.selectedThemeID, original = store.theme
        let originalFiles = try ids.map { try Data(contentsOf: folder.appendingPathComponent($0 + ".gallery")) }
        func persisted(_ order: [String]) throws {
            let until = Date().addingTimeInterval(5)
            while (try? ThemeLibrary.loadIndex(at: index).map(\.id)) != order && Date() < until {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            try verify(try ThemeLibrary.loadIndex(at: index).map(\.id) == order, "主题顺序未落盘或被旧保存覆盖")
        }
        store.moveTheme(ids[0], to: 2); try persisted([ids[1], ids[2], ids[0]])
        store.moveTheme(ids[0], to: 0); store.moveTheme(ids[2], to: 1)
        let expected = [ids[0], ids[2], ids[1]]
        try persisted(expected)
        store.reorderThemes([ids[1], ids[0], ids[2]]); try persisted([ids[1], ids[0], ids[2]])
        store.reorderThemes(expected); try persisted(expected)
        store.reorderThemes([ids[0], ids[0], ids[1]])
        store.reorderThemes(Array(expected.dropLast()))
        store.reorderThemes(expected + [UUID().uuidString])
        store.moveTheme("missing", to: 0); store.moveTheme(ids[1], to: -1); store.moveTheme(ids[1], to: 3)
        try verify(store.library.map(\.id) == expected && store.selectedThemeID == selected && store.theme == original && !store.runtime.enabled,
            "排序改变了浏览主题、动画、运行状态或接受了无效目标")
        let savedFiles = try ids.map { try Data(contentsOf: folder.appendingPathComponent($0 + ".gallery")) }
        try verify(savedFiles == originalFiles, "排序重写了主题素材归档")
        store.setThemeCover(at: 1); store.saveNow(wait: true)
        try verify(store.theme.coverFrame == role.clip(.normal)!.frames[1] && store.theme.roles == original.roles,
            "当前帧封面修改了动画或选错图像")
        let coverSaved = try ThemeFiles.load(folder.appendingPathComponent(selected + ".gallery"))
        try verify(coverSaved.coverFrame == store.theme.coverFrame && store.library.first(where: { $0.id == selected })?.cover != nil,
            "自定义封面未随主题或目录持久化")
        store.setThemeCover(at: -1); try verify(store.theme.coverFrame == coverSaved.coverFrame, "无效帧清除了封面")
        store.resetThemeCover(); store.saveNow(wait: true)
        try verify(try ThemeFiles.load(folder.appendingPathComponent(selected + ".gallery")).coverFrame == nil, "恢复默认封面未保存")
        // A delayed editor save and thumbnail callbacks must retain new order.
        store.theme.name = "Edited A"; store.changed()
        store.moveTheme(ids[0], to: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let latest = [ids[2], ids[1], ids[0]]; try persisted(latest)
        try verify(try ThemeFiles.load(folder.appendingPathComponent(selected + ".gallery")).name == "Edited A", "排序丢失待保存的主题编辑")
        let reopened = GalleryStore(rootURL: root); reopened.saveNow(wait: true)
        try verify(reopened.library.map(\.id) == latest, "重新打开后主题顺序丢失")
        let imported = root.appendingPathComponent("D.gallery")
        try ThemeFiles.save(GalleryTheme(name: "D", roles: [role]), to: imported)
        reopened.importURL(imported); try waitFor(reopened); reopened.saveNow(wait: true)
        try verify(Array(reopened.library.map(\.id).prefix(3)) == latest && reopened.library.last?.name == "D", "导入打乱了自定义顺序")
        let prior = reopened.library.map(\.id), backup = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index); try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        reopened.message = nil
        reopened.moveTheme(prior[0], to: prior.count - 1)
        let until = Date().addingTimeInterval(5)
        while reopened.message == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try verify(reopened.message?.hasPrefix("主题顺序保存失败") == true && reopened.library.map(\.id) == prior, "排序写入失败未提示或丢失目录顺序")
        try FileManager.default.removeItem(at: index); try backup.write(to: index)
        print("PASS theme reorder, restart, archive isolation, queued saves, import append and write-failure rollback")
    }
    static func checkFrameSequence(at root: URL) throws {
        let store = GalleryStore(rootURL: root)
        let id = store.selectedThemeID, roleID = store.selectedRole
        let frames = [NSColor.red, .green, .blue].map { color -> Data in
            let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
                color.setFill()
                NSRect(x: 0, y: 0, width: 16, height: 16).fill()
                return true
            }
            return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        }
        let clip = CursorClip(frames: frames)
        store.theme = GalleryTheme(name: "Frames", roles: [CursorRole(id: roleID, name: "Arrow", clips: ["normal": clip, "press": clip])])
        store.saveNow(wait: true)
        let path = root.appendingPathComponent("Themes/" + id + ".gallery")
        try verify(store.requestStateRemoval(frame: 0)?.removesRole == false && !store.canRestoreFrames, "常态无法单独移除或初始值不正确")
        try verify(store.editFrames(.move(-1), at: 0) == nil && store.frameDraft == nil, "边界移动改变了草稿")
        try verify(store.editFrames(.move(1), at: 0) == 1 && store.framePreviewClip?.frames == [frames[1], frames[0], frames[2]],
                   "帧移动或选中位置不正确")
        try verify(store.framePreviewClip?.frameNumbers?.map(\.base) == [2, 1, 3], "编号没有跟随素材移动")
        try verify(store.editFrames(.remove, at: 1) == 1 && store.editFrames(.undo, at: 1) == 1 &&
                   store.editFrames(.undo, at: 1) == 0 && !store.hasFrameChanges && store.frameDraft?.canRedo == true,
                   "撤回未还原顺序、选中帧与保存状态")
        try verify(store.editFrames(.redo, at: 0) == 1 && store.editFrames(.redo, at: 1) == 1 &&
                   store.framePreviewClip?.frames == Array(frames.dropFirst()), "重做失败")
        _ = store.editFrames(.undo, at: 1)
        try verify(store.editFrames(.append([frames[0]]), at: 1) == 3 && store.frameDraft?.canRedo == false, "追加帧未清除重做")
        try verify(store.framePreviewClip?.frameNumbers?.map(\.base) == [2, 1, 3, 4], "追加或重做重新编号")
        store.edit { $0.hotX = 3; $0.frameDuration = 0.1 }
        store.saveNow(wait: true)
        let unchanged = try ThemeFiles.load(path).roles[0].clip(.normal)!
        try verify(unchanged.frames == frames && unchanged.hotX == 3 && unchanged.frameDuration == 0.1,
                   "热点自动保存泄漏了帧草稿")
        store.discardFrameChanges()
        try verify(store.framePreviewClip == unchanged && !store.hasFrameChanges, "丢弃修改破坏了原素材")
        print("PASS frame preview, selection, undo/redo, append, branching and autosave isolation")
        let tailRoot = root.appendingPathComponent("Tail")
        let tail = GalleryStore(rootURL: tailRoot)
        tail.theme = store.theme
        tail.selectedRole = roleID
        tail.saveNow(wait: true)
        _ = tail.editFrames(.remove, at: 2)
        _ = tail.editFrames(.remove, at: 1)
        _ = tail.editFrames(.append([frames[0], frames[1]]), at: 0)
        try verify(tail.framePreviewClip?.frameNumbers?.map(\.base) == [1, 4, 5], "删除末尾后重新使用了旧编号")
        _ = tail.editFrames(.undo, at: 1)
        _ = tail.editFrames(.redo, at: 0)
        var resumed = 0
        tail.confirmFrameChanges { resumed += 1 }
        try verify(tail.showingFrameDecision && resumed == 0, "确认前已经离开")
        tail.chooseFrameAction(.cancel)
        tail.finishFrameDecision()
        try verify(resumed == 0 && tail.hasFrameChanges, "取消时丢失草稿")
        tail.confirmFrameChanges(leaving: false)
        tail.chooseFrameAction(.confirm)
        tail.finishFrameDecision()
        try verify(tail.frameDraft == nil && tail.clip?.frameNumbers?.map(\.base) == [1, 4, 5], "确认未保存")
        _ = tail.editFrames(.remove, at: 2)
        _ = tail.editFrames(.remove, at: 1)
        tail.confirmFrameChanges { resumed += 1 }
        tail.chooseFrameAction(.confirm)
        tail.finishFrameDecision()
        tail.finishFrameDecision()
        try verify(resumed == 1 && tail.clip?.highestFrameNumber == 5, "重复离开或丢失已保存的最大编号")
        let reloaded = GalleryStore(rootURL: tailRoot)
        let file = tailRoot.appendingPathComponent("extra.png")
        try frames[0].write(to: file)
        let imported = try AnimationImport.sequence([file], appendingTo: reloaded.clip!)
        try verify(imported.frameNumbers?.map(\.base) == [1, 6], "实际导入重用了删除的编号")
        _ = reloaded.editFrames(.append([frames[2]]), at: 0)
        try verify(reloaded.framePreviewClip?.frameNumbers?.map(\.base) == [1, 6], "重新打开后追加编号错误")
        _ = reloaded.editFrames(.restore, at: 0)
        _ = reloaded.editFrames(.append([frames[1]]), at: 0)
        try verify(reloaded.framePreviewClip?.frameNumber(at: 3).base == 4, "恢复默认后没有从原始序列继续")
        reloaded.confirmFrameChanges { resumed += 1 }
        reloaded.chooseFrameAction(.discard)
        reloaded.finishFrameDecision()
        try verify(resumed == 2 && !reloaded.hasFrameChanges && reloaded.clip?.highestFrameNumber == 5, "不保存污染编号")
        print("PASS sequential tail deletion, append after restart, cancel, save, resume once, discard and reset numbering")
        _ = store.editFrames(.remove, at: 0)
        let index = root.appendingPathComponent("themes.json")
        let backup = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        try verify(!store.saveFrameChanges() && store.hasFrameChanges && store.frameDraft?.canUndo == true &&
                   store.clip == unchanged, "保存失败丢失了草稿或原件")
        let stillSaved = try ThemeFiles.load(path)
        try verify(stillSaved.roles[0].clip(.normal) == unchanged, "失败的保存写入了主题")
        try FileManager.default.removeItem(at: index)
        try backup.write(to: index)
        store.message = nil
        try verify(store.saveFrameChanges() && store.frameDraft == nil, "保存重试未清空记录")
        _ = store.editFrames(.duplicate, at: 0)
        try verify(store.saveFrameChanges() && store.clip?.originalFrames == frames, "重复保存覆盖原件")
        let reopened = GalleryStore(rootURL: root)
        reopened.saveNow(wait: true)
        try verify(reopened.clip?.frameNumbers == [FrameNumber(2), FrameNumber(2, copy: 1), FrameNumber(3)], "保存或重新打开后编号有误")
        _ = reopened.editFrames(.duplicate, at: 1)
        _ = reopened.editFrames(.append([frames[2], frames[1]]), at: 2)
        try verify(reopened.framePreviewClip?.frameNumbers == [FrameNumber(2), FrameNumber(2, copy: 1),
            FrameNumber(2, copy: 2), FrameNumber(3), FrameNumber(4), FrameNumber(5)], "副本占用了新的主编号")
        reopened.discardFrameChanges()
        try verify(reopened.canRestoreFrames && reopened.clip?.originalFrames == frames, "重新打开后默认帧丢失")
        try verify(reopened.editFrames(.restore, at: 0) == 0 && reopened.framePreviewClip?.frames == frames &&
                   reopened.editFrames(.undo, at: 0) == 0 && !reopened.hasFrameChanges &&
                   reopened.editFrames(.redo, at: 0) == 0 && reopened.saveFrameChanges(), "恢复默认未加入历史或无法提交")
        try verify(try ThemeFiles.load(path).roles[0].clip(.normal) == unchanged, "恢复默认改变其他设置")
        try verify(reopened.clip?.frameNumbers == nil && reopened.clip?.frameNumber(at: 0) == FrameNumber(1), "恢复默认编号失败")
        print("PASS stable frame numbers through moves, copies, appends, deletions, saves and reload")
        print("PASS failed-save recovery, persistent originals, repeated saves, restart and undoable restore")
        try reopened.addVariant(CursorClip(frames: [frames[2]]), name: "Alternate", for: .normal)
        let originalID = reopened.theme.roles[0].variants["normal"]!.last!.id
        let newID = reopened.theme.roles[0].selectedVariants["normal"]!
        _ = reopened.editFrames(.duplicate, at: 0)
        try verify(reopened.saveFrameChanges(), "新版本无法保存")
        reopened.selectVariant(originalID, for: .normal)
        try verify(reopened.clip == unchanged && !reopened.canRestoreFrames, "版本之间串用了默认帧")
        reopened.selectVariant(newID, for: .normal)
        try verify(reopened.clip?.originalFrames == [frames[2]] && reopened.clip?.frames.count == 2, "切换版本丢失原件")
        reopened.selectedMotion = .press
        _ = reopened.editFrames(.remove, at: 0)
        let removal = reopened.requestStateRemoval(frame: 1)!
        try verify(removal.wholeState && removal.preview == frames[2] && reopened.hasFrameChanges && reopened.clip == clip,
                   "请求确认时删除了动画，或预览错误")
        reopened.selectedMotion = .normal
        try verify(!reopened.confirmDeletion(removal), "过期的删除确认移除了常态")
        reopened.selectedMotion = .press
        try verify(reopened.confirmDeletion(removal) && !reopened.hasFrameChanges && reopened.clip == nil &&
                   !reopened.confirmDeletion(removal), "移除动画状态失败")
        reopened.saveNow(wait: true)
        print("PASS independent version defaults, removal preview and stale confirmation")
        var source = GalleryTheme(name: "Fallback", roles: [CursorRole(id: roleID, name: "Arrow", clips: ["normal": clip, "press": clip])])
        var map = ThemeMapping.draft(for: source)
        map.bindings["com.apple.coregraphics.IBeam"] = map.bindings[roleID]
        source = try map.applying(to: source, deleteUnused: false)
        reopened.theme = source
        reopened.selectedMotion = .normal
        reopened.selectedRole = roleID
        reopened.saveNow(wait: true)
        let normal = reopened.requestStateRemoval(frame: 0)!
        try verify(!normal.removesRole && reopened.confirmDeletion(normal) && !reopened.confirmDeletion(normal),
                   "移除常态失败或重复生效")
        let fallback = try ThemeFiles.load(path)
        try verify(fallback.roles.count >= 2 && fallback.roles.allSatisfy { $0.clip(.normal) == nil && $0.clip(.press) == clip && $0.previewClip == clip }
                   && fallback.mapping?.sources.first?.clip(.normal) == nil, "移除常态后丢失点按动画或配对")
        reopened.selectedMotion = .press
        let last = reopened.requestStateRemoval(frame: 0)!
        try verify(last.removesRole && reopened.confirmDeletion(last) && reopened.roleIndex == nil, "最后一个状态未移除角色")
        let empty = try ThemeFiles.load(path)
        try verify(empty.roles.isEmpty && empty.mapping?.sources.isEmpty == true && empty.mapping?.bindings.isEmpty == true &&
                   empty.mapping?.importBindings?.isEmpty != false, "删除最后一个角色后存档错误")
        var again = empty
        let fresh = try again.addUnassignedRole(name: "New", clips: [.idle: clip])
        var freshMap = ThemeMapping.draft(for: again)
        freshMap.bindings[roleID] = RoleMappingChoice(sourceID: fresh)
        again = try freshMap.applying(to: again, deleteUnused: false)
        try verify(again.roles.first?.clip(.idle) == clip && again.roles.first?.clip(.normal) == nil, "空主题无法重新添加与配对")
        print("PASS native resting fallback, saved press, shared aliases, last-state deletion, empty theme and remapping")
        let lengthy = CursorClip(frames: Array(repeating: frames[0], count: 240))
        var draft = FrameSequenceDraft(target: .init(theme: id, role: roleID, motion: .idle, variant: nil), clip: lengthy)
        for _ in 240..<CursorClip.maximumFrames { try verify(draft.perform(.duplicate, at: 0) == 1, "长序列无法复制") }
        var extended = lengthy
        draft.apply(to: &extended)
        let revision = draft.animatedRevision
        try verify(extended.frames.count == 480 && Set(extended.frameNumbers ?? []).count == 480 &&
                   draft.perform(.duplicate, at: 0) == nil && draft.perform(.append([frames[1]]), at: 1) == nil &&
                   draft.perform(.restore, at: 0) == 0 && draft.animatedRevision == revision, "帧上限或恢复默认行为错误")
        draft.apply(to: &extended)
        try verify(extended == lengthy && draft.perform(.undo, at: 0) == 0 && draft.animatedRevision != revision, "恢复原始序列不可撤回")
        print("PASS 240 to 480 copies, stable labels, limit, instant reset and undo")
    }
    static func main() {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { _ in
                NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 32, height: 32).fill(); return true
            }
            let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            let clip = CursorClip(frames: [png, png])
            let first = CursorRole(id: "com.apple.coregraphics.Arrow", name: "Arrow", clips: ["normal": clip])
            let legacy = GalleryTheme(name: "Legacy", roles: [first])
            try checkFrameSequence(at: root.appendingPathComponent("FrameDraft"))
            try checkPixelAppearance(at: root.appendingPathComponent("PixelAppearance"), role: first)
            try checkThemeSizes(at: root.appendingPathComponent("SizeIsolation"), role: first)
            try checkThemeOrder(at: root.appendingPathComponent("ThemeOrdering"), role: first)
            try ThemeFiles.save(legacy, to: root.appendingPathComponent("current.gallery"))
            let store = GalleryStore(rootURL: root); store.saveNow(wait: true)
            try verify(store.library.count == 1 && store.theme == legacy, "旧主题迁移失败")
            let cached = try ThemeLibrary.loadIndex(at: root.appendingPathComponent("themes.json"))
            try verify(cached[0].roles[0].thumbnail != nil, "角色缩略图未保存")
            let firstID = store.selectedThemeID
            try verify(store.editFrames(.move(1), at: 0) == 1 && store.hasFrameChanges &&
                       store.framePreviewClip?.frameNumbers?.map(\.base) == [2, 1], "相同图片失去独立帧编号")
            store.discardFrameChanges()
            try verify(store.editFrames(.duplicate, at: 0) == 1 && store.framePreviewClip?.frames.count == 3, "编辑器复制帧失败")
            store.saveNow(wait: true)
            try verify(store.clip == clip && store.saveFrameChanges() && store.frameDraft == nil, "帧草稿被自动保存或未能提交")
            print("PASS legacy migration and duplicate-frame persistence")
            var other = legacy; other.name = "Other theme"
            let source = root.appendingPathComponent("source.gallery"); try ThemeFiles.save(other, to: source)
            store.importURL(source); try waitFor(store); store.saveNow(wait: true)
            try verify(store.library.count == 2 && store.selectedThemeID != firstID, "导入未创建独立目录")
            let secondID = store.selectedThemeID
            store.selectTheme(firstID, role: first.id); try waitFor(store)
            try verify(store.clip?.frames.count == 3 && store.library.count == 2, "切换目录丢失编辑")
            print("PASS import and switch preserve both theme folders")
            store.setRoleScale(1.4)
            store.theme.roles[0].usesNative = true // Simulate an archive saved with the former per-role switch.
            store.saveNow(wait: true)
            let reopened = GalleryStore(rootURL: root); reopened.saveNow(wait: true)
            try verify(reopened.library[0].roles[0].thumbnail != nil, "重新打开后缩略图丢失")
            try verify(reopened.theme.roles[0].scale == 1.4 && reopened.theme.roles[0].usesNative, "单角色设置未保存")
            try verify(reopened.theme.editorRoleGroups[0].destinations.isEmpty && ThemeMapping.draft(for: reopened.theme).bindings.isEmpty,
                       "旧版原生光标应以未配对显示")
            var sourceTheme: GalleryTheme?
            reopened.loadLibraryTheme(secondID) { result in sourceTheme = try? result.get() }
            let end = Date().addingTimeInterval(5)
            while sourceTheme == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            guard let sourceTheme else { throw ThemeError.invalid("无法读取来源目录") }
            var pairing = ThemeMapping.draft(for: reopened.theme)
            pairing.bindings[first.id] = RoleMappingChoice(sourceID: first.id)
            try reopened.applyMapping(pairing, to: firstID, deleteUnused: false)
            let before = reopened.clip
            try reopened.addVariant(sourceTheme.roles[0].clip(.normal)!, name: sourceTheme.name, for: .normal)
            reopened.saveNow(wait: true)
            try verify(!reopened.theme.roles[0].usesNative && reopened.theme.roles[0].scale == 1.4, "添加版本未保留目标大小")
            let selectedURL = root.appendingPathComponent("Themes/" + firstID + ".gallery")
            let saved = try ThemeFiles.load(selectedURL)
            let variants = saved.roles[0].variants["normal"] ?? []
            try verify(variants.count == 2 && variants.contains { $0.clip == before } &&
                       variants.contains { $0.name == sourceTheme.name && $0.clip == sourceTheme.roles[0].clip(.normal) },
                       "跨主题素材与原有版本未独立保存")
            print("PASS role size, legacy native mode and non-destructive cross-theme variant")
            let roleIDs = ["com.apple.coregraphics.Arrow", "com.apple.cursor.13", "com.apple.cursor.19", "com.apple.cursor.23", "com.apple.cursor.17"]
            reopened.theme = GalleryTheme(name: "Same names", roles: roleIDs.map { CursorRole(id: $0, name: "Cursor", clips: ["normal": clip]) })
            reopened.selectedRole = roleIDs[0]
            reopened.setRoleScale(1.7, for: roleIDs[2])
            try verify(reopened.theme.roles.map(\.scale) == [1, 1, 1.7, 1, 1.7], "水平大小串到链接/垂直/正常角色")
            try verify(reopened.visibleRoles.count == 4, "重名角色被错误合并")
            reopened.saveNow(wait: true)
            let isolated = try ThemeFiles.load(selectedURL)
            try verify(isolated.roles.map(\.scale) == [1, 1, 1.7, 1, 1.7], "独立大小保存失真")
            print("PASS same-name role isolation and captured slider target")
            reopened.setRoleIdleDelay(23, for: roleIDs[2]); reopened.saveNow(wait: true)
            let idleSaved = try ThemeFiles.load(selectedURL)
            try verify(idleSaved.roles.map(\.idleDelayOverride) == [nil, nil, 23, nil, 23], "角色待机时间串到其他角色或未保存")
            reopened.setRoleIdleDelay(nil, for: roleIDs[2]); reopened.saveNow(wait: true)
            try verify(try ThemeFiles.load(selectedURL).roles.allSatisfy { $0.idleDelayOverride == nil }, "恢复全局待机默认值失败")
            print("PASS per-role idle override, alias persistence and default restoration")
            reopened.selectedRole = roleIDs[2]; reopened.selectedMotion = .normal
            var alternate = clip; alternate.frames = [png]; alternate.hotX = 4
            try reopened.addVariant(alternate, name: "静态", for: .normal)
            try verify(reopened.theme.roles[2].variants == reopened.theme.roles[4].variants, "同族初始素材的版本标识不一致")
            try verify(reopened.theme.roles[1].variants.isEmpty && reopened.theme.roles[3].variants.isEmpty, "可选素材串到其他角色")
            let oldID = reopened.theme.roles[2].variants["normal"]!.last!.id
            reopened.edit { $0.hotY = 6 }
            reopened.selectVariant(oldID, for: .normal)
            try verify(reopened.clip == clip && reopened.theme.roles[4].clip(.normal) == clip, "切回原有素材丢失或别名不同步")
            let newID = reopened.theme.roles[2].variants["normal"]!.first!.id
            reopened.selectVariant(newID, for: .normal); reopened.saveNow(wait: true)
            let variantsSaved = try ThemeFiles.load(selectedURL)
            try verify(variantsSaved.roles[2].clip(.normal)?.hotY == 6 && variantsSaved.roles[2].variants["normal"]?.count == 2, "素材切换未保留编辑或未独立保存")
            print("PASS variant switching preserves aliases, edits, other roles and portable assets")
            let beforeRename = reopened.theme, beforeRole = reopened.selectedRole
            reopened.renameTheme(secondID, to: "  Renamed collection  "); try waitFor(reopened)
            try verify(reopened.selectedThemeID == firstID && reopened.selectedRole == beforeRole && reopened.theme == beforeRename,
                "卡片重命名改变了当前浏览主题或角色")
            let renamed = try ThemeFiles.load(root.appendingPathComponent("Themes/" + secondID + ".gallery"))
            try verify(renamed.name == "Renamed collection" && reopened.library.first(where: { $0.id == secondID })?.name == renamed.name,
                "卡片重命名没有更新归档与目录")
            reopened.renameTheme(firstID, to: "Selected collection"); reopened.saveNow(wait: true)
            let renamedSelected = try ThemeFiles.load(selectedURL)
            try verify(renamedSelected.name == "Selected collection" && renamedSelected.roles == beforeRename.roles,
                "当前主题重命名丢失了角色或动画")
            try verify(reopened.library.first(where: { $0.id == firstID })?.cover != nil, "封面缓存未合并到当前主题")
            print("PASS card rename preserves browsing, clips, alternatives and cached cover")
            let trashRoot = root.appendingPathComponent("TestTrash")
            try FileManager.default.createDirectory(at: trashRoot, withIntermediateDirectories: true)
            let deleting = GalleryStore(rootURL: root, trashThemeFile: { input in
                let output = trashRoot.appendingPathComponent(input.lastPathComponent)
                try FileManager.default.moveItem(at: input, to: output); return output
            })
            let selectedBefore = deleting.selectedThemeID
            let inactive = deleting.library.first { $0.id != selectedBefore }!.id
            let inactiveURL = root.appendingPathComponent("Themes/" + inactive + ".gallery")
            let inactiveBytes = try Data(contentsOf: inactiveURL)
            deleting.deleteTheme(inactive); deleting.saveNow(wait: true); try waitFor(deleting)
            try verify(deleting.library.count == 1 && deleting.selectedThemeID == selectedBefore, "删除其他主题改变了当前浏览主题")
            try verify(!FileManager.default.fileExists(atPath: inactiveURL.path) &&
                       (try Data(contentsOf: trashRoot.appendingPathComponent(inactive + ".gallery"))) == inactiveBytes, "删除没有保留完整可恢复文件")
            let remaining = GalleryStore(rootURL: root); remaining.saveNow(wait: true)
            try verify(remaining.library.count == 1 && !remaining.library.contains { $0.id == inactive }, "重新打开后被删除主题复活")
            deleting.theme.name = "Last theme edits"; deleting.changed()
            deleting.deleteTheme(selectedBefore); deleting.saveNow(wait: true); try waitFor(deleting)
            try verify(deleting.library.count == 1 && deleting.selectedThemeID != selectedBefore, "删除最后主题未回到新的内置主题")
            try verify(try ThemeFiles.load(trashRoot.appendingPathComponent(selectedBefore + ".gallery")).name == "Last theme edits", "删除前的待保存编辑丢失")
            let finalIndex = try ThemeLibrary.loadIndex(at: root.appendingPathComponent("themes.json"))
            try verify(finalIndex.map(\.id) == deleting.library.map(\.id), "延迟保存恢复了旧目录索引")
            let denied = GalleryStore(rootURL: root, trashThemeFile: { _ in throw ThemeError.invalid("测试：无法移入废纸篓") })
            let protectedID = denied.selectedThemeID
            denied.deleteTheme(protectedID); try waitFor(denied)
            try verify(denied.library == finalIndex && FileManager.default.fileExists(atPath: root.appendingPathComponent("Themes/" + protectedID + ".gallery").path), "删除失败丢失了主题或目录")
            print("PASS recoverable whole-theme deletion, pending saves, last-theme fallback and failed-trash isolation")
            print("Editor checks passed; no user library or login settings changed")
        } catch { print("FAIL:", error.localizedDescription); exit(1) }
    }
}

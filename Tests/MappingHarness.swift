import AppKit
import GalleryCore

@main @MainActor
struct MappingHarness {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw ThemeError.invalid(message) }
    }
    static func checkNewRole(_ root: URL) throws {
        let store = GalleryStore(rootURL: root)
        store.saveNow(wait: true)
        let themeID = store.selectedThemeID
        let original = store.theme
        let initial = ThemeMapping.draft(for: original)
        let draft = ThemeMappingDraft(theme: original)
        let native = "com.apple.coregraphics.Arrow"
        draft.bind(nil, to: native)
        let beforeAdd = draft.mapping.bindings
        let clip = original.roles[0].clip(.normal)!
        let url = root.appendingPathComponent("frame2.png"), other = root.appendingPathComponent("frame10.png")
        try clip.frames[0].write(to: url)
        try original.roles.last!.clip(.normal)!.frames[0].write(to: other)
        let sequence = try AnimationImport.sequence([other, url])
        let firstImage = try AnimationImport.read(url).frames[0]
        try check(sequence.frames.count == 2 && sequence.frames[0] == firstImage, "Import order changed")
        let appended = try AnimationImport.sequence([other], appendingTo: sequence)
        try check(appended.frames.count == 3 && appended.width == sequence.width, "Append lost prior frames")
        for invalid: [Motion: CursorClip] in [[:], [.idle: CursorClip(frames: [])], [.normal: CursorClip(frames: [])]] {
            do {
                _ = try store.addRole(name: "Incomplete", clips: invalid, to: themeID)
                throw NSError(domain: "Accepted invalid clips", code: 1)
            } catch is ThemeError {}
        }
        try check(store.theme == original, "A failed import changed the theme")
        for state in Motion.allCases where state != .normal {
            var isolated = original
            let newID = try isolated.addUnassignedRole(name: state.rawValue, clips: [state: sequence])
            let added = isolated.mapping!.sources.last!
            try check(added.id == newID && added.clip(state) == sequence && added.clip(.normal) == nil
                      && added.previewClip == sequence && added.clips.count == 1, "Unexpected synthetic normal or lost animation")
            try isolated.validate()
        }
        let clips = Dictionary(uniqueKeysWithValues: Motion.allCases.map { ($0, $0 == .normal ? sequence : clip) })
        let id = try store.addRole(name: "  Sample  ", clips: clips, to: themeID)
        let role = store.theme.mapping!.sources.last!
        try check(!id.isEmpty && role.name == "Sample" && role.clips.count == 5 && role.id == id &&
                  store.theme.roles == original.roles && store.theme.mapping?.bindings == initial.bindings &&
                  store.theme.editorRoleGroups.last?.destinations.isEmpty == true, "New role stole existing slots")
        draft.includeImportedSource(role)
        draft.focus(id)
        try check(draft.focusRequest?.sourceID == id && draft.mapping.bindings == beforeAdd, "Import lost an open draft")
        draft.undo()
        try check(draft.mapping.sources.last == role && draft.mapping.bindings == initial.bindings, "Undo deleted an imported role")
        draft.redo()
        try check(draft.mapping.sources.last == role && draft.mapping.bindings == beforeAdd, "Redo lost imported material")
        draft.bind(RoleMappingChoice(sourceID: id), to: native)
        try store.applyMapping(draft.mapping, to: themeID, deleteUnused: false)
        let second = try store.addRole(name: "Sample", clips: [.normal: clip], to: themeID)
        try check(second != id, "Duplicate display name reused the ID")
        store.saveNow(wait: true)
        let saved = try ThemeFiles.load(root.appendingPathComponent("Themes/" + themeID + ".gallery"))
        try check(saved == store.theme && saved.mapping?.bindings[native]?.sourceID == id &&
                  saved.roles.first(where: { $0.id == native })?.clips == role.clips && saved.mapping?.unusedSources.last?.id == second,
                  "Adding another role did not preserve the assigned role")
        try check(saved.mapping?.restoringImportBindings.bindings == initial.restoringImportBindings.bindings,
                  "Adding a role changed import defaults")
        store.selectedRole = native
        store.selectedMotion = .normal
        let old = store.clip!
        store.edit { $0.hotX = 12; $0.hotY = 7 }
        store.edit { $0.width = 6; $0.hotX = 5 }
        store.edit { $0.loopOverride = false; $0.frameDuration = 0.125 }
        store.undoGeometry()
        try check(store.clip?.hotX == 12 && store.clip?.width == old.width, "Width undo lost the clamped hotspot")
        store.selectedMotion = .press
        try check(!store.canUndoGeometry, "Undo crossed a motion boundary")
        store.selectedMotion = .normal
        store.undoGeometry()
        try check(!store.canUndoGeometry && store.clip?.hotX == old.hotX && store.clip?.hotY == old.hotY
                  && store.clip?.loopOverride == false && store.clip?.frameDuration == 0.125, "Undo affected playback")
        store.saveNow(wait: true)
        let restored = try ThemeFiles.load(root.appendingPathComponent("Themes/" + themeID + ".gallery"))
        try check(restored.roles.first(where: { $0.id == native })?.clip(.normal)?.loops(in: .normal) == false
                  && restored.mapping?.sources.first(where: { $0.id == id })?.clip(.normal)?.loopOverride == false,
                  "Loop setting did not survive saving both role and material")
        print("PASS independent motion import, geometry undo and saved loop settings")
        print("PASS new roles, animated states, ordered import, open-draft focus and restoration")
    }
    static func main() async {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-mapping-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try checkNewRole(root.appendingPathComponent("NewRole"))
            let text = "com.apple.coregraphics.IBeam", vertical = "com.apple.cursor.26"
            var theme = Demo.makeTheme()
            var source = theme.roles.first { $0.id == text }!
            var alternate = source.clip(.normal)!; alternate.hotX = 3
            source.variants["normal"] = [CursorVariant(id: "alternate", name: "Alternate", clip: alternate)]
            theme.roles = [source]
            let folder = root.appendingPathComponent("Themes")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let row = LibraryTheme(theme: theme)
            var otherTheme = theme; otherTheme.name = "Independent mapping"
            otherTheme.excludedBundleIDs = ["test.existing"]
            let otherRow = LibraryTheme(theme: otherTheme)
            try ThemeFiles.save(theme, to: folder.appendingPathComponent(row.id + ".gallery"))
            try ThemeFiles.save(otherTheme, to: folder.appendingPathComponent(otherRow.id + ".gallery"))
            try ThemeLibrary.saveIndex([row, otherRow], at: root.appendingPathComponent("themes.json"))
            let store = GalleryStore(rootURL: root)
            let draft = ThemeMappingDraft(theme: theme), choice = RoleMappingChoice(sourceID: text)
            try check(!draft.canSave, "Unchanged mapping enabled Save")
            draft.bind(nil, to: text)
            try check(draft.hasChanges && !draft.canSave, "An empty mapping enabled Save")
            draft.undo()
            try check(!draft.canSave && !draft.hasChanges, "Undo did not disable Save")
            draft.bind(choice, to: vertical)
            try check(draft.canSave, "A valid change did not enable Save")
            let mappingBeforeFocus = draft.mapping
            draft.focus(text)
            let firstRequest = draft.focusRequest
            draft.focus(text)
            try check(draft.focusRequest?.sourceID == text && draft.focusRequest != firstRequest, "Repeated sidebar focus request was lost")
            let validRequest = draft.focusRequest
            draft.focus("missing-source")
            try check(draft.focusRequest == validRequest && draft.mapping == mappingBeforeFocus, "Invalid focus changed the draft")
            let catalog = MappingNativeRole.all
            let ids = Set(ThemeMapping.nativeRoles.map(\.id))
            try check(Set(catalog.map(\.id)) == ids && catalog.count == ids.count, "Grouped picker omitted or duplicated a native slot")
            let art = draft.arts[0]
            let options = draft.choices(art, MappingQuery(""))
            try check(Set(options.selected.map(\.id)) == Set([text, vertical])
                      && Set(options.remaining.flatMap { $0.items.map(\.id) }) == ids.subtracting([text, vertical]),
                      "Selected slots must only appear in the first section")
            for query in ["竖排", "shupai", "vertical"] {
                try check(draft.choices(art, MappingQuery(query)).selected.contains { $0.id == vertical }
                          && draft.visible(MappingQuery(query)).contains { $0.id == text },
                          "Search failed for native name / grouping: " + query)
            }
            try check(!draft.choices(art, MappingQuery("poniting")).remaining.flatMap(\.items).filter { $0.short == "13" }.isEmpty,
                      "Fuzzy matching ignored transposed English letters")
            draft.toggle(catalog.first { $0.id == vertical }!, in: art)
            try check(draft.mapping.bindings[vertical] == nil, "The picker did not remove a selected role")
            draft.undo()
            try check(draft.canRedo && draft.mapping == mappingBeforeFocus && draft.notice?.role?.id == vertical, "Undo did not restore the correct icon")
            draft.redo()
            try check(!draft.canRedo && draft.mapping.bindings[vertical] == nil, "Redo did not remove the restored icon")
            draft.undo()
            draft.bind(choice, to: "com.apple.cursor.11")
            try check(!draft.canRedo, "A new action did not invalidate redo")
            draft.undo()
            let changedMapping = draft.mapping
            try check(draft.canUndo, "Binding did not enable undo")
            draft.undo()
            try check(draft.mapping == draft.initial && !draft.canUndo, "Undo did not restore the initial binding")
            draft.bind(choice, to: vertical)
            draft.restoreImportDefaults()
            try check(draft.mapping == draft.importDefaults && !draft.canSave, "Import reset used current edited destinations")
            draft.undo()
            try check(draft.mapping == changedMapping && draft.canSave, "Import reset could not be undone")
            try check(MappingSavePrompt.first(for: draft.mapping) == .native, "Unpaired roles did not receive the first confirmation")
            try check(MappingSavePrompt.afterNative(for: draft.mapping) == nil, "Fully-used materials asked for deletion")
            var all = draft.mapping
            all.bindings = Dictionary(uniqueKeysWithValues: ThemeMapping.nativeRoles.map { ($0.id, choice) })
            try check(MappingSavePrompt.first(for: all) == nil, "Fully paired and used mapping did not save directly")
            var spare = source; spare.id = "com.apple.gallery.Spare"; all.sources.append(spare)
            try check(MappingSavePrompt.first(for: all) == .unused && MappingSavePrompt.afterNative(for: all) == .unused, "Unused-material confirmation was missing")
            all.bindings.removeValue(forKey: vertical)
            try check(MappingSavePrompt.first(for: all) == .native, "Unused-material prompt came before native-role prompt")
            try store.applyMapping(draft.mapping, to: row.id, deleteUnused: false)
            let groups = store.theme.editorRoleGroups
            try check(groups.count == 1 && groups[0].source.name == source.name && Set(groups[0].destinations.map(\.id)) == Set([text, vertical]),
                      "Sidebar duplicated a source or lost its imported name / independent destinations")
            var kept = store.theme
            var extra = source; extra.id = "com.apple.gallery.Unbound"; extra.name = "Retained source"
            kept.mapping?.sources.append(extra)
            try check(kept.editorRoleGroups.last?.source.name == "Retained source" && kept.editorRoleGroups.last?.destinations.isEmpty == true,
                      "Sidebar lost an unassigned source")
            var reordered = kept
            var nativeOnly = source
            nativeOnly.usesNative = true
            var alias = source
            alias.id = "com.apple.cursor.1"
            let verticalRole = kept.roles.first { $0.id == vertical }!
            reordered.roles = [nativeOnly, verticalRole, alias, source]
            reordered.mapping?.sources.reverse()
            let ordered = reordered.editorRoleGroups
            try check(ordered.map(\.id) == [extra.id, source.id] && ordered[0].destinations.isEmpty &&
                      ordered[1].destinations.map(\.id) == [vertical, alias.id],
                      "Role grouping lost source order or the first custom destination of an alias")
            let libraryRoles = LibraryTheme(theme: reordered).roles
            try check(libraryRoles.count == 1 && libraryRoles[0].name == source.name,
                      "Library summary did not preserve the shared source name")
            print("PASS source ordering, native-only alias fallback and shared library summary")
            var old = store.theme
            for i in old.roles.indices { old.roles[i].usesNative = true }
            let legacy = ThemeMappingDraft(theme: old)
            try check(legacy.mapping.bindings.isEmpty && !legacy.canSave && legacy.arts.count == 1
                      && old.editorRoleGroups[0].destinations.isEmpty, "Native-only archive showed a false pairing")
            legacy.bind(choice, to: vertical)
            let restored = try legacy.mapping.applying(to: old, deleteUnused: false)
            try check(restored.roles.allSatisfy { !$0.usesNative } && restored.mapping?.bindings[vertical] == choice
                      && old.roles.allSatisfy(\.usesNative), "Re-pairing a legacy material did not restore the custom cursor")
            var mixed = old
            mixed.roles[mixed.roles.firstIndex(where: { $0.id == vertical })!].usesNative = false
            let partial = ThemeMapping.draft(for: mixed)
            try check(partial.bindings == [vertical: choice] && !partial.sources[0].usesNative,
                      "A native-only slot hid another active pairing")
            var mixedVariants = store.theme
            let assignments = mixedVariants.mapping?.bindings
            var imported = source.clip(.normal)!
            imported.hotX = 8
            try ThemeLibrary.addVariant(imported, name: "Other", for: .normal, to: vertical, in: &mixedVariants)
            try check(mixedVariants.mapping?.bindings == assignments && mixedVariants.roles.allSatisfy {
                $0.clip(.normal) == imported && $0.scale == source.scale &&
                $0.variants["normal"]?.contains(where: { $0.clip == source.clip(.normal) }) == true &&
                $0.variants["normal"]?.contains(where: { $0.id == "alternate" }) == true
            }, "New variant lost a pairing, scale, original clip or existing variant")
            try check(mixedVariants.mapping?.sources.first?.variants == mixedVariants.roles.first?.variants,
                      "New variant did not reach the mapped source")
            print("PASS Save availability, legacy native slots and non-destructive cross-theme variants")
            let openDraft = ThemeMappingDraft(theme: store.theme)
            store.selectedRole = text; store.selectedMotion = .normal
            store.setRoleScale(1.65); store.setRoleIdleDelay(43, for: text)
            store.edit { $0.hotX = 7; $0.frameDuration = 0.19 }
            store.selectVariant("alternate", for: .normal)
            store.selectedMotion = .press
            store.edit { $0.frames.reverse(); $0.hotY = 7 }
            store.selectedMotion = .hold; store.removeClip()
            let shared = store.theme.roles.first { $0.id == text }!
            func matches(_ role: CursorRole) -> Bool {
                role.scale == shared.scale && role.clips == shared.clips && role.variants == shared.variants
                    && role.selectedVariants == shared.selectedVariants && role.usesNative == shared.usesNative
                    && role.idleDelayOverride == shared.idleDelayOverride
            }
            try check(shared.scale == 1.65 && shared.idleDelayOverride == 43 && !shared.usesNative && shared.clip(.hold) == nil
                      && shared.selectedVariants["normal"] == "alternate" && shared.clip(.press)?.hotY == 7
                      && store.theme.roles.allSatisfy(matches), "Mapped destinations and their aliases diverged")
            try check(matches(openDraft.resolved(for: store.theme).sources[0]) && matches(store.theme.mapping!.sources[0]),
                      "An open mapping window missed a sidebar version or artwork edit")
            store.saveNow(wait: true)
            let reopened = GalleryStore(rootURL: root)
            reopened.saveNow(wait: true)
            try check(reopened.theme.roles.allSatisfy(matches) && matches(reopened.theme.mapping!.sources[0]),
                      "Shared settings failed to reopen")
            print("PASS grouped search, toggle, undo/redo, save prompts, shared animation, sizes, aliases and variants")
            reopened.applyLastUsedTheme()
            try check(!reopened.runtime.enabled && !reopened.importing, "Menu applied an unused theme")
            reopened.selectedRole = text
            reopened.selectedMotion = .normal
            guard let removing = reopened.requestVariantDeletion() else { throw ThemeError.invalid("Missing deletion request") }
            try check(removing.preview == reopened.clip?.frames.first && removing.name == "Alternate",
                      "Deletion did not capture the displayed variant")
            reopened.selectedMotion = .press
            try check(!reopened.deleteVariant(removing) && reopened.theme == store.theme, "Stale confirmation removed a variant")
            reopened.selectedMotion = .normal
            try check(reopened.deleteVariant(removing) && reopened.requestVariantDeletion() == nil, "Failed to protect last variant")
            try check(!reopened.deleteVariant(removing) && reopened.theme.roles.allSatisfy {
                $0.selectedVariants["normal"] != "alternate" && $0.variants["normal"]?.count == 1 &&
                $0.variants["normal"]?.first?.id != "alternate" && $0.clip(.press) == shared.clip(.press) &&
                $0.variants == reopened.theme.mapping?.sources.first?.variants
            }, "Deletion lost a separate motion or a shared assignment")
            try reopened.theme.validate()
            reopened.saveNow(wait: true)
            let remaining = try ThemeFiles.load(folder.appendingPathComponent(row.id + ".gallery"))
            try check(remaining == reopened.theme, "Deleted variant returned after reopening")
            let basis = reopened.clip!
            try check(reopened.editFrames(.duplicate, at: 0) == 1 && reopened.theme == remaining &&
                      reopened.requestVariantDeletion() == nil && reopened.saveFrameChanges(), "Frame draft leaked to a shared theme")
            let paired = try ThemeFiles.load(folder.appendingPathComponent(row.id + ".gallery"))
            try check(paired.roles.allSatisfy {
                $0.clip(.normal)?.originalFrames == basis.frames &&
                $0.clip(.normal)?.frameNumber(at: 1) == FrameNumber(1, copy: 1) &&
                $0.clip(.normal) == paired.mapping?.sources.first?.clip(.normal) &&
                $0.variants["normal"]?.first?.clip == $0.clip(.normal)
            }, "Frame history or numbers diverged across shared aliases and versions")
            print("PASS shared mapped source, alias and variant frame history")
            var implicit = source
            try check(implicit.removeCurrentVariant(for: .normal) && implicit.clip(.normal) == alternate &&
                      !implicit.removeCurrentVariant(for: .normal), "Implicit legacy version was not protected")
            print("PASS variant preview, stale confirmation, last version, legacy roles, aliases and persistence")
            var precise = ThemeMapping.draft(for: store.theme)
            for id in ["com.apple.cursor.17", "com.apple.cursor.18", "com.apple.cursor.11", "com.apple.cursor.12", "com.apple.cursor.2", "com.apple.cursor.13"] {
                precise.bindings[id] = choice
            }
            try store.applyMapping(precise, to: row.id, deleteUnused: false)
            for (left, right) in [("com.apple.cursor.17", "com.apple.cursor.18"), ("com.apple.cursor.11", "com.apple.cursor.12"), ("com.apple.cursor.2", "com.apple.cursor.13")] {
                store.selectedRole = left; store.selectedMotion = .normal
                store.setRoleScale(2.25); store.setRoleIdleDelay(55, for: left)
                store.edit { $0.hotY = 9 }
                let sibling = store.theme.roles.first { $0.id == right }!
                try check(sibling.scale == 2.25 && sibling.idleDelayOverride == 55 && sibling.clip(.normal)?.hotY == 9,
                          "Resize, hand or link settings diverged within one source")
                try check(store.theme.roleFamily(left) != store.theme.roleFamily(right), "Native slot identities were merged")
            }
            try check(store.visibleRoles.count == 1 && LibraryTheme(theme: store.theme).roles.count == 1,
                      "The editor or gallery duplicated a material")
            print("PASS shared role settings with distinct native cursor identities")
            let before = store.theme
            var rejected = false
            do { try store.applyMapping(precise, to: "stale", deleteUnused: true) }
            catch { rejected = true }
            try check(rejected && store.theme == before, "Accepted a stale mapping window")
            let sessionID = UUID()
            try check(store.beginMappingEditor(sessionID), "Inactive theme did not allow entering mapping")
            store.applyCurrentTheme()
            try check(!store.runtime.enabled, "Theme activated while mapping was being edited")
            store.endMappingEditor(sessionID)
            store.applyCurrentTheme()
            try check(store.editingActiveTheme, "Runtime spy did not enable active-theme lock")
            try check(store.requestVariantDeletion() == nil && store.editFrames(.duplicate, at: 0) == nil,
                      "Active theme allowed deleting a variant or editing frames")
            try check(!store.canEditThemeDefaults, "Active theme allowed changing interaction settings")
            store.setThemeScale(1.4); store.setRoleScale(1.25)
            store.setRoleScale(1, for: store.selectedRole)
            try check(!store.canEditSize && store.theme == before, "Active theme accepted a size change or reset")
            try check(!store.canEditMapping && !store.beginMappingEditor(UUID()), "Active theme still opened a mapping editor")
            store.stopTheme()
            try check(store.runtime.enabled && store.switchingTheme, "Repeated stop bypassed the four-second activation gate")
            rejected = false
            do { try store.applyMapping(precise, to: row.id, deleteUnused: false) }
            catch { rejected = true }
            try check(rejected && store.theme == before, "Accepted active-theme mapping edit")
            store.saveNow(wait: true)
            let activeArchive = try Data(contentsOf: folder.appendingPathComponent(row.id + ".gallery"))
            let starts = store.runtime.starts.count
            store.selectTheme(otherRow.id)
            let deadline = Date().addingTimeInterval(5)
            while store.importing && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
            try check(!store.importing && store.selectedThemeID == otherRow.id, "Could not browse the other theme")
            try check(store.runtime.enabled && store.activeThemeID == row.id && store.canEditMapping,
                      "Running theme disabled another theme's independent mapping editor")
            let browsing = store.theme
            store.setAppearance(CursorAppearance(smoothEdges: false, shadow: true))
            store.setIdleEnabled(false); store.setClickEnabled(false); store.setDefaultIdleDelay(37)
            store.setAppExcluded("test.existing", excluded: false); store.setAppExcluded("test.new", excluded: true)
            store.saveIfNeeded() // Also called when returning to the gallery without changing selection.
            try check(!store.canEditThemeDefaults && store.theme == browsing && store.selectedThemeID == otherRow.id,
                      "Browsing or leaving another theme unlocked the settings sheet")
            store.setThemeScale(1.2); store.setRoleScale(1.5, for: text)
            try check(store.canEditSize && store.theme.pointerScale == 1.2 && store.theme.roles[0].scale == 1.5,
                      "Running a theme locked another theme's size controls")
            store.setPixelArt(true)
            try check(store.theme.appearance.pixelArt, "Inactive theme's own pixel-art control was locked")
            let otherSession = UUID()
            try check(store.beginMappingEditor(otherSession), "Another theme's mapping editor was still locked")
            var otherMapping = ThemeMapping.draft(for: store.theme)
            otherMapping.bindings[vertical] = choice
            try store.applyMapping(otherMapping, to: otherRow.id, deleteUnused: false)
            store.saveNow(wait: true); store.endMappingEditor(otherSession)
            try check(store.runtime.enabled && store.activeThemeID == row.id && store.runtime.starts.count == starts
                      && (try Data(contentsOf: folder.appendingPathComponent(row.id + ".gallery"))) == activeArchive,
                      "Editing another theme restarted or changed the active theme")
            print("PASS another theme's mapping remains editable and saves without changing the running theme")
            store.runtime.stop()
            try check(!store.runtime.enabled && store.canEditThemeDefaults, "Stopping did not unlock the browsed theme")
            var appearance = store.theme.appearance; appearance.smoothEdges = false; appearance.shadow = true
            store.setAppearance(appearance); store.setDefaultIdleDelay(37)
            store.setIdleEnabled(false); store.setClickEnabled(false)
            store.setAppExcluded("test.existing", excluded: false); store.setAppExcluded("test.new", excluded: true)
            store.saveNow(wait: true)
            let saved = try ThemeFiles.load(folder.appendingPathComponent(otherRow.id + ".gallery"))
            try check(saved.appearance == appearance && saved.idleDelay == 37 && !saved.idleEnabled && !saved.clickEnabled
                      && saved.excludedBundleIDs == ["test.new"], "Settings did not persist after stopping without reselecting")
            print("PASS running-session settings lock across browsing and return, unlock and save on stop")
            store.selectTheme(row.id)
            let reloadDeadline = Date().addingTimeInterval(5)
            while store.importing && Date() < reloadDeadline { try await Task.sleep(nanoseconds: 10_000_000) }
            try check(store.canEditSize && store.selectedThemeID == row.id, "Stopping left the original theme locked")
            store.setThemeScale(1.35); store.setRoleScale(1.15)
            store.saveNow(wait: true)
            let resized = try ThemeFiles.load(folder.appendingPathComponent(row.id + ".gallery"))
            try check(resized.pointerScale == 1.35 && resized.roles.first(where: { $0.id == store.selectedRole })?.scale == 1.15,
                      "Sizes changed after stopping did not persist")
            print("PASS active theme and role sizes locked, other theme editable, unlock and persist on stop")
            print("PASS stale-window and active-theme protection; no global cursor writes")
            let cache = MappingFrameCache(), clip = source.clip(.normal)!, png = clip.frames[0]
            let sharp = await cache.image(png, clip: clip, appearance: CursorAppearance(smoothEdges: false))
            let pixel = await cache.image(png, clip: clip, appearance: CursorAppearance(pixelArt: true))
            let smooth = await cache.image(png, clip: clip, appearance: CursorAppearance())
            let shadow = await cache.image(png, clip: clip, appearance: CursorAppearance(shadow: true))
            try check(sharp != nil && sharp === pixel && sharp !== smooth && shadow != nil && shadow!.width > sharp!.width,
                      "Mapping previews ignored pixel rules or shadow")
            for index in 0..<140 {
                let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.setFillColor(NSColor(hue: Double(index) / 140, saturation: 1, brightness: 1, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
                _ = await cache.image(try CursorImages.png(context.makeImage()!), clip: clip, appearance: CursorAppearance())
            }
            let usage = await cache.footprint()
            try check(usage.count <= 128 && usage.bytes <= 24 * 1024 * 1024, "Mapping cache exceeded its budget")
            await cache.clear(); try check(await cache.footprint().count == 0, "Mapping cache did not release frames")
            print("PASS shared mapping raster cache, sharp/pixel parity, shadow, hard budget and release")
            let nativeURL = URL(fileURLWithPath: "Resources/NativeCursorPreviews.plist")
            let native = await NativeMappingArtwork.load(from: nativeURL)
            try check(native[text] != nil && native[vertical] != nil && native.count == ThemeMapping.nativeRoles.count,
                      "Missing common native preview artwork")
            let cacheURL = root.appendingPathComponent("native-cache/previews.plist")
            let systemResources = URL(fileURLWithPath: "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors")
            let built = await NativeMappingArtwork.load(fallback: nativeURL, resources: systemResources, cache: cacheURL, system: "TestOS-1")
            let emptyResources = root.appendingPathComponent("no-system-files")
            let hit = await NativeMappingArtwork.load(fallback: nativeURL, resources: emptyResources, cache: cacheURL, system: "TestOS-1")
            try check(built == native && hit == built, "Generated original cache was not reused")
            let refreshed = await NativeMappingArtwork.load(fallback: nativeURL, resources: emptyResources, cache: cacheURL, system: "TestOS-2")
            try check(refreshed.count == native.count && refreshed[text] != native[text], "System upgrade did not invalidate cache or bundled fallback was missing")
            try Data("invalid".utf8).write(to: cacheURL)
            let repaired = await NativeMappingArtwork.load(fallback: nativeURL, resources: systemResources, cache: cacheURL, system: "TestOS-2")
            try check(repaired == native, "Corrupted cache did not rebuild safely")
            var damaged = try PropertyListSerialization.propertyList(from: Data(contentsOf: cacheURL), format: nil) as! [String: Any]
            var cachedClips = damaged["clips"] as! [String: Any]
            var cachedText = cachedClips[text] as! [String: Any]
            cachedText["frames"] = [Data("broken PNG".utf8)]; cachedClips[text] = cachedText; damaged["clips"] = cachedClips
            try PropertyListSerialization.data(fromPropertyList: damaged, format: .binary, options: 0).write(to: cacheURL)
            let repairedImage = await NativeMappingArtwork.load(fallback: nativeURL, resources: systemResources, cache: cacheURL, system: "TestOS-2")
            try check(repairedImage == native, "Valid cache metadata hid a broken preview image")
            print("PASS local OS files + complete compatibility fallback: \(native.count) roles; cache hit, OS invalidation and corrupt-header/image rebuild")
            let area = CGSize(width: 84, height: 84)
            var rowSizes: [CGSize] = [], columnSizes: [CGSize] = []
            for (ids, row) in [(["com.apple.cursor.21", "com.apple.cursor.22", "com.apple.cursor.23"], true), (["com.apple.cursor.17", "com.apple.cursor.18", "com.apple.cursor.19"], false)] {
                for id in ids {
                    guard let clip = native[id], let data = clip.frames.first else { throw ThemeError.invalid("Missing native resize fixture") }
                    let image = try CursorImages.bitmap(data)
                    let size = MappingPreviewSizing.size(mode: .nativeMode(id: id, clips: native),
                        image: CGSize(width: image.width, height: image.height), available: area)
                    if row { rowSizes.append(size) } else { columnSizes.append(size) }
                }
            }
            try check(rowSizes.allSatisfy { abs($0.width - rowSizes[0].width) < 0.01 && $0.height <= 73 }, "Row-resize bars changed size between one-way and two-way cursors")
            try check(columnSizes.allSatisfy { abs($0.height - columnSizes[0].height) < 0.01 && $0.width <= 73 }, "Column-resize bars changed size between one-way and two-way cursors")
            print("PASS real system row/column variants share their crossbar size and fit the preview square")
            // A theme's journal and current registered images must never
            // supply display-only original system artwork.
            let recovery = root.appendingPathComponent("native-preview.plist")
            let dictionary = try CursorImages.capeDictionary(clip)
            try PropertyListSerialization.data(fromPropertyList: ["com.apple.coregraphics.Arrow": dictionary], format: .binary, options: 0).write(to: recovery)
            let rejectedArtwork = await NativeMappingArtwork.load(from: recovery)
            let missing = await NativeMappingArtwork.load(from: root.appendingPathComponent("missing.plist"))
            let repeated = await NativeMappingArtwork.load(from: nativeURL)
            try check(rejectedArtwork.isEmpty && missing.isEmpty && repeated == native,
                      "Native previews accepted theme recovery artwork or changed between loads")
            try check(native["com.apple.coregraphics.Wait"]?.frames.count == 30 && native["com.apple.cursor.39"]?.frames.count == 1,
                      "Native originals were replaced or their animation was sampled")
            let textImage = try CursorImages.bitmap(native[text]!.frames[0])
            let verticalImage = try CursorImages.bitmap(native[vertical]!.frames[0])
            try check(max(textImage.width, textImage.height) == 192, "Bundled system artwork did not retain Retina preview resolution")
            try check(textImage.height > textImage.width && verticalImage.width > verticalImage.height,
                      "System text-layout resource names were confused with the cursor's orientation")
            print("PASS bundled Retina originals ignore theme journals and missing files; all native animation frames retained")
            try checkImmediateLineInputAndSizing()
            print("PASS immediate line clicks, same-line double-click unlink, card hit exclusion and uniform / adaptive preview size")
            try checkBundledArtwork(native)
            try await checkCenteredArtwork()
            print("PASS fixed native artwork centering and stable adaptive theme animation canvas")
            try await checkScrollViewport()
            print("PASS hidden scroll viewport follows top, deep scroll, resize and return without opening a window")
        } catch { print("FAIL:", error.localizedDescription); exit(1) }
    }
    static func checkImmediateLineInputAndSizing() throws {
        var clicks = MappingLineClicks()
        let point = CGPoint(x: 300, y: 100)
        try check(clicks.down(line: "a", count: 1, point: point, time: 1, interval: 0.5) == .select("a"), "Single click waited for a second click")
        try check(clicks.down(line: "a", count: 2, point: point, time: 1.1, interval: 0.5) == .disconnect("a"), "Consecutive double click did not unlink")
        _ = clicks.down(line: "a", count: 1, point: point, time: 2, interval: 0.5)
        try check(clicks.down(line: "b", count: 2, point: point, time: 2.1, interval: 0.5) == .select("b"), "Clicking another crossing line unlinked it")
        try check(clicks.down(line: nil, count: 1, point: point, time: 3, interval: 0.5) == .select(nil), "Blank click did not deselect")
        try check(clicks.down(line: "b", count: 2, point: point, time: 3.1, interval: 0.5) == .select("b"), "Blank click failed to end double click sequence")
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 760))
        let view = MappingBoardInputView(frame: parent.bounds); parent.addSubview(view)
        view.configure(cards: [CGRect(x: 35, y: 20, width: 160, height: 160)], lines: [], selected: nil, action: { _ in })
        let inside = parent.convert(NSPoint(x: 100, y: 100), from: view)
        let blank = parent.convert(NSPoint(x: 350, y: 100), from: view)
        try check(view.hitTest(inside) == nil && view.hitTest(blank) == nil && !view.consumesMouseDown(at: CGPoint(x: 100, y: 100)) && view.consumesMouseDown(at: CGPoint(x: 350, y: 100)), "Line input stole a card's first click or missed the background")
        let area = CGSize(width: 84, height: 84)
        let h = MappingPreviewSizing.size(mode: .native, image: CGSize(width: 256, height: 107), available: area)
        let v = MappingPreviewSizing.size(mode: .native, image: CGSize(width: 107, height: 256), available: area)
        try check(h.width == v.height && h.height == v.width && h.width == 72, "Native cursor size changed with its orientation")
        let small = MappingPreviewSizing.size(mode: .material, image: CGSize(width: 16, height: 16), available: area)
        let normal = MappingPreviewSizing.size(mode: .material, image: CGSize(width: 96, height: 96), available: area)
        let large = MappingPreviewSizing.size(mode: .material, image: CGSize(width: 512, height: 256), available: area)
        try check(small.width == 72 && normal.width == 72 && large.width == 72 && large.height == 36, "Material sizing did not adapt independently to its visible image")
        let grouped = MappingScaleGroups.smaller(["small": 1.25, "near": 1.27, "next": 1.29, "edge": 1.275,
                                                  "zero": 0, "invalid": .nan, "infinite": .infinity])
        try check(grouped == ["small": 1.25, "near": 1.25, "edge": 1.25, "next": 1.29],
                  "Nearby scales were not lowered together, chained too far, or accepted invalid values")
    }
    static func checkBundledArtwork(_ clips: [String: CursorClip]) throws {
        for (id, clip) in clips {
            let images = try clip.frames.map(CursorImages.bitmap)
            guard let first = images.first else { throw ThemeError.invalid("Missing bundled frame: " + id) }
            try check(images.allSatisfy { $0.width == first.width && $0.height == first.height && max($0.width, $0.height) <= 192 },
                      "Bundled animation has unstable or oversized canvases: " + id)
            var union = CGRect.null
            for image in images {
                guard let bounds = MappingVisiblePixels.bounds(image) else { throw ThemeError.invalid("Empty bundled glyph: " + id) }
                union = union.union(bounds)
            }
            try check(abs(union.midX - Double(first.width) / 2) <= 3 && abs(union.midY - Double(first.height) / 2) <= 3,
                      "Bundled glyph is not centered: " + id)
        }
    }
    static func checkCenteredArtwork() async throws {
        func frame(x: Int) throws -> Data {
            var pixels = [UInt8](repeating: 0, count: 80 * 64 * 4)
            for y in 7..<15 { for col in x..<(x + 12) {
                let i = (y * 80 + col) * 4; pixels[i] = 255; pixels[i + 3] = 255
            } }
            let image = CGImage(width: 80, height: 64, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 320,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            return try CursorImages.png(image)
        }
        let source = CursorClip(frames: [try frame(x: 32), try frame(x: 40)], frameDuration: 0.09, width: 80, height: 64, hotX: 36, hotY: 10)
        let cache = MappingFrameCache()
        guard let bounds = await cache.canvas(source, appearance: CursorAppearance()) else { throw ThemeError.invalid("Missing adaptive material bounds") }
        try check(abs(bounds.minX - 0.39) < 0.001 && abs(bounds.width - 0.27) < 0.001,
                  "Adaptive preview did not use the union of both moving frames")
        try check(source.frames.count == 2 && source.frameDuration == 0.09 && source.width == 80,
                  "Adapting a preview changed its original animation or canvas")
        let cached = await cache.canvas(source, appearance: CursorAppearance())
        try check(cached == bounds, "Adaptive bounds were unstable between frames")
        let assets = [1.25, 1.27, 1.30].enumerated().map { index, factor -> MappingMaterialAsset in
            var clip = source
            // Use identical raster pixels with different logical point sizes.
            // Grouping pixel-space fit factors would incorrectly merge all three.
            clip.width = 28 / (bounds.width * factor); clip.height = clip.width * 0.8
            return MappingMaterialAsset(id: String(index), clip: clip)
        }
        let presented = await cache.materials(assets, appearance: CursorAppearance(), available: CGSize(width: 40, height: 84))
        try check(abs((presented["0"]?.factor ?? 0) - 1.25) < 0.001 && presented["0"]?.factor == presented["1"]?.factor
                  && abs((presented["2"]?.factor ?? 0) - 1.30) < 0.001,
                  "Theme material presentation did not group scales in logical point units")
        try check(presented.values.allSatisfy { $0.size.width <= 28.001 && $0.size.height <= 72.001 },
                  "Scale normalization enlarged a preview beyond its available stage")
        try check(presented["1"]?.clip == assets[1].clip, "Normalizing display scale mutated the source animation")
        await cache.clear()
    }
    static func checkScrollViewport() async throws {
        final class Document: NSView { override var isFlipped: Bool { true } }
        let early = MappingViewportProbe(frame: .zero)
        early.follow(MappingScrollRequest(centerY: 3200), at: 3200)
        try await Task.sleep(for: .milliseconds(20))
        let earlyScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 780, height: 600))
        let earlyDoc = Document(frame: NSRect(x: 0, y: 0, width: 780, height: 10000))
        earlyDoc.addSubview(early); earlyScroll.documentView = earlyDoc
        var earlyRect = CGRect.zero; early.changed = { earlyRect = $0 }
        try await Task.sleep(for: .milliseconds(50))
        try check(abs(earlyRect.midY - 3200) < 1, "Sidebar navigation was lost before the new window attached")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 780, height: 600))
        let document = Document(frame: NSRect(x: 0, y: 0, width: 780, height: 10000))
        let probe = MappingViewportProbe(frame: .zero)
        var observed = CGRect.zero
        probe.changed = { observed = $0 }
        document.addSubview(probe); scroll.documentView = document
        try await Task.sleep(for: .milliseconds(30))
        try check(observed.minY == 0 && observed.height > 500, "Initial viewport was not captured")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 4800)); scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(30))
        try check(observed.minY == 4800, "Deep-scroll viewport remained on the first screen")
        scroll.frame.size.height = 420; scroll.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        try check(observed.height <= 420 && observed.height > 300, "Viewport ignored resize")
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(30))
        try check(observed.minY == 0, "Viewport did not return to the top")
        var finished: [UUID] = []
        probe.finished = { finished.append($0) }
        let forward = MappingScrollRequest(centerY: 8000)
        let start = observed.midY
        for fraction in [0.0, 0.12, 0.5, 0.91, 1] {
            let cardCenter = start + (forward.centerY - start) * fraction
            probe.follow(forward, at: cardCenter)
            try check(abs(observed.midY - cardCenter) < 1, "Viewport fell behind the card's presentation position")
        }
        try check(finished == [forward.id], "Follow finished before the card or missed its destination")
        let reverse = MappingScrollRequest(centerY: 600)
        probe.follow(reverse, at: 4300)
        try check(abs(observed.midY - 4300) < 1, "Reverse follow missed midpoint")
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 3500)); scroll.reflectScrolledClipView(scroll.contentView)
        let stopped = observed.minY
        probe.follow(reverse, at: 1000); probe.follow(reverse, at: 600)
        try check(observed.minY == stopped && finished == [forward.id, reverse.id], "Automatic follow fought manual scrolling")
        probe.follow(MappingScrollRequest(centerY: 500), at: 500)
        try check(abs(observed.midY - 500) < 1, "Reduced-motion follow ignored destination")
        probe.follow(MappingScrollRequest(centerY: 12000), at: 12000)
        try check(abs(observed.maxY - document.bounds.height) < 1, "Follow went past the bottom")
        probe.follow(MappingScrollRequest(centerY: 0), at: 0)
        try check(observed.minY == 0, "Follow went past the top")
    }
}

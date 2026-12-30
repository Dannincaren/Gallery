import Combine
import Foundation
import GalleryCore

struct MappingSourceFocus: Equatable {
    let id = UUID()
    let sourceID: String
}

struct MappingMaterial: Identifiable {
    let id: String
    let title: String
    let search: MappingSearchText
    var short: String { String(id.split(separator: ".").last ?? "") }
    init(_ role: CursorRole) {
        id = role.id
        title = role.name == "忙" ? L("忙碌") : role.localizedName
        search = MappingSearchText(title, other: [role.name, String(role.id.split(separator: ".").last ?? "")])
    }
}

struct MappingFamily: Identifiable {
    let id: Int
    let name: String
    let items: [MappingNativeRole]
    let rank: Int
}

struct MappingChoices {
    var selected: [MappingNativeRole]
    var remaining: [MappingFamily]
}

struct MappingNotice: Identifiable {
    let id = UUID()
    let text: String
    let focus: String?
    let role: MappingNativeRole?
    let old: String?
    let new: String?
    let fromHistory: Bool
}

@MainActor
final class ThemeMappingDraft: ObservableObject {
    @Published var showingDiscardDecision = false
    private(set) var initial: ThemeMapping
    private(set) var importDefaults: ThemeMapping
    private(set) var arts: [MappingMaterial]
    private let rankedFamilies: [String: [Int]]
    @Published private(set) var mapping: ThemeMapping
    @Published private(set) var focusRequest: MappingSourceFocus?
    @Published private(set) var notice: MappingNotice?
    private var delayed: Task<Void, Never>?
    private var history: [ThemeMapping] = []
    private var future: [ThemeMapping] = []
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var hasChanges: Bool { mapping.bindings != initial.bindings }
    var canSave: Bool { hasChanges && !mapping.bindings.isEmpty }
    var canRestore: Bool { mapping.bindings != importDefaults.bindings }

    init(theme: GalleryTheme) {
        let sample = ThemeMapping.draft(for: theme)
        initial = sample
        mapping = sample
        importDefaults = sample.restoringImportBindings
        let order = [
            "Arrow", "2", "IBeam", "Move", "Wait", "4", "3", "40", "7", "26", "5", "ArrowCtx", "17", "21", "33", "29",
            "39", "Handwriting", "Location", "Person",
        ]
        let arts = sample.sources.map(MappingMaterial.init).sorted {
            (order.firstIndex(of: $0.short) ?? 100) < (order.firstIndex(of: $1.short) ?? 100)
        }
        self.arts = arts
        let original = importDefaults.bindings.mapValues(\.sourceID)
        // Relevance is based on the imported intent, never the last click.
        // This keeps families stable as siblings move to the selected area.
        self.rankedFamilies = Dictionary(
            uniqueKeysWithValues: arts.map { art in
                let own = Set(MappingNativeRole.all.filter { original[$0.id] == art.id }.map(\.family))
                let related: Set<Int> =
                    !own.isDisjoint(with: [6, 7, 8])
                    ? [6, 7, 8] : own.contains(0) || own.contains(3) ? [0, 3] : own.contains(4) ? [4, 5] : []
                return (
                    art.id,
                    MappingNativeRole.families.indices.map { i in own.contains(i) ? 0 : related.contains(i) ? 1 : 2 }
                )
            })
    }

    // Import is saved in the theme independently of the draft. Keep it
    // available even when undoing pairings made before the import.
    func includeImportedSource(_ role: CursorRole) {
        guard !arts.contains(where: { $0.id == role.id }) else { return }
        initial.sources.append(role)
        importDefaults.sources.append(role)
        for index in history.indices { history[index].sources.append(role) }
        for index in future.indices { future[index].sources.append(role) }
        arts.append(MappingMaterial(role))
        mapping.sources.append(role)
    }

    func focus(_ sourceID: String) {
        guard arts.contains(where: { $0.id == sourceID }) else { return }
        focusRequest = MappingSourceFocus(sourceID: sourceID)
    }

    // Keep assignment history independent from live edits in the theme window.
    func resolved(for theme: GalleryTheme) -> ThemeMapping {
        var result = mapping
        result.sources = ThemeMapping.draft(for: theme).sources
        return result
    }

    func roles(_ art: MappingMaterial) -> [MappingNativeRole] {
        MappingNativeRole.all.filter { mapping.bindings[$0.id]?.sourceID == art.id }
    }
    func title(_ id: String?) -> String {
        arts.first { $0.id == id }?.title ?? L("系统默认")
    }
    func visible(_ query: MappingQuery) -> [MappingMaterial] {
        guard !query.isEmpty else { return arts }
        return arts.filter { art in
            query.score(art.search) != nil
                || roles(art).contains {
                    query.score($0.search, also: MappingNativeRole.familySearch[$0.family]) != nil
                }
        }
    }
    func choices(_ art: MappingMaterial, _ query: MappingQuery) -> MappingChoices {
        var selected: [MappingNativeRole] = []
        var buckets = Array(repeating: [MappingNativeRole](), count: MappingNativeRole.families.count)
        var best = Array(repeating: Int.max, count: buckets.count)
        for role in MappingNativeRole.all {
            let family = role.family
            guard let score = query.score(role.search, also: MappingNativeRole.familySearch[family]) else { continue }
            if mapping.bindings[role.id]?.sourceID == art.id {
                selected.append(role)
            } else {
                buckets[family].append(role)
                best[family] = min(best[family], score)
            }
        }
        let groups = buckets.indices.filter { !buckets[$0].isEmpty }.map { i -> MappingFamily in
            let weight = rankedFamilies[art.id]?[i] ?? 2
            return MappingFamily(
                id: i, name: MappingNativeRole.families[i].0, items: buckets[i], rank: best[i] * 100 + weight * 15 + i)
        }.sorted { $0.rank < $1.rank }
        return MappingChoices(selected: selected, remaining: groups)
    }

    func toggle(_ role: MappingNativeRole, in art: MappingMaterial) {
        let current = mapping.bindings[role.id]
        bind(current?.sourceID == art.id ? nil : RoleMappingChoice(sourceID: art.id), to: role.id)
    }

    func bind(_ choice: RoleMappingChoice?, to native: String) {
        var value = mapping
        value.bindings[native] = choice
        replace(value)
    }

    private func replace(_ value: ThemeMapping) {
        guard value != mapping else { return }
        history.append(mapping)
        if history.count > 64 { history.removeFirst() }
        future.removeAll()
        apply(value, verb: "")
    }

    func restoreImportDefaults() { replace(importDefaults) }

    func undo() {
        guard let value = history.popLast() else { return }
        future.append(mapping)
        apply(value, verb: L("已撤回"))
    }

    func redo() {
        guard let value = future.popLast() else { return }
        history.append(mapping)
        apply(value, verb: L("已重做"))
    }

    private func apply(_ next: ThemeMapping, verb: String) {
        let changed = MappingNativeRole.all.filter { mapping.bindings[$0.id] != next.bindings[$0.id] }
        let role = changed.count == 1 ? changed[0] : nil
        let old = role.flatMap { mapping.bindings[$0.id]?.sourceID }
        let new = role.flatMap { next.bindings[$0.id]?.sourceID }
        let prefix = verb.isEmpty ? "" : verb + " · "
        let text: String
        if let role {
            text = prefix + role.title + "    " + title(old) + "  →  " + title(new)
        } else {
            text = prefix + L("恢复默认设置") + " · " + L("\(changed.count) 个光标")
        }
        delayed?.cancel()
        mapping = next
        notice = MappingNotice(
            text: text, focus: new ?? old, role: role, old: old, new: new, fromHistory: !verb.isEmpty)
        delayed = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}

enum MappingSavePrompt: String, Identifiable {
    case native, unused
    var id: String { rawValue }
    static func first(for mapping: ThemeMapping) -> Self? {
        mapping.bindings.count < ThemeMapping.nativeRoles.count ? .native : afterNative(for: mapping)
    }
    static func afterNative(for mapping: ThemeMapping) -> Self? { mapping.unusedSources.isEmpty ? nil : .unused }
}

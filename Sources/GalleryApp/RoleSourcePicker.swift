import SwiftUI
import GalleryCore

struct RoleSourcePicker: View {
    @ObservedObject var store: GalleryStore
    let didAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var themeID = ""
    @State private var roleID = ""
    @State private var motion: Motion = .normal
    @State private var variantID: String?
    @State private var roles: [CursorRole] = []
    @State private var loading = false
    @State private var error: String?
    @State private var requestID = UUID()
    private var sources: [LibraryTheme] { store.library.filter { $0.id != store.selectedThemeID } }
    private var role: CursorRole? { roles.first { $0.id == roleID } }
    private var alternatives: [CursorVariant] {
        guard let role else { return [] }
        let key = motion.rawValue
        return (role.variants[key] ?? []).filter { $0.id != role.selectedVariants[key] }
    }
    private var alternative: CursorVariant? { alternatives.first { $0.id == variantID } }
    private var clip: CursorClip? { alternative?.clip ?? role?.clip(motion) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("从其他主题添加版本")).font(.title2.bold())
            Text(L("所选素材会添加到「\(store.selectedMotion.title)」并切换到新版本。原有版本和其他动画状态都会保留。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if sources.isEmpty {
                ContentUnavailableView(L("还没有其他主题"), systemImage: "folder.badge.plus", description: Text(L("请先导入另一个主题，随后在这里选取它的角色。")))
            } else {
                Picker(L("主题目录"), selection: $themeID) { ForEach(sources) { Text($0.localizedName).tag($0.id) } }
                if loading { ProgressView(L("正在读取主题…")) }
                if let role {
                    Picker(L("光标角色"), selection: $roleID) { ForEach(roles) { Text($0.localizedName).tag($0.id) } }
                    let motions = Motion.allCases.filter { role.clip($0) != nil }
                    if motions.count > 1 || motion != store.selectedMotion {
                        Picker(L("来源状态"), selection: $motion) {
                            ForEach(motions) { Text($0.title).tag($0) }
                        }.disabled(motions.count == 1)
                    }
                    if !alternatives.isEmpty {
                        Picker(L("素材版本"), selection: $variantID) {
                            Text(L("当前素材")).tag(String?.none)
                            ForEach(alternatives) { Text($0.localizedName).tag(Optional($0.id)) }
                        }
                    }
                    if let frame = clip?.frames.first, let image = EditorImageCache.image(frame) {
                        Image(nsImage: image).resizable()
                            .interpolation(store.theme.appearance.effectiveSmoothEdges ? .high : .none).scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 100)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            Spacer(minLength: 0)
            HStack {
                Button(L("取消")) { dismiss() }.buttonStyle(PromptButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("添加为新版本"), action: add)
                    .buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                    .disabled(loading || clip == nil || store.editingActiveTheme || store.importing)
            }
        }.padding(26).frame(width: 530, height: 424)
        .onAppear { themeID = sources.first?.id ?? "" }
        .onChange(of: roleID) { _, _ in
            motion = role?.clip(store.selectedMotion) == nil ? (role?.previewMotion ?? .normal) : store.selectedMotion
            variantID = nil
        }
        .onChange(of: motion) { _, _ in variantID = nil }
        .onChange(of: themeID) { _, id in
            roles = []; roleID = ""; error = nil; loading = true
            let request = UUID(); requestID = request
            store.loadLibraryTheme(id) { result in
                guard requestID == request else { return }
                loading = false
                switch result {
                case .success(let theme):
                    roles = ThemeMapping.draft(for: theme).sources
                    let selected = store.theme.settingsFamily(store.selectedRole)
                    roleID = roles.first(where: { $0.id == selected })?.id ?? roles.first?.id ?? ""
                case .failure(let failure): error = failure.localizedDescription
                }
            }
        }
    }

    private func add() {
        guard let theme = sources.first(where: { $0.id == themeID }), let role, let clip else { return }
        var parts = [theme.localizedName, role.localizedName]
        if motion != .normal { parts.append(motion.title) }
        if let alternative { parts.append(alternative.localizedName) }
        do {
            guard try store.addVariant(clip, name: parts.joined(separator: " · "), for: store.selectedMotion) else { return }
            didAdd()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

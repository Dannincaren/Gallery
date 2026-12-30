import AppKit
import GalleryCore
import SwiftUI
import UniformTypeIdentifiers

struct NewRoleSheet: View {
    @ObservedObject var store: GalleryStore
    let themeID: String
    let added: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Asset {
        let clip: CursorClip
        let name: String
    }
    @State private var assets: [Motion: Asset] = [:]
    @State private var reading: Motion?
    @State private var error: String?
    @State private var readTask: Task<Void, Never>?
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("添加新角色")).font(.title2.bold())
            VStack(spacing: 0) {
                ForEach(Motion.allCases) { motion in
                    if motion != .normal { Divider().padding(.leading, 62) }
                    row(motion)
                }
            }
            .background(.quaternary.opacity(0.26), in: RoundedRectangle(cornerRadius: 12))
            .disabled(reading != nil || finished)
            VStack(alignment: .leading, spacing: 5) {
                Text(L("任选一个或多个状态。五项齐全后自动进入配对。"))
                if assets[.normal] == nil, !assets.isEmpty {
                    Text(L("未导入常态时使用系统原生光标，其他动画照常播放。"))
                } else {
                    Text(L("支持 PNG 序列、GIF、Windows CUR / ANI"))
                }
            }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(L("取消")) { readTask?.cancel(); dismiss() }.buttonStyle(PromptButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("完成并配对"), action: finish)
                    .buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                    .disabled(assets.isEmpty || reading != nil || finished || !store.canEditMapping)
                    .accessibilityIdentifier("finish-new-role")
            }
        }
        .padding(24).frame(width: 480)
        .onDisappear { readTask?.cancel() }
    }

    private func row(_ motion: Motion) -> some View {
        let asset = assets[motion]
        return HStack(spacing: 8) {
            Button { choose(motion) } label: {
                HStack(spacing: 12) {
                    Group {
                        if reading == motion {
                            ProgressView().controlSize(.small)
                        } else if let data = asset?.clip.frames.first, let image = EditorImageCache.image(data) {
                            Image(nsImage: image).resizable()
                                .interpolation(store.theme.appearance.effectiveSmoothEdges ? .high : .none).scaledToFit()
                        } else {
                            Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }.frame(width: 30, height: 30).padding(4)
                        .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    Text(motion.title).fontWeight(.medium)
                    Spacer(minLength: 6)
                    if let asset {
                        Text(asset.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Text(L("\(asset.clip.frames.count) 帧")).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    } else {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }.font(.callout).padding(.vertical, 7).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("import-role-" + motion.rawValue)
            if asset != nil {
                Button {
                    assets[motion] = nil
                    error = nil
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help(L("移除此状态"))
            }
        }.padding(.horizontal, 12)
    }

    private func choose(_ motion: Motion) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .data]
        panel.allowsMultipleSelection = true
        panel.title = motion.title
        panel.message = L("选择 PNG 帧序列、GIF、CUR 或 ANI；多文件按文件名排序。")
        guard panel.runModal() == .OK else { return }
        load(panel.urls, for: motion)
    }

    private func load(_ urls: [URL], for motion: Motion) {
        guard let first = urls.min(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) else { return }
        error = nil
        reading = motion
        readTask = Task { @MainActor in
            do {
                let clip = try await Task.detached(priority: .userInitiated) { try AnimationImport.sequence(urls) }.value
                guard !Task.isCancelled else { return }
                assets[motion] = Asset(clip: clip, name: first.lastPathComponent)
                reading = nil
                if assets.count == Motion.allCases.count { finish() }
            } catch {
                guard !Task.isCancelled else { return }
                reading = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func finish() {
        guard !finished, reading == nil, let first = Motion.allCases.compactMap({ assets[$0] }).first else { return }
        let title = (first.name as NSString).deletingPathExtension
        do {
            let id = try store.addRole(name: title,
                                       clips: assets.mapValues(\.clip), to: themeID)
            finished = true
            added(id)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

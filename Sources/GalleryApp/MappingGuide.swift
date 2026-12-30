import SwiftUI
import GalleryCore

struct MappingGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "info.circle").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(.secondary)
                Text(L("映射说明")).font(.title2.bold())
                Text(L("把喜欢的素材，分配给 macOS 的每一种光标。"))
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("GALLERY").font(.system(size: 10, weight: .medium)).kerning(2.5).foregroundStyle(.tertiary)
            }.padding(24).frame(width: 160, alignment: .leading).frame(maxHeight: .infinity)
                .background(.quaternary.opacity(0.3))
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        action("01", L("选择素材"), L("点按卡片或下方的小图标。"),
                               L("已选光标排在列表开头。按 ⌘F 可搜索名称、用途或拼音。"))
                        action("02", L("调整配对"), L("点按光标即可选中，再点一次取消。"),
                               L("蓝色文字标明当前配对的素材。选中后，光标会从原分组移到这里。"))
                        action("03", L("撤回与恢复"), L("按 ⌘Z 撤回，按 ⇧⌘Z 重做。"),
                               L("恢复默认设置只恢复导入时的配对。此操作可以撤回，已删除的素材无法找回。"))
                        action("04", L("保存更改"), L("点右上角「保存」完成。"),
                               L("有未配对角色时先确认使用系统光标，再单独选择是否删除未用素材。确认列表可在窗口内滚动。"))
                        Divider().padding(.vertical, 2)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("补充说明")).font(.headline)
                            note(L("同一素材下的光标共用主题角色的大小、热点、动画和版本。请在主题侧栏中调整。"))
                            note(L("旧主题中同一素材的设置如有差异，保存映射时沿用侧栏默认显示的角色设置。"))
                            note(L("预览会自动适应卡片。反色 I 型光标的系统原图是红色方块。"))
                            note(L("删除只影响当前主题的本地副本，原始安装包和其他主题不受影响。"))
                        }.padding(.bottom, 4)
                    }.padding(.trailing, 10).padding(.vertical, 2)
                }
                Divider()
                HStack(spacing: 12) {
                    Text(L("以后可通过标题旁的 ⓘ 再次查看。")).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(L("知道了")) { dismiss() }.buttonStyle(PromptButtonStyle(tint: .blue)).keyboardShortcut(.defaultAction)
                }
            }.padding(26)
        }.frame(width: 730, height: 660)
    }
    private func action(_ number: String, _ title: String, _ lead: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary).padding(.top, 4)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.title3.bold())
                Text(lead).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.body)
            }.fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

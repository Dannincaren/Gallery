import Foundation
import GalleryCore

// Names are searchable by their displayed spelling, sound and everyday usage.
// Index once. A search never runs a transliterator for every row as you type.
struct MappingSearchText {
    let exact: [String]
    let extra: [String]
    let initials: [String]
    static func clean(_ value: String) -> String {
        value.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh-Hans")
        )
        .lowercased().filter { $0.isNumber || $0.isLetter }
    }
    init(_ title: String, other: [String] = []) {
        let vocab = [title] + other.flatMap { $0.split(separator: " ").map(String.init) }
        var aliases = Set(vocab.dropFirst().map(Self.clean))
        var abbreviated = Set<String>()
        for word in vocab where word.contains(where: { !$0.isASCII }) {
            guard let latin = word.applyingTransform(.toLatin, reverse: false) else { continue }
            let pieces = latin.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            aliases.insert(Self.clean(latin))
            let first = Self.clean(String(pieces.compactMap(\.first)))
            if first.count >= 2 { abbreviated.insert(first) }
        }
        exact = [Self.clean(title)]
        extra = aliases.filter { !$0.isEmpty }.sorted()
        initials = abbreviated.sorted()
    }
    func score(_ term: String) -> Int? {
        if exact.contains(term) { return 0 }
        if exact.contains(where: { $0.hasPrefix(term) }) { return 1 }
        if exact.contains(where: { $0.contains(term) }) { return 2 }
        if extra.contains(term) { return 3 }
        if extra.contains(where: { $0.contains(term) }) { return 4 }
        if term.count >= 2 && initials.contains(where: { $0.hasPrefix(term) }) { return 5 }
        if term.count >= 2 && term.count <= 22 && (term.count >= 3 || !term.allSatisfy(\.isASCII)) {
            if (exact + extra).contains(where: { Self.near(term, in: $0) }) { return 6 }
        }
        return nil
    }

    // Short ordered fragments, e.g. 拖复 and 调宽. Keep typo tolerance to
    // longer romanized or English words so one-letter queries stay precise.
    private static func near(_ term: String, in target: String) -> Bool {
        let a = Array(term)
        let b = Array(target)
        guard a.count <= b.count + 1 else { return false }
        for start in b.indices where b[start] == a[0] {
            var i = 1
            var j = start + 1
            while i < a.count && j < b.count && j - start < a.count + (term.allSatisfy(\.isASCII) ? 1 : 3) {
                if a[i] == b[j] { i += 1 }
                j += 1
            }
            if i == a.count { return true }
        }
        guard a.count >= 5, a.allSatisfy(\.isASCII), b.allSatisfy(\.isASCII), abs(a.count - b.count) <= 1 else {
            return false
        }
        var i = 0
        while i < min(a.count, b.count) && a[i] == b[i] { i += 1 }
        if i == min(a.count, b.count) { return true }
        if a.count < b.count { return a.dropFirst(i) == b.dropFirst(i + 1) }
        if a.count > b.count { return a.dropFirst(i + 1) == b.dropFirst(i) }
        if a.dropFirst(i + 1) == b.dropFirst(i + 1) { return true }
        return i + 1 < a.count && a[i + 1] == b[i] && a[i] == b[i + 1] && a.dropFirst(i + 2) == b.dropFirst(i + 2)
    }
}

struct MappingQuery {
    let terms: [String]
    init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map { MappingSearchText.clean(String($0)) }.filter {
            !$0.isEmpty
        }
    }
    var isEmpty: Bool { terms.isEmpty }
    func score(_ index: MappingSearchText, also group: MappingSearchText? = nil) -> Int? {
        var rank = 0
        for word in terms {
            if let value = index.score(word) {
                rank += value
            } else if let value = group?.score(word) {
                rank += 8 + value
            } else {
                return nil
            }
        }
        return rank
    }
}

struct MappingNativeRole: Identifiable {
    let id: String
    let title: String
    let systemName: String
    let family: Int
    let search: MappingSearchText
    var short: String { String(id.split(separator: ".").last ?? "") }

    // Order families together, putting dual-axis operations before single edges.
    static let families: [(String, [String])] = [
        (L("常用指针"), ["Arrow", "13", "12", "11", "Move"]),
        (L("文本输入"), ["IBeam", "26", "IBeamXOR"]),
        (L("等待与提示"), ["Wait", "4", "3", "40"]),
        (L("拖放与菜单"), ["2", "5", "24", "25"]),
        (L("精确选择"), ["20", "41", "7", "8"]),
        (L("缩放与截屏"), ["42", "43", "9", "10"]),
        (L("水平调整"), ["19", "17", "18", "28", "38", "27"]),
        (L("垂直调整"), ["23", "21", "22", "32", "31", "36"]),
        (L("对角调整"), ["34", "33", "35", "30", "29", "37", "39"]),
        (L("计数手形"), ["16", "14", "15"]),
    ]
    static let synonyms: [String: String] = [
        "Arrow": "箭头 默认 鼠标 普通 指针 正常选择 pointer arrow",
        "13": "手指 指针 手型 链接 小手 超链接 点击 link hand pointing",
        "12": "手掌 手型 手形 张手 抓手 展开 开手 拖拽 平移 pan grab",
        "11": "手型 手形 拳头 握手 抓取 闭手 拖拽 拖动 grabbing fist",
        "Move": "拖动 位移 四向 平移 拖拽 移动 move",
        "IBeam": "文字 文本 输入 插入 横排 水平 文本选择 字符 打字 text cursor ibeam",
        "26": "竖排 竖直 垂直 文字 文本 输入 竖排文字 打字 vertical text ibeam",
        "IBeamXOR": "反白 反色 文字 文本 输入 打字 反色文本 text ibeam xor",
        "Wait": "加载 忙碌 转圈 彩球 风火轮 菊花 卡顿 wait loading busy beachball",
        "4": "后台 后台运行 等待 加载 处理中 忙碌 沙漏 busy progress",
        "3": "禁止 不可用 阻止 禁用 拒绝 forbidden stop disabled",
        "40": "问号 提示 帮助 help question",
        "2": "拖动链接 链接 别名 快捷方式 拖放 拖拽 drag alias",
        "5": "拷贝 拖放 拖动复制 复制拖放 拖拽 加号 drag copy",
        "24": "右键 菜单 选项 候选选择 context menu",
        "25": "删除 移除 消失 拖出 poof delete",
        "20": "十字 准星 精准选择 瞄准 crosshair",
        "41": "表格 十字 单元 选格 cell",
        "7": "十字 准星 精准 crosshair", "8": "十字 准星 精准 crosshair",
        "9": "截图 区域 框选 截屏选区 snapshot screenshot",
        "10": "截图 窗口 窗口截图 snapshot screenshot",
        "42": "放大镜 缩放 加号 放大 zoom in", "43": "放大镜 缩放 减号 缩小 zoom out",
        "19": "左右 横向 水平 列宽 横向拉伸 左右拉伸 列调整",
        "17": "左 左拉 左侧 列宽", "18": "右 右拉 右侧 列宽",
        "23": "上下 纵向 竖向 垂直 行高 竖向拉伸 上下拉伸 行调整",
        "21": "上 上拉 上方 行高", "22": "下 下拉 下方 行高",
        "28": "左右 水平 横向 双向 左右拉伸 横向拉伸",
        "38": "左 向左 左侧 左拉", "27": "右 向右 右侧 右拉",
        "32": "上下 竖向 纵向 垂直 双向 上下拉伸 竖向拉伸",
        "31": "上 向上 上边 上拉", "36": "下 向下 下边 下拉",
        "34": "左上右下 左上角 右下角 双向 斜向 斜拉",
        "33": "左上 左上角 斜向 斜拉", "35": "右下 右下角 斜向 斜拉",
        "30": "右上左下 右上角 左下角 双向 斜向 斜拉",
        "29": "右上 右上角 斜向 斜拉", "37": "左下 左下角 斜向 斜拉",
        "39": "缩放 调整大小 resize",
        "16": "加减 手型 上下", "14": "增加 手型 上调", "15": "减少 手型 下调",
    ]
    static let familySearch = families.enumerated().map { i, pair in
        MappingSearchText(
            pair.0,
            other: (6...8).contains(i) ? ["拉伸 缩放 大小 尺寸 resize", ["横向 左右", "纵向 上下 竖向", "斜向 四角 对角线"][i - 6]] : [])
    }
    static let all: [MappingNativeRole] = {
        let lookup = Dictionary(
            uniqueKeysWithValues: ThemeMapping.nativeRoles.map { (String($0.id.split(separator: ".").last ?? ""), $0) })
        return families.enumerated().flatMap { index, pair in
            pair.1.compactMap { short -> MappingNativeRole? in
                guard let descriptor = lookup[short] else { return nil }
                let system = NativeCursorCatalog.systemName(descriptor.id)
                let title = GalleryLocalization.label(descriptor.title)
                let name = system.hasPrefix("com.apple.") ? short : system
                let search = MappingSearchText(
                    title,
                    other: [
                        descriptor.title, name, MappingSearchText.clean(name), descriptor.resource,
                        synonyms[short] ?? "",
                    ])
                return MappingNativeRole(
                    id: descriptor.id, title: title, systemName: system, family: index, search: search)
            }
        }
    }()
}

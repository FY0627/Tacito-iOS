import SwiftUI
import BKModel

/// 选币种的一项：国旗、中文名、代码和英文名。搜索时还比较繁体、手机语言的名称和国家 / 地区名。
struct CurrencyEntry: Identifiable, Hashable, Sendable {
    let code: CurrencyCode
    let name: String
    /// 例如「HKD · Hong Kong Dollar」
    let detail: String
    let flag: String?
    let keys: [String]
    var id: String { code.rawValue }
}

/// 选币种页面「全部币种」里的一组：首字母相同的币种
struct CurrencySection: Identifiable, Sendable {
    let letter: String
    let entries: [CurrencyEntry]
    var id: String { letter }
}

/// 汇率数据源支持的全部币种。第一次用到时生成（要查系统的名称），添加账户等页面出现时先在后台准备好。
/// 按选的语言（`AppLanguage`）各生成一份：简体按拼音排、分组，英文按英文名称，台湾按币种代码（台湾不用拼音）
enum CurrencyCatalog {
    static var all: [CurrencyEntry] { built.all }
    static var common: [CurrencyEntry] { built.common }
    /// 按首字母 A–Z 分组（侧边的字母索引跳到这里），不是字母开头的放在最后的「#」
    static var sections: [CurrencySection] { built.sections }

    static func entry(_ code: CurrencyCode) -> CurrencyEntry {
        built.byCode[code.rawValue] ?? makeEntry(code)
    }

    /// 名称完全一样 > 开头一样 > 包含；同样像时按列表顺序
    static func search(_ query: String) -> [CurrencyEntry] {
        let q = BankCatalog.normalize(query)
        guard !q.isEmpty else { return all }
        var scored: [(score: Int, order: Int, entry: CurrencyEntry)] = []
        for (order, entry) in all.enumerated() {
            var best = Int.max
            for key in entry.keys {
                if key == q { best = 0; break }
                if key.hasPrefix(q) { best = min(best, 1) } else if key.contains(q) { best = min(best, 2) }
            }
            if best < Int.max { scored.append((best, order, entry)) }
        }
        return scored.sorted { ($0.score, $0.order) < ($1.score, $1.order) }.map(\.entry)
    }

    /// 在后台生成列表，打开选币种页面时不卡
    static func prepare() async {
        await Task.detached(priority: .utility) { _ = CurrencyCatalog.sections.count }.value
    }

    private struct Built {
        let all: [CurrencyEntry]
        let common: [CurrencyEntry]
        let sections: [CurrencySection]
        let byCode: [String: CurrencyEntry]
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [AppLanguage: Built] = [:]

    private static var built: Built {
        let language = AppLanguage.resolved
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[language] { return cached }
        let value = build(language)
        cache[language] = value
        return value
    }

    private static func build(_ language: AppLanguage) -> Built {
        let entries = CurrencyCode.supported.map(makeEntry)
        let all: [CurrencyEntry] = switch language {
        case .english: entries.sorted { $0.name.compare($1.name, locale: english) == .orderedAscending }
        case .zhHant: entries.sorted { $0.code.rawValue < $1.code.rawValue }
        default: entries.sorted { $0.name.compare($1.name, locale: simplifiedChinese) == .orderedAscending }
        }
        var groups: [String: [CurrencyEntry]] = [:]
        for entry in all { groups[initial(entry, language), default: []].append(entry) }
        let sections = groups.keys
            .sorted { a, b in a == "#" ? false : b == "#" ? true : a < b }
            .map { CurrencySection(letter: $0, entries: groups[$0] ?? []) }
        let byCode = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let common = CurrencyCode.common.map { byCode[$0.rawValue] ?? makeEntry($0) }
        return Built(all: all, common: common, sections: sections, byCode: byCode)
    }

    /// 分组的首字母：简体是名称拼音的首字母，英文是名称的首字母，台湾是代码的首字母
    private static func initial(_ entry: CurrencyEntry, _ language: AppLanguage) -> String {
        let text: String = switch language {
        case .zhHant: entry.code.rawValue
        case .english: entry.name
        default: entry.name.applyingTransform(.mandarinToLatin, reverse: false) ?? entry.name
        }
        let latin = text.applyingTransform(.stripDiacritics, reverse: false) ?? text
        guard let first = latin.uppercased().unicodeScalars.first, first.isASCII, CharacterSet.uppercaseLetters.contains(first) else {
            return "#"
        }
        return String(first)
    }

    private static let simplifiedChinese = Locale(identifier: "zh_Hans")
    private static let english = Locale(identifier: "en")
    private static let nameLocales = [Locale(identifier: "zh_Hant"), Locale.current]
    private static let regionLocales = [Locale(identifier: "zh_Hans"), Locale(identifier: "zh_Hant"), Locale(identifier: "en"), Locale.current]
    private static let isoRegions = Set(Locale.Region.isoRegions.map(\.identifier))

    private static func makeEntry(_ code: CurrencyCode) -> CurrencyEntry {
        let raw = code.rawValue
        let region = regionCode(raw)
        var names = [raw, code.chineseName, code.localizedName, code.englishName]
        names += nameLocales.compactMap { $0.localizedString(forCurrencyCode: raw) }
        if let region { names += regionLocales.compactMap { $0.localizedString(forRegionCode: region) } }
        var keys: [String] = []
        for name in names {
            let key = BankCatalog.normalize(name)
            if !key.isEmpty, !keys.contains(key) { keys.append(key) }
        }
        // 英文界面的名称已经是英文，下面一行只写代码
        let detail = code.englishName == raw || AppLanguage.resolved == .english ? raw : "\(raw) · \(code.englishName)"
        return CurrencyEntry(code: code, name: code.localizedName, detail: detail, flag: region.map(flag), keys: keys)
    }

    /// 币种代码的前两位多数是国家 / 地区代码；欧元用欧盟。X 开头的是多国共用的货币，没有国旗
    private static func regionCode(_ code: String) -> String? {
        if code == "EUR" { return "EU" }
        guard code.count == 3, !code.hasPrefix("X") else { return nil }
        let region = String(code.prefix(2))
        return isoRegions.contains(region) ? region : nil
    }

    private static func flag(_ region: String) -> String {
        String(String.UnicodeScalarView(region.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }))
    }
}

/// 选币种：全部 160 多种币种，带国旗，按拼音首字母分组，侧边的 A–Z 索引可以直接跳；
/// 最下面的搜索框（`GlassSearchBar`）可以打中文、英文、代码或国家名，也可以直接往下翻着选。
/// 单选（币种、主币种、主要币种）点一下就返回；多选（多币种账户的其他币种）勾好后点「完成」返回。
/// 记一笔、编辑流水时最上面先列自己的账户里有的币种（`suggested`），其余和添加账户时一样。
struct CurrencyPicker: View {
    let title: String
    @Binding var selection: [CurrencyCode]
    let multiple: Bool
    /// 多选其他币种时的主币种：排在已选的最前面，不能取消
    var fixed: CurrencyCode?
    /// 排在最上面的币种（自己的账户里有的）
    var suggested: [CurrencyCode] = []

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            if !searching {
                if !suggested.isEmpty {
                    Section { ForEach(suggested.map(CurrencyCatalog.entry)) { row($0) } } header: { header("我的账户里有的", first: true) }
                }
                // 单选时选着的已经在上面一组里打了勾，不再单列
                let shownChosen = multiple ? chosen : chosen.filter { !suggested.contains($0.code) }
                if !shownChosen.isEmpty {
                    Section { ForEach(shownChosen) { row($0) } } header: { header("已选", first: suggested.isEmpty) }
                }
                Section { ForEach(CurrencyCatalog.common) { row($0) } } header: {
                    header("常用", first: suggested.isEmpty && shownChosen.isEmpty)
                }
                ForEach(CurrencyCatalog.sections) { section in
                    Section(section.letter) { ForEach(section.entries) { row($0) } }
                        .sectionIndexLabel(Text(section.letter))
                }
            } else {
                let results = CurrencyCatalog.search(query)
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(results) { row($0) }
                }
            }
        }
        // 搜出来的几行没有标题
        .compactListTop(titled: !searching)
        .listSectionIndexVisibility(.visible)
        // 列表不跟着键盘变矮：否则收起键盘时列表比键盘晚一步变回原来的高度，
        // 搜索框后面露出一块矩形跟着它回到底部。键盘挡住的几行往下一翻键盘就收起，看得到
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .scrollDismissesKeyboard(.immediately)
        // 自己的搜索框（不用系统的）：点进去和退出时关闭按钮像水滴一样分出来、并回去
        .safeAreaBar(edge: .bottom) {
            GlassSearchBar(text: $query, prompt: "币种、代码或国家")
                .padding(.horizontal, AppLayout.cardInset)
                .padding(.bottom, 6)
        }
        .navigationTitle(title.loc)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if multiple {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// `first`：排在最上面的一组，标题离顶上的按钮近一点（`ListTop`）
    private func header(_ title: LocalizedStringKey, first: Bool) -> some View {
        Text(title).padding(.top, first ? -ListTop.titleLift : 0)
    }

    private var chosen: [CurrencyEntry] {
        let codes = (fixed.map { [$0] } ?? []) + selection.filter { $0 != fixed }
        return codes.map(CurrencyCatalog.entry)
    }

    private func row(_ entry: CurrencyEntry) -> some View {
        let isFixed = entry.code == fixed
        let isSelected = isFixed || selection.contains(entry.code)
        return Button {
            choose(entry.code)
        } label: {
            HStack(spacing: 12) {
                // 颜色用 Color.primary / Color.secondary：按钮里的层级样式 .primary 会跟着强调色变成蓝色
                Group {
                    if let flag = entry.flag {
                        Text(flag).font(.title2)
                    } else {
                        Image(systemName: "globe").font(.title3).foregroundStyle(Color.secondary)
                    }
                }
                .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isFixed ? L("\(entry.name)（主币种）") : entry.name).foregroundStyle(isFixed ? Color.secondary : Color.primary)
                    Text(entry.detail).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(isFixed)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ code: CurrencyCode) {
        if multiple {
            if let index = selection.firstIndex(of: code) { selection.remove(at: index) } else { selection.append(code) }
        } else {
            selection = [code]
            dismiss()
        }
    }
}

/// 表单里的一行：点开选币种页面（单选）
struct CurrencyLink: View {
    let title: String
    @Binding var currency: CurrencyCode?
    /// 排在最上面的币种（自己的账户里有的）
    var suggested: [CurrencyCode] = []

    var body: some View {
        NavigationLink {
            CurrencyPicker(
                title: title, selection: Binding { currency.map { [$0] } ?? [] } set: { currency = $0.first }, multiple: false,
                suggested: suggested
            )
        } label: {
            LabeledContent(title.loc, value: currency.map { "\($0.localizedName) \($0.rawValue)" } ?? L("请选择"))
        }
    }
}

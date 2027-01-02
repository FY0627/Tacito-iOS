import SwiftUI
import BKModel
import BKBackend

/// 「我的 › 分类」：支出、收入、转帐三组。分类全由自己定：增加、删除、改名、换图标、排序，小类可以挪到别的大类下面。
/// 删除时原来的记录还记在这个分类上，分类只标成删除（ADR 0014 修订）。转帐和系统分类（手续费、扣息）自动记账要用，只能改名、换图标。
/// 选分类时点「整理」推进来的也是这一页（`CategoryPickerActions`），在弹出页里拖的时候不让弹出页被拖下去关掉。
///
/// 分类排成和记账页一样的格子（同一个 `CategoryGrid`）：点一下打开分类（只改名称和图标），有小类的先展开；
/// 大类和小类两行最后一格是「添加」；长按拖动排顺序，小类拖到别的大类上就挪进去；拖到屏幕下方的删除图标上松手就删掉，不弹菜单。
/// 都存进账本，记账页、通知、灵动岛跟着变
struct CategoryManagerView: View {
    @Environment(LedgerStore.self) private var store
    @State private var type: CategoryType
    @State private var adding: AddTarget?
    @State private var opened: String?
    @State private var arrangement = CategoryArrangement()

    /// 「添加」加到哪：大类（`parentID` 为 nil）或某个大类的小类
    struct AddTarget: Identifiable {
        let parentID: String?
        var id: String { parentID ?? "" }
    }

    /// `type`：先看哪一组（选分类时点「整理」进来的，是这一笔的收入或支出）
    init(type: CategoryType = .expense) {
        _type = State(initialValue: type)
    }

    var body: some View {
        List {
            // 支出、收入、转帐单独一组、不带框：跟下面格子那一框之间是两组之间的间距，
            // 跟记一笔里币种和账户之间一样（用户 12-18）；这一行只有分段控件那么高
            Section {
                Picker("类型", selection: $type) {
                    ForEach(CategoryType.allCases, id: \.self) { Text($0.displayName.loc).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                CategoryGrid(type: type, arrangement: arrangement, add: { adding = AddTarget(parentID: $0) }) { opened = $0 }
            }
        }
        // 上面和记一笔一样只留一小段（默认空着的分组标题有三十多点高），分组之间的间距也和记一笔一样
        .contentMargins(.top, 6, for: .scrollContent)
        .environment(\.defaultMinListHeaderHeight, 14)
        .environment(\.defaultMinListRowHeight, 0)
        .navigationTitle("分类")
        // 拖动时列表不滚，浮起来的图标盖在整个列表上
        .scrollDisabled(arrangement.active)
        // 从记账的弹出页推进来时：拖着往下走不能把弹出页拖下去关掉（在「我的」里不是弹出页，不起作用）
        .interactiveDismissDisabled(arrangement.active)
        // 删除图标和浮起来的图标都盖在整个列表上
        .overlay {
            ZStack {
                CategoryDeleteZone(arrangement: arrangement)
                CategoryDragOverlay(arrangement: arrangement)
            }
        }
        .navigationDestination(item: $opened) { id in
            CategoryDetailView(categoryID: id)
        }
        .sheet(item: $adding) { target in
            NewCategorySheet(type: type, parentID: target.parentID)
        }
        .alert("操作失败", isPresented: Binding(get: { arrangement.failure != nil }, set: { if !$0 { arrangement.failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(arrangement.failure ?? "")
        }
    }
}

/// 名称和图标：添加和打开分类共用。图标直接排在下面，点一下就换
private struct CategoryForm: View {
    @Binding var name: String
    @Binding var symbol: String
    @FocusState private var naming: Bool
    var focusName = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    CategoryIcon(symbol: symbol)
                    TextField("名称", text: $name)
                        .focused($naming)
                        .submitLabel(.done)
                }
            }
            Section {
                SymbolGrid(symbol: $symbol)
            }
        }
        .compactListTop()
        .onAppear { if focusName { naming = true } }
    }
}

/// 一个分类：只改名称和图标（小类在分类页上排，删除是在分类页上拖到删除图标上，或者选分类时长按）。
/// 选分类时长按「改名称和图标」推进来的也是这一页
struct CategoryDetailView: View {
    let categoryID: String

    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "tag"
    @State private var loaded = false
    @State private var errorText: String?

    var body: some View {
        if let category = store.categoryTree.category(categoryID) {
            CategoryForm(name: $name, symbol: $symbol)
                .navigationTitle(category.localizedName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存", systemImage: "checkmark") { Task { await save(category) } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                                      || (name == category.localizedName && symbol == category.symbol))
                    }
                }
                .onAppear {
                    guard !loaded else { return }
                    name = category.localizedName
                    symbol = category.symbol
                    loaded = true
                }
                .alert("保存失败", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(errorText ?? "")
                }
        } else {
            ContentUnavailableView("分类已删除", systemImage: "tag.slash")
        }
    }

    private func save(_ category: LedgerCategory) async {
        do {
            try await store.updateCategory(id: category.id, name: name, symbol: symbol)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// 新增分类：输入名称、点一个图标
struct NewCategorySheet: View {
    let type: CategoryType
    let parentID: String?
    /// 加好了：选分类时拿来直接选上
    var added: ((LedgerCategory) -> Void)? = nil

    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "tag"
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            CategoryForm(name: $name, symbol: $symbol, focusName: true)
                .navigationTitle(parentID == nil ? "添加大类" : "添加小类")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存", systemImage: "checkmark") { Task { await save() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .alert("保存失败", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(errorText ?? "")
                }
        }
    }

    private func save() async {
        do {
            let category = try await store.addCategory(CategoryDraft(type: type, parentID: parentID, name: name, symbol: symbol))
            added?(category)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

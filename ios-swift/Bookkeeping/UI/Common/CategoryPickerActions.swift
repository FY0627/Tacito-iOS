import SwiftUI
import BKModel

/// 选分类时就地管理分类（[计划](../../../../docs/plans/manage-categories-in-picker.md) R01–R03，用户 12-18）：
/// 格子最后一格「添加」，加完选上；长按一个分类改名称和图标、删除；「分类」标题右边「整理」推进去「我的 › 分类」那一页。
/// 待分类、记一笔、编辑流水各放一个：格子（`CategoryGrid` 的 `actions`）、标题（`CategoryPickerHeader`）、
/// 表单外面的 `categoryPickerActions`（弹出、推进去的页面不挂在表单里面：表单是懒加载的列表，滚走的行会把它们带走）
@MainActor
@Observable
final class CategoryPickerActions {
    /// 「添加」加到哪
    var adding: CategoryManagerView.AddTarget?
    /// 长按「改名称和图标」的分类
    var editing: String?
    /// 点了「整理」
    var organizing = false
    /// 长按删除没删成的原因
    var failure: String?
}

/// 选分类那一节的标题：左边「分类」，右边「整理」。转帐的分类是系统的三个，没有「整理」
struct CategoryPickerHeader: View {
    let type: CategoryType
    let actions: CategoryPickerActions

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("分类")
            Spacer(minLength: 8)
            if type != .transfer {
                Button("整理") { actions.organizing = true }
            }
        }
    }
}

extension View {
    /// 选分类时管理分类要弹出、推进去的页面：挂在表单外面、导航栈里面。
    /// `selected` 是正选着的分类：加完选上新加的；选着的被删掉（长按删的、整理页里拖到删除图标上的）就清掉
    func categoryPickerActions(_ actions: CategoryPickerActions, type: CategoryType, selected: Binding<String?>) -> some View {
        modifier(CategoryPickerActionsModifier(actions: actions, type: type, selected: selected))
    }
}

private struct CategoryPickerActionsModifier: ViewModifier {
    @Bindable var actions: CategoryPickerActions
    let type: CategoryType
    @Binding var selected: String?
    @Environment(LedgerStore.self) private var store

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.adding) { target in
                NewCategorySheet(type: type, parentID: target.parentID) { selected = $0.id }
            }
            .navigationDestination(item: $actions.editing) { id in
                CategoryDetailView(categoryID: id)
            }
            .navigationDestination(isPresented: $actions.organizing) {
                CategoryManagerView(type: type)
            }
            .onChange(of: store.categoryTree) { old, new in
                // 只管这一次删掉的：本来就记在已删除分类上的流水（编辑流水时）不动
                if let id = selected, Self.visible(id, in: old), !Self.visible(id, in: new) { selected = nil }
            }
            .alert("操作失败", isPresented: Binding(get: { actions.failure != nil }, set: { if !$0 { actions.failure = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(actions.failure ?? "")
            }
    }

    /// 选分类的格子里还有没有它：没删，所在的大类也没删
    private static func visible(_ id: String, in tree: CategoryTree) -> Bool {
        guard let category = tree.category(id), !category.hidden else { return false }
        guard let parentID = category.parentID else { return true }
        return tree.category(parentID)?.hidden == false
    }
}

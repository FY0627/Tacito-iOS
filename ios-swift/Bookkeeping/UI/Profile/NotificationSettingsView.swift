import SwiftUI
import UIKit
import BKModel

/// 摘要卡片只在用户主动选用后参与截图记账。
/// 打开的那一种下面显示一条演示，看得出会收到什么样的；关了演示就收起来。记账结果选「全部」时演示的通知可以长按，走一遍真的长按选分类。
/// 演示的文字和真的通知是同一套写法（`IngestNotifier.message`、导入汇率的标题和正文），卡号、金额是假的。
/// 打开通知时要通知权限，被拒绝就关回去，提示去系统设置。
struct NotificationSettingsView: View {
    @Environment(ExchangeRateStore.self) private var rates
    @AppStorage(IngestNotifier.modeKey) private var notifyMode = IngestNotifier.Mode.off.rawValue
    @AppStorage(ImportExchangeRatesIntent.notifyKey) private var notifyRates = true
    @AppStorage(IngestNotifier.deliveryKey) private var delivery = IngestNotifier.prompt.delivery
    @AppStorage(IngestNotifier.islandModeKey) private var islandMode = IngestNotifier.prompt.islandMode
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @State private var notifyDenied = false
    /// 长按的那条演示通知在屏幕上的位置：有值就弹出长按演示，选项在它那里弹出来。
    /// 跟着弹出一起传进去（`fullScreenCover(item:)`）：分开存一个位置、一个开关时，弹出来拿到的是旧的位置（.zero），通知挤在左上角
    @State private var longPressAnchor: LongPressAnchor?
    @Environment(LedgerStore.self) private var store
    @Environment(\.openURL) private var openURL
    private let hasIsland = DynamicIsland.isPresent(model: LiveCategoryActivity.modelIdentifier)

    private var mode: IngestNotifier.Mode { IngestNotifier.Mode(rawValue: notifyMode) ?? .off }

    // 分成几块写：整个 Form 写在一起时编译器推不出类型（CI 上 Xcode 27 报 failed to produce diagnostic）
    var body: some View {
        Form {
            ratesSections
            ingestSections
            SummaryExampleSection(hasIsland: hasIsland, mode: $delivery, islandMode: $islandMode)
        }
        .animation(.smooth(duration: 0.3), value: notifyMode)
        .animation(.smooth(duration: 0.3), value: notifyRates)
        .animation(.smooth(duration: 0.3), value: islandMode)
        .compactListTop()
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: notifyMode) { _, mode in
            guard mode != IngestNotifier.Mode.off.rawValue else { return }
            askPermission { notifyMode = IngestNotifier.Mode.off.rawValue }
        }
        .onChange(of: delivery) { Task { await LiveCategoryActivity.endAll() } }
        .onChange(of: islandMode) {
            // 岛上正在显示的收起，留在待分类：换成别的样子以后，下一笔按新的来
            Task { await LiveCategoryActivity.endAll() }
        }
        .onChange(of: notifyRates) { _, on in
            guard on else { return }
            askPermission { notifyRates = false }
        }
        .fullScreenCover(item: $longPressAnchor) { longPressDemo(at: $0.rect) }
        .alert("没有通知权限", isPresented: $notifyDenied) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("在系统设置里允许 Tacito 发送通知。")
        }
    }

    @ViewBuilder
    private var ratesSections: some View {
        Section {
            Toggle(isOn: $notifyRates) {
                Label("导入汇率", systemImage: "arrow.left.arrow.right.circle")
            }
        }
        if notifyRates {
            Section { NotificationPreview(title: L("汇率已更新"), message: ratesExample) }
        }
    }

    @ViewBuilder
    private var ingestSections: some View {
        Section {
            // 菜单按钮右边的文字（选中的项）换了主题色不会马上重画，按主题色重建这一行
            Picker(selection: $notifyMode) {
                ForEach(IngestNotifier.Mode.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                Label("记账结果", systemImage: "bell.badge")
            }
            .id("notify-\(themeColor)")
        }
        // 演示单独一组、没有底色：浮在设置项下面，像一条真的通知。只有「全部」的通知能长按选分类
        if mode != .off {
            Section {
                NotificationPreview(title: nil, message: ingestExample, canLongPress: mode == .all, onLongPress: showLongPress(at:))
            }
        }
    }

    private func longPressDemo(at anchor: CGRect) -> some View {
        NotificationLongPressDemo(message: ingestExample, picker: demoPicker, anchor: anchor, dismiss: hideLongPress)
            .presentationBackground(.clear)
    }

    /// 和真的记账结果通知一样的写法：「全部」是记账成功（可以长按选分类），「仅失败」是没对上卡的一笔
    private var ingestExample: String {
        if mode == .failures {
            let item = IngestItem(
                cardTail: "0000", kind: .purchase, status: nil, amountMinor: nil, currency: .cny, amountText: "32.00",
                result: .pending(.noMatchingAccount)
            )
            return IngestNotifier.message(item, failuresOnly: true) ?? ""
        }
        let item = IngestItem(cardTail: "0000", kind: .purchase, status: nil, amountMinor: 3200, currency: .cny, amountText: nil, result: .recorded)
        return (IngestNotifier.message(item, failuresOnly: false) ?? "") + L("，长按选分类")
    }

    /// 长按演示：系统不从下面滑上来，模糊和按钮自己淡入（`NotificationLongPressDemo`）
    private func showLongPress(at anchor: CGRect) {
        // 还没量到位置就不弹，免得挤在左上角
        guard anchor.width > 0 else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { longPressAnchor = LongPressAnchor(rect: anchor) }
    }

    /// 演示自己做了淡出，关的时候系统不再从下面滑走
    private func hideLongPress() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { longPressAnchor = nil }
    }

    /// 长按演示的按钮：用账本里自己的支出分类，按分类页的顺序（还没选过分类时真的通知也是这样），
    /// 换语言和真的通知一样（`IngestNotifier.pickerLabels`）。翻页、点大类换小类照通知扩展的逻辑（`NotificationPicker`）
    private var demoPicker: NotificationPicker {
        let shown = store.categories.filter { $0.type == .expense && !$0.hidden && !$0.locked }
        let ordered = { (list: [LedgerCategory]) in list.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) } }
        let groups = ordered(shown.filter { $0.parentID == nil }).map { parent in
            NotificationPicker.Group(
                option: NotificationPicker.Option(parent),
                children: ordered(shown.filter { $0.parentID == parent.id }).map(NotificationPicker.Option.init)
            )
        }
        return NotificationPicker(first: nil, groups: groups).localized(name: \.loc, labels: IngestNotifier.pickerLabels)
    }

    /// 导入过汇率的用真的币种数和时间
    private var ratesExample: String {
        let count = rates.rates?.rates.count ?? 160
        let updated = rates.rates?.updatedAt ?? Date()
        return L("已导入 \(count) 个币种的汇率，数据更新于\(Fmt.day(updated))")
    }

    private func askPermission(revert: @escaping () -> Void) {
        Task {
            if !(await IngestNotifier.requestAuthorization()) {
                revert()
                notifyDenied = true
            }
        }
    }
}

/// 长按演示弹在哪：每次长按一个新的，弹出时一起带进去
private struct LongPressAnchor: Identifiable {
    let id = UUID()
    let rect: CGRect
}

/// 演示用的通知横幅，放在设置项下面（样子见 `NotificationCard`）。
/// 记账结果选「全部」时可以长按（`onLongPress`）：和真的通知一样弹出选分类的按钮（`NotificationLongPressDemo`）
private struct NotificationPreview: View {
    let title: String?
    let message: String
    var canLongPress = false
    /// 长按到时间：给出这条通知在屏幕上的位置
    var onLongPress: (CGRect) -> Void = { _ in }

    @State private var pressing = false
    /// 长按到时间的次数：每次震一下
    @State private var longPresses = 0
    /// 在屏幕上的位置（不算按住时的缩小）
    @State private var frame = CGRect.zero

    var body: some View {
        NotificationCard(title: title, message: message)
            // 按住时像系统的通知那样缩一点，到时间弹出按钮
            .scaleEffect(pressing ? 0.96 : 1)
            .animation(.smooth(duration: 0.25), value: pressing)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onLongPressGesture(minimumDuration: 0.4, perform: longPressed, onPressingChanged: pressingChanged)
            .sensoryFeedback(.impact(weight: .medium), trigger: longPresses)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("效果演示"))
            .accessibilityValue(Text([title, message].compactMap { $0 }.joined(separator: " ")))
            .accessibilityAction(named: Text("选分类"), longPressed)
            .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func longPressed() {
        guard canLongPress else { return }
        longPresses += 1
        onLongPress(frame)
    }

    private func pressingChanged(_ down: Bool) {
        pressing = canLongPress && down
    }
}

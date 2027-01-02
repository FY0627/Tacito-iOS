import SwiftUI
import UIKit
import BKBackend

/// 导出数据（「我的 › 数据」，ADR 0019）：先勾选导出哪几样——账本（能导回来的数据库副本）、表格（每种数据一个 CSV）、
/// 卡面图片、「我的」里的设置，默认全选——再点「导出」打成一个 zip（`DataExport`），用系统的分享菜单存到「文件」或发出去。
/// 用不着的不打包，文件小、传得快（比如换手机只要账本和图片，想在表格里看只要表格）。
/// 勾选右边写着有多少、大概多大；按着勾那一列上下划，能一起勾上或取消几行（`SwipeSelection`）。
/// 文件只在这台手机上生成，App 不联网。
/// 最上面换成钱迹（搬旧账 R08）：勾选收起来，导出一个钱迹导入模板认的 CSV
struct DataExportView: View {
    /// 导出给谁用
    enum Target: Hashable {
        case tacito
        case qianji
    }

    @Environment(LedgerStore.self) private var store
    @State private var target: Target = .tacito
    /// 能勾选的几样，照页面上的顺序
    private enum Part: CaseIterable {
        case ledger, tables, faceImages, settings

        var value: WritableKeyPath<LedgerStore.ExportChoice, Bool> {
            switch self {
            case .ledger: \.ledger
            case .tables: \.tables
            case .faceImages: \.faceImages
            case .settings: \.settings
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .ledger: "账本（导入用）"
            case .tables: "表格"
            case .faceImages: "卡面图片"
            case .settings: "设置"
            }
        }

        var symbol: String {
            switch self {
            case .ledger: "list.bullet.rectangle"
            case .tables: "tablecells"
            case .faceImages: "photo"
            case .settings: "gearshape"
            }
        }
    }

    /// 导出给钱迹的结果：几笔、没导出的转账
    @State private var otherSummary: OtherAppExportSummary?
    @State private var choice = LedgerStore.ExportChoice()
    @State private var preview: LedgerStore.ExportPreview?
    /// 按现在的勾选导出的文件；改了勾选就作废
    @State private var file: URL?
    @State private var busy = false
    @State private var errorText: String?
    @State private var swipe = SwipeSelection<Part>()
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Form {
            // 切换固定放在第一组的标题位置，只换组里的行：换的时候不重新建，系统的玻璃滑块才弹
            Section {
                if target == .tacito {
                    ForEach(parts, id: \.self) { partRow($0) }
                } else {
                    actionRows
                }
            } header: {
                Picker("给哪个 App", selection: $target) {
                    Text(verbatim: "Tacito").tag(Target.tacito)
                    Text(OtherApp.qianji.displayName.loc).tag(Target.qianji)
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .listRowInsets(EdgeInsets())
                .padding(.bottom, 20)
            }

            if target == .tacito {
                Section { actionRows }
            }

            if target == .qianji, let otherSummary {
                Section {
                    LabeledContent("流水", value: L("\(otherSummary.rows) 笔"))
                    if otherSummary.skippedTransfers > 0 {
                        LabeledContent("没导出的转账", value: L("\(otherSummary.skippedTransfers) 笔"))
                    }
                }
            }

            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .listSectionSpacing(20)
        .compactListTop()
        .navigationTitle("导出数据")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let preview = await store.exportPreview()
            self.preview = preview
            // 没有卡面图片时这一项不显示，也不算勾上
            if preview.faceImages == 0 { choice.faceImages = false }
        }
        .onChange(of: choice) { file = nil }
        .onChange(of: target) {
            file = nil
            otherSummary = nil
        }
    }

    /// 没有卡面图片就不列这一项
    private var parts: [Part] {
        Part.allCases.filter { $0 != .faceImages || (preview?.faceImages ?? 0) > 0 }
    }

    private var selected: Set<Part> { Set(parts.filter { choice[keyPath: $0.value] }) }

    private func select(_ new: Set<Part>) {
        for part in parts where choice[keyPath: part.value] != new.contains(part) {
            choice[keyPath: part.value] = new.contains(part)
        }
    }

    /// 勾那一列能上下划，右边点一下勾上或取消
    private func partRow(_ part: Part) -> some View {
        let on = choice[keyPath: part.value]
        return HStack(spacing: 0) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .symbolRenderingMode(.palette)
                .foregroundStyle(on ? AnyShapeStyle(ThemeColor.ink(stored: themeColor, scheme: scheme)) : AnyShapeStyle(.tertiary), AnyShapeStyle(.tint))
                .font(.title2)
                .frame(minWidth: 54)
                .frame(minHeight: 54, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { choice[keyPath: part.value].toggle() }
                .gesture(SwipeSelectGesture { from, to in
                    select(swipe.drag(from: from, to: to, ids: parts, selected: selected))
                } ended: {
                    swipe.end()
                })
                .accessibilityHidden(true)
            Button {
                choice[keyPath: part.value].toggle()
            } label: {
                label(part)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { swipe.frames[part] = $0 }
    }

    /// 放不下一行时，多少、多大换到名字下面
    private func label(_ part: Part) -> some View {
        let name = Label(part.title, systemImage: part.symbol).foregroundStyle(Color.primary)
        let amount = detail(part).map { Text($0).font(.subheadline).foregroundStyle(.secondary) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                Spacer(minLength: 8)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                amount
            }
            .padding(.vertical, 8)
        }
    }

    private func detail(_ part: Part) -> String? {
        guard let preview else { return nil }
        return switch part {
        case .ledger: L("\(preview.records) 笔 · \(size(preview.databaseBytes))")
        case .faceImages: L("\(preview.faceImages) 张 · \(size(preview.faceImageBytes))")
        case .tables, .settings: nil
        }
    }

    /// 「导出」大按钮；打包好以后下面多一条文件，分享菜单关掉了还想再存一份，不用重新打包
    @ViewBuilder private var actionRows: some View {
        let disabled = (target == .tacito && choice.isEmpty) || busy
        Group {
            Button {
                Task { await export() }
            } label: {
                HStack(spacing: 8) {
                    if busy {
                        ProgressView().tint(ThemeColor.ink(stored: themeColor, scheme: scheme))
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Text("导出")
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .tintCapsule()
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled && !busy ? 0.4 : 1)
            .listRowInsets(EdgeInsets())
            if let file {
                ShareLink(item: file) {
                    HStack(spacing: 10) {
                        Image(systemName: target == .tacito ? "doc.zipper" : "doc.text").foregroundStyle(.secondary)
                        Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text("再分享").foregroundStyle(.secondary).fixedSize()
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(AppLanguage.locale))
    }

    private func export() async {
        busy = true
        defer { busy = false }
        do {
            let url: URL
            switch target {
            case .tacito:
                url = try await store.exportData(choice).url
            case .qianji:
                let result = try await store.exportForQianji()
                url = result.url
                otherSummary = result.summary
            }
            file = url
            errorText = nil
            ShareSheet.present(url)
        } catch {
            errorText = L("导出失败：\(error.localizedDescription)")
        }
    }
}

/// 打包好马上弹出系统的分享菜单（`ShareLink` 只能等用户点）
@MainActor
enum ShareSheet {
    static func present(_ url: URL) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }
}

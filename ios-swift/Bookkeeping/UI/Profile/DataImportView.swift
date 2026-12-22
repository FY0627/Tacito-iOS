import SwiftUI
import UniformTypeIdentifiers
import BKBackend

/// 导入数据（「我的 › 数据」，ADR 0019）：选一个文件，按内容认是什么。
/// 「导出数据」得到的 zip：先看里面有什么，勾选导入哪几样
/// （账本、卡面图片、设置，文件里有的默认全选；导出时没勾的不出现），账本再选增量或覆盖（`BackupImport`）。
/// 覆盖要在按钮弹出的小菜单里再点一下。导入前自动把现在的账本、设置存一份，记下新存的卡面图片，撤销上次导入全部换回去。
/// 别家记账 App 导出的（搬旧账 R07）：先看有几笔、导不了的是哪几笔，导完打开「整理账户」；撤销一样。
/// 开始用 Tacito 以后的几笔（R10）只导勾上的
struct DataImportView: View {
    @Environment(LedgerStore.self) private var store
    @State private var picking = false
    @State private var archive: Data?
    @State private var fileName = ""
    @State private var info: BackupInfo?
    @State private var includeLedger = true
    @State private var includeFaces = true
    @State private var includeSettings = true
    @State private var result: ImportSummary?
    @State private var restored: [LocalizedStringKey] = []
    @State private var undone = false
    @State private var canUndo = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var preview: OtherAppPreview?
    @State private var otherResult: OtherAppImportSummary?
    @State private var tidying: ImportTidyRequest?
    /// 同名文件也要重新选择，两个列表各自记录勾选。
    private struct Selection: Equatable {
        let file = UUID()
        var checked: Set<Int> = []
        var recovering: Set<String> = []
    }
    @State private var selection = Selection()
    @State private var evaluated: Selection?
    @State private var trial: OtherAppImportSummary?

    private var currentTrial: OtherAppImportSummary? {
        evaluated == selection ? trial : nil
    }

    var body: some View {
        Form {
            Section {
                Button { picking = true } label: {
                    Label(archive == nil && preview == nil ? "选择文件" : "换一个文件", systemImage: "doc")
                }
            }
            if let info, archive != nil, result == nil, restored.isEmpty {
                // 导出时没勾账本的文件只有卡面图片、设置
                if info.hasLedger {
                    Section("「\(fileName)」里有") {
                        LabeledContent("流水", value: L("\(info.records) 笔"))
                        LabeledContent("账户", value: L("\(info.accounts) 个"))
                        if let last = info.lastRecordAt {
                            LabeledContent("最晚一笔", value: Fmt.dateTime(last))
                        }
                    }
                }
                if info.faceImages > 0 || info.hasSettings {
                    Section("导入") {
                        if info.hasLedger {
                            Toggle(isOn: $includeLedger) { Label("账本", systemImage: "list.bullet.rectangle") }
                        }
                        if info.faceImages > 0 {
                            Toggle(isOn: $includeFaces) { Label(L("卡面图片 \(info.faceImages) 张"), systemImage: "photo") }
                        }
                        if info.hasSettings {
                            Toggle(isOn: $includeSettings) { Label("设置", systemImage: "gearshape") }
                        }
                    }
                }
                Section {
                    if includeLedger {
                        Button { Task { await run(.merge) } } label: {
                            Label("增量导入", systemImage: "plus.square.on.square")
                        }
                        Menu {
                            Button(role: .destructive) { Task { await run(.replace) } } label: {
                                Label("删掉现在的数据，全部换成导入的", systemImage: "trash")
                            }
                        } label: {
                            Label("覆盖导入", systemImage: "arrow.triangle.2.circlepath")
                        }
                    } else {
                        Button { Task { await run(nil) } } label: {
                            Label("导入", systemImage: "square.and.arrow.down")
                        }
                        .disabled(!faces(info) && !settings(info))
                    }
                }
            }
            if let preview, otherResult == nil {
                OtherAppPreviewSection(fileName: fileName, preview: preview, trial: currentTrial,
                                       checked: $selection.checked, recovering: $selection.recovering) {
                    Task { await runOther(preview) }
                }
            }
            if let otherResult {
                OtherAppResultSection(result: otherResult) { openTidy(otherResult) }
            }
            if !restored.isEmpty {
                Section("导入完了") {
                    ForEach(restored.indices, id: \.self) { i in
                        Label(restored[i], systemImage: "checkmark")
                    }
                }
            }
            if let result {
                Section(restored.isEmpty ? LocalizedStringKey("导入完了") : "账本") {
                    if result.mode == .merge {
                        LabeledContent("加了流水", value: L("\(result.records) 笔"))
                        LabeledContent("本来就有的流水", value: L("\(result.existingRecords) 笔"))
                        LabeledContent("加了账户", value: L("\(result.accounts) 个"))
                        LabeledContent("对上了已有的账户", value: L("\(result.existingAccounts) 个"))
                        LabeledContent("加了分类", value: L("\(result.categories) 个"))
                    } else {
                        LabeledContent("流水", value: L("\(result.records) 笔"))
                        LabeledContent("账户", value: L("\(result.accounts) 个"))
                        LabeledContent("分类", value: L("\(result.categories) 个"))
                    }
                }
            }
            if undone {
                Section { Text("已经换回导入前的数据。") }
            }
            if canUndo {
                Section {
                    Menu {
                        Button(role: .destructive) { Task { await undo() } } label: {
                            Label("换回导入前的数据", systemImage: "arrow.uturn.backward")
                        }
                    } label: {
                        Label("撤销上次导入", systemImage: "arrow.uturn.backward")
                    }
                }
            }
            if busy || (preview != nil && otherResult == nil && evaluated != selection) {
                ProgressView()
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .disabled(busy)
        .navigationTitle("导入数据")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { picked in
            guard case .success(let url) = picked else { return }
            Task { await load(url) }
        }
        .sheet(item: $tidying) { request in
            ImportTidyView(request: request)
        }
        .task { canUndo = store.canUndoImport }
        .task(id: selection) { await refreshTrial() }
    }

    /// 退出勾选页后按这次选择试导。换文件或换选择后，已排队的旧结果不能覆盖新的。
    private func refreshTrial() async {
        guard let preview, otherResult == nil, selection != evaluated else { return }
        let snapshot = selection
        do {
            let result = try await store.previewSelection(preview, checked: snapshot.checked, recovering: snapshot.recovering)
            guard !Task.isCancelled, snapshot == selection else { return }
            trial = result
            errorText = nil
        } catch {
            guard !Task.isCancelled, snapshot == selection else { return }
            trial = nil
            errorText = message(error)
        }
        evaluated = snapshot
    }

    /// 读文件放在后台：文件可能有几 MB
    private func load(_ url: URL) async {
        guard !busy else { return }
        busy = true
        archive = nil
        info = nil
        result = nil
        otherResult = nil
        restored = []
        undone = false
        errorText = nil
        preview = nil
        trial = nil
        evaluated = nil
        selection = Selection()
        defer { busy = false }
        do {
            let data = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            }.value
            let kind = try await store.inspectImport(data: data)
            fileName = url.lastPathComponent
            switch kind {
            case .backup(let backup):
                info = backup
                archive = data
                includeLedger = backup.hasLedger
                includeFaces = true
                includeSettings = true
            case .otherApp(let found):
                preview = found
                selection.checked = Set(found.later.filter(\.checkedByDefault).map(\.id))
                if selection.checked.isEmpty {
                    trial = found.summary
                    evaluated = selection
                }
            case .unrecognized:
                errorText = L("认不出这个文件")
            case .tooLarge:
                errorText = L("这个文件太大了")
            }
        } catch {
            errorText = message(error)
        }
    }

    private func faces(_ info: BackupInfo) -> Bool { includeFaces && info.faceImages > 0 }
    private func settings(_ info: BackupInfo) -> Bool { includeSettings && info.hasSettings }

    private func run(_ mode: ImportMode?) async {
        guard let archive, let info else { return }
        busy = true
        defer { busy = false }
        do {
            let faces = faces(info), settings = settings(info)
            result = try await store.importBackup(archive: archive, ledger: mode, faceImages: faces, settings: settings)
            restored = []
            if faces { restored.append("卡面图片") }
            if settings { restored.append("设置") }
            canUndo = store.canUndoImport
            undone = false
            errorText = nil
        } catch {
            errorText = message(error)
        }
    }

    private func runOther(_ preview: OtherAppPreview) async {
        guard !busy, otherResult == nil, let currentTrial, currentTrial.imported + currentTrial.recovered > 0 else { return }
        busy = true
        defer { busy = false }
        do {
            let summary = try await store.importOtherApp(preview, checked: selection.checked, recovering: selection.recovering)
            otherResult = summary
            canUndo = store.canUndoImport
            undone = false
            errorText = nil
            if !summary.newAccounts.isEmpty { openTidy(summary) }
        } catch {
            errorText = message(error)
        }
    }

    private func openTidy(_ summary: OtherAppImportSummary) {
        tidying = ImportTidyRequest(imported: summary.imported + summary.recovered, accounts: summary.newAccounts)
    }

    private func undo() async {
        busy = true
        defer { busy = false }
        do {
            try await store.undoImport()
            result = nil
            otherResult = nil
            preview = nil
            restored = []
            undone = true
            canUndo = store.canUndoImport
            errorText = nil
        } catch {
            errorText = message(error)
        }
    }

    private func message(_ error: Error) -> String {
        if case OtherAppRecoveryError.staleSelection = error { return L("请重新选择文件") }
        return switch error as? BackendError {
        case .backupUnreadable?: L("读不了这个文件")
        case .backupTooNew?: L("这个文件来自更新版本的 Tacito，先更新 App")
        default: L("导入失败：\(error.localizedDescription)")
        }
    }
}

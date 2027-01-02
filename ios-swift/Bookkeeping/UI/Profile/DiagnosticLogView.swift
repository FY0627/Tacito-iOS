import SwiftUI
import UIKit
import BKBackend
import BKModel

struct DiagnosticLogView: View {
    @State private var rows: [DiagnosticEntry.Display]?
    @State private var readError: String?
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var file: DiagnosticFiles.Share?
    @State private var presenting = false
    @State private var loadID = UUID()

    var body: some View {
        Group {
            if let readError {
                ContentUnavailableView {
                    Label(readError, systemImage: "exclamationmark.triangle")
                } description: {
                    EmptyView()
                } actions: {
                    Button("重试") { loadID = UUID() }
                }
            } else if let rows {
                if rows.isEmpty {
                    ContentUnavailableView("暂无诊断日志", systemImage: "list.bullet.rectangle")
                } else {
                    List(rows) { row in
                        DisclosureGroup {
                            ForEach(row.lines.indices, id: \.self) { index in
                                Text(verbatim: row.lines[index])
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: row.heading).font(.subheadline).foregroundStyle(.secondary)
                                Text(verbatim: row.summary).font(.body)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 3)
                        }
                    }
                    .compactListTop()
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if exporting {
                    ProgressView()
                } else {
                    Button("分享诊断日志", systemImage: "square.and.arrow.up") { exporting = true }
                        .disabled(rows?.isEmpty != false || file != nil)
                }
            }
        }
        .task(id: loadID) {
            readError = nil
            let log = AppDiagnostics.log(for: AppServices.databaseURL)
            let bundle = AppLanguage.bundle
            do {
                let entries = try await log.recent()
                let snapshot = await Task.detached(priority: .userInitiated) {
                    entries.map { entry in
                        entry.rendered { bundle.localizedString(forKey: $0, value: $0, table: nil) }
                    }
                }.value
                guard !Task.isCancelled else { return }
                rows = snapshot
            } catch {
                guard !Task.isCancelled else { return }
                readError = UIApplication.shared.isProtectedDataAvailable ? L("日志读取失败") : L("日志暂时无法读取")
            }
        }
        .task(id: exporting) {
            guard exporting, let rows else { return }
            defer { exporting = false }
            do {
                let share = try await DiagnosticFiles.prepare(rows)
                guard !Task.isCancelled else { DiagnosticFiles.remove(share); return }
                file = share
                presenting = true
            } catch {
                if !Task.isCancelled { exportFailed = true }
            }
        }
        .sheet(isPresented: $presenting, onDismiss: {
            if let file { DiagnosticFiles.remove(file) }
            file = nil
        }) {
            if let file { DiagnosticShareSheet(share: file) }
        }
        .alert("日志导出失败", isPresented: $exportFailed) {
            Button("重试") { exporting = true }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let share: DiagnosticFiles.Share

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [share.url], applicationActivities: nil)
        let item = share
        controller.completionWithItemsHandler = { _, _, _, _ in DiagnosticFiles.remove(item) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

# 导入只有余额的账户

状态：**已确认**（2026-12-22）。用户确认 [import-balance-only-accounts R01–R03](../2026-12-22-import-balance-only-accounts.md)，强调零余额有流水照常导入。

## 结果

千万记账非隐藏账户只有余额变更且余额非零时也可导入，包括欠款。零余额空账户跳过，正常流水不受影响。删除后重导原文件可重新建账户。

## 输入

先读[理解文档](../../intent/import-balance-only-accounts.md)、[计划与七问](../2026-12-22-import-balance-only-accounts.md)、[导入余额](../import-balance.md)、[补回流水](../2026-12-22-reimport-deleted-records.md)。按 R01–R03 顺序读下面列出的对应源文件和测试。

## 成功标准

- R01 通过验收 1–3。原文件决定是否仅有余额，隐藏、无效和时点边界可核对。
- R02 通过验收 1–7。正常流水结余零仍导入。核对预览、重复、删后新 ID、净资产、回滚、备份和撤销。
- R03 按验收 8–9 接通零笔提交与整理页，记录 K15–K17 的实测状态，未测部分不作通过结论。

## 约束

分支 `plan/2026-12-22-import-balance-only-accounts` 只动计划七问列出的下列文件及进度和计划文档。
- BKBackend/OtherApps 下 QianwanReader.swift、ForeignLedger.swift、OtherAppImport.swift、LedgerBackend+OtherApps.swift。
- BKBackendTests 下 QianwanReaderTests.swift、OtherAppImportTests.swift、OtherAppInspectTests.swift、OtherAppRecoveryTests.swift。
- Bookkeeping/UI/Profile 下 DataImportView.swift、OtherAppImportViews.swift，Localization/translations.py 和 Bookkeeping/Localizable.xcstrings。
- docs 下 INDEX.md、product/screens.md、guides/ios-swift-device-checklist.md、decisions/0032-ios-swift-other-apps-import-export.md、progress/STATUS.md、progress/TODO.md、本计划和本实施文档。
- 保持钱迹、正常流水和旧账勾选规则。只用虚构数据。PR #11 和 #12 未合并，独立覆盖乙卡的新预期，保留目录中的原译文。

## 输出

每步先写断言再改代码，核对后分别提交，补齐验收记录。Mac 跑源码检查与原生 BKCore，三语目录另核对键和占位符。推分支开 PR。

## 停止条件

与已定规则冲突或必须改计划时先停下问用户。三步完成后更新计划和实施文档，记录提交号、检查和未测项，合并等用户同意。

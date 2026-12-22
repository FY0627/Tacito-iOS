# 导入只有余额的账户

状态：**已完成**（2026-12-22）。用户确认 [import-balance-only-accounts R01–R03](../2026-12-22-import-balance-only-accounts.md)，强调零余额有流水照常导入。

R01 `6007d3c`，R02 `4570dbc`，R03 `1033abf`。同步主分支并更新旧测试（`a50d5cf`），[PR #13](https://github.com/FY0627/Tacito-iOS/pull/13) 打包通过，已合并（`5f6c286`）。尚未真机验收。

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
- 保持钱迹、正常流水和旧账勾选规则。只用虚构数据。已同步 PR #11 和 #12。保留两家的重导测试，乙卡只有 200 元余额变更时按新规则建卡。

## 输出

每步先写断言再改代码，核对后分别提交，补齐验收记录。Mac 跑源码检查与原生 BKCore，三语目录另核对键和占位符。推分支开 PR。

**2026-12-22 实测**：源码检查通过。合入主分支后 BKCore 697 项，690 通过，7 项缺外部样本跳过，0 失败。输入为虚构的千万记账数据库，收入和支出各 20 元，两笔均在且结余为零。原 1,011 条译文逐键不变，新增 2 条，三语目录编译通过。合入 #12 后，直接从源表重新生成的 1,013 条与目录逐字节一致。

Xcode 26.6 原样编译在已有的 ScreenshotReader.swift:53 报错。仓库外的副本仅明确 Self.iconApp 并拆开 ScreenTemplateEditorView 的截图框表达式后，未签名 Debug App 和两个扩展编译通过，导入相关文件与本分支逐字节一致。两处临时修改未提交。未验证签名打包、真机 K15–K17、排版和性能。

## 停止条件

与已定规则冲突或必须改计划时先停下问用户。三步完成后更新计划和实施文档，记录提交号、检查和未测项，合并等用户同意。

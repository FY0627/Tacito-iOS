# reimport-deleted-records 实施文档

状态：**已完成**。2026-12-22 用户确认 [reimport-deleted-records R01–R04](../2026-12-22-reimport-deleted-records.md)。

reimport-deleted-records R01 `5ecbe31`、R02 `6f2d26b`、R03 `36259d1`、R04 `7ea93be`。Mac 源码检查通过，BKCore 679 项通过、7 项缺样本跳过。Xcode 26.6 未改动原有截图代码时编译失败，仓库外临时按既有办法处理两处后编译通过。K11–K14 未测。

## 结果

在「我的 → 导入数据」重选原文件，有整笔删掉的旧账才出现补回列表。默认不勾，普通项可全选，「可能记过」逐笔勾。没有新增也能导入。

## 输入

- [理解文档 F1–F5](../../intent/reimport-deleted-records.md)、[ADR 0032](../../decisions/0032-ios-swift-other-apps-import-export.md)、[ADR 0019](../../decisions/0019-ios-swift-export-and-import.md)、[导入余额](../import-balance.md)。
- 按计划七问表的文件逐步查。R01 读 DAO.swift 的来源和流水删除、BackupImport.swift 的增量映射。R02 读 OtherAppLater.swift 和 LedgerBackend+OtherApps.swift 的预览。R03 读 OtherAppImport.swift 的写事务。R04 读 LedgerStore.swift 和 DataImportView.swift、OtherAppImportViews.swift 的选择、撤销、整理账户。

## 成功标准

- R01 从旧库识别整笔删除，双向增量不重复记转账或手续费，缺一边回滚。验收 1、2、7。
- R02 两组选择独立、24 小时边界正确，预览不写账。验收 3、4。
- R03 补回后 5 笔变 105 笔，再导不增，撤销回 5 笔。验收 1–7 包括余额、统计、证据和回滚。
- R04 原入口显示实际新增和补回数，换文件清空选择。按验收 8 和 K11–K14 记录检查情况。

## 约束

分支 `plan/2026-12-22-reimport-deleted-records` 只动计划七问表列的源码、测试、语言文件和同步文档。按序做，和其他改同一文件或用同一手机的工作错开。虚构数据，数据库在专用队列上处理。保留未删流水、校准余额、没有原编号的导入和普通备份的规则。

## 输出

每步先测再实现，按计划跑本机检查，逐步提交并更新 STATUS。同步 S5、L6、真机清单 K、INDEX 和 TODO。推分支开 PR，记明测试和未验证项。

## 停止条件

若需改变普通备份的 ADR 0019 规则，列用例和实测结果等用户决定。四步实现且本机检查通过，写明提交和未查项。检查未全过不合，合并和发版另等用户同意。

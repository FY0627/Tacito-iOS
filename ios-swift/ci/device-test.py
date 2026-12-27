#!/usr/bin/env python3
"""真机测试在 Windows 上的几样小活（ios-swift/ci/device-test.ps1 调用，ADR 0031）。只用标准库。

check <App 的 ipa> <runner 的 ipa>
    装到手机之前查两个包。只认测试版：App 是 com.fy0627.rec.devtest，扩展都在它底下，
    runner 是 com.fy0627.rec.devtest.UITests.xctrunner；别的一律不过（退出码 1），脚本就不装。
    再看描述文件里有没有这台手机（UDID 从环境变量 DEVICE_UDID 拿，只打「在 / 不在」，不打 UDID；不在退出码 2）。

report <这次的文件夹>
    读 steps.json（DeviceTests 写的）、timings.json（脚本记的各段用时）、logs/public.txt（CI 写的测试版信息）、
    logs/runtest.log（go-ios 报的 XCTest 结果），写中文的 report.md。退出码：该跑的步都跑了、都过了是 0，否则 1。

import-files <文件夹>
    编两份千万记账的 .db，给「导入数据」的页用（-Pages 里的「文件:TacitoImportTest.db」）：TacitoImportTest.db 是正常的一份，
    TacitoImportEmpty.db 只有余额 0 的和隐藏的账户，没有东西可导。账户、金额、店名都是编的。

用法：python -X utf8 -I device-test.py check|report|import-files ...
"""
import json
import os
import plistlib
import re
import sqlite3
import sys
import zipfile

TEST_ID = "com.fy0627.rec.devtest"
RUNNER_ID = TEST_ID + ".UITests.xctrunner"
# 固定的 8 步；steps.json 里有 planned（加上另加的页）就用它
FIXED_STEPS = 8

# timings.json 里的段名 → 报告里的说法（按这个顺序列）
PHASES = [
    ("build", "CI 编测试版（排队 + 编）"),
    ("download", "下载、解密、查包"),
    ("tunnel", "隧道、开发者镜像"),
    ("install", "装测试版和 runner"),
    ("fixture", "放演示账本"),
    ("unlock", "等用户解锁手机"),
    ("test", "跑测试"),
    ("pull", "拷回电脑"),
    ("cleanup", "卸掉测试版和 runner、关隧道"),
]

CHECK_NAMES = {
    "PAGE": "页面没出来",
    "TAP": "没点到",
    "EXPECT": "深浅色不对",
    "C1": "字或按钮超出屏幕",
    "C2": "两段字重叠",
    "SETUP": "没查成",
}


def bundles(ipa):
    """ipa 里顶层 .app 和它的扩展：[(路径, Info.plist, 描述文件字节或 None)]"""
    with zipfile.ZipFile(ipa) as z:
        names = z.namelist()
        apps = sorted({m.group(1) for n in names if (m := re.match(r"(Payload/[^/]+\.app)/", n))})
        if len(apps) != 1:
            raise SystemExit("%s：Payload 里应该正好一个 .app，实际 %d 个" % (ipa, len(apps)))
        app = apps[0]
        roots = [app] + sorted({m.group(1) for n in names
                                if (m := re.match(r"(%s/PlugIns/[^/]+\.appex)/" % re.escape(app), n))})
        found = []
        for root in roots:
            info = plistlib.loads(z.read(root + "/Info.plist"))
            profile = root + "/embedded.mobileprovision"
            found.append((root, info, z.read(profile) if profile in names else None))
        return found


def profile_facts(raw):
    start, end = raw.find(b"<?xml"), raw.find(b"</plist>")
    if start < 0 or end < 0:
        return "描述文件读不出来", False
    profile = plistlib.loads(raw[start:end + len(b"</plist>")])
    devices = profile.get("ProvisionedDevices", [])
    udid = os.environ.get("DEVICE_UDID", "")
    here = bool(udid) and udid in devices
    return "描述文件：%d 台手机，这台手机%s；到期 %s" % (
        len(devices), "在里面" if here else "不在里面", profile.get("ExpirationDate")), here


def check(app_ipa, runner_ipa):
    ok = True
    device_listed = True
    for ipa, expected in ((app_ipa, TEST_ID), (runner_ipa, RUNNER_ID)):
        for index, (root, info, profile) in enumerate(bundles(ipa)):
            bundle_id = info.get("CFBundleIdentifier", "?")
            good = bundle_id == expected if index == 0 else bundle_id.startswith(TEST_ID + ".")
            ok = ok and good
            print("%s %s：%s（%s %s）" % ("✓" if good else "✗", root.split("/")[-1], bundle_id,
                                         info.get("CFBundleDisplayName") or info.get("CFBundleName"),
                                         info.get("CFBundleVersion")))
            if index == 0 and profile:
                text, here = profile_facts(profile)
                device_listed = device_listed and here
                print("  " + text)
    if not ok:
        print("有包不是测试版的 Bundle ID，不装")
        sys.exit(1)
    if not device_listed:
        print("这台手机不在描述文件里，装不上：要先在开发者账号里登记这台手机（见指南「换了手机」），再让 CI 重编")
        sys.exit(2)
    print("两个包都是测试版")


# 千万记账导出的几张表里 App 读的那几列（QianwanReader；全表见 OtherAppFixtures.qianwanSchema）
IMPORT_SCHEMA = """
CREATE TABLE BillRecord (id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT, money REAL, remark TEXT, categoryName TEXT, image TEXT,
type INTEGER, isSync INTEGER, isDelete INTEGER, transactionTime TEXT, transactionTimestamp INTEGER, updateTime TEXT, updateTimestamp INTEGER,
source TEXT, code TEXT, price REAL, count INTEGER, close REAL, fee REAL, relatedID TEXT, is_reimbursable INTEGER, isIncludedNetAssets INTEGER);
CREATE TABLE AccountNames (id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT, money REAL, drawDownDate TEXT, firstRepaymentDate TEXT,
firstMonthOfInterest INTEGER, equalPrincipalPayment INTEGER, initialMoney INTEGER, interest REAL, number INTEGER, isOver INTEGER,
isCreditCard INTEGER, isIncludedTotal INTEGER, isNeedHidden INTEGER, type TEXT, sortIndex INTEGER);
CREATE TABLE initialExpendCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, image TEXT, levelOneName TEXT, sortIndex INTEGER);
CREATE TABLE initialIncomeCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, image TEXT, levelOneName TEXT, sortIndex INTEGER);
CREATE TABLE RemarkToCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, remark TEXT, categoryName TEXT);
"""


def write_import(path, accounts, bills):
    """accounts：账户 → (类型, 隐藏没有)；bills：(账户, 金额, 备注, 分类, 类型：1 支出 2 收入 3 余额变更或转账 4 别的, 第几天)"""
    if os.path.exists(path):
        os.remove(path)
    day = 86400 * 1000
    first = 1735689600000 + 4 * 3600 * 1000  # 2025-01-01 12:00（东八区）
    db = sqlite3.connect(path)
    with db:
        db.executescript(IMPORT_SCHEMA)
        db.executemany("INSERT INTO AccountNames (account, type, isCreditCard, isNeedHidden) VALUES (?, ?, ?, ?)", [
            (name, kind, 1 if kind == "credit" else 0, 1 if hidden else 0) for name, (kind, hidden) in accounts.items()])
        db.execute("INSERT INTO initialExpendCategory (name, levelOneName) VALUES ('日用品', '日常消费')")
        db.execute("INSERT INTO initialIncomeCategory (name, levelOneName) VALUES ('工资', '职业收入')")
        db.executemany("INSERT INTO BillRecord (account, money, remark, categoryName, type, isDelete, transactionTimestamp) "
                       "VALUES (?, ?, ?, ?, ?, 0, ?)", [(*b[:5], first + b[5] * day) for b in bills])
    db.close()


def import_files(folder):
    bank, credit = ("bank", False), ("credit", False)
    long_name = "名字特别长的测试储蓄账户用来看会不会切掉"
    write_import(
        os.path.join(folder, "TacitoImportTest.db"),
        {"测试储蓄": bank, "测试信用": credit, long_name: bank, "测试空户": bank, "测试隐藏": ("bank", True), "现金": (None, False), "测试收支": bank},
        [
            ("测试储蓄", 500, "", "余额变更", 3, 0),
            ("测试信用", -80, "", "余额变更", 3, 0),
            (long_name, 1234567.89, "", "余额变更", 3, 0),
            # 这两个不该建
            ("测试空户", 0, "", "余额变更", 3, 0),
            ("测试隐藏", 30, "", "余额变更", 3, 0),
            # 演示账本里已经有「现金」：余额不该变成 888
            ("现金", 888, "", "余额变更", 3, 0),
            # 收支相抵，结余 0：有流水照样建
            ("测试收支", 36, "测试工资", "工资", 2, 1),
            ("测试收支", 11, "测试便利店", "日用品", 1, 2),
            ("测试收支", 12, "测试便利店", "日用品", 1, 3),
            ("测试收支", 13, "测试便利店", "日用品", 1, 4),
            # 导不了的类型
            ("测试储蓄股票", 9, "", "股票", 4, 5),
        ])
    write_import(
        os.path.join(folder, "TacitoImportEmpty.db"),
        {"测试空户": bank, "测试隐藏": ("bank", True)},
        [("测试空户", 0, "", "余额变更", 3, 0), ("测试隐藏", 30, "", "余额变更", 3, 0)])


def read_json(path, default):
    try:
        with open(path, encoding="utf-8-sig") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def cell(text):
    return str(text).replace("|", "\\|").replace("\n", " ")


def xctest_result(folder):
    """go-ios runtest 最后打的那行 JSON：XCTest 自己说过没过、报了什么错"""
    try:
        with open(os.path.join(folder, "logs", "runtest.log"), encoding="utf-8", errors="replace") as f:
            lines = [line for line in f if line.startswith('[{"Name"')]
        cases = [case for suite in json.loads(lines[-1]) for case in (suite.get("TestCases") or [])]
    except (OSError, ValueError, IndexError):
        return None
    if not cases:
        return "go-ios 没报测试结果"
    return "；".join("%s %s%s" % (c.get("MethodName"), c.get("Status"),
                                 "：" + c["Err"]["Message"] if (c.get("Err") or {}).get("Message") else "")
                    for c in cases)


def report(folder):
    data = read_json(os.path.join(folder, "steps.json"), {})
    timings = read_json(os.path.join(folder, "timings.json"), {})
    steps = data.get("steps", [])
    passed = [s for s in steps if s.get("passed")]
    expected = data.get("planned") or FIXED_STEPS
    public = {}
    try:
        with open(os.path.join(folder, "logs", "public.txt"), encoding="utf-8") as f:
            for line in f:
                key, _, value = line.partition(": ")
                public.setdefault(key.strip(), value.strip())
    except OSError:
        pass

    all_ok = len(steps) == expected and len(passed) == len(steps)
    lines = ["# 真机 UI 测试 %s" % timings.get("started", ""), ""]
    if all_ok:
        verdict = "**%d 步全过。**" % len(steps)
    elif not steps:
        verdict = "**没跑成：手机上没拿回测试结果。** 原因看下面「出了什么事」和 logs 里的日志。"
    else:
        verdict = "**%d 步里过了 %d 步%s。**" % (
            expected, len(passed), "" if len(steps) == expected else "（只跑到第 %d 步）" % len(steps))
    lines += [verdict, ""]
    if data:
        lines.append("- 手机：%s · %s" % (data.get("device", "?"), data.get("system", "?")))
    if public.get("app"):
        lines.append("- 测试版：%s" % public["app"])
    if public.get("commit") or timings.get("run"):
        built = public.get("commit", "?")[:7]
        head = (timings.get("head") or "")[:7]
        if head and built != "?" and head != built:
            # 用的是以前编的包：测的提交和编包的提交不一样，两个都写上，免得看成测的是旧提交
            lines.append("- 代码：测的是 `%s` 的提交 `%s`；包是提交 `%s` 编的（CI 第 %s 次运行），之后只改了 App 和测试以外的文件" % (
                timings.get("ref", "ios-swift"), head, built, timings.get("run", "?")))
        else:
            lines.append("- 代码：提交 `%s`，CI 第 %s 次运行%s" % (
                built, timings.get("run", "?"),
                "（用的是之前编好的）" if timings.get("skipBuild") else ""))
    if timings.get("branch"):
        lines.append("- 还没推到 ios-swift：推到临时分支 `%s` 编、测，跑完删了" % timings["branch"])
    lines.append("- 固定的 8 步：简体中文、正常字号，浅色、深色各开一次，看首页、资产、统计、我的；账本是 CI 编的演示账本")
    if data.get("extraPages"):
        lines.append("- 另加的页：%s（每页浅色、深色各跑一遍）" % "、".join("`%s`" % p for p in data["extraPages"]))
    xctest = xctest_result(folder)
    if xctest:
        lines.append("- XCTest 的结果（go-ios 报的）：%s" % cell(xctest))
    if timings.get("error"):
        lines += ["", "## 出了什么事", "", timings["error"]]
    lines.append("")

    if steps:
        lines += ["## 每一步", "",
                  "用时 = 点标签（首页是开 App）到这一页认得出的字出来，另加的页是第一下到最后一下点完；检查 = 截图、查 C1 C2 花的。", "",
                  "| # | 步骤 | 过没过 | 用时（秒） | 检查（秒） | 截图 | 问题 |",
                  "|---|---|---|---|---|---|---|"]
        for s in steps:
            shot = s.get("screenshot")
            link = "[%s](screenshots/%s)" % (shot, shot) if shot else "没截到"
            problems = "；".join("%s%s" % (CHECK_NAMES.get(p["check"], p["check"]),
                                          "：" + p["label"] if p.get("label") else "")
                                for p in s.get("problems", []))
            lines.append("| %d | %s | %s | %.1f | %.1f | %s | %s |" % (
                s["index"], s["name"], "✓ 过" if s.get("passed") else "✗ 没过",
                s.get("seconds", 0), s.get("checkSeconds", 0), link, cell(problems)))
        lines.append("")
        problem_steps = [s for s in steps if s.get("problems")]
        if problem_steps:
            lines += ["## 问题明细", ""]
            for s in problem_steps:
                for p in s["problems"]:
                    lines.append("- %s：%s（%s）%s %s" % (
                        s["name"], CHECK_NAMES.get(p["check"], p["check"]), p["check"],
                        cell(p.get("detail", "")),
                        "· 「%s」 位置 %s" % (cell(p["label"]), p.get("frame", "")) if p.get("label") else ""))
            lines.append("")

    lines += ["## 各段用时", "", "| 段 | 秒 |", "|---|---|"]
    for key, label in PHASES:
        if key in timings.get("phases", {}):
            lines.append("| %s | %d |" % (label, round(timings["phases"][key])))
    if "total" in timings:
        lines.append("| **一共** | **%d** |" % round(timings["total"]))
    if "fromPush" in timings:
        lines += ["", "从推到临时分支到出报告 %.1f 分钟。" % (timings["fromPush"] / 60)]
    if data.get("seconds"):
        lines += ["", "手机上测试本身 %.1f 秒（开 App、点标签、截图、检查）。" % data["seconds"]]
    lines.append("")

    shots = [s for s in steps if s.get("screenshot")]
    if shots:
        lines += ["## 截图", ""]
        for s in shots:
            lines.append('<img src="screenshots/%s" width="240" alt="%s">' % (s["screenshot"], s["name"]))
        lines.append("")

    lines += ["## 这次没查的", "",
              "- 繁体、英文、大号字：首页、统计由模拟器截图检查查（ios-swift-ui-snapshots.yml），真机上只有另加的页写了「[英文 大号]」这样的才查；",
              "- C1、C2 查不出颜色、对齐、字被省略号截掉、该有的东西没出来：要打开截图看；",
              "- 记一笔、左滑、卡包开合这些操作（另加的页只截点完那一刻），性能、耗电；",
              "- 截图是真机截的，只留在这台电脑上，不进仓库。", ""]

    with open(os.path.join(folder, "report.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    print(verdict.replace("**", ""))
    for s in steps:
        if not s.get("passed"):
            print("  没过：%s（%s）" % (s["name"], "、".join(CHECK_NAMES.get(p["check"], p["check"])
                                                       for p in s.get("problems", []))))
    sys.exit(0 if all_ok else 1)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "report":
        report(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "import-files":
        import_files(sys.argv[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()

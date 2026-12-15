#!/usr/bin/env python3
"""把打包那条工作流（ios-swift-build.yml）的结果写成运行页面上的中文摘要（Markdown）。
只写摘要，不判对错：哪一步失败，工作流自己会标红。每一节写什么见 docs/plans/ci-report.md R04，
说法跟 docs/quality/ci.md 一样，改一边要改另一边。
读这些（都可能没有，没有就写「没记到」）：
  <输出目录>/timings.txt              每一步几秒，工作流里记
  <输出目录>/logs/source-checks.ok    源码检查过了（test.sh 写）
  <输出目录>/results/swift-test.xml   macOS 上逻辑测试的结果（XCTest 格式）
  <输出目录>/logs/simulator-test.log  模拟器上的逻辑测试（只有手动勾选才跑）
  <输出目录>/ipa/build-info.txt、ipa-verification.txt、toolchain.txt
环境变量（工作流传进来）：CORE、ICONS（这次改了什么）、SIMULATOR_TESTS、OUTCOME_<步骤>（success / failure / skipped）、RUN_NUMBER
用法：python3 ios-swift/ci/build-summary.py <输出目录>"""
import collections
import os
import re
import sys
import xml.etree.ElementTree as ET

out = sys.argv[1]
env = os.environ.get
lines = []


def md(text=""):
    lines.append(text)


def read(path):
    try:
        with open(os.path.join(out, path), encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def outcome(step):
    """success / failure / skipped / 空（没跑到）"""
    return env(f"OUTCOME_{step}", "")


STEP_NAMES = {
    "changes": "看这次改了什么",
    "toolchain": "查工具版本",
    "tests": "源码检查、逻辑测试",
    "build": "编译 Release（真机 arm64，不签名）",
    "package": "打包、校验 IPA",
    "icons": "图标检查和预览",
}
failed = [name for name in STEP_NAMES if outcome(name.upper()) == "failure"]

sha = env("GITHUB_SHA", "")[:7] or "本机"
run_number = env("RUN_NUMBER", "")
build_number = str(int(run_number) + 100) if run_number.isdigit() else "?"

# 1. 结论
md("## 打包（逻辑测试、编译、IPA）")
md()
if failed:
    md("**失败**：" + "、".join(STEP_NAMES[name] for name in failed) + " 没过，错误在本页上面的注释和日志里")
else:
    md("**通过**")
md()
md(f"- 提交 `{sha}`，构建号 {build_number}")
md("- 每一步查什么：仓库里的 `docs/quality/ci.md`")

# 2. 这次跑了什么
# 「看改了什么」没跑成时 CORE 是空的，当成跑了
core = env("CORE", "") != "false"
icons = env("ICONS", "false") == "true"
tests_outcome = outcome("TESTS")
source_ok = read("logs/source-checks.ok") is not None
xml_text = read("results/swift-test.xml")

cases = []
suite_time = None
if xml_text:
    try:
        root = ET.fromstring(xml_text)
        for suite in root.iter("testsuite"):
            if suite.get("time"):
                suite_time = float(suite.get("time"))
        for case in root.iter("testcase"):
            module, _, cls = case.get("classname", "").partition(".")
            bad = case.find("failure") is not None or case.find("error") is not None
            cases.append((module, cls or module, bad, case.find("skipped") is not None))
    except ET.ParseError:
        cases = []


def result_text(step_outcome, ran_text="通过"):
    if step_outcome == "success":
        return ran_text
    if step_outcome == "failure":
        return "**没过**"
    return "没跑"


if source_ok:
    source_result = "通过"
elif tests_outcome == "failure":
    source_result = "**没过**（看日志里的 ::error）"
else:
    source_result = "没跑"

if not core:
    host_result, host_why = "没跑", "这次没改 BKCore，结果不会变"
elif cases:
    failures = sum(1 for c in cases if c[2])
    host_result = f"{len(cases)} 个，" + (f"**{failures} 个没过**" if failures else "全过")
    host_why = "—"
elif tests_outcome == "failure" and source_ok:
    host_result, host_why = "**没过**", "没有结果文件，看日志"
else:
    host_result, host_why = "没跑", "前面的步骤没过" if failed else "—"

simulator_ran = env("SIMULATOR_TESTS", "0") == "1"
sim_log = read("logs/simulator-test.log") if simulator_ran else None
if not simulator_ran:
    sim_result, sim_why = "没跑", "要手动运行时勾选"
else:
    m = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", sim_log or "")
    if m:
        total, fails = m[-1]
        sim_result, sim_why = f"{total} 个，" + (f"**{fails} 个没过**" if fails != "0" else "全过"), "手动勾选了"
    else:
        sim_result, sim_why = "没记到", "手动勾选了，看日志"

md()
md("### 这次跑了什么")
md()
md("| 一步 | 这次 | 为什么 |")
md("|---|---|---|")
md(f"| 源码检查：依赖方向 | {source_result} | App 和扩展不能直接用数据库层 |")
md(f"| 源码检查：不联网 | {source_result} | App、扩展、BKCore 的源码里不能有网络请求 |")
md(f"| 逻辑测试（macOS） | {host_result} | {host_why} |")
md(f"| 逻辑测试（iOS 模拟器） | {sim_result} | {sim_why} |")
md(f"| 编译 Release | {result_text(outcome('BUILD'))} | — |")
md(f"| 打包、校验 IPA | {result_text(outcome('PACKAGE'))} | — |")
icons_why = "改了图标、预览脚本或这条工作流" if icons else "图标、预览脚本、这条工作流都没改"
md(f"| 图标预览 | {result_text(outcome('ICONS'))} | {icons_why} |")

# 3. 逻辑测试
if cases:
    md()
    md("### 逻辑测试")
    md()
    failures = sum(1 for c in cases if c[2])
    skipped = sum(1 for c in cases if c[3])
    modules = collections.Counter(c[0] for c in cases)
    module_names = {"BKDatabaseTests": "数据库层", "BKBackendTests": "业务层"}
    md(f"- 一共 {len(cases)} 个，没过 {failures} 个，跳过 {skipped} 个" + (f"，跑了 {suite_time:.0f} 秒（不算编译）" if suite_time else ""))
    md("- " + "、".join(f"{module_names.get(name, name)} {count} 个" for name, count in sorted(modules.items(), key=lambda kv: kv[0] != "BKDatabaseTests")))
    md("- 每类测什么：`docs/quality/ci.md`「逻辑测试」")
    md()
    md("<details><summary>按测试类（点开看）</summary>")
    md()
    md("| 测试类 | 个数 | 没过 |")
    md("|---|---|---|")
    per_class = collections.OrderedDict()
    for module, cls, bad, _ in sorted(cases, key=lambda c: (c[0] != "BKDatabaseTests", c[1])):
        entry = per_class.setdefault(cls, [0, 0])
        entry[0] += 1
        entry[1] += 1 if bad else 0
    for cls, (count, bad) in per_class.items():
        md(f"| {cls} | {count} | {f'**{bad}**' if bad else 0} |")
    md()
    md("</details>")

# 4. 每段用了多久
steps = []
for line in (read("timings.txt") or "").splitlines():
    name, _, seconds = line.partition("\t")
    if seconds.strip().isdigit():
        steps.append((name, int(seconds)))
md()
md("### 每段用了多久")
md()
if steps:
    md("| 段 | 秒 | 在做什么 |")
    md("|---|---|---|")
    for name, seconds in steps:
        md(f"| {name} | {seconds} | {STEP_NAMES.get(name, '')} |")
    total = sum(s for _, s in steps)
    md(f"| 合计 | {total} | 约 {total / 60:.0f} 分钟；等机器、下代码、上传的时间不在里面。没过的那一步没记时间 |")
else:
    md("没记到（`timings.txt` 没有）。")

# 5. IPA
info = {}
for line in (read("ipa/build-info.txt") or "").splitlines():
    key, sep, value = line.partition(": ")
    if sep and key in ("name", "size_bytes", "bundle_id", "version", "build", "minimum_os"):
        info[key] = value
verification = (read("ipa-verification.txt") or "").splitlines()
md()
md("### IPA")
md()
if info:
    size = int(info.get("size_bytes", "0") or 0)
    md(f"- 文件：`{info.get('name', '?')}`，{size / 1024 / 1024:.1f} MB，在本页下面 Artifacts 里，留 30 天")
    md(f"- Bundle ID `{info.get('bundle_id', '?')}`，版本 {info.get('version', '?')}（{info.get('build', '?')}），最低 iOS {info.get('minimum_os', '?')}")
else:
    md("- 没打出来")
oks = [line[4:] for line in verification if line.startswith("OK: ")]
fails = [line[6:] for line in verification if line.startswith("FAIL: ")]
if oks or fails:
    md(f"- 校验：{len(oks)} 项通过" + (f"，**{len(fails)} 项没过**：" + "；".join(fails) if fails else ""))
    md()
    md("<details><summary>校验了哪几项（点开看）</summary>")
    md()
    for line in oks:
        md(f"- {line}")
    md()
    md("</details>")

toolchain = read("toolchain.txt")
md()
md("<details><summary>工具版本（点开看）</summary>")
md()
md("```")
md((toolchain or "toolchain.txt 没有").rstrip())
md("```")
md()
md("</details>")

summary = env("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
else:
    print("\n".join(lines))

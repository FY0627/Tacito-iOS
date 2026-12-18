#!/usr/bin/env python3
"""每个构建一张数字表：把这次运行量到的数字写进 <输出目录>/build-stats.json，再在运行页面的总结里加一张小表。
工作区 W7 计划 R10。CHANGELOG 每一节的「数字」从 TestFlight 那次运行的这张表来（CHANGELOG.md「怎么写」）。

只放数字，不放样本内容。每一项要么是数字，要么是一句以「没跑」「没量」开头的话，说明为什么没有。
真实截图样本的识别率不在这里：样本不进仓库，只在本机算（check-local.sh 写进工作区根目录 screenshot-samples/last-run.txt）。

用法：python3 ios-swift/ci/build-stats.py <输出目录> <build | testflight | ui-snapshots>
读这些（都可能没有）：
  results/swift-test.xml          逻辑测试的结果（test.sh）
  stats/screenshot-made-up.txt    编的截图样本「直接记对 一共」（测试 testMadeUpSamples 写，环境变量 BK_STATS_DIR）
  ipa/build-info.txt              打出来的 IPA 多大（package-ipa.sh，只有打包那条工作流有）
  ui-snapshots-counts.json        截图检查标红几处、只数的几处（ui-snapshots-summary.py）
环境变量：BUILD_NUMBER（构建号）、CORE（false = 这次没改 BKCore，没跑测试）、
  STATS_APP（.app 的路径，量解压后的大小）、STATS_IPA（IPA 的路径；没给就读 build-info.txt）、
  STATS_LOOKUP_UI=1（TestFlight 用：到 GitHub 上找这个提交以前最近一次截图检查，要 GH_TOKEN 和 actions: read）
本身出错不让工作流失败：工作流里写 `|| echo ::warning`。"""
import collections
import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

out, kind = sys.argv[1], sys.argv[2]
env = os.environ.get


def path(*parts):
    return os.path.join(out, *parts)


def read(*parts):
    try:
        with open(path(*parts), encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def tree_bytes(root):
    total = 0
    for folder, _, files in os.walk(root):
        for name in files:
            full = os.path.join(folder, name)
            if not os.path.islink(full):
                total += os.path.getsize(full)
    return total


sha = env("GITHUB_SHA", "")
run_url = ""
if env("GITHUB_RUN_ID"):
    run_url = f"{env('GITHUB_SERVER_URL', '')}/{env('GITHUB_REPOSITORY', '')}/actions/runs/{env('GITHUB_RUN_ID')}"
stats = collections.OrderedDict(
    schema=1,
    workflow=kind,
    build=env("BUILD_NUMBER") or None,
    commit=sha or None,
    run=run_url or None,
)

# 安装包
ipa_bytes = None
if env("STATS_IPA") and os.path.exists(env("STATS_IPA")):
    ipa_bytes = os.path.getsize(env("STATS_IPA"))
else:
    m = re.search(r"^size_bytes: (\d+)$", read("ipa", "build-info.txt") or "", re.M)
    ipa_bytes = int(m.group(1)) if m else None
if ipa_bytes is not None:
    stats["ipa_bytes"] = ipa_bytes
else:
    stats["ipa_bytes"] = "没量：截图检查不打包" if kind == "ui-snapshots" else "没量：没打出 IPA"
app = env("STATS_APP", "")
if app and os.path.isdir(app):
    stats["app_bytes"] = tree_bytes(app)
else:
    stats["app_bytes"] = "没量：截图检查不打包" if kind == "ui-snapshots" else "没量：没找到 .app"
if kind == "testflight" and ipa_bytes is not None:
    stats["ipa_note"] = "归档里的 App 照 IPA 的样子打成 zip 量的；传上去的那个是 Xcode 重新签名打的，只差签名"

# 逻辑测试和样本
xml_text = read("results", "swift-test.xml")
cases = []
if xml_text:
    try:
        for case in ET.fromstring(xml_text).iter("testcase"):
            cls = case.get("classname", "").rpartition(".")[2]
            bad = case.find("failure") is not None or case.find("error") is not None
            cases.append((cls, bad, case.find("skipped") is not None))
    except ET.ParseError:
        cases = []
if cases:
    stats["tests"] = collections.OrderedDict(
        total=len(cases),
        failed=sum(1 for c in cases if c[1]),
        skipped=sum(1 for c in cases if c[2]),
    )
    # 短信、通知的样本测试（仓库里的样本都是编的或改过的，每个都必须过）
    sms = collections.OrderedDict()
    for cls in ("ParserSampleTests", "RealSampleTests"):
        sms[cls] = sum(1 for c in cases if c[0] == cls)
    sms["failed"] = sum(1 for c in cases if c[0] in ("ParserSampleTests", "RealSampleTests") and c[1])
    stats["sms_sample_tests"] = sms
    m = re.match(r"(\d+) (\d+)", read("stats", "screenshot-made-up.txt") or "")
    if m:
        stats["screenshot_made_up"] = collections.OrderedDict(right=int(m.group(1)), total=int(m.group(2)))
    else:
        stats["screenshot_made_up"] = "没量：测试没写出 stats/screenshot-made-up.txt"
else:
    if kind == "ui-snapshots":
        why = "没跑：截图检查不跑逻辑测试"
    elif env("CORE") == "false":
        why = "没跑：这次没改 BKCore，结果不会变"
    else:
        why = "没跑：没有测试结果（前面的步骤没过？）"
    stats["tests"] = stats["sms_sample_tests"] = stats["screenshot_made_up"] = why
stats["real_screenshot_samples"] = "没跑：真实样本只在本机算，见工作区根目录 screenshot-samples/last-run.txt"

# 截图检查（首页、统计）
counts_text = read("ui-snapshots-counts.json")
if counts_text:
    stats["ui_snapshots"] = json.loads(counts_text, object_pairs_hook=collections.OrderedDict)
elif env("STATS_LOOKUP_UI") == "1":
    def gh(*args):
        return subprocess.run(["gh", *args], capture_output=True, text=True, timeout=60, check=True).stdout

    found = "没查到：这个提交以前最近 30 次截图检查里，没有一次是它的祖先"
    try:
        repo, branch = env("GITHUB_REPOSITORY"), env("GITHUB_REF_NAME", "ios-swift")
        runs = gh("api", f"repos/{repo}/actions/workflows/ios-swift-ui-snapshots.yml/runs?branch={branch}&status=completed&per_page=30",
                  "--jq", ".workflow_runs[] | [.run_number, .head_sha, .conclusion, .html_url] | @tsv")
        for line in runs.splitlines():
            number, head, conclusion, url = line.split("\t")
            if conclusion in ("cancelled", "skipped"):
                continue
            status = gh("api", f"repos/{repo}/compare/{head}...{sha}", "--jq", ".status").strip()
            if status in ("identical", "ahead"):
                found = collections.OrderedDict(
                    result="通过" if conclusion == "success" else "没通过（标红或没跑完）",
                    run_number=int(number),
                    commit=head,
                    run=url,
                    note="这条工作流不截图：这是这个提交以前最近一次截图检查，只在用户说「检查」时手动跑；标红几处、只数几处看那次的数字表",
                )
                break
    except Exception as error:  # noqa: BLE001 —— 查不到不算这次失败
        found = f"没查到：{type(error).__name__}"
    stats["ui_snapshots"] = found
elif kind == "ui-snapshots":
    stats["ui_snapshots"] = "没量：ui-snapshots-summary.py 没写出 ui-snapshots-counts.json"
else:
    stats["ui_snapshots"] = "没跑（这条工作流不截图）：截图检查是另一条工作流（iOS Swift UI Snapshots），只手动跑，结果看它那次的数字表"

os.makedirs(out, exist_ok=True)
with open(path("build-stats.json"), "w", encoding="utf-8") as f:
    json.dump(stats, f, ensure_ascii=False, indent=1)
    f.write("\n")


# 运行页面上的小表
def mb(value):
    return f"{value / 1024 / 1024:.1f} MB" if isinstance(value, int) else value


def show(value, render):
    return render(value) if isinstance(value, dict) else value


ui = stats["ui_snapshots"]
if isinstance(ui, dict) and "blocking" in ui:
    ui_text = (f"{ui['result']}：标红 {ui['blocking']} 样（{ui['blocking_hits']} 处），截到 {ui['screenshots']} 张；只数不标红的 "
               + "、".join(f"{k} {v} 处" for k, v in ui["count_only"].items()))
elif isinstance(ui, dict):
    ui_text = f"{ui['result']}（第 {ui['run_number']} 次截图检查，提交 `{ui['commit'][:7]}`，这条工作流自己没截图）"
else:
    ui_text = ui
rows = [
    ("IPA", mb(stats["ipa_bytes"])),
    ("App 解压后", mb(stats["app_bytes"])),
    ("逻辑测试", show(stats["tests"], lambda t: f"{t['total']} 个，没过 {t['failed']} 个，跳过 {t['skipped']} 个")),
    ("短信、通知样本测试", show(stats["sms_sample_tests"], lambda s: f"{s['ParserSampleTests'] + s['RealSampleTests']} 个，没过 {s['failed']} 个")),
    ("编的截图样本", show(stats["screenshot_made_up"], lambda s: f"{s['total']} 笔，直接记对 {s['right']} 笔")),
    ("真实截图样本", stats["real_screenshot_samples"]),
    ("截图检查", ui_text),
]
lines = ["", "### 数字表", "", "下面的 `build-stats` 附件里是同样的数字（`build-stats.json`），CHANGELOG 从那里抄。", "",
         "| 项 | 这次 |", "|---|---|"]
lines += [f"| {name} | {value} |" for name, value in rows]
summary = env("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
else:
    print("\n".join(lines))

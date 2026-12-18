#!/usr/bin/env python3
"""把首页、统计截图测试的结果写成运行页面上的中文摘要（Markdown），再判这次标不标红。
摘要写进 $GITHUB_STEP_SUMMARY（没有就打到屏幕上）。每一节写什么见 docs/plans/ci-report.md R03，
代号的说法跟 docs/quality/ci.md 一样，改一边要改另一边。

标红（退出码 1），有一处就算：
  图不到 24 张、测试或认字没跑完；截得不对（EXPECT：语言、字号、深浅色跟要的不一样）；
  C1 字或按钮出屏幕；C2 两段字叠在一起；C3TAP 点「记一笔」打不开（按钮被盖住）；C4b 金额被省略号截断；
  C5 深色下对比度不够，又不在 ui-snapshots-contrast-allowed.txt 里；SETUP 里切深浅色以外的问题。
只数、不标红：C4c 别的省略号（长商户名、流水下面那行小字，设计上允许）；
  C4BAR 认出来像截断的金额、但碰到了标签栏（列表滚到玻璃标签栏后面，认字把半截的字认错，12-18 误报过）；
  C5BAR 深色下对比度不够、但碰到了标签栏的字（列表滚到玻璃标签栏后面，本来就看不清）。
这几样查法怎么来的、哪些查不出来，见 docs/evidence/2026-12-13-probe-ui-snapshots.md
用法：python3 ios-swift/ci/ui-snapshots-summary.py <输出目录>"""
import collections
import glob
import json
import os
import re
import sys
import time

EXPECTED_SCREENSHOTS = 24
BLOCKING = ["EXPECT", "C1", "C2", "C3TAP", "C4b"]
# 代号 → （摘要里写成，查哪几张）。顺序就是摘要表格里的顺序
CHECKS = {
    "EXPECT": ("截得对不对：语言、字号、深浅色跟要的一样", "24 张"),
    "C1": ("字或按钮伸出了屏幕左右边", "浅色 12 张"),
    "C2": ("两段字叠在一起", "浅色 12 张"),
    "C3TAP": ("真点一下「记一笔」，面板打不开（按钮被透明的东西盖住）", "每种语言、字号点一次，共 6 次"),
    "C4b": ("金额被省略号截断，像「¥10,30…」（在图上认字找）", "浅色 12 张"),
    "C5": ("深色下字太淡、看不清（不在白名单里的）", "深色 12 张"),
    "SETUP": ("准备没做好：App 没打开、找不到按钮、切不了深浅色", "—"),
    "C4c": ("别的省略号：长商户名、流水下面那行小字（设计上允许）", "浅色 12 张"),
    "C4BAR": ("标签栏后面认出来像截断的金额（被玻璃标签栏挡住半截，认字认错，上滑就看得到）", "浅色 12 张"),
    "C5BAR": ("深色下标签栏后面的字看不清（列表滚到玻璃标签栏底下，上滑就看得到）", "深色 12 张"),
}
COUNT_ONLY = ["C4c", "C4BAR", "C5BAR"]
SHORT = {
    "EXPECT": "截得不对", "C1": "出屏幕", "C2": "字叠在一起", "C3TAP": "点不开", "C4b": "金额被截断",
    "C5": "深色看不清", "SETUP": "准备没做好", "C4c": "别的省略号", "C4BAR": "标签栏后面的金额", "C5BAR": "标签栏后面看不清",
}
# 测试（SnapshotTests.swift）写的英文说明 → 中文。判标红用的还是英文原文
EXPLAIN = [
    (r"could not switch the simulator to (light|dark)", lambda m: f"模拟器没切成{'浅色' if m[1] == 'light' else '深色'}（没等到回话）"),
    (r"screen did not turn (light|dark)", lambda m: f"等了 60 秒屏幕没变{'亮' if m[1] == 'light' else '暗'}"),
    (r"tab bar did not appear", lambda m: "App 打开 20 秒还没出标签栏"),
    (r"fixture records not visible", lambda m: "首页 10 秒还没出演示流水"),
    (r"stats tab not found", lambda m: "找不到「统计」标签"),
    (r"add button not found", lambda m: "找不到「记一笔」按钮"),
    (r"snapshot failed", lambda m: "取不到页面上的元素"),
    (r"audit failed: (.*)", lambda m: f"对比度检查出错：{m[1]}"),
    (r"language looks wrong: stats tab is '(.*)'", lambda m: f"语言不对：统计标签是「{m[1]}」"),
    (r"appearance looks wrong: luminance ([0-9.]+)", lambda m: f"深浅色不对：平均亮度 {m[1]}"),
]


def explain(detail):
    for pattern, text in EXPLAIN:
        m = re.match(pattern, detail)
        if m:
            return text(m)
    return detail
LANGUAGES = {"zh-Hans": "简体", "zh-Hant": "繁体", "en": "英文"}
SIZES = {"normal": "正常字", "large": "大号字"}
APPEARANCES = {"light": "浅色", "dark": "深色"}
PAGES = {"home": "首页", "stats": "统计"}
STEPS = {
    "fixture": "生成演示账本",
    "build": "编译 App 和截图测试",
    "boot": "开模拟器",
    "install": "装 App、放进演示账本",
    "tests": "截 24 张图、跑检查",
    "tools-wait": "等认字、拼图的小工具编好",
    "ocr": "在图上认字，找被截断的金额",
    "sheets": "拼成两张总览图",
    "upload": "上传截图",
}

lines = []


def md(text=""):
    lines.append(text)


def safe(text):
    return text.replace("|", "\\|").replace("\n", " ")


def combo_name(combo):
    """zh-Hans_large_dark → 简体 · 大号字 · 深色"""
    parts = combo.split("_")
    if len(parts) != 3:
        return combo
    language, size, appearance = parts
    return f"{LANGUAGES.get(language, language)} · {SIZES.get(size, size)} · {APPEARANCES.get(appearance, appearance)}"


out = sys.argv[1]
snap = os.path.join(out, "snapshots")


def load(name):
    try:
        with open(os.path.join(snap, name), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def load_allowed():
    """深色对比度的白名单：每行「页面<TAB>正则<TAB>是什么」，# 开头的是注释。
    按一类字写，不按具体的字：演示流水按今天往前排，日期、哪一笔露在屏幕上每天都会变"""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ui-snapshots-contrast-allowed.txt")
    allowed = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            page, pattern, what = line.rstrip("\n").split("\t")
            allowed.append((page, re.compile(pattern), what))
    return allowed


findings = load("findings.json")
ocr = load("ocr.json")
# 每张浅色图上标签栏的顶边（点），截图测试写的；旧的测试没写就是空的，C4b 照旧全算
tab_bar_tops = load("tabbar.json") or {}
timings = load("timings.json") or []
pngs = sorted(glob.glob(os.path.join(snap, "*.png")))
allowed = load_allowed()

# 「跑完了没有」：图不到 24 张、测试没跑完、认字没跑，都标红
unfinished = []
if len(pngs) != EXPECTED_SCREENSHOTS:
    unfinished.append(f"截到 {len(pngs)} 张，应该是 {EXPECTED_SCREENSHOTS} 张")
if findings is None:
    unfinished.append("没有 findings.json：截图测试没跑完")
    findings = []
if ocr is None:
    unfinished.append("没有 ocr.json：认字没跑，金额被截断（C4b）没查")
    ocr = []

def behind_tab_bar(hit):
    """认字框的底边过了标签栏的顶边：这行被玻璃标签栏挡住了一部分"""
    top = tab_bar_tops.get(hit["file"])
    m = re.match(r"[-0-9.]+,([-0-9.]+) [0-9.]+x([0-9.]+)", hit["box"])
    return top is not None and m is not None and float(m[1]) + float(m[2]) > top


# 文字识别找到的省略号：金额被截断算 C4b（碰到标签栏的算 C4BAR），其他算 C4c
for hit in ocr:
    page, _, combo = hit["file"].partition("_")
    kind = "C4BAR" if hit["kind"] == "C4b" and behind_tab_bar(hit) else hit["kind"]
    findings.append({
        "combo": combo, "page": page, "check": kind, "label": hit["text"], "frame": hit["box"],
        "detail": CHECKS[kind][0],
    })


def allowed_as(finding):
    """C5 在白名单里的，返回是哪一类；不在的返回 None"""
    for page, pattern, what in allowed:
        if finding["page"] == page and pattern.search(finding["label"]):
            return what
    return None


def blocks(finding):
    check = finding["check"]
    if check in BLOCKING:
        return True
    if check == "C5":
        return allowed_as(finding) is None
    # 切深浅色没等到回话：截得对不对由 EXPECT 按亮度核对，这里只提醒
    if check == "SETUP":
        return not finding["detail"].startswith("could not switch")
    return False


# problems：标红的原因，(标题, 中文说明)
problems = [("Screenshots", text) for text in unfinished]
for check in CHECKS:
    hits = [f for f in findings if f["check"] == check and blocks(f)]
    if hits:
        shots = {f["combo"] + "/" + f["page"] for f in hits}
        problems.append((check, f"{SHORT[check]}，{len(hits)} 处，在 {len(shots)} 张图上"))

sha = os.environ.get("GITHUB_SHA", "")[:7] or "本机"
run_number = os.environ.get("GITHUB_RUN_NUMBER", "")
run_url = ""
if os.environ.get("GITHUB_RUN_ID"):
    run_url = f"{os.environ.get('GITHUB_SERVER_URL', '')}/{os.environ.get('GITHUB_REPOSITORY', '')}/actions/runs/{os.environ['GITHUB_RUN_ID']}"

# 1. 结论
md("## 截图检查（首页、统计）")
md()
if problems:
    md(f"**标红**：{len(problems)} 样没过")
    for title, text in problems:
        md(f"- {title}：{text}")
else:
    md("**通过**：会标红的检查都没找到问题")
md()
md(f"- 提交 `{sha}`" + (f"，截图检查第 {run_number} 次" if run_number else ""))
md(f"- 24 张截图和两张总览图在本页下面 Artifacts 里的 `ui-snapshots-{run_number or '<编号>'}`，留 14 天")
md("- 每项检查查什么、查不出什么：仓库里的 `docs/quality/ci.md`")

# 2. 测了什么
md()
md("### 测了什么")
md()
md("- 页面：首页、统计")
md("- 语言：简体、繁体、英文")
md("- 字号：正常字（系统默认）、大号字（不开「更大字体」时最大的一档）")
md("- 深浅色：浅色、深色")
md("- 一共 2 × 3 × 2 × 2 = 24 张，机型 iPhone 16 Pro 模拟器，数据是编的演示账本")
md()
per_shot = collections.Counter((f["combo"], f["page"]) for f in findings if blocks(f))
md("| 组合 | 首页 | 统计 |")
md("|---|---|---|")
for language in LANGUAGES:
    for size in SIZES:
        for appearance in APPEARANCES:
            combo = f"{language}_{size}_{appearance}"
            cells = []
            for page in PAGES:
                if not os.path.exists(os.path.join(snap, f"{page}_{combo}.png")):
                    cells.append("没截到")
                elif per_shot[(combo, page)]:
                    cells.append(f"截到，**{per_shot[(combo, page)]} 处问题**")
                else:
                    cells.append("截到")
            md(f"| {combo_name(combo)} | {cells[0]} | {cells[1]} |")

# 3. 检查一览
blocking_rows = ["跑完了没有"] + [c for c in CHECKS if c not in COUNT_ONLY]
passed = (0 if unfinished else 1) + sum(
    1 for c in CHECKS if c not in COUNT_ONLY and not any(f["check"] == c and blocks(f) for f in findings)
)
counted = "、".join(f"{c} {sum(1 for f in findings if f['check'] == c)} 处" for c in COUNT_ONLY)
md()
md("### 检查一览")
md()
md(f"会标红的 {len(blocking_rows)} 项，通过 {passed} 项；只数、不标红的 {len(COUNT_ONLY)} 项：{counted}。")
md()
md("| 代号 | 查什么 | 查哪几张 | 会不会标红 | 这次 |")
md("|---|---|---|---|---|")
md(f"| 跑完了没有 | 24 张都截到了，测试和认字都跑完了 | — | 会 | {'没通过：' + '；'.join(unfinished) if unfinished else '通过'} |")
for check, (what, where) in CHECKS.items():
    hits = [f for f in findings if f["check"] == check]
    red = sum(1 for f in hits if blocks(f))
    if check in COUNT_ONLY:
        rule, result = "只数", f"只数 {len(hits)} 处"
    else:
        rule = "会（切深浅色没等到回话的除外）" if check == "SETUP" else "会"
        if red:
            result = f"**没通过 {red} 处**"
        elif hits:
            result = f"通过（{len(hits)} 处在白名单或只提醒）"
        else:
            result = "通过"
    md(f"| {check} | {what} | {where} | {rule} | {result} |")

# 4. 找到的问题
md()
md("### 找到的问题")
md()
distinct = collections.defaultdict(lambda: {"combos": set(), "red": False})
for f in findings:
    if f["check"] == "C5":
        what = allowed_as(f)
        note = f"白名单：{what}" if what else "不在白名单里"
    elif f["check"] in ("SETUP", "EXPECT"):
        note = explain(f["detail"])
    else:
        note = ""
    entry = distinct[(f["check"], f["page"], f["label"][:80], note[:80])]
    entry["combos"].add(f["combo"])
    entry["red"] = entry["red"] or blocks(f)
order = {c: i for i, c in enumerate(CHECKS)}
rows = sorted(distinct.items(), key=lambda kv: (order.get(kv[0][0], 99), kv[0][1:]))


def table(entries):
    md("| 检查 | 标红 | 页面 | 是哪段字 | 说明 | 在哪几张 |")
    md("|---|---|---|---|---|---|")
    for (check, page, label, note), entry in entries:
        combos = sorted(entry["combos"])
        where = "、".join(combo_name(c) for c in combos) if len(combos) <= 3 else f"{len(combos)} 张"
        md(
            f"| {check} {SHORT.get(check, '')} | {'是' if entry['red'] else '否'} | {PAGES.get(page, page)} "
            f"| {safe(label) or '—'} | {safe(note) or '—'} | {where} |"
        )


main = [r for r in rows if r[0][0] not in COUNT_ONLY]
minor = [r for r in rows if r[0][0] in COUNT_ONLY]
if main:
    md("同一处只写一行。「标红」写「否」的，是在白名单里或只提醒的。")
    md()
    table(main)
else:
    md("会标红的检查没找到问题。")
if minor:
    md()
    md(f"<details><summary>只数、不标红的 {counted}（点开看）。C4c 的字是在图上认出来的，只认英文和数字，中文会认成乱码</summary>")
    md()
    table(minor)
    md()
    md("</details>")

# 5. 每段用了多久
steps = []
try:
    with open(os.path.join(out, "timings.txt"), encoding="utf-8") as f:
        steps = [line.rstrip("\n").split("\t") for line in f if "\t" in line]
except OSError:
    pass
try:
    with open(os.path.join(out, "upload-start"), encoding="utf-8") as f:
        steps.append(["upload", str(max(0, int(time.time()) - int(f.read().strip())))])
except (OSError, ValueError):
    pass
md()
md("### 每段用了多久")
md()
if steps:
    total = sum(int(s[1]) for s in steps)
    md("| 段 | 秒 | 在做什么 |")
    md("|---|---|---|")
    for name, seconds in steps:
        md(f"| {name} | {seconds} | {STEPS.get(name, '')} |")
    md(f"| 合计 | {total} | 约 {total / 60:.0f} 分钟；等机器的时间不在里面 |")
else:
    md("没记到（`timings.txt` 没有）。")

if timings:
    md()
    md("每种组合（秒）。深色那几行的「开 App」是把模拟器切成深色、等屏幕变暗的时间；「元素检查」是 C1、C2，「对比度检查」是 C5。最后三列是核对截得对不对用的：统计标签的字（看语言）、长商户名那行字的高（看字号）、首页的平均亮度（0 黑 1 白，看深浅色）。")
    md()
    md("| 组合 | 开 App | 首页 | 统计 | 元素检查 | 对比度检查 | 统计标签 | 字高 | 亮度 |")
    md("|---|---|---|---|---|---|---|---|---|")
    for t in timings:
        md(
            f"| {combo_name(t['combo'])} | {t['launch']:.1f} | {t['home']:.1f} | {t['stats']:.1f} "
            f"| {t.get('treeSeconds', 0):.1f} | {t.get('auditSeconds', 0):.1f} "
            f"| {safe(t['statsTabLabel'])} | {t['textHeight']:.1f} | {t['homeLuminance']:.2f} |"
        )

# 6. 查不出来的
md()
md("### 查不出来的")
md()
md("这几样程序不查，要看截图或真机：")
md()
md("- 字被裁掉一半、又没有省略号")
md("- 位置不对、没对齐、间距怪，字被缩得太小")
md("- 好不好看、图表看不看得清")
md("- 首页和统计以外的页面")
md("- iPhone 16 Pro 以外的机型")

summary = os.environ.get("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
else:
    print("\n".join(lines))

for title, text in problems:
    print(f"::error title={title}::{text}")
# 数字表（ci/build-stats.py，工作区 W7 计划 R10）用：只放个数
with open(os.path.join(out, "ui-snapshots-counts.json"), "w", encoding="utf-8") as f:
    json.dump({
        "result": "标红" if problems else "通过",
        "blocking": len(problems),
        "blocking_hits": sum(1 for finding in findings if blocks(finding)),
        "screenshots": len(glob.glob(os.path.join(snap, "*.png"))),
        "count_only": {check: sum(1 for finding in findings if finding["check"] == check) for check in COUNT_ONLY},
    }, f, ensure_ascii=False)

sys.exit(1 if problems else 0)

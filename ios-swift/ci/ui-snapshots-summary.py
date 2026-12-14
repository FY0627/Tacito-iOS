#!/usr/bin/env python3
"""把首页、统计截图测试的结果写成运行页面的摘要（Markdown），再判这次标不标红。
摘要写进 $GITHUB_STEP_SUMMARY（没有就打到屏幕上）。

标红（退出码 1），有一处就算：
  图不到 24 张；截得不对（EXPECT：语言、字号、深浅色跟要的不一样）；
  C1 字或按钮出屏幕；C2 两段字叠在一起；C3TAP 点「记一笔」打不开（按钮被盖住）；C4b 金额被省略号截断；
  C5 深色下对比度不够，又不在 ui-snapshots-contrast-allowed.txt 里；SETUP 里切深浅色以外的问题。
只数、不标红：C4c 别的省略号（长商户名、流水下面那行小字，设计上允许）；
  C5BAR 深色下对比度不够、但碰到了标签栏的字（列表滚到玻璃标签栏后面，本来就看不清）。
这几样查法怎么来的、哪些查不出来，见 docs/evidence/2026-12-13-probe-ui-snapshots.md
用法：python3 ios-swift/ci/ui-snapshots-summary.py <输出目录>"""
import collections
import glob
import json
import os
import re
import sys

EXPECTED_SCREENSHOTS = 24
BLOCKING = ["EXPECT", "C1", "C2", "C3TAP", "C4b"]
NAMES = {
    "EXPECT": "screenshot not as asked", "SETUP": "setup problem",
    "C1": "past screen edge", "C2": "texts overlap", "C3TAP": "tap did not open add sheet",
    "C4b": "amount cut with ellipsis (OCR)", "C4c": "other ellipsis (OCR, allowed)", "C5": "contrast in dark (audit)",
    "C5BAR": "contrast in dark, behind the tab bar (allowed)",
}

lines = []


def md(text=""):
    lines.append(text)


def safe(text):
    return text.replace("|", "\\|").replace("\n", " ")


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
timings = load("timings.json") or []
pngs = sorted(glob.glob(os.path.join(snap, "*.png")))
allowed = load_allowed()

problems = []
if len(pngs) != EXPECTED_SCREENSHOTS:
    problems.append(("Screenshots", f"{len(pngs)} screenshots, expected {EXPECTED_SCREENSHOTS}"))
if findings is None:
    problems.append(("UITests", "findings.json missing: the UI tests did not finish"))
    findings = []
if ocr is None:
    problems.append(("OCR", "ocr.json missing: amounts cut with ellipsis (C4b) were not checked"))
    ocr = []

# 文字识别找到的省略号：金额被截断算 C4b，其他算 C4c
for hit in ocr:
    page, _, combo = hit["file"].partition("_")
    findings.append({
        "combo": combo, "page": page, "check": hit["kind"], "label": hit["text"], "frame": hit["box"],
        "detail": NAMES[hit["kind"]],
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


for check in NAMES:
    hits = [f for f in findings if f["check"] == check and blocks(f)]
    if hits:
        shots = {f["combo"] + "/" + f["page"] for f in hits}
        what = "not in the allowed list" if check == "C5" else NAMES[check]
        problems.append((check, f"{len(hits)} {what} in {len(shots)} screenshots"))

md("## UI snapshots (home, stats)")
md()
md(f"- Result: **{'FAILED' if problems else 'passed'}**")
for title, text in problems:
    md(f"  - {title}: {text}")
md(f"- Screenshots: {len(pngs)} / {EXPECTED_SCREENSHOTS}; contact sheets in the artifact")

steps = []
try:
    with open(os.path.join(out, "timings.txt"), encoding="utf-8") as f:
        steps = [line.rstrip("\n").split("\t") for line in f if "\t" in line]
except OSError:
    pass
if steps:
    total = sum(int(s[1]) for s in steps)
    md("- Steps (seconds): " + ", ".join(f"{s[0]} {s[1]}" for s in steps) + f"; total {total} ({total / 60:.1f} min)")

md()
md("### Findings per check")
md()
md("| Check | What | Count | Screenshots | Marks red |")
md("|---|---|---|---|---|")
for check in ["EXPECT", "C1", "C2", "C3TAP", "C4b", "C5", "C5BAR", "C4c", "SETUP"]:
    hits = [f for f in findings if f["check"] == check]
    shots = {f["combo"] + "/" + f["page"] for f in hits}
    red = sum(1 for f in hits if blocks(f))
    md(f"| {check} | {NAMES[check]} | {len(hits)} | {len(shots)} | {red} |")

md()
md("### Distinct findings (label, page; how many screenshots)")
md()
distinct = collections.defaultdict(set)
for f in findings:
    detail = f["detail"]
    if f["check"] == "C5":
        what = allowed_as(f)
        detail = f"allowed: {what}" if what else "NOT in the allowed list"
    distinct[(f["check"], f["page"], f["label"][:80], detail[:80])].add(f["combo"])
md("| Check | Page | Label | Detail | Screenshots |")
md("|---|---|---|---|---|")
for (check, page, label, detail), combos in sorted(distinct.items()):
    md(f"| {check} | {page} | {safe(label)} | {safe(detail)} | {len(combos)} |")

if timings:
    md()
    md("### Per combo")
    md()
    md("| Combo | Launch s | Home s | Stats s | Stats tab | Text height | Home luminance |")
    md("|---|---|---|---|---|---|---|")
    for t in timings:
        md(
            f"| {t['combo']} | {t['launch']:.1f} | {t['home']:.1f} | {t['stats']:.1f} "
            f"| {t['statsTabLabel']} | {t['textHeight']:.1f} | {t['homeLuminance']:.2f} |"
        )

summary = os.environ.get("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
else:
    print("\n".join(lines))

for title, text in problems:
    print(f"::error title={title}::{text}")
sys.exit(1 if problems else 0)

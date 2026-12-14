#!/usr/bin/env bash
# 在模拟器上截首页、统计（三种语言 × 正常和大号字 × 浅色和深色），跑 C1、C2、C3TAP、C5（ios-swift-ui-snapshots.yml 用）。
# 各段的秒数写进 <输出目录>/timings.txt。下面的「第 N 次」是探针里第几次 CI：docs/evidence/2026-12-13-probe-ui-snapshots.md
# 用法：bash ios-swift/ci/ui-snapshots.sh <输出目录>
set -euo pipefail
trap 'echo "::error title=ui-snapshots.sh::ui-snapshots.sh line $LINENO failed: $BASH_COMMAND"' ERR

OUT="${1:?output dir}"
mkdir -p "$OUT/logs" "$OUT/results" "$OUT/snapshots"
TIMINGS="$OUT/timings.txt"
: > "$TIMINGS"
STEP_T0=0
begin() { STEP_T0=$(date +%s); echo "== $1"; }
finish() { echo "$1	$(( $(date +%s) - STEP_T0 ))" | tee -a "$TIMINGS"; }
# 失败时把日志里的 error 行报出来
fail() {
  local log="$1" title="$2"
  grep -E "error:|Error |failed" "$log" | head -n 20 | while IFS= read -r line; do echo "::error title=$title::$line"; done
  tail -n 60 "$log"
  exit 1
}

PROJECT=ios-swift/Bookkeeping.xcodeproj
SCHEME=BookkeepingUITests
DERIVED="$OUT/derived-ui"

# 第 2–4 次让模拟器先开、跟生成账本同时进行，账本从 64 秒拖到 600–770 秒，而 CPU 并不忙（3 核、7 GB 内存的机器）。
# 第 5 次改回一样一样来：账本、编译做完再开模拟器
DEVICE_ID=$(bash ios-swift/ci/pick-simulator.sh 2> "$OUT/logs/simulator.txt")
cat "$OUT/logs/simulator.txt"
# 第 2、3 次：开模拟器的同时生成账本，账本从 64 秒变成 700 多秒。每 20 秒记一次最吃 CPU 的 5 个进程，找是谁
echo "cpus $(sysctl -n hw.ncpu), memory $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
xcrun simctl list runtimes | grep -i ios | tee "$OUT/logs/runtimes.txt" || true
# 第 5 次没开模拟器时也看到 Siri、PosterBoard 在吃 CPU：看机器上是不是已经开着别的模拟器
echo "booted: $(xcrun simctl list devices booted | grep -c Booted || true)"; xcrun simctl list devices booted | grep Booted || true
( set +e +o pipefail; while true; do
    ps -A -o %cpu=,comm= | sort -rn | head -n 5 | awk '{c=$1; $1=""; n=split($0,a,"/"); printf "%s %s\n", c, a[n]}'
    sleep 20
  done ) > "$OUT/logs/cpu.txt" 2>&1 &
CPU_PID=$!
cpu_report() {
  # 同一个进程名的 CPU 百分比加起来（每 20 秒一次），列前 8 个
  echo "cpu-top ($1): $(awk '{s[$2]+=$1} END{for(k in s) printf "%s=%.0f\n", k, s[k]/5}' "$OUT/logs/cpu.txt" | sort -t= -k2 -rn | head -n 8 | paste -sd' ' -)"
}

begin "demo ledger (BKBackend)"
swift run --package-path ios-swift/Packages/BKCore DemoFixture "$OUT/fixture/Ledger/ledger.sqlite" > "$OUT/logs/fixture.log" 2>&1 \
  || fail "$OUT/logs/fixture.log" "Fixture"
tail -n 1 "$OUT/logs/fixture.log"
finish fixture
cpu_report "fixture, CPU-seconds"

begin "build for testing (app + UI tests, simulator)"
trap - ERR
set +e
xcodebuild build-for-testing \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -derivedDataPath "$DERIVED" \
  -showBuildTimingSummary \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  COMPILER_INDEX_STORE_ENABLE=NO SWIFT_COMPILATION_MODE=wholemodule \
  > "$OUT/logs/ui-build.log" 2>&1
STATUS=$?
set -e
trap 'echo "::error title=ui-snapshots.sh::ui-snapshots.sh line $LINENO failed: $BASH_COMMAND"' ERR
[[ $STATUS -eq 0 ]] || fail "$OUT/logs/ui-build.log" "UIBuild"
finish build
# 编译里哪几样最花时间
sed -n '/Build Timing Summary/,$p' "$OUT/logs/ui-build.log" | grep -E "seconds" | sort -t'|' -k2 -rn | head -n 12 > "$OUT/logs/build-timing.txt" || true
cat "$OUT/logs/build-timing.txt"
# 第 7、8 次：文字识别每张只要 0.1–2.5 秒，那一步却花 28–294 秒，是第一次编脚本时给 Vision 等系统框架建模块缓存。
# 编完 App 就在后台把文字识别、拼图两个脚本编好，跟开模拟器、跑测试同时进行
mkdir -p "$OUT/tools"
( start=$(date +%s)
  swiftc ios-swift/ci/ocr-ellipsis.swift -o "$OUT/tools/ocr-ellipsis" > "$OUT/logs/tools-build.log" 2>&1
  swiftc ios-swift/ci/contact-sheet.swift -o "$OUT/tools/contact-sheet" >> "$OUT/logs/tools-build.log" 2>&1
  echo "tools-build (background)	$(( $(date +%s) - start ))" >> "$OUT/logs/tools-time.txt" ) &
TOOLS_PID=$!

begin "boot simulator"
xcrun simctl boot "$DEVICE_ID" > "$OUT/logs/boot.log" 2>&1 || true
xcrun simctl bootstatus "$DEVICE_ID" -b > "$OUT/logs/bootstatus.log" 2>&1
# 先切成浅色：第 7 次测试第一次请求切浅色时等了 20 秒没回（刚开机 simctl 慢）
xcrun simctl ui "$DEVICE_ID" appearance light >> "$OUT/logs/appearance.log" 2>&1 || true
finish boot
cpu_report "fixture + build, CPU-seconds"
kill "$CPU_PID" 2>/dev/null || true

begin "install app, put demo ledger in its container"
APP="$DERIVED/Build/Products/Debug-iphonesimulator/Bookkeeping.app"
xcrun simctl install "$DEVICE_ID" "$APP"
DATA=$(xcrun simctl get_app_container "$DEVICE_ID" com.fy0627.rec data)
mkdir -p "$DATA/Library/Application Support/Ledger" "$DATA/Library/Preferences"
cp "$OUT/fixture/Ledger/ledger.sqlite" "$DATA/Library/Application Support/Ledger/ledger.sqlite"
# 引导页算做过了（键名带点，不用 plutil 的路径写法）
cat > "$DATA/Library/Preferences/com.fy0627.rec.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>onboarding.done</key><true/>
</dict>
</plist>
PLIST
echo "container: $DATA"
finish install

begin "UI tests (24 screenshots + checks)"
# 测试要切深浅色时写 appearance-request，这里用 simctl 切好再写 appearance-done（XCUIDevice.appearance 在第 6 次没生效）
( set +e +o pipefail; while true; do
    if [[ -f "$OUT/snapshots/appearance-request" ]]; then
      want=$(cat "$OUT/snapshots/appearance-request"); rm -f "$OUT/snapshots/appearance-request"
      xcrun simctl ui "$DEVICE_ID" appearance "$want" >> "$OUT/logs/appearance.log" 2>&1
      echo "$want" > "$OUT/snapshots/appearance-done"
    fi
    sleep 0.3
  done ) &
APPEARANCE_PID=$!
trap - ERR
set +e
TEST_RUNNER_SNAPSHOT_DIR="$OUT/snapshots" xcodebuild test-without-building \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -derivedDataPath "$DERIVED" \
  -resultBundlePath "$OUT/results/UISnapshots.xcresult" \
  -only-testing:BookkeepingUITests \
  2>&1 | tee "$OUT/logs/ui-test.log" | grep --line-buffered -E "^(TIMING|PROGRESS)"
STATUS=${PIPESTATUS[0]}
kill "$APPEARANCE_PID" 2>/dev/null || true
rm -f "$OUT/snapshots/appearance-request" "$OUT/snapshots/appearance-done"
set -e
trap 'echo "::error title=ui-snapshots.sh::ui-snapshots.sh line $LINENO failed: $BASH_COMMAND"' ERR
finish tests
begin "wait for OCR and contact-sheet tools"
wait "$TOOLS_PID" || true
cat "$OUT/logs/tools-time.txt" 2>/dev/null || true
finish tools-wait
grep -E "^(TIMING|FINDING)" "$OUT/logs/ui-test.log" > "$OUT/logs/ui-test-lines.txt" || true
# 测试进程写不到 SNAPSHOT_DIR 时，从结果包里导出附件
if ! ls "$OUT/snapshots"/*.png >/dev/null 2>&1; then
  echo "::warning title=Snapshots::SNAPSHOT_DIR 里没有图，从结果包导出附件"
  xcrun xcresulttool export attachments --path "$OUT/results/UISnapshots.xcresult" --output-path "$OUT/snapshots/attachments" \
    > "$OUT/logs/export-attachments.log" 2>&1 || true
fi
ls -ld "$DATA/Library/Application Support/Ledger" >> "$OUT/logs/container-after.txt" 2>&1 || true
[[ $STATUS -eq 0 ]] || fail "$OUT/logs/ui-test.log" "UITests"

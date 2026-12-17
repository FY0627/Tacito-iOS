#!/usr/bin/env bash
# 本机总检查：说完成之前跑这个（AGENTS.md「验证」）。
#   1. 依赖方向、「不联网」：跟 CI 同一段脚本（source-checks.sh）
#   2. BKCore 测试：在 Docker 里跑（镜像 bk-swift，构建方法见 ios-swift/README.md）
# 最后列出它没覆盖的东西。
# 用法（在仓库根目录，Git Bash 或 macOS / Linux 的终端）：bash ios-swift/ci/check-local.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

echo "== 1/2 依赖方向、不联网"
bash ios-swift/ci/source-checks.sh
echo "通过"

echo "== 2/2 BKCore 测试（Docker）"
if ! docker info >/dev/null 2>&1; then
  echo "Docker 没在运行：先打开 Docker Desktop，再跑一次。" >&2
  exit 1
fi
if ! docker image inspect bk-swift >/dev/null 2>&1; then
  echo "没有 bk-swift 镜像，构建方法见 ios-swift/README.md。" >&2
  exit 1
fi
PKG="$(pwd)/ios-swift/Packages/BKCore"
# 截图的真实样本只在本机：工作区根目录的 screenshot-samples/（哪个仓库都不进），有就挂进去跑（截图计划 R02）
SAMPLES="$(pwd)/../screenshot-samples"
SAMPLES_DIR="$SAMPLES"
STARTED="$(mktemp)"
HAS_SAMPLES=""
[ -f "$SAMPLES/samples.json" ] && HAS_SAMPLES=1
# 别家记账 App 导出的真样本：工作区根目录的 import-samples/（哪个仓库都不进），有就挂进去跑（搬旧账计划 R02、R04、R05）
OTHER="$(pwd)/../import-samples"
HAS_OTHER=""
[ -d "$OTHER" ] && HAS_OTHER=1
if command -v cygpath >/dev/null 2>&1; then
  # Windows 的 Git Bash：换成 Windows 路径，并且别让它改写 /pkg
  PKG="$(cygpath -w "$PKG")"
  SAMPLES="$(cygpath -w "$SAMPLES")"
  OTHER="$(cygpath -w "$OTHER")"
  export MSYS_NO_PATHCONV=1
fi
EXTRA=()
if [ -n "$HAS_SAMPLES" ]; then
  echo "（带上本机的截图样本）"
  EXTRA=(-v "$SAMPLES:/samples" -e SCREENSHOT_SAMPLES_DIR=/samples -e SCREENSHOT_SAMPLES_UPDATE)
fi
if [ -n "$HAS_OTHER" ]; then
  echo "（带上本机的别家导出样本）"
  EXTRA+=(-v "$OTHER:/other-samples:ro" -e OTHER_APP_SAMPLES_DIR=/other-samples)
fi
docker run --rm -v "$PKG:/pkg" ${EXTRA[@]+"${EXTRA[@]}"} -w /pkg bk-swift swift test

# 真实截图样本的识别率：只把几档的笔数抄进 last-run.txt，不抄每一笔（工作区 W7 计划 R10）。写 CHANGELOG 的「数字」时用
if [ -n "$HAS_SAMPLES" ] && [ "$SAMPLES_DIR/report.txt" -nt "$STARTED" ]; then
  DIRTY=""
  [ -n "$(git status --porcelain -- ios-swift)" ] && DIRTY="（ios-swift 里有没提交的改动）"
  {
    echo "$(date '+%Y-%m-%d %H:%M') 提交 $(git rev-parse --short HEAD)$DIRTY"
    sed '/^== 每一笔/,$d' "$SAMPLES_DIR/report.txt"
  } > "$SAMPLES_DIR/last-run.txt"
  echo "真实截图样本的笔数写进了工作区根目录的 screenshot-samples/last-run.txt"
fi
rm -f "$STARTED"

cat <<'MSG'
== 本机检查都通过了。没覆盖的：
- App 和两个扩展的编译、IPA 打包：只在 GitHub Actions 上跑，推送以后才知道
- 界面（字有没有被切掉、动画）：要在真机上看，见 docs/guides/ios-swift-device-checklist.md；性能不专门测（ADR 0030）
- 「不联网」查不到用 Data(contentsOf:) 读网址的写法
说完成时，把上面这几样里这次没查的说出来。
MSG

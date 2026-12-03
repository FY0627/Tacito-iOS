#!/usr/bin/env bash
# 源码检查，CI（test.sh）和本机（check-local.sh）用的是同一段：
#   1. 分层约束：App、通知扩展、灵动岛扩展和共用文件不能 import BKDatabase
#   2. 不联网（docs/quality/standard.md Q3）：App、扩展和 BKCore 的源码里不能有网络请求
# 用法（在仓库根目录）：bash ios-swift/ci/source-checks.sh
set -euo pipefail

# 分层约束：App 和扩展不能直接 import 数据库层
if grep -rn --include='*.swift' -E '^\s*(@testable\s+)?import\s+BKDatabase' ios-swift/Bookkeeping ios-swift/NotificationContent ios-swift/CategoryActivity ios-swift/Shared; then
  echo "::error::App 或扩展直接 import 了 BKDatabase，违反 App → BKBackend → BKDatabase 的依赖方向"
  exit 1
fi

# 不联网：在 Safari 里打开链接（Link、openURL）不算联网，不查。查不到用 Data(contentsOf:) 读网址这种写法。
NETWORK_PATTERN='URLSession|NSURLConnection|NW(Connection|Listener|Browser|PathMonitor)|(^|[[:space:]])import[[:space:]]+(Network|MultipeerConnectivity|WebKit)'
if grep -rnE --include='*.swift' "$NETWORK_PATTERN" ios-swift/Bookkeeping ios-swift/NotificationContent ios-swift/CategoryActivity ios-swift/Shared ios-swift/Packages/BKCore/Sources; then
  echo "::error::源码里出现了网络请求，违反「不联网」的承诺（docs/quality/standard.md Q3）"
  exit 1
fi

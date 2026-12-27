#!/usr/bin/env bash
# 编真机测试用的「测试版」和 UI 测试 runner，签开发版，跟演示账本一起加密（ios-swift-device-test.yml 用，ADR 0031）。
# 测试版 = Bundle ID 换成 com.fy0627.rec.devtest、名字换成「Tacito 测试」，只改 CI 这份拷贝，仓库里的工程不动：
# 装到手机上是另一个 App，装不成 TestFlight 那个，也读不到它的账本。
# 包里有描述文件（列着登记过的手机 UDID）和签名证书（有开发者名字），只上传加密后的；日志里只打不含这些的几行。
# 开发证书：编之前记下账号里有哪些。没编成就吊销多出来的；编成了留着（证书吊销以后 iOS 不让装），
# 吊销上一次真机测试留下的，这次的记成 artifact 名字，工作流传上去（asc-dev-certs.py keep-new）。
# 用法：bash ios-swift/ci/device-test-build.sh <输出目录>
# 需要环境变量：ASC_KEY_ID、ASC_ISSUER_ID、ASC_KEY_P8、APPLE_TEAM_ID、DEVICE_TEST_ZIP_PASSWORD
# 注意：macOS 的 bash 3.2 会把紧跟在 $VAR 后面的中文字符当成变量名的一部分，变量后面接中文一律写 ${VAR}
set -euo pipefail

OUT="${1:?output dir}"
mkdir -p "$OUT/logs" "$OUT/pack" "$OUT/upload"
TEST_ID=com.fy0627.rec.devtest
RUNNER_ID=${TEST_ID}.UITests.xctrunner
PROJECT=ios-swift/Bookkeeping.xcodeproj
PBXPROJ=$PROJECT/project.pbxproj
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
T0=$(date +%s)
seconds() { echo $(( $(date +%s) - $1 )); }

missing=0
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID DEVICE_TEST_ZIP_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "::error title=Secrets::仓库 Secrets 里没有 ${name}（Settings › Secrets and variables › Actions）"
    missing=1
  fi
done
[[ $missing -eq 0 ]] || exit 1

# 1. 演示账本：跟模拟器截图检查同一份编的数据（DemoFixture），Windows 上装好以后放进测试版自己的容器
start=$(date +%s)
if ! swift run --package-path ios-swift/Packages/BKCore DemoFixture "$OUT/pack/ledger.sqlite" > "$OUT/logs/fixture.log" 2>&1; then
  tail -n 40 "$OUT/logs/fixture.log"
  echo "::error title=Fixture::演示账本没生成"
  exit 1
fi
FIXTURE_SECONDS=$(seconds "$start")
echo "fixture: $(tail -n 1 "$OUT/logs/fixture.log")，${FIXTURE_SECONDS} 秒"

# 2. 改成测试版：所有 Bundle ID（App、两个扩展、UI 测试）换到 com.fy0627.rec.devtest 底下，名字换成「Tacito 测试」
sed -i '' -E 's/PRODUCT_BUNDLE_IDENTIFIER = com\.fy0627\.rec(;|\.)/PRODUCT_BUNDLE_IDENTIFIER = com.fy0627.rec.devtest\1/' "$PBXPROJ"
if grep 'PRODUCT_BUNDLE_IDENTIFIER' "$PBXPROJ" | grep -v 'com\.fy0627\.rec\.devtest'; then
  echo "::error title=Bundle ID::上面这几行没换成测试版"
  exit 1
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Tacito 测试" ios-swift/Config/Info.plist
# 测试版的 Documents 在「文件」里看得到：「导入数据」要在系统的选文件页里选到放进去的编的旧账（DeviceTests 的「文件:」）。正式版不开
for key in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  /usr/libexec/PlistBuddy -c "Add :${key} bool true" ios-swift/Config/Info.plist
done
echo "bundle IDs in project:"; grep -o 'PRODUCT_BUNDLE_IDENTIFIER = [^;]*' "$PBXPROJ" | sort -u

# 3. 编之前记下账号里的开发证书：没编成吊销多出来的；编成了留着这次的、吊销上一次留下的
KEY_DIR="${RUNNER_TEMP:-$OUT}/asc"
KEY_PATH="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
mkdir -p "$KEY_DIR"
printf '%s\n' "$ASC_KEY_P8" > "$KEY_PATH"
chmod 600 "$KEY_PATH"
python3 ios-swift/ci/asc-dev-certs.py snapshot "$KEY_DIR/dev-certs-before.txt" "$KEY_PATH" || true
cleanup() {
  local rc=$?
  if [[ $rc -eq 0 ]]; then
    python3 ios-swift/ci/asc-dev-certs.py keep-new "$KEY_DIR/dev-certs-before.txt" "$KEY_PATH" "$KEY_DIR/cert-mark.txt" || true
    if [[ -s "$KEY_DIR/cert-mark.txt" ]]; then
      echo "cert_mark=$(cat "$KEY_DIR/cert-mark.txt")" >> "${GITHUB_OUTPUT:-/dev/null}"
    fi
  else
    python3 ios-swift/ci/asc-dev-certs.py revoke-new "$KEY_DIR/dev-certs-before.txt" "$KEY_PATH" || true
  fi
  rm -rf "$KEY_DIR"
  exit $rc
}
trap cleanup EXIT

# 4. 编 App 和 UI 测试 runner（Debug），自动签开发版。完整日志只进加密包（里面有证书上的名字）。
# 第一次签新的 Bundle ID 时，Xcode 刚建好的描述文件可能还没下载到就开始打包（探针第 2 次：NotificationContent
# 「Build input file cannot be found: …Provisioning Profiles/….mobileprovision」），只有这种错才在同一台机器上再编一次
build() {
  xcodebuild build-for-testing \
    -project "$PROJECT" \
    -scheme BookkeepingUITests \
    -configuration Debug \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$OUT/derived" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
    CODE_SIGN_STYLE=Automatic \
    COMPILER_INDEX_STORE_ENABLE=NO
}
start=$(date +%s)
: > "$OUT/logs/build.log"
STATUS=1
for attempt in 1 2; do
  set +e
  build > "$OUT/logs/build-${attempt}.log" 2>&1
  STATUS=$?
  set -e
  cat "$OUT/logs/build-${attempt}.log" >> "$OUT/logs/build.log"
  echo "build-for-testing attempt ${attempt}: exit ${STATUS}"
  [[ $STATUS -eq 0 ]] && break
  grep -q "Build input file cannot be found: .*Provisioning Profiles/.*mobileprovision" "$OUT/logs/build-${attempt}.log" || break
  if [[ $attempt -eq 1 ]]; then echo "描述文件刚建好还没下载到，再编一次"; fi
done
BUILD_SECONDS=$(seconds "$start")
if [[ $STATUS -ne 0 ]]; then
  # 只打报错行，去掉证书上的名字
  grep -E "error:|requires a provisioning profile|No profiles|no devices|maximum number|not registered" "$OUT/logs/build.log" \
    | sed -E 's/(Apple Development|iPhone Developer): [^"(]*/\1: <名字> /g' | sort -u | head -40
  if grep -q "maximum number of certificates" "$OUT/logs/build.log"; then
    echo "::error title=Build::开发证书数量到上限了。到 Certificates, Identifiers & Profiles › Certificates，把以前 CI 建的「Apple Development」证书吊销掉（分发证书别动），再重跑"
  fi
  echo "::error title=Build::编测试版失败（退出码 ${STATUS}）"
  exit "$STATUS"
fi
echo "build: ${BUILD_SECONDS} 秒"

PRODUCTS="$OUT/derived/Build/Products/Debug-iphoneos"
APP="$PRODUCTS/Bookkeeping.app"
RUNNER="$PRODUCTS/BookkeepingUITests-Runner.app"

# 5. 守门：两个包只能是测试版的 ID，扩展也要在测试版底下
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null || echo "?"; }
app_id=$(plist "$APP" CFBundleIdentifier)
runner_id=$(plist "$RUNNER" CFBundleIdentifier)
bad=0
[[ "$app_id" == "$TEST_ID" ]] || { echo "::error title=Bundle ID::App 是 ${app_id}，不是 ${TEST_ID}"; bad=1; }
[[ "$runner_id" == "$RUNNER_ID" ]] || { echo "::error title=Bundle ID::runner 是 ${runner_id}，不是 ${RUNNER_ID}"; bad=1; }
for ext in "$APP"/PlugIns/*.appex; do
  ext_id=$(plist "$ext" CFBundleIdentifier)
  [[ "$ext_id" == "$TEST_ID".* ]] || { echo "::error title=Bundle ID::扩展是 ${ext_id}"; bad=1; }
done
[[ $bad -eq 0 ]] || exit 1

# 6. 能公开的事实：ID、版本、签名查没查过、描述文件里几台手机（只数个数）、几号到期
facts="$OUT/pack/public.txt"
{
  echo "commit: ${GITHUB_SHA:-?}"
  echo "app: $app_id $(plist "$APP" CFBundleShortVersionString) ($(plist "$APP" CFBundleVersion)), name $(plist "$APP" CFBundleDisplayName), min iOS $(plist "$APP" MinimumOSVersion)"
  for ext in "$APP"/PlugIns/*.appex; do echo "extension: $(plist "$ext" CFBundleIdentifier)"; done
  echo "runner: $runner_id"
  for bundle in "$APP" "$RUNNER"; do
    name=$(basename "$bundle")
    if codesign --verify --deep --strict "$bundle" 2>/dev/null; then echo "codesign $name: ok"; else echo "codesign $name: FAIL"; fi
    if security cms -D -i "$bundle/embedded.mobileprovision" > "$OUT/profile.plist" 2>/dev/null; then
      devices=$(/usr/libexec/PlistBuddy -c "Print :ProvisionedDevices" "$OUT/profile.plist" 2>/dev/null | grep -cE '^ +[0-9A-Fa-f-]{20,}$' || true)
      echo "profile $name: $devices device(s), expires $(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' "$OUT/profile.plist")"
      rm -f "$OUT/profile.plist"
    else
      echo "profile $name: none"
    fi
  done
  echo "fixture: $(tail -n 1 "$OUT/logs/fixture.log")"
  echo "seconds: fixture ${FIXTURE_SECONDS}, build ${BUILD_SECONDS}"
} > "$facts"
cat "$facts"

# 7. 打包、加密。go-ios 装 .ipa
pack_ipa() {
  local bundle=$1 ipa=$2 dir
  dir=$(mktemp -d)
  mkdir "$dir/Payload"
  cp -R "$bundle" "$dir/Payload/"
  (cd "$dir" && zip -qry "$ipa" Payload)
  rm -rf "$dir"
}
pack_ipa "$APP" "$OUT/pack/Tacito-devtest.ipa"
pack_ipa "$RUNNER" "$OUT/pack/Tacito-devtest-UITests-Runner.ipa"
gzip -c "$OUT/logs/build.log" > "$OUT/pack/build.log.gz"
tar -czf "$OUT/device-test.tar.gz" -C "$OUT/pack" .

# Windows 上用 Git 带的 OpenSSL 3 解；这里优先用 Homebrew 的 OpenSSL 3（系统自带的是 LibreSSL）
OPENSSL=/opt/homebrew/opt/openssl@3/bin/openssl
[[ -x "$OPENSSL" ]] || OPENSSL=openssl
echo "openssl: $("$OPENSSL" version)"
ENC=(enc -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass env:DEVICE_TEST_ZIP_PASSWORD)
"$OPENSSL" "${ENC[@]}" -salt -in "$OUT/device-test.tar.gz" -out "$OUT/upload/device-test.tar.gz.enc"
# 解一遍对得上才传
"$OPENSSL" "${ENC[@]}" -d -in "$OUT/upload/device-test.tar.gz.enc" -out "$OUT/check.tar.gz"
cmp "$OUT/device-test.tar.gz" "$OUT/check.tar.gz"
rm -f "$OUT/check.tar.gz" "$OUT/device-test.tar.gz"
SIZE_MB=$(( $(stat -f %z "$OUT/upload/device-test.tar.gz.enc") / 1048576 ))
echo "encrypted: ${SIZE_MB} MB, sha256 $(shasum -a 256 "$OUT/upload/device-test.tar.gz.enc" | cut -d' ' -f1)"

{
  echo "## 真机测试版"
  echo
  echo "编好了，加密上传（留 3 天）。在 Windows 上用 \`ios-swift/ci/device-test.ps1\` 下载、装到手机上跑。"
  echo
  echo '```'
  cat "$facts"
  echo "encrypted: ${SIZE_MB} MB"
  echo "total: $(seconds "$T0") s"
  echo '```'
} >> "$SUMMARY"

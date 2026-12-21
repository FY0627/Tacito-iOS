# 在 Mac 上开发 app：第一次怎么装

Mac 只开发 app，用 Xcode 自带的 Swift 跑测试。Docker 和 iPhone 真机测试都在 Windows 上跑。Mac 不用装 Docker Desktop、建 `bk-swift` 镜像或跑 `check-local.sh`。分工见 [AGENTS.md「两台电脑」](../../AGENTS.md)。

## 1. 装工具

1. 从 App Store 安装 Xcode 26 或更新版本，打开一次，同意许可。在终端运行 `xcodebuild -version` 和 `swift --version`，确认都能显示版本。
2. 运行 `gh --version`。已经装好 GitHub CLI 就跳到下一步。有 Homebrew 可以用 `brew install gh`。没有 Homebrew 也可以从 [GitHub CLI 官方发布页](https://github.com/cli/cli/releases/latest) 下载 macOS 压缩包。用 `uname -m` 看架构，`arm64` 选 `arm64`，`x86_64` 选 `amd64`。解压后进入包含 `bin/gh` 的目录，运行：

   ```bash
   mkdir -p "$HOME/.local/bin"
   install -m 755 bin/gh "$HOME/.local/bin/gh"
   ```

   如果终端找不到 `gh`，在 `~/.zshrc` 里加一行 `export PATH="$HOME/.local/bin:$PATH"`，再打开一个终端。
3. 运行 `gh auth status`。还没登录就执行 `gh auth login`，选择 GitHub.com 和 HTTPS，在浏览器里登录。确认是和 Windows 一样的账号后，运行 `gh auth setup-git --hostname github.com`。

## 2. git 的名字和邮箱

跟 Windows 上一样，提交记录才算同一个人。先在 Windows 上看：`git config --global user.name`、`git config --global user.email`，再在 Mac 上设成一样的：

```bash
git config --global user.name "<Windows 上的名字>"
git config --global user.email "<Windows 上的邮箱>"
```

## 3. 克隆仓库

只克隆 app 仓库，不克隆工作区仓库。下面用 `~/Developer/Tacito/app` 举例。已经克隆过就进入现有的 `app/`，不用再克隆。

```bash
mkdir -p ~/Developer/Tacito && cd ~/Developer/Tacito
git clone https://github.com/FY0627/Tacito-iOS.git app
cd app && git status   # 应该在 ios-swift 上
```

## 4. 跑 Mac 本机检查

在 `app/` 仓库根目录执行：

```bash
bash ios-swift/ci/source-checks.sh && swift test --package-path ios-swift/Packages/BKCore
```

第一步查依赖方向和「不联网」，通过才会跑第二步的 BKCore 测试。两步都成功才算通过。看测试汇总里的失败数和跳过数，跳过的项目要说明原因。日常开发和合并 PR 前都用这条命令，只改 Markdown 时可以跳过。

这两步不编译 App 和扩展，也不检查界面。用户叫在手机上测时，先推送分支，再回 Windows 按[真机测试指南](ios-swift-device-tests.md)测这个分支。

在 Mac 上看界面时，同一时间只开一台 iPhone 16 Pro 模拟器。已经开着就直接用这一台测试，即使用户也在操作，不用等用户停下或另开一台（用户 12-21 定）。

## 5. 真实样本（要用再拷）

用隔空投送或 U 盘把 Windows 上的 `screenshot-samples/`、`import-samples/` 拷到仓库外。不要经过网盘、聊天软件。下面假设样本放在 `~/Developer/Tacito/`，这个目录本身不能是 Git 仓库。

Mac 的 `swift test` 不会自动查找这两个目录。有样本时，在 `app/` 根目录用下面的命令代替第 4 步。样本放在别处就改 `samples` 的路径。

```bash
(
  samples="$HOME/Developer/Tacito"
  if [ -f "$samples/screenshot-samples/samples.json" ]; then
    export SCREENSHOT_SAMPLES_DIR="$samples/screenshot-samples"
  fi
  if [ -d "$samples/import-samples" ]; then
    export OTHER_APP_SAMPLES_DIR="$samples/import-samples"
  fi
  bash ios-swift/ci/source-checks.sh && swift test --package-path ios-swift/Packages/BKCore
)
```

没带样本时对应测试会跳过。带了截图样本时，测试在样本目录写 `report.txt`，只有 Windows 的 `check-local.sh` 会另外汇总到 `last-run.txt`。

## 6. 开对话

Claude App 用同一个账号登录，在实际克隆的 `app/` 目录里开对话；别的 AI 工具也在这个文件夹里开，它们都读 `AGENTS.md`。每次开工前先 `git fetch origin`，在主文件夹里再 `git pull --ff-only`。

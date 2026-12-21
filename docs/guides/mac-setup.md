# 在 Mac 上开发 app：第一次怎么装

主力是 Windows，Mac 只做 app（规矩见 [AGENTS.md](../../AGENTS.md)「两台电脑」，用户 2026-12-21 定）。下面在 Mac 的「终端」里照顺序做一次。

## 1. 装工具

- Xcode 26 或更新：App Store 里装，装完打开一次，同意许可。
- Homebrew（没有的话照 brew.sh 首页装），再装 GitHub 命令行：

  ```bash
  brew install gh
  gh auth login
  ```

- Docker Desktop：官网下载 Mac 版（看清是 Apple 芯片还是 Intel），装完打开。

## 2. git 的名字和邮箱

跟 Windows 上一样，提交记录才算同一个人。先在 Windows 上看：`git config --global user.name`、`git config --global user.email`，再在 Mac 上设成一样的：

```bash
git config --global user.name "<Windows 上的名字>"
git config --global user.email "<Windows 上的邮箱>"
```

## 3. 克隆仓库

只克隆 app 仓库，不克隆工作区仓库。外面套一层 `Tacito/`，真实样本放在它下面、跟 `app/` 并排：

```bash
mkdir -p ~/Developer/Tacito && cd ~/Developer/Tacito
git clone https://github.com/FY0627/Tacito-iOS.git app
cd app && git status   # 应该在 ios-swift 上
```

## 4. 建测试镜像

`check-local.sh` 在 Docker 里跑 BKCore 测试，要先建一次镜像（跟 [ios-swift/README.md](../../ios-swift/README.md) 里的一样）：

```bash
printf 'FROM swift:latest\nRUN apt-get update && apt-get install -y libsqlite3-dev\n' | docker build -t bk-swift -
cd ~/Developer/Tacito/app && bash ios-swift/ci/check-local.sh
```

## 5. 真实样本（要用再拷）

Windows 上工作区根目录的 `screenshot-samples/`、`import-samples/`，用隔空投送或 U 盘拷到 `~/Developer/Tacito/` 下面。里面是真账：不经过网盘、聊天软件，不放进任何仓库。

## 6. 开对话

Claude App 用同一个账号登录，在 `~/Developer/Tacito/app` 里开对话；别的 AI 工具也在这个文件夹里开，它们都读 `AGENTS.md`。每次开工前先 `git pull --ff-only`。

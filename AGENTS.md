# AGENTS.md

AI 编程助手的入口文件。Claude Code 通过 `CLAUDE.md` 引用本文件，其他工具直接读取本文件。

这里只写规矩。项目是什么、目录、命令、文档放哪，见[项目画像](docs/agents/project-profile.md)。规矩和用户的偏好都写在这里或 `docs/` 里，不只记在 AI 工具自己的记忆里。

## 先读哪里

- 现在做到哪、下一步：[docs/progress/STATUS.md](docs/progress/STATUS.md)。
- 在几个做法里挑一个、或者定要不要做一个功能之前，读 [docs/product/choosing.md](docs/product/choosing.md)：先过硬门，再打分。
- 写理解文档、ADR、探针之前，读对应文件夹的 README（[intent](docs/intent/README.md)、[decisions](docs/decisions/README.md)、[evidence](docs/evidence/README.md)），照里面的节写。
- 定位问题前先在 [docs/INDEX.md](docs/INDEX.md) 里搜关键词，只打开匹配行指向的文档和目录，不要通读整个仓库。超过 300 行的文件先搜标题或关键词，只读需要的那一段。

## 先问的事

不用问，直接做：

- 只改了文档：提交并推到 `ios-swift`（见「提交和推送」）；
- 改了代码、测试、CI 或工程文件：提交并推到自己的 `plan/` 或 `fix/` 分支，开 PR。

先问用户，用户同意了再做：

- 运行 TestFlight 工作流，或者在 App Store Connect 里改东西（发完以后要做的事见「文档和进度」）；
- 把 PR（`plan/`、`fix/` 分支）合并进 `ios-swift`；
- 强制推送、删远端分支、改写已经推上去的历史（真机测试脚本删它自己推的 `devtest/` 临时分支不用问，用户 12-16 同意）；
- 改 CI 工作流什么时候触发；
- 改卡包的开合转场，或者分类详情（大类 → 小类）的流程；
- 动手做新功能或大改动（先写理解文档，见「文档和进度」）；
- 做 [docs/plans/](docs/plans/) 里还没确认的事（见「文档和进度」）。

## 产品规矩

- **没有服务器，不联网**：数据只存在手机本地的 SQLite 里，源码里不能有网络请求（CI 检查）。在 Safari 里打开链接不算联网。
- **机型**：只支持能装 iOS 27 的 iPhone（iPhone 11、SE 第二代起），部署目标 iOS 26.0。只在 iPhone 16 Pro 上看，性能不专门测，也不承诺旧机型流畅（[ADR 0030](docs/decisions/0030-ios-swift-supported-iphones.md)）。
- **质量标准**：App 承诺用户的四件事（数据不丢、金额算对、不联网、字不被切掉；Q4 旧手机流畅 2026-12-15 删了），每件怎么查，见 [docs/quality/standard.md](docs/quality/standard.md)。改动碰到哪件，就带上守住它的检查。
- **界面不放长的说明小字**：菜单、确认框、左滑按钮、弹窗里不写解释后果的句子。删除确认最多一行「删除后不能恢复」，加上红色的操作按钮（比如「删除这个账户」）。真要多写，先问用户。
- **首页、统计、卡包**照 [docs/product/home-and-wallet.md](docs/product/home-and-wallet.md) 里用户定的规则做。
- **这是公开仓库**：代码、文档、测试数据里不能有用户的真实数据（卡号、余额、人名、地址、在哪家银行开的卡），也不能放真实截图，例子都用编的。

## 代码边界

- **依赖方向是单向的**：`App → BKBackend → BKDatabase → BKModel`。App 和扩展不能直接 import `BKDatabase`（CI 检查）；`BKCore` 不能依赖 SwiftUI / UIKit。
- **主线程不做重活**：数据库访问和解析在专用串行队列上执行，不要假设 `async` 会自动离开 MainActor。
- **性能改动**在真机上测量，一次只改一个变量，改动前后各录屏对照，方法见 [docs/guides/ios-swift-device-checklist.md](docs/guides/ios-swift-device-checklist.md)。量了就照 [evidence 的「性能记录」](docs/evidence/README.md)写一份，提交正文写「改前 → 改后（变化 %），测法见 evidence/…」；没量就不写数字，也不写「更快」「更流畅」。
- **引入新的第三方依赖、改变架构或技术选型**时，在 `docs/decisions/` 新增一份 ADR。
- **App 层出了逻辑 bug**，能挪进 BKBackend 的就挪进去，先写一个会失败的测试，再修。
- **模块名 `BK*` 是临时的**，会在项目改名时统一替换，不要再引入新的命名前缀。Bundle ID `com.fy0627.rec` 已经注册，不能改（[ADR 0023](docs/decisions/0023-ios-swift-testflight.md)）。
- **App 叫 Tacito**（2026-11-19 改名）：界面文字、文档、新文件里不要再新加 REC 字样；Bundle ID 里的 `rec` 是例外。
- **新建的文件夹用英文名**：Docker、OpenCV、FFmpeg 碰到中文路径容易出错。

（上面两条是工作区根目录 AGENTS.md「几个文件夹共用的规则」里的，在这里开的对话读不到那份，所以抄了一份；改的时候两边一起改。）

## 文档和进度

- 新文档放哪，见项目画像的「文件放哪」：理解文档放 `docs/intent/`，计划放 `docs/plans/`，验证记录放 `docs/evidence/`，产品和设计规则放 `docs/product/`。
- **新功能或大改动**（加新功能或新界面、改数据库结构、一次改好几个界面）：先在 `docs/intent/` 写理解文档，写清想要什么、为什么、查到的事实、要用户回答的问题，在对话里把问题问出来，停下来等用户回答。用户认可以后再在 `docs/plans/` 写计划（提议中），确认以后才改代码。改文字、修 bug、调一个界面细节这类小改动不用写，直接做。
- **发完 TestFlight**（工作流跑成功以后）：
  1. 在 [CHANGELOG.md](CHANGELOG.md) 顶上加一节，照它开头的「怎么写」；没量的数字写「没量」，不要估；
  2. 看工作流有没有打上 `testflight/<构建号>` 这个 tag（`git fetch --tags`），没打上就在那个提交上补打、推上去；
  3. 提醒用户更新官网的更新日志（工作区根目录的 `website/assets/changelog.js`，不在这个仓库），用户说了再改；
  4. 真机清单里为这一版新加的行，标上构建号。

  CHANGELOG 和 STATUS 放在同一个提交里推。
- **新增、移动或删除模块 / 文档 / 决策后**，同步更新 [docs/INDEX.md](docs/INDEX.md)。
- **每次推到 `ios-swift`**，都在 [docs/progress/STATUS.md](docs/progress/STATUS.md) 顶上加一条，跟改动放在同一个提交里：做了什么、哪几个提交、没验证什么、下一步。改文字、修一个小 bug 这类小改动，写一行做了什么就够。
- **`plan/`、`fix/` 分支上不改 `STATUS.md`、`TODO.md`**（用户 12-26 定）：这两份几个对话都在改，放在分支上，别的对话一推就冲突，又要重新打包（PR #16 那天连着冲突了几次）。分支上的进度写在 PR 正文里，合并以后再补到 `ios-swift`（见「提交和推送」的「收尾」）。
- **排先后**（课程第 7 课，用户 12-21 定）：没做的事的顺序写在 [docs/progress/TODO.md](docs/progress/TODO.md) 顶上的「先后顺序」，分「可以同时做」「要等别的做完」两张表，每件写优先级（P0 是做完能让别的事开工的）、主要改的文件、要等什么。改同一个文件的、都要用手机的，不能同时做。
  - 用户问还有什么没做、下一步做什么：先读这张表，照它回答，先说可以同时做的，再说要等谁做完的。表跟 STATUS、计划对不上（做完了、计划改了依赖），先说哪里对不上，改表、提交推送，再回答。
  - 用户一次说好几件事：先不动手，每件写出优先级、要等谁、改哪些文件、能不能同时做，在对话里列出来，问用户顺序对不对、先做哪件。用户认了再写进「先后顺序」。只说一件小事（改文字、修一个 bug）的照常直接做。
- **撞上旧决定先停**：要做的跟已确认的计划、ADR、[home-and-wallet.md](docs/product/home-and-wallet.md) 的 P 规则、质量标准冲突时，不自己挑一个，停下来把两条摊开问用户。用户改了主意，新文档写明推翻了哪一条、为什么，旧的标「被 xx 取代」，旧计划已做完的「已完成」不改（用户 12-19 定，工作区 W8）。
- **[docs/plans/](docs/plans/) 里的计划**：写之前先读 [docs/plans/README.md](docs/plans/README.md)（新计划文件名带日期、编号不改不重用、对外写「计划名 R0x」、每一步答七问）。顶上写状态：提议中 → 已确认 → 已完成。
  - 用户明确说「确认」并带上编号（比如「确认 R01–R03」）才算已确认；确认之前不改代码，确认后又有实质修改就退回提议中。
  - 用户直接叫你做计划里还没确认的事（比如「直接照推荐改」，或者直接叫你做其中一条），先指出是哪份计划的哪几条，问一句「这算确认 R0x 吗？」，用户回复「确认」以后再动手。
  - 一件事一份计划，R 编号是这件事里的小步；几件互不相干的事不合进一份计划，各写一份。确认以后、动手之前，一份计划写一份实施文档，放在 [docs/plans/tasks/](docs/plans/tasks/)，照那里 README 的六节写。（用户 12-18 定）
  - 理解文档和计划里的规则写到不用猜：写了「可靠」「核不准」「合适」「必要时」「拿不准」这类词，后面就写清怎么判断，哪些情况算、哪些不算，用到哪个字段或现有函数。自己判断不了的，列成要用户回答的问题或要做的探针，不留给写代码的对话自己定。拿给用户确认之前先自己查一遍。（用户 12-19 定）

## 提交和推送

- **提交都带前缀**：`feat`、`fix`、`docs`、`refactor`、`test`、`ci`、`chore`，照现在的写法，比如 `feat(ios-swift): …`，说明用中文。`fix` 只用在「原来能用，现在坏了」；界面调整、换个做法都用 `feat`。
- **「[真机测过]」**：用户叫你在手机上测、这次的改动用 `device-test.ps1 -Push` 跑过、过了，才在最后一个提交的说明末尾加「[真机测过]」（见「验证」），记下这个提交在手机上测过。用户没叫、手机没连、没过，都不加；没测过的提交说明里别处也别写它。
- **只 add 自己改的文件**：提交前看一眼 `git status`，用 `git add <文件>` 一个一个加上这次自己改的文件，不用 `git add -A`、`git add .`、`git commit -a`。主文件夹里常有别的对话还没提交的改动，不是自己改的不加、不还原（2026-12-15 出过一次：别的对话的提交把这边还没提交的文档一起带走了）。
- **`ios-swift` 只放检查过的东西**（课程第七课；用户 12-19 定，工作区 W8）。只改了文档（`.md`、`docs/` 下的文件）的，直接提交到 `ios-swift`、推上去，不问。改了代码、测试、CI、工程文件的，在自己的分支上做：
  - **分支**：确认过的计划用 `plan/<计划文件名去掉 .md>`（比如新计划 `2026-12-20-daily-reminder.md` 用 `plan/2026-12-20-daily-reminder`，12-19 以前的旧计划 `import-balance.md` 用 `plan/import-balance`），一份计划的几条 R 在同一条分支上按顺序做，做完一条检查一条、提交一次。不用写计划的小改动（改文字、修一个 bug、调一个界面细节）用 `fix/YYYY-MM-DD-<英文短名>`。都从 `origin/ios-swift` 拉。
  - **在 worktree 里做**：Claude App 在 `app/` 里开对话、选 worktree，再把它的分支改成上面的名字（`git branch -m`）；在主文件夹里开的对话，用 `git worktree add .claude/worktrees/<短名> -b <分支> origin/ios-swift` 建一个，在里面做。主文件夹留在 `ios-swift` 上，只看资料、改文档。
  - **只做这一件**：只动这件事要改的文件；顺手发现的问题先写进 PR 正文，合并以后补进 [docs/progress/TODO.md](docs/progress/TODO.md)，另开一件，不在这条分支上改。讲这次改动的文档（功能说明、真机清单、ADR、计划）提交在这条分支上，`STATUS.md`、`TODO.md` 不动（见「文档和进度」）。
  - **推**：`git push -u origin <分支>`，不问。第一次推上去就开 PR：`gh pr create --base ios-swift`，标题带「计划名 R0x」（fix 写做了什么），正文写做了哪几条、检查了什么、没验证什么、顺手发现的问题，后面推的跟着更新正文。开 PR 会触发「iOS Swift Build」打包。
  - **检查都过了才合**（用户 12-20 定；那天 PR #3 合并时打包还没跑完，没等）：几条 R 都做完、当前电脑的本机检查过了（见「验证」），再跑一次 `gh pr checks <号>`（只看一次，不轮询）。
    - 全是 pass：问用户合不合（见下一条）。
    - 还有 pending：跟用户说「PR #xx 的打包还在跑（大约 6 分钟），跑完才能合」，然后停。用户之后说合并，先再看一次。
    - 有 fail：不问合并，去看失败的日志，在这条分支上修好、推上去，等新的检查。
    - 用户说「合并」时，动手前也再跑一次 `gh pr checks <号>`。这时不是全 pass 就不合，跟用户说是哪一项、什么状态。
  - **合并**：问用户「合并 PR #xx（计划名）进 ios-swift、合完删掉这条分支吗？」，用户说了再 `gh pr merge <号> --merge --delete-branch`（保留每次提交，STATUS 里记的提交号还能找到）。推上去的分支不 rebase，免得要强推。
  - **合并前 `origin/ios-swift` 往前走了**（用户 12-26 定；PR #16 那天别的对话只推文档，PR 也跟着反复重新打包）：先 `git fetch origin`，在分支上看两样：`git diff --name-only HEAD...origin/ios-swift` 列出它多改了哪些文件，`gh pr view <号> --json mergeable` 看有没有冲突（`UNKNOWN` 是 GitHub 还没算完，过几秒再看一次）。
    - 多改的全是文档（`.md`、`docs/` 下的文件），又是 `MERGEABLE`：不用 merge 进分支，原来的检查结果算数，直接合。
    - 有冲突（`CONFLICTING`），或者多改的里有代码、测试、CI、工程文件：把它 merge 进分支，有冲突解决，重跑本机检查，推上去等新的打包过了再合。
  - **收尾**：合并以后回到主文件夹 `git pull --ff-only`，删掉这条分支的 worktree 和本地分支（见「worktree 用完怎么删」）。再把进度补上，不问：`STATUS.md` 顶上加一条（照 PR 正文写，带上 PR 号），`TODO.md` 里这件事划掉、等它的事改成能开工、PR 正文里顺手发现的问题记进去，放在一个 `docs` 提交里推到 `ios-swift`。
- **几个对话同时往 `ios-swift` 推文档**：以 GitHub 上的 `ios-swift` 为准。
  - 推之前先 `git fetch origin`，把自己的提交 rebase 到 `origin/ios-swift` 上。有冲突就解决：`STATUS.md` 两边的条目都留下，新的在上。推不上去，就再 fetch、rebase 一次，不要强推。
  - 别的对话没提交的改动挡住 rebase（`cannot rebase: You have unstaged changes`）时：不 stash（`--autostash` 也不用），不还原，也不改用 merge 绕过去。停下来告诉用户是哪几个文件，自己的提交先留在本地，等那个对话先提交，再 fetch、rebase、推。
  - 在主文件夹里（当前分支是 `ios-swift`）：动手前先 `git pull --ff-only`，拿到别的对话推上去的提交。
  - 只改文档、却开在 worktree 里的（当前分支不是 `ios-swift`）：用 `git push origin HEAD:ios-swift` 推。被权限拦下就停，告诉用户提交在哪个分支，请用户说一声「推」再推，不要换别的办法绕过去。
- **worktree 用完怎么删**：用 git 删，不在文件管理器里删。先看 `ios-swift\Packages\BKCore\.build` 里有没有 `debug`、`release`（在 Docker 里跑过测试就有，是指向 Linux 路径的链接），有就用 `cmd /c rmdir` 删掉（只删链接，不删它指的目录）；再 `git worktree remove <路径>`、`git branch -d <分支>`。不先删链接，`git worktree remove` 会报 `Function not implemented`，删了一半，这个 worktree 也不在 `git worktree list` 里了，剩下的文件夹用 Git Bash 的 `rm -rf` 删（PowerShell 的 `Remove-Item` 删不掉长路径），再 `git worktree prune`（12-21 试过；这个仓库已设 `core.longpaths=true`）。放了一周以上的分支，删之前先查有没有 `origin/ios-swift` 里没有的提交，有就报给用户，用户定。
- **推完就停**：不盯 CI，不轮询、不汇报 CI 进度，有问题用户会说。只有合并 PR 之前要看一次检查结果（见上面「检查都过了才合」）。改了界面也一样，截图检查推送不跑，等用户说「检查」（见「验证」）；只有用户叫你在手机上测的，推之前先在手机上测过（见「验证」），推完照样停。
- **`review/` 分支不再用**：改代码的分支都要用户同意才合进 `ios-swift`，不另开 `review/`（12-19 起）。

## 两台电脑（用户 12-21 定）

主力是 Windows，另有一台 Mac。在 Mac 上开的对话（系统是 macOS）照这几条做：

- **只做 app**：Mac 上只克隆这个仓库，默认放在 `~/Developer/Tacito/app`，已有副本用实际的 `app/` 目录，不克隆工作区仓库。官网、宣传片、工作区根目录的文档只在 Windows 上改，发完 TestFlight 要改的官网更新日志也算。用户在 Mac 上叫你做这些，告诉用户回 Windows 做，不在 Mac 上克隆或新建。
- **以 GitHub 为准**：另一台电脑上没推的改动，这边看不到。动手前先 `git fetch origin`，在主文件夹里再 `git pull --ff-only`；做完马上推。推不上去就告诉用户，另一台电脑先别动这几个文件。
- **开工前看有没有人在做**：建 `plan/`、`fix/` 分支之前，先看 `git branch -r` 里有没有同一件事的分支（同一份计划、同一个 bug）。有就停下来问用户，可能是另一台电脑在做。
- **分工照「先后顺序」**：两台电脑各从 [TODO](docs/progress/TODO.md)「可以同时做」里领一件。改同一个文件的事，两台不同时做。
- **本机检查分工**（用户 12-21 定）：Mac 用原生 Swift 跑 BKCore，Windows 用 Docker 跑。两台都查依赖方向和「不联网」，命令见「验证」。这台 Mac 不支持 Docker Desktop 所需的虚拟化，原来要求 Mac 也装 Docker、跑 `check-local.sh` 的规定由这条取代。
- **Mac 不碰手机**：手机插在 Windows 上，真机测试（`device-test.ps1`）只在 Windows 上跑。在 Mac 上被叫「在手机上测」，先把分支推上去，告诉用户回 Windows 跑 `device-test.ps1 -Ref <分支>`，不加「[真机测过]」。Mac 上可以用 Xcode 模拟器看界面。
- **只适合 Windows 的步骤，Mac 上这样做**：PowerShell 脚本不跑。删 worktree 直接 `git worktree remove`、`git branch -d`，`cmd /c rmdir` 和 Git Bash 那几步只有 Windows 要。
- **真实样本可以拷到 Mac**（用户 12-21 同意）：`screenshot-samples/`、`import-samples/` 用隔空投送或 U 盘拷到仓库外，不经过网盘、聊天软件。Mac 上按[安装指南第 5 步](docs/guides/mac-setup.md)给 `swift test` 指定已有的样本目录。没带真样本时说一声。
- Mac 第一次怎么装，见 [docs/guides/mac-setup.md](docs/guides/mac-setup.md)。

工作区根目录的 AGENTS.md 有一条「另一台 Mac 只做 app」指到这里；改的时候两边一起看。

## 验证

- 说完成之前，在仓库根目录按当前电脑跑本机检查。只改了 `.md` 文件就不用跑，说完成时说一句没跑。
  - **Mac**：`bash ios-swift/ci/source-checks.sh && swift test --package-path ios-swift/Packages/BKCore`。两步都通过才算过，不用启动模拟器。
  - **Windows**：`bash ios-swift/ci/check-local.sh`。它先跑同一份源码检查，再用 Docker 的 `bk-swift` 镜像跑 BKCore 测试。
- 两台电脑的本机检查都不覆盖：App 和扩展的编译、打包（推送后 CI 才跑），界面和性能（要在真机上看）。说完成时，说出这次没查的，包括[质量标准](docs/quality/standard.md)里没查的那几件。
- **用户叫了才在手机上跑**（真机测试，[指南](docs/guides/ios-swift-device-tests.md)；用户 12-16 晚上定）。平时改了界面也不跑：照常推完就停，不加「[真机测过]」。用户叫你在手机上跑、测、看（比如「在我手机上跑一下 UI 测试」「改完在手机上测一下」），Mac 按「两台电脑」交给 Windows 测。在 Windows 上先在仓库根目录用 PowerShell 跑 `.\ios-swift\ci\device-test.ps1 -Check`：
  - 连着：直接用，不再问用户，也不让用户选（插着的时候用户不用它）。在后台运行，要看哪页就加 `-Pages`，先写标签再写要点的名字（比如 `-Pages '我的>分类'`；左滑、长按出来的写 `'资产>管理账户>左滑:现金>删除'`）。没改东西：`.\ios-swift\ci\device-test.ps1`，测 GitHub 上的 `ios-swift`（`plan/`、`fix/` 分支加 `-Ref <分支>`），跑完说出报告的结论和截图文件夹。编过约 3 分钟，要编约 10 分钟。
  - 手机只有一台，同一时间只给一个对话用：脚本自己占锁，另一个对话在用时不跑、不排队，打出「另一个对话在用手机（PowerShell 进程 …）…这次没跑」就退出（`-Check` 也会说）。看到这句就停下来告诉用户手机被占着、什么时候开始跑的，等用户说再跑；不要停掉别的对话的脚本，也不自己隔一会儿重试（用户 12-20 定）。
  - 叫你改界面、再在手机上测的，照这五步走：
    1. 提交（说明先不加标记）；
    2. 后台跑 `.\ios-swift\ci\device-test.ps1 -Push -Pages …`：它把这个提交推到临时分支 `devtest/<提交号>` 编、在手机上测，跑完自己删掉这个分支；
    3. 打开 `report.md` 和截图看；没过或者截图不对，改了回到第 1 步；
    4. 过了：最后一个提交的说明末尾加「[真机测过]」（`git commit --amend`，只改还没推上去的提交），照常推到自己的 `plan/` 或 `fix/` 分支；
    5. **跟用户说做完，说出报告的结论（几步过了）和截图文件夹**（脚本最后一行「截图：…」）。手机上没过就不说做完。
  - 手机锁着跑不了测试（`-Check` 会说「锁着」）：脚本打出「请解锁手机」后会等着（后台跑时要留意它的输出），这时提醒用户解锁，解了它自己接着跑。
  - 没连（用户在外面）：告诉用户手机没连。改了的照常推完就停，不加「[真机测过]」。
  - 只用这个脚本碰手机：它只装、卸测试版和 runner，自己不对手机跑别的命令。

- **截图检查用户说「检查」才跑**（模拟器上截首页、统计 24 张图查字被切掉，[CI 测了什么](docs/quality/ci.md)；用户 12-18 定）：推送不触发，改了界面也不跑。用户说「检查」（一般是一天开发完），在仓库根目录跑 `gh workflow run ios-swift-ui-snapshots.yml --ref ios-swift`（查 `review/` 分支就换 `--ref`），再在后台 `gh run watch <运行编号> --exit-status` 等它跑完（15–24 分钟）。这是「推完就停」的例外：跑完说出结论；标红了，下载截图看是真问题还是误报，跟用户说清楚，用户说修再修。

## 对话标题

在 Claude App 里开的对话，自己用改标题的工具（`set_session_title`，`session_id` 写 `self`；没加载就先用 ToolSearch 加载）把标题写成「状态 | 编号 名字 | 进展」，例如 `II | screenshot-recognition R06 | 跑样本`、`✓ | 改首页文字 | 已推送`（用户 12-20 定）。工作区根目录的 AGENTS.md 有同一条，在这里开的对话读不到那份，所以这里也写一份；改的时候两边一起改。

- 状态只用这七个符号：

  | 符号 | 状态 | 什么时候改成它 |
  |---|---|---|
  | `○` | 待执行 | 用开新对话的工具开出来、还没开始做的（开它的对话写） |
  | `II` | 进行中 | 开始动手：**每一轮**读完用户的话、做第一件事之前。标题已经是 `✓`、`?`、`▶`、`!` 的对话接到新的活，也先改回 `II`（名字和编号换成这次的事）；只是回一句「先放着」「不做了」的，直接改成 `▶`、`×` |
  | `?` | 待确认 | 停下来等用户回答或决定：问问题、等「确认 R0x」、问合不合并 |
  | `!` | 阻塞 | 卡在技术问题或外面的东西上、自己解决不了：推不上 GitHub、手机被别的对话占着、检查失败修不好 |
  | `▶` | 暂停 | 用户说先放着、改天再做 |
  | `✓` | 已完成 | 用户要的做完了：该提交的提交了、该推的推了（推不上去算 `!`） |
  | `×` | 已取消 | 用户说不做了 |

- 编号：做计划里的一条写「计划名 R0x」（`screenshot-recognition R06`）；一个对话做一整份计划只写计划名，进展写几条做完了（`screenshot-recognition | 2/7 跑样本`）；不在计划里的事不写编号，只写名字。不用 `T-` 开头，试题已经是 T1、T2……。
- 名字 10 个字以内，说这个对话做的事；进展 12 个字以内，说现在到哪、等什么。
- 状态变了就马上改，每轮回答结束前看一眼标题跟现在的状态对不对得上。只改自己这个对话和自己开出来的对话的标题，别的对话的不改，用户叫了才改。

## 维护

- 同一类问题出了第二次，就在这里加一条最小的规则；如果碰到质量标准里的承诺，就给那一条补上检查。
- 改了这份文件，只跑 app 的试题 T1–T4、T7–T10、T12–T24、T27–T29；只改了一条规则，就只跑考这条规则的题。题目和及格标准在工作区根目录的 `docs/evidence/agents-trial-questions.md`（不在这个仓库里）。
- 项目画像跟代码对不上时，改画像，并更新它的核对日期。

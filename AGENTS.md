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

- 做完一件事，提交并推到 `ios-swift`（见「提交和推送」）；
- 用户说先别进主分支时，推到 `review/<名字>` 分支。

先问用户，用户同意了再做：

- 运行 TestFlight 工作流，或者在 App Store Connect 里改东西（发完以后要做的事见「文档和进度」）；
- 把 `review/` 分支合并进 `ios-swift`；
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
- **每次推到 `ios-swift` 或 `review/` 分支**，都在 [docs/progress/STATUS.md](docs/progress/STATUS.md) 顶上加一条，跟改动放在同一个提交里：做了什么、哪几个提交、没验证什么、下一步。改文字、修一个小 bug 这类小改动，写一行做了什么就够。
- **[docs/plans/](docs/plans/) 里的计划**顶上写状态：提议中 → 已确认 → 已完成。
  - 用户明确说「确认」并带上编号（比如「确认 R01–R03」）才算已确认；确认之前不改代码，确认后又有实质修改就退回提议中。
  - 用户直接叫你做计划里还没确认的事（比如「直接照推荐改」，或者直接叫你做其中一条），先指出是哪份计划的哪几条，问一句「这算确认 R0x 吗？」，用户回复「确认」以后再动手。
  - 一件事一份计划，R 编号是这件事里的小步；几件互不相干的事不合进一份计划，各写一份。确认以后、动手之前，一份计划写一份实施文档，放在 [docs/plans/tasks/](docs/plans/tasks/)，照那里 README 的六节写。（用户 12-18 定）
  - 理解文档和计划里的规则写到不用猜：写了「可靠」「核不准」「合适」「必要时」「拿不准」这类词，后面就写清怎么判断，哪些情况算、哪些不算，用到哪个字段或现有函数。自己判断不了的，列成要用户回答的问题或要做的探针，不留给写代码的对话自己定。拿给用户确认之前先自己查一遍。（用户 12-19 定）

## 提交和推送

- **提交都带前缀**：`feat`、`fix`、`docs`、`refactor`、`test`、`ci`、`chore`，照现在的写法，比如 `feat(ios-swift): …`，说明用中文。`fix` 只用在「原来能用，现在坏了」；界面调整、换个做法都用 `feat`。
- **「[真机测过]」**：用户叫你在手机上测、这次的改动用 `device-test.ps1 -Push` 跑过、过了，才在最后一个提交的说明末尾加「[真机测过]」（见「验证」），记下这个提交在手机上测过。用户没叫、手机没连、没过，都不加；没测过的提交说明里别处也别写它。
- **只 add 自己改的文件**：提交前看一眼 `git status`，用 `git add <文件>` 一个一个加上这次自己改的文件，不用 `git add -A`、`git add .`、`git commit -a`。主文件夹里常有别的对话还没提交的改动，不是自己改的不加、不还原（2026-12-15 出过一次：别的对话的提交把这边还没提交的文档一起带走了）。
- **做完直接推**：改完、验证完，提交并推到 `ios-swift`，不用问「要不要推送」。推送会触发「iOS Swift Build」工作流打出 IPA。
- **几个对话同时改**：以 GitHub 上的 `ios-swift` 为准。
  - 推之前先 `git fetch origin`，把自己的提交 rebase 到 `origin/ios-swift` 上。有冲突就解决：`STATUS.md` 两边的条目都留下，新的在上；代码有变就重跑 `check-local.sh`。推不上去，就再 fetch、rebase 一次，不要强推。
  - 别的对话没提交的改动挡住 rebase（`cannot rebase: You have unstaged changes`）时：不 stash（`--autostash` 也不用），不还原，也不改用 merge 绕过去。停下来告诉用户是哪几个文件，自己的提交先留在本地，等那个对话先提交，再 fetch、rebase、推。
  - 在 worktree 里（当前分支不是 `ios-swift`，比如 `claude/…`）：用 `git push origin HEAD:ios-swift` 推。被权限拦下就停，告诉用户提交在哪个分支，请用户说一声「推」再推，不要换别的办法绕过去。
  - 在主文件夹里（当前分支是 `ios-swift`）：动手前先 `git pull --ff-only`，拿到别的对话推上去的提交。
- **推完就停**：不盯 CI，不轮询、不汇报 CI 进度，有问题用户会说。改了界面也一样，截图检查推送不跑，等用户说「检查」（见「验证」）；只有用户叫你在手机上测的，推到 `ios-swift` 之前先在手机上测过（见「验证」），推完照样停。
- **要审核的改动**：用户说「先别进主分支，等我审核」时，从 `ios-swift` 拉一个 `review/<名字>` 分支推上去，工作流也会给它打包。用户同意后再合并进 `ios-swift`。
- 模拟器测试不用开，macOS 上的 `swift test` 就够了。

## 验证

- 说完成之前，在仓库根目录跑 `bash ios-swift/ci/check-local.sh`。它跑依赖方向和「不联网」两项检查（跟 CI 同一段脚本），再在 Docker 里跑 BKCore 测试。只改了 `.md` 文件就不用跑，说完成时说一句没跑。
- 它不覆盖：App 和扩展的编译、打包（推送后 CI 才跑），界面和性能（要在真机上看）。说完成时，说出这次没查的，包括[质量标准](docs/quality/standard.md)里没查的那几件。
- **用户叫了才在手机上跑**（真机测试，[指南](docs/guides/ios-swift-device-tests.md)；用户 12-16 晚上定）。平时改了界面也不跑：照常推完就停，不加「[真机测过]」。用户叫你在手机上跑、测、看（比如「在我手机上跑一下 UI 测试」「改完在手机上测一下」），先在仓库根目录用 PowerShell 跑 `.\ios-swift\ci\device-test.ps1 -Check`：
  - 连着：直接用，不再问用户，也不让用户选（插着的时候用户不用它）。在后台运行，要看哪页就加 `-Pages`，先写标签再写要点的名字（比如 `-Pages '我的>分类'`；左滑、长按出来的写 `'资产>管理账户>左滑:现金>删除'`）。没改东西：`.\ios-swift\ci\device-test.ps1`，测 GitHub 上的 `ios-swift`（`review/` 分支加 `-Ref`），跑完说出报告的结论和截图文件夹。编过约 3 分钟，要编约 10 分钟。
  - 叫你改界面、再在手机上测的，照这五步走：
    1. 提交（说明先不加标记）；
    2. 后台跑 `.\ios-swift\ci\device-test.ps1 -Push -Pages …`：它把这个提交推到临时分支 `devtest/<提交号>` 编、在手机上测，跑完自己删掉这个分支；
    3. 打开 `report.md` 和截图看；没过或者截图不对，改了回到第 1 步；
    4. 过了：最后一个提交的说明末尾加「[真机测过]」（`git commit --amend`），照常推到 `ios-swift`；
    5. **跟用户说做完，说出报告的结论（几步过了）和截图文件夹**（脚本最后一行「截图：…」）。手机上没过就不说做完。
  - 手机锁着跑不了测试（`-Check` 会说「锁着」）：脚本打出「请解锁手机」后会等着（后台跑时要留意它的输出），这时提醒用户解锁，解了它自己接着跑。
  - 没连（用户在外面）：告诉用户手机没连。改了的照常推完就停，不加「[真机测过]」。
  - 只用这个脚本碰手机：它只装、卸测试版和 runner，自己不对手机跑别的命令。

- **截图检查用户说「检查」才跑**（模拟器上截首页、统计 24 张图查字被切掉，[CI 测了什么](docs/quality/ci.md)；用户 12-18 定）：推送不触发，改了界面也不跑。用户说「检查」（一般是一天开发完），在仓库根目录跑 `gh workflow run ios-swift-ui-snapshots.yml --ref ios-swift`（查 `review/` 分支就换 `--ref`），再在后台 `gh run watch <运行编号> --exit-status` 等它跑完（15–24 分钟）。这是「推完就停」的例外：跑完说出结论；标红了，下载截图看是真问题还是误报，跟用户说清楚，用户说修再修。

## 维护

- 同一类问题出了第二次，就在这里加一条最小的规则；如果碰到质量标准里的承诺，就给那一条补上检查。
- 改了这份文件，只跑 app 的试题 T1–T4、T7–T10、T12–T20；只改了一条规则，就只跑考这条规则的题。题目和及格标准在工作区根目录的 `docs/evidence/agents-trial-questions.md`（不在这个仓库里）。
- 项目画像跟代码对不上时，改画像，并更新它的核对日期。

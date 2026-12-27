<#
在用户自己的 iPhone 上跑 UI 测试（docs/plans/device-tests.md R04，ADR 0031，指南 docs/guides/ios-swift-device-tests.md）。

在仓库根目录用 PowerShell 运行（手机插着电脑；用户 12-16 定：插着的时候用户不用它，对话查到连着就直接用）：
  .\ios-swift\ci\device-test.ps1 -Check        只看手机连没连（几秒）：连着退出码 0，没连 1
  .\ios-swift\ci\device-test.ps1               测 GitHub 上最新的 ios-swift：3 天内编过、之后 App 和测试都没改，就直接用编好的
                                               （大约 3 分钟）；否则让 CI 编（一共大约 10 分钟）。再下载、装到手机上跑
  .\ios-swift\ci\device-test.ps1 -Push         测这个文件夹现在的提交（还没推到 ios-swift 的）：推到临时分支 devtest/<提交号>，
                                               让 CI 编它、在手机上测，跑完删掉这个分支（用户 12-16 同意自动删）。推这种分支
                                               不触发打包，测试版不用排在它后面。过了再给提交说明加「[真机测过]」推到 ios-swift
  .\ios-swift\ci\device-test.ps1 -Rebuild      不管编没编过，都让 CI 重编
  .\ios-swift\ci\device-test.ps1 -SkipBuild    不编，用最近一次编好的，不管是哪个提交（CI 只留 3 天）
  .\ios-swift\ci\device-test.ps1 -Pages '我的>分类','首页>记一笔'
                                               固定的 8 步之外，另加改了的页：先写标签，再一个个写要点的名字；
                                               名字前加「左滑:」「右滑:」「长按:」换手势，比如 '资产>管理账户>左滑:现金>删除'；
                                               前面加「[英文 大号]」换语言、字号；中途截图、选文件这些写法见指南
  .\ios-swift\ci\device-test.ps1 -RemoveApp    只把手机上的「Tacito 测试」和 runner 卸掉（跑到一半被打断时用）
  -Ref <分支>   编哪个分支，默认 ios-swift；-NoOpen   跑完不打开文件夹

做的事：CI 编测试版（com.fy0627.rec.devtest，名字「Tacito 测试」）→ 下载、解密 → 查 Bundle ID → 开隧道、挂开发者镜像
→ 卸掉可能留着的测试版、装新的和 runner、删掉安装包 → 放演示账本 → 跑 DeviceTests（手机锁着就等解锁）→ 拷回截图和结果
→ 测试版和 runner 都卸掉 → 写中文报告。
结果在 C:\Users\<你>\TacitoDeviceTests\<日期-时间>\：report.md、screenshots\（没过的那次另留 logs\ 等）。跑完打开这个文件夹。
退出码：都过了是 0，没过或者没跑成是 1。两个对话同时跑时，后来的不跑、不等，打出「另一个对话在用手机…这次没跑」退出（码 1）。

守则：go-ios 只对测试版和它的 runner 跑命令；不用 `ios kill`（它按可执行文件名杀进程，测试版和 TestFlight 版同名，探针里误杀过）；
装之前查 Bundle ID；手机的 UDID 不打印、不写进日志；截图是真机截的，只留在这台电脑上，不进仓库。
第一次在这台电脑上用要先做的三样（go-ios、Apple Root CA、加密包的密码）见指南。
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [string[]]$Pages = @(),
    [switch]$SkipBuild,
    [switch]$Rebuild,
    [switch]$RemoveApp,
    [switch]$NoOpen,
    [switch]$Push,
    [string]$Ref = 'ios-swift'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$Repo = 'FY0627/Tacito-iOS'
$Workflow = 'ios-swift-device-test.yml'
$TestId = 'com.fy0627.rec.devtest'
$RunnerId = "$TestId.UITests.xctrunner"
$TestToRun = 'BookkeepingUITests.DeviceTests/testPages'
$LedgerDir = 'Library/Application Support/Ledger'

$GoIosDir = Join-Path $env:USERPROFILE 'tools\go-ios'
$Ios = Join-Path $GoIosDir 'ios.exe'
$Base = Join-Path $env:USERPROFILE 'TacitoDeviceTests'
$PasswordFile = Join-Path $Base 'zip-password.dpapi'
$Work = Join-Path $Base 'work'
$Helper = Join-Path $PSScriptRoot 'device-test.py'
$LockFile = Join-Path $Base 'device-test.lock'
$RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent

$script:Udid = $null
$script:TunnelProcess = $null
$script:Run = $null
$script:IosLog = $null
$script:GhLog = $null
$script:ToolLog = $null
$script:Gh = $null
$script:Git = $null
$script:TempBranch = $null
$script:PushClock = $null
$script:Python = $null
$script:Openssl = $null
$script:Tar = $null
$script:PhaseName = $null
$script:PhaseClock = $null
$script:Installed = $false
$script:HoldsLock = $false
$script:Total = [Diagnostics.Stopwatch]::StartNew()
$script:Timings = [ordered]@{ started = (Get-Date -Format 'yyyy-MM-dd HH:mm'); phases = [ordered]@{} }

# ---------- 小工具 ----------

function Say([string]$text) { Write-Host $text }

function Hide-Udid([string]$text) {
    if (-not $text) { return $text }
    if ($script:Udid) { $text = $text.Replace($script:Udid, '<UDID>') }
    return ($text -replace '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}', '<UDID>')
}

function Format-Arg([string]$a) {
    if ($a -match '\s') { return '"' + $a + '"' }
    return $a
}

# 跑一个外部程序，等它结束，拿回退出码和输出（stderr 单独收，PowerShell 5.1 不会把它当成错误）。输出里的 UDID 换掉再记日志
function Invoke-Tool {
    param([string]$Exe, [string[]]$Arguments, [string]$Log, [switch]$Unmasked)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ($Arguments | ForEach-Object { Format-Arg $_ }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    # 平时把输出里的 UDID 换掉；-Unmasked 只给读 UDID 本身的那一处（不记日志、不打印）
    if ($Unmasked) {
        $result = [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result }
    } else {
        $result = [pscustomobject]@{ Code = $p.ExitCode; Out = (Hide-Udid $outTask.Result); Err = (Hide-Udid $errTask.Result) }
    }
    if ($Log) {
        $line = "> {0} {1}  [exit {2}]`r`n{3}{4}`r`n" -f (Split-Path $Exe -Leaf), (Hide-Udid $psi.Arguments), $result.Code, $result.Out, $result.Err
        [IO.File]::AppendAllText($Log, $line, (New-Object Text.UTF8Encoding $false))
    }
    return $result
}

function Invoke-Ios([string[]]$Arguments) {
    return Invoke-Tool -Exe $Ios -Arguments $Arguments -Log $script:IosLog
}

# 这台电脑连 GitHub 偶尔断（EOF），重试几次
function Invoke-Gh([string[]]$Arguments) {
    $r = $null
    for ($i = 1; $i -le 5; $i++) {
        $r = Invoke-Tool -Exe $script:Gh -Arguments $Arguments -Log $script:GhLog
        if ($r.Code -eq 0) { return $r }
        Start-Sleep -Seconds 3
    }
    throw ("gh {0} 连试 5 次都失败：{1}" -f ($Arguments[0..1] -join ' '), $r.Err.Trim())
}

function Start-Phase([string]$name, [string]$text) {
    $script:PhaseName = $name
    $script:PhaseClock = [Diagnostics.Stopwatch]::StartNew()
    Say $text
}

function Stop-Phase {
    $seconds = [math]::Round($script:PhaseClock.Elapsed.TotalSeconds, 1)
    # 同一段跑两次（证书吊销了重编）就加起来
    $before = 0
    if ($script:Timings.phases.Contains($script:PhaseName)) { $before = $script:Timings.phases[$script:PhaseName] }
    $script:Timings.phases[$script:PhaseName] = $before + $seconds
    Say ("    {0} 秒" -f $seconds)
}

function Find-Openssl {
    foreach ($path in 'C:\Program Files\Git\usr\bin\openssl.exe', 'C:\Program Files\Git\mingw64\bin\openssl.exe') {
        if (Test-Path $path) { return $path }
    }
    $cmd = Get-Command openssl -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Write-Utf8([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))
}

# ---------- 每一段 ----------

function Test-Tools {
    $missing = @()
    if (-not (Test-Path $Ios)) { $missing += "go-ios（应该在 $Ios）" }
    $gh = Get-Command gh -ErrorAction SilentlyContinue
    if ($gh) { $script:Gh = $gh.Source } else { $missing += 'GitHub CLI（gh）' }
    # git 平时只用来比两个提交改了什么（没有就问 GitHub）；-Push 要用它推临时分支
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) { $script:Git = $git.Source } elseif ($Push) { $missing += 'git' }
    $py = Get-Command python -ErrorAction SilentlyContinue
    if ($py) { $script:Python = $py.Source } else { $missing += 'Python' }
    $script:Openssl = Find-Openssl
    if (-not $script:Openssl) { $missing += 'OpenSSL（Git 自带的那个）' }
    $tar = Get-Command tar -ErrorAction SilentlyContinue
    if ($tar) { $script:Tar = $tar.Source } else { $missing += 'tar' }
    if (-not $RemoveApp -and -not (Test-Path $PasswordFile)) { $missing += "加密包的密码（应该在 $PasswordFile）" }
    if ($missing.Count -gt 0) {
        throw ("这台电脑上缺：{0}。第一次用要先做的事见 docs/guides/ios-swift-device-tests.md" -f ($missing -join '、'))
    }
}

function Find-Phone {
    $r = Invoke-Tool -Exe $Ios -Arguments @('list') -Log $null -Unmasked
    $list = @()
    if ($r.Code -eq 0 -and $r.Out.Trim()) { $list = @(($r.Out | ConvertFrom-Json).deviceList) }
    if ($list.Count -eq 0) { throw '没找到手机：用数据线插上电脑、解锁；第一次连这台电脑时手机上要点「信任」。' }
    if ($list.Count -gt 1) { throw "连着 $($list.Count) 台苹果设备，只留要测的那台 iPhone。" }
    $script:Udid = $list[0]
    $mode = Invoke-Ios @('devmode', 'get')
    if ($mode.Out -match 'false') { throw '手机上没开开发者模式：设置 › 隐私与安全性 › 开发者模式，打开后手机会重启。' }
}

# GitHub 没分到苹果电脑：排 15 分钟被取消，一步都没跑（「The job was not acquired by Runner」，12-16 碰到两次）
function Test-NoRunner($runId) {
    $view = Invoke-Gh @('run', 'view', "$runId", '--repo', $Repo, '--json', 'jobs')
    if ($view.Code -ne 0) { return $false }
    $jobs = @(($view.Out | ConvertFrom-Json).jobs)
    return @($jobs | Where-Object { $_ -and @($_.steps).Count -gt 0 }).Count -eq 0
}

function Start-Build {
    for ($try = 1; $try -le 2; $try++) {
        $runId = Start-BuildRun
        if ($runId) { return $runId }
        Say '    GitHub 没分到苹果电脑（排了 15 分钟被取消，一步都没跑），再让 CI 编一次'
    }
    throw '两次都没分到苹果电脑，过一会儿再跑。'
}

# 让 CI 编一次，等它编完：编成了返回运行编号；没分到苹果电脑返回 $null；别的都报错
function Start-BuildRun {
    $before = (Get-Date).ToUniversalTime().AddSeconds(-30)
    $runId = $null
    for ($attempt = 1; $attempt -le 3 -and -not $runId; $attempt++) {
        $r = Invoke-Tool -Exe $script:Gh -Arguments @('workflow', 'run', $Workflow, '--repo', $Repo, '--ref', $Ref) -Log $script:GhLog
        # 等 GitHub 把这次运行列出来。gh 断了也先看看是不是其实已经开始了，免得编两次
        for ($i = 0; $i -lt 20 -and -not $runId; $i++) {
            Start-Sleep -Seconds 3
            $list = Invoke-Gh @('run', 'list', '--repo', $Repo, '--workflow', $Workflow, '--event', 'workflow_dispatch',
                '--limit', '5', '--json', 'databaseId,createdAt,number')
            # PowerShell 5.1 把 JSON 数组当成一个对象往下传：先存进变量再展开
            $parsed = $list.Out | ConvertFrom-Json
            $runs = @($parsed | Where-Object { $_ -and ([datetime]$_.createdAt).ToUniversalTime() -gt $before })
            if ($runs.Count -gt 0) { $runId = $runs[-1].databaseId; $script:Timings.run = $runs[-1].number }
            if ($r.Code -ne 0 -and $i -ge 3) { break }
        }
    }
    if (-not $runId) { throw '让 CI 编测试版没成功（gh workflow run），看 logs\gh.log。' }
    Say ("    CI 第 {0} 次运行：https://github.com/{1}/actions/runs/{2}" -f $script:Timings.run, $Repo, $runId)
    $state = ''
    $deadline = (Get-Date).AddMinutes(45)
    while ((Get-Date) -lt $deadline) {
        $view = Invoke-Gh @('run', 'view', "$runId", '--repo', $Repo, '--json', 'status,conclusion')
        $info = $view.Out | ConvertFrom-Json
        if ($info.status -ne $state) {
            $state = $info.status
            $name = @{ queued = '排队'; waiting = '排队'; pending = '排队'; in_progress = '在编'; completed = '编完了' }[$state]
            if (-not $name) { $name = $state }
            Say ("    {0}（{1:mm\:ss}）" -f $name, $script:PhaseClock.Elapsed)
        }
        if ($info.status -eq 'completed') {
            if ($info.conclusion -ne 'success') {
                if (Test-NoRunner $runId) { return $null }
                throw ("CI 没编成（{0}）：https://github.com/{1}/actions/runs/{2}" -f $info.conclusion, $Repo, $runId)
            }
            return $runId
        }
        Start-Sleep -Seconds 20
    }
    throw "等了 45 分钟 CI 还没编完：https://github.com/$Repo/actions/runs/$runId"
}

# 编出来的东西会不会变：ios-swift/ 下面的（Windows 上跑的两个脚本除外）和这条工作流
function Test-BuildInput([string]$path) {
    if ($path -eq '.github/workflows/ios-swift-device-test.yml') { return $true }
    if ($path -eq 'ios-swift/ci/device-test.ps1' -or $path -eq 'ios-swift/ci/device-test.py') { return $false }
    return $path.StartsWith('ios-swift/')
}

function Invoke-Git([string[]]$Arguments) {
    return Invoke-Tool -Exe $script:Git -Arguments (@('-C', $RepoRoot) + $Arguments) -Log $script:GhLog
}

# 两个提交之间改了哪些文件。两个都在本地就用 git 直接比（临时分支删了、提交说明改过的也认得）；
# 不在本地就问 GitHub，只认 $to 在 $from 后面的。认不出返回 $null（就重编）
function Get-ChangedFiles([string]$from, [string]$to) {
    if ($script:Git) {
        $a = Invoke-Git @('cat-file', '-e', "$from^{commit}")
        $b = Invoke-Git @('cat-file', '-e', "$to^{commit}")
        if ($a.Code -eq 0 -and $b.Code -eq 0) {
            $d = Invoke-Git @('-c', 'core.quotepath=off', 'diff', '--name-only', $from, $to)
            # 逗号：空的列表也原样返回，不变成 $null
            if ($d.Code -eq 0) { return , @($d.Out -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        }
    }
    $r = Invoke-Tool -Exe $script:Gh -Arguments @('api', "repos/$Repo/compare/$from...$to", '--jq', '{status: .status, files: [(.files // [])[].filename]}') -Log $script:GhLog
    if ($r.Code -ne 0) { return $null }
    $diff = $r.Out | ConvertFrom-Json
    if ($diff.status -ne 'ahead') { return $null }
    return , @($diff.files)
}

# -Push：把这个文件夹现在的提交推到临时分支 devtest/<提交号>。返回提交号
function Push-TempBranch {
    $env:GIT_TERMINAL_PROMPT = '0'
    $sha = (Invoke-Git @('rev-parse', 'HEAD')).Out.Trim()
    if ($sha -notmatch '^[0-9a-f]{40}$') { throw '读不出这个文件夹现在的提交（git rev-parse HEAD）。' }
    $dirty = (Invoke-Git @('status', '--porcelain', '--', 'ios-swift', '.github')).Out.Trim()
    if ($dirty) { Say '    注意：ios-swift/ 或 .github/ 下有没提交的改动，这次只测已经提交的' }
    $branch = 'devtest/' + $sha.Substring(0, 12)
    $script:PushClock = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Git @('push', 'origin', "HEAD:refs/heads/$branch")
    if ($r.Code -ne 0) { throw ("推到临时分支 {0} 没成功：{1}" -f $branch, $r.Err.Trim()) }
    $script:TempBranch = $branch
    $script:Timings.branch = $branch
    Say ("    推到了临时分支 {0}（提交 {1}），跑完删掉" -f $branch, $sha.Substring(0, 7))
    return $sha
}

function Remove-TempBranch {
    if (-not $script:TempBranch) { return }
    $r = Invoke-Git @('push', 'origin', '--delete', $script:TempBranch)
    if ($r.Code -eq 0) { Say ("删掉了临时分支 {0}" -f $script:TempBranch) }
    else { Say ("临时分支 {0} 没删掉，过后再删：git push origin --delete {0}" -f $script:TempBranch) }
    $script:TempBranch = $null
}

# 最近一次编好、还没过 3 天的（CI 只留 3 天）。给了 $head：只在那次编的提交到 $head 之间没改编出来的东西时才用它
function Find-LastBuild([string]$head) {
    $list = Invoke-Gh @('run', 'list', '--repo', $Repo, '--workflow', $Workflow, '--status', 'success',
        '--limit', '20', '--json', 'databaseId,number,createdAt,headSha')
    $parsed = $list.Out | ConvertFrom-Json
    $runs = @($parsed | Where-Object { $_ -and ([datetime]$_.createdAt) -gt (Get-Date).AddDays(-3) })
    if ($runs.Count -eq 0) { return $null }
    $run = $runs | Sort-Object { [datetime]$_.createdAt } -Descending | Select-Object -First 1
    if ($head -and $run.headSha -ne $head) {
        $files = Get-ChangedFiles $run.headSha $head
        if ($null -eq $files) { return $null }
        $changed = @($files | Where-Object { Test-BuildInput $_ })
        if ($changed.Count -gt 0) { return $null }
        Say ("    上次编的提交 {0} 以后只改了 App 和测试以外的文件（{1} 个），不重编" -f $run.headSha.Substring(0, 7), $files.Count)
    }
    $script:Timings.run = $run.number
    $script:Timings.skipBuild = $true
    Say ("    用 CI 第 {0} 次运行编好的（{1}，提交 {2}）" -f $run.number, ([datetime]$run.createdAt).ToString('MM-dd HH:mm'), $run.headSha.Substring(0, 7))
    return $run.databaseId
}

function Get-Package($runId) {
    $download = Join-Path $Work 'download'
    $pack = Join-Path $Work 'pack'
    foreach ($dir in $download, $pack) { if (Test-Path $dir) { Remove-Item -Recurse -Force $dir } }
    New-Item -ItemType Directory -Force $pack | Out-Null
    Invoke-Gh @('run', 'download', "$runId", '--repo', $Repo, '--pattern', 'device-test-*', '-D', $download) | Out-Null
    $enc = Get-ChildItem -Recurse -Path $download -Filter 'device-test.tar.gz.enc' | Select-Object -First 1
    if (-not $enc) { throw 'CI 的运行里没有加密包（device-test.tar.gz.enc）。' }
    $tarball = Join-Path $Work 'device-test.tar.gz'
    $secure = Get-Content $PasswordFile | ConvertTo-SecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:DEVICE_TEST_ZIP_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        $r = Invoke-Tool -Exe $script:Openssl -Arguments @('enc', '-d', '-aes-256-cbc', '-pbkdf2', '-iter', '200000', '-md', 'sha256',
            '-pass', 'env:DEVICE_TEST_ZIP_PASSWORD', '-in', $enc.FullName, '-out', $tarball) -Log $script:ToolLog
    } finally {
        Remove-Item Env:DEVICE_TEST_ZIP_PASSWORD -ErrorAction SilentlyContinue
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    if ($r.Code -ne 0) { throw '解不开加密包：密码对不上（Secret DEVICE_TEST_ZIP_PASSWORD 和这台电脑上存的不一样），见指南。' }
    $r = Invoke-Tool -Exe $script:Tar -Arguments @('-xzf', $tarball, '-C', $pack) -Log $script:ToolLog
    if ($r.Code -ne 0) { throw '解压失败，看 logs\tools.log。' }
    Remove-Item -Recurse -Force $download, $tarball
    Copy-Item (Join-Path $pack 'public.txt') (Join-Path $script:Run 'logs\public.txt')
    return $pack
}

function Test-Package($pack) {
    $env:DEVICE_UDID = $script:Udid
    try {
        $r = Invoke-Tool -Exe $script:Python -Arguments @('-X', 'utf8', '-I', $Helper, 'check',
            (Join-Path $pack 'Tacito-devtest.ipa'), (Join-Path $pack 'Tacito-devtest-UITests-Runner.ipa')) -Log $script:ToolLog
    } finally {
        Remove-Item Env:DEVICE_UDID -ErrorAction SilentlyContinue
    }
    ($r.Out.TrimEnd() -split "`n") | ForEach-Object { Say ("    " + $_.TrimEnd()) }
    if ($r.Code -ne 0) { throw ("查包没过，不装。{0}" -f $r.Err.Trim()) }
}

function Open-Tunnel {
    $ls = Invoke-Ios @('tunnel', 'ls')
    if ($ls.Code -eq 0 -and $ls.Out -match 'rsdPort') {
        Say '    隧道已经开着，接着用'
    } else {
        # 在 go-ios 的文件夹里开：它会在当前文件夹写配对私钥 selfIdentity.plist
        $log = Join-Path $Work 'tunnel.log'
        $script:TunnelProcess = Start-Process -FilePath $Ios -ArgumentList 'tunnel', 'start', '--userspace' `
            -WorkingDirectory $GoIosDir -RedirectStandardError $log -RedirectStandardOutput "$log.out" -WindowStyle Hidden -PassThru
        $ready = $false
        for ($i = 0; $i -lt 30 -and -not $ready; $i++) {
            Start-Sleep -Seconds 1
            if ($script:TunnelProcess.HasExited) { throw '隧道开不起来，看 logs\tunnel.log。' }
            $ls = Invoke-Tool -Exe $Ios -Arguments @('tunnel', 'ls') -Log $null
            $ready = $ls.Code -eq 0 -and $ls.Out -match 'rsdPort'
        }
        if (-not $ready) { throw '等了 30 秒隧道还没通：拔下数据线重插、解锁手机再跑。' }
        Say '    开了隧道'
    }
    # 开发者镜像：手机重启后要重新挂；挂过了它直接说挂着。刚连上时偶尔失败一次，再试
    $ddi = Join-Path $GoIosDir 'ddi'
    for ($i = 1; $i -le 3; $i++) {
        $r = Invoke-Ios @('image', 'auto', "--basedir=$ddi")
        if ($r.Code -eq 0) { Say '    开发者镜像挂着'; return }
        Start-Sleep -Seconds 3
    }
    throw '开发者镜像挂不上，看 logs\ios.log（手机要解锁；第一次要先信任 Apple Root CA，见指南）。'
}

function Close-Tunnel {
    if ($script:TunnelProcess -and -not $script:TunnelProcess.HasExited) {
        Stop-Process -Id $script:TunnelProcess.Id -Force -ErrorAction SilentlyContinue
    }
}

# 谁占着手机：锁文件里的进程还在、而且还是 PowerShell（进程号可能被别的程序重用）才算有人在用，返回那个进程；
# 没人用返回 $null，进程已经没了的旧锁顺手删掉
function Get-PhoneOwner {
    if (-not (Test-Path $LockFile)) { return $null }
    $owner = (Get-Content $LockFile -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($owner -match '^\d+$') {
        $proc = Get-Process -Id ([int]$owner) -ErrorAction SilentlyContinue
        if ($proc -and ($proc.ProcessName -match '^(powershell|pwsh)$')) { return $proc }
    }
    Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
    return $null
}

function Format-PhoneOwner($proc) {
    $since = ''
    try { $since = '，{0:HH:mm} 开始跑的' -f $proc.StartTime } catch { }
    return ('另一个对话在用手机（PowerShell 进程 {0}{1}）' -f $proc.Id, $since)
}

# 两个对话同时跑会互相卸掉对方装的测试版：用手机之前占一个锁文件。
# 前面有人在用就不跑、不排队，停下来让对话告诉用户（用户 12-20 定，工作区 W8 R04；原来是等它用完，最多 60 分钟）
function Lock-Phone {
    New-Item -ItemType Directory -Force $Base | Out-Null
    $proc = Get-PhoneOwner
    if ($proc) { throw ('{0}，这次没跑。等它跑完再跑。' -f (Format-PhoneOwner $proc)) }
    try {
        $stream = [IO.File]::Open($LockFile, 'CreateNew', 'Write')
        $bytes = [Text.Encoding]::ASCII.GetBytes("$PID")
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Close()
        $script:HoldsLock = $true
    } catch [IO.IOException] {
        # 刚好被别人抢先占了
        throw '另一个对话刚开始用手机，这次没跑。等它跑完再跑。'
    }
}

function Unlock-Phone {
    if ($script:HoldsLock) { Remove-Item $LockFile -Force -ErrorAction SilentlyContinue; $script:HoldsLock = $false }
}

# 测试版和 runner 都卸掉：跑完（没跑完也算）手机上不留测试的东西（用户 12-16 定）。只卸这两个 ID
function Remove-TestApps {
    foreach ($id in $RunnerId, $TestId) { Invoke-Ios @('uninstall', $id) | Out-Null }
    $script:Installed = $false
}

function Install-TestApp($pack) {
    # 先卸掉可能留着的（上次被打断的）：每次都是干净的容器，只有这次放的演示账本
    Remove-TestApps
    $script:Installed = $true
    foreach ($ipa in 'Tacito-devtest.ipa', 'Tacito-devtest-UITests-Runner.ipa') {
        $r = Invoke-Ios @('install', ("--path=" + (Join-Path $pack $ipa)))
        if ($r.Code -ne 0) {
            # 签名证书吊销了（编了新的就吊销旧的），主流程会重编一次
            if (($r.Out + $r.Err) -match 'no longer valid|0xe8008018') { throw "CERT-REVOKED 装 $ipa 失败：签名证书已经吊销了。" }
            throw "装 $ipa 失败，看 logs\ios.log。"
        }
    }
    Say '    装好了「Tacito 测试」和 runner'
}

function Copy-Fixture($pack) {
    $ledger = Join-Path $pack 'ledger.sqlite'
    if (-not (Test-Path $ledger)) { throw '加密包里没有演示账本（ledger.sqlite）。' }
    foreach ($dir in 'Library/Application Support', $LedgerDir) {
        Invoke-Ios @('fsync', "--app=$TestId", 'mkdir', "--path=$dir") | Out-Null
    }
    $r = Invoke-Ios @('fsync', "--app=$TestId", 'push', "--srcPath=$ledger", "--dstPath=$LedgerDir/ledger.sqlite")
    if ($r.Code -ne 0) { throw '演示账本放不进测试版的容器，看 logs\ios.log。' }
    Say ('    演示账本 {0:N1} MB 放进了测试版自己的容器' -f ((Get-Item $ledger).Length / 1MB))
    # 另加的页：一行一页，放进 runner 的 Documents，DeviceTests 读它
    if ($Pages.Count -gt 0) {
        $list = Join-Path $Work 'device-test-pages.txt'
        Write-Utf8 $list (($Pages | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join "`n")
        $r = Invoke-Ios @('fsync', "--app=$RunnerId", 'push', "--srcPath=$list", '--dstPath=Documents/device-test-pages.txt')
        if ($r.Code -ne 0) { throw '另加的页传不进 runner，看 logs\ios.log。' }
        Remove-Item $list -Force
        Say ('    另加的页：{0}' -f ($Pages -join '、'))
        # 有「文件:」的页要选文件：编一份千万记账的旧账，放进测试版自己的 Documents（卸掉测试版时一起没了）
        if ($Pages -match '文件[:：]') {
            $import = Join-Path $Work 'import'
            New-Item -ItemType Directory -Force $import | Out-Null
            $r = Invoke-Tool -Exe $script:Python -Arguments @('-X', 'utf8', '-I', $Helper, 'import-files', $import) -Log $script:ToolLog
            if ($r.Code -ne 0) { throw '编的旧账没做出来，看 logs\tools.log。' }
            foreach ($file in Get-ChildItem -File $import) {
                $r = Invoke-Ios @('fsync', "--app=$TestId", 'push', "--srcPath=$($file.FullName)", "--dstPath=Documents/$($file.Name)")
                if ($r.Code -ne 0) { throw '编的旧账放不进测试版的容器，看 logs\ios.log。' }
            }
            Remove-Item -Recurse -Force $import
        }
    }
    # 安装包装完就删（用户 12-16 定）：电脑上只留截图和报告
    Remove-Item -Recurse -Force $pack
}

# 手机锁着：装、放账本都行，测试开不了 App（12-16 试过：「The request was denied by service delegate (SBMainWorkspace)」）。
# 锁没锁看 lockdown 的 PasswordProtected（锁上是 True，解锁是 False，12-16 试过）。ios info 的输出里有手机的信息，不记日志
function Test-Locked {
    $r = Invoke-Tool -Exe $Ios -Arguments @('info') -Log $null
    try { return [bool](($r.Out | ConvertFrom-Json).PasswordProtected) } catch { return $false }
}

# 锁着就叫用户解锁，等解了接着跑（用户 12-16 定）；对话看到「请解锁手机」就提醒用户
function Wait-Unlocked {
    if (-not (Test-Locked)) { return }
    Start-Phase 'unlock' '    请解锁手机：手机锁着，UI 测试开不了 App。解锁了自动接着跑（最多等 30 分钟）'
    $deadline = (Get-Date).AddMinutes(30)
    while (Test-Locked) {
        if ((Get-Date) -gt $deadline) { throw '等了 30 分钟手机还锁着，没跑测试。解锁以后再跑。' }
        Start-Sleep -Seconds 3
    }
    Say '    手机解锁了，接着跑'
    Stop-Phase
}

function Invoke-Test {
    $r = Invoke-Tool -Exe $Ios -Arguments @('runtest', "--bundle-id=$TestId", "--test-runner-bundle-id=$RunnerId",
        '--xctest-config=BookkeepingUITests.xctest', "--test-to-run=$TestToRun", '--log-output=-') -Log $null
    $log = $r.Out + "`r`n" + $r.Err
    # 选过文件的，XCTest 会把选文件页上用户自己的文件名也打出来：只留点了什么、过没过这几种行
    if ($Pages -match '文件[:：]') {
        $log = (@('（选过文件，只留步骤和结果）') + ($log -split "`r?`n" | Where-Object {
            $_ -match '^\s*t = |DEVICE-TEST |^\[\{"Name"|denied by service delegate|^Test (Case|Suite)' })) -join "`r`n"
    }
    Write-Utf8 (Join-Path $script:Run 'logs\runtest.log') $log
    $r.Out -split "`n" | Where-Object { $_ -match 'DEVICE-TEST step=' } | ForEach-Object {
        Say ('    ' + ($_ -replace '^.*DEVICE-TEST ', '' -replace '\\n.*$', '').Trim())
    }
    if ($r.Code -ne 0) { Say "    go-ios runtest 退出码 $($r.Code)" }
}

function Get-Results {
    $pulled = Join-Path $script:Run 'pulled'
    New-Item -ItemType Directory -Force $pulled | Out-Null
    Invoke-Ios @('fsync', "--app=$RunnerId", 'pull', '--srcPath=Documents/device-test', "--dstPath=$pulled") | Out-Null
    $files = @(Get-ChildItem -Recurse -File -Path $pulled)
    foreach ($file in $files) {
        if ($file.Extension -eq '.png') {
            Move-Item $file.FullName (Join-Path $script:Run 'screenshots') -Force
        } else {
            Move-Item $file.FullName $script:Run -Force
        }
    }
    Remove-Item -Recurse -Force $pulled
    Say ("    拷回 {0} 个文件" -f $files.Count)
}

# ---------- 主流程 ----------

$exitCode = 1
try {
    if ($Check) {
        $r = Invoke-Tool -Exe $Ios -Arguments @('list') -Log $null -Unmasked
        $list = @()
        if ($r.Code -eq 0 -and $r.Out.Trim()) { $list = @(($r.Out | ConvertFrom-Json).deviceList) }
        if ($list.Count -eq 0) { Say '手机没连'; exit 1 }
        $script:Udid = $list[0]
        $info = Invoke-Tool -Exe $Ios -Arguments @('info') -Log $null
        $model = ''
        try { $d = $info.Out | ConvertFrom-Json; $model = '：{0} · iOS {1}' -f $d.ProductType, $d.ProductVersion } catch { }
        $state = $(if (Test-Locked) { '，锁着（跑 UI 测试要先解锁，脚本会等）' } else { '，没锁' })
        Say "手机连着$model$state"
        $busy = Get-PhoneOwner
        if ($busy) { Say ('{0}，现在跑会直接停下' -f (Format-PhoneOwner $busy)) }
        exit 0
    }

    if ($Push -and ($SkipBuild -or $PSBoundParameters.ContainsKey('Ref'))) { throw '-Push 测的是这个文件夹现在的提交，不跟 -Ref、-SkipBuild 一起用。' }
    Test-Tools
    Find-Phone
    # 从编到卸都占着手机：别的对话同时跑会编新的（吊销这次的证书）、卸掉这次装的
    Lock-Phone

    if ($RemoveApp) {
        foreach ($id in $RunnerId, $TestId) {
            $r = Invoke-Tool -Exe $Ios -Arguments @('uninstall', $id) -Log $null
            Say ("{0}：{1}" -f $id, $(if ($r.Code -eq 0) { '卸掉了' } else { '没卸（可能本来就没装）' }))
        }
        exit 0
    }

    $script:Run = Join-Path $Base (Get-Date -Format 'yyyyMMdd-HHmmss')
    foreach ($dir in $script:Run, (Join-Path $script:Run 'logs'), (Join-Path $script:Run 'screenshots'), $Work) {
        New-Item -ItemType Directory -Force $dir | Out-Null
    }
    $script:IosLog = Join-Path $script:Run 'logs\ios.log'
    $script:GhLog = Join-Path $script:Run 'logs\gh.log'
    $script:ToolLog = Join-Path $script:Run 'logs\tools.log'
    Say "结果会放在 $($script:Run)"

    $runId = $null
    $builtNow = $false
    if ($SkipBuild) {
        Start-Phase 'build' '[1/8] 找最近一次编好的测试版'
        $runId = Find-LastBuild ''
        if (-not $runId) { throw '3 天内没有编好的测试版：去掉 -SkipBuild 重跑。' }
    } elseif ($Push) {
        Start-Phase 'build' '[1/8] 推到临时分支，看编过没有'
        $head = Push-TempBranch
        $Ref = $script:TempBranch
    } else {
        Start-Phase 'build' "[1/8] 看 GitHub 上 $Ref 最新的提交编过没有"
        $head = (Invoke-Gh @('api', "repos/$Repo/commits/$Ref", '--jq', '.sha')).Out.Trim()
        # 拿到本地好直接比（没拿到就问 GitHub）
        if ($script:Git) { Invoke-Git @('fetch', '--quiet', 'origin', $Ref) | Out-Null }
    }
    if (-not $SkipBuild) {
        $script:Timings.head = $head
        $script:Timings.ref = $Ref
        if (-not $Rebuild) { $runId = Find-LastBuild $head }
        if (-not $runId) {
            Say ("    提交 {0} 要编：让 CI 编（大约 6 分钟，前面有别的在跑要排队）" -f $head.Substring(0, 7))
            $runId = Start-Build
            $builtNow = $true
        }
    }
    Stop-Phase

    $tunnelOpen = $false
    while ($true) {
        Start-Phase 'download' '[2/8] 下载、解密、查 Bundle ID'
        $pack = Get-Package $runId
        Test-Package $pack
        Stop-Phase

        if (-not $tunnelOpen) {
            Start-Phase 'tunnel' '[3/8] 隧道、开发者镜像'
            Open-Tunnel
            Stop-Phase
            $tunnelOpen = $true
        }

        Start-Phase 'install' '[4/8] 装测试版和 runner'
        try {
            Install-TestApp $pack
            Stop-Phase
            break
        } catch {
            # 用的是以前编的、证书已经吊销了：重编一次。刚编的也装不上就是真出错了
            if ($builtNow -or $_.Exception.Message -notmatch '^CERT-REVOKED') { throw }
            Stop-Phase
            Remove-Item -Recurse -Force $pack -ErrorAction SilentlyContinue
            Start-Phase 'build' '    这个包的签名证书已经吊销了，让 CI 重编'
            $runId = Start-Build
            $builtNow = $true
            Stop-Phase
        }
    }

    Start-Phase 'fixture' '[5/8] 放演示账本'
    Copy-Fixture $pack
    Stop-Phase

    Wait-Unlocked
    Start-Phase 'test' '[6/8] 在手机上跑测试（大约 1 分钟）'
    Invoke-Test
    Stop-Phase
    # 跑到一半锁上了：开 App 被拒。等解锁，重跑一次
    $runLog = Get-Content (Join-Path $script:Run 'logs\runtest.log') -Raw -ErrorAction SilentlyContinue
    if ($runLog -match 'denied by service delegate' -and (Test-Locked)) {
        Say '    跑的时候手机锁上了'
        Wait-Unlocked
        Start-Phase 'test' '[6/8] 重跑测试'
        Invoke-Test
        Stop-Phase
    }

    Start-Phase 'pull' '[7/8] 拷回截图和结果'
    Get-Results
    Stop-Phase

    Start-Phase 'cleanup' '[8/8] 卸掉测试版和 runner、关隧道'
    Remove-TestApps
    Close-Tunnel
    Stop-Phase
} catch {
    $message = $_.Exception.Message -replace '^CERT-REVOKED ', ''
    $script:Timings.error = $message
    Write-Host "没跑完：$message" -ForegroundColor Red
} finally {
    # 没跑完也不在手机上留测试的东西
    if ($script:Installed) { try { Remove-TestApps } catch { } }
    Close-Tunnel
    # 安装包只有占着手机的这次能删：-Check、等锁超时、手机没连就退出的，删的是别的对话正在装的
    # （12-16 出过一次：一个对话 -Check，把另一个对话刚解出来的 runner 删了）
    if ($script:HoldsLock) {
        foreach ($leftover in (Join-Path $Work 'pack'), (Join-Path $Work 'download'), (Join-Path $Work 'device-test.tar.gz')) {
            if (Test-Path $leftover) { Remove-Item -Recurse -Force $leftover -ErrorAction SilentlyContinue }
        }
    }
    Unlock-Phone
    try { Remove-TempBranch } catch { }
    if ($script:PushClock) { $script:Timings.fromPush = [math]::Round($script:PushClock.Elapsed.TotalSeconds, 1) }
    Remove-Item Env:DEVICE_TEST_ZIP_PASSWORD -ErrorAction SilentlyContinue
}

if ($script:Run -and (Test-Path $script:Run)) {
    $script:Timings.total = [math]::Round($script:Total.Elapsed.TotalSeconds, 1)
    Write-Utf8 (Join-Path $script:Run 'timings.json') ($script:Timings | ConvertTo-Json -Depth 4)
    Say ''
    $r = Invoke-Tool -Exe $script:Python -Arguments @('-X', 'utf8', '-I', $Helper, 'report', $script:Run) -Log $null
    Say $r.Out.TrimEnd()
    if ($r.Err.Trim()) { Say $r.Err.Trim() }
    if ($r.Code -eq 0 -and -not $script:Timings.Contains('error')) { $exitCode = 0 }
    # 隧道日志里有 UDID：没过的那次换掉 UDID 留一份，原件删掉
    $tunnelLog = Join-Path $Work 'tunnel.log'
    if (Test-Path $tunnelLog) {
        if ($exitCode -ne 0) { Write-Utf8 (Join-Path $script:Run 'logs\tunnel.log') (Hide-Udid (Get-Content $tunnelLog -Raw)) }
        Remove-Item "$tunnelLog*" -Force -ErrorAction SilentlyContinue
    }
    # 过了只留报告和截图（用户 12-16 定）；没过的另留日志和原始结果，好查原因
    if ($exitCode -eq 0) {
        foreach ($extra in 'logs', 'steps.json', 'timings.json') {
            $path = Join-Path $script:Run $extra
            if (Test-Path $path) { Remove-Item -Recurse -Force $path }
        }
    }
    Say ("一共 {0:N0} 秒。报告：{1}" -f $script:Total.Elapsed.TotalSeconds, (Join-Path $script:Run 'report.md'))
    Say ("截图：{0}" -f (Join-Path $script:Run 'screenshots'))
    if ($script:Timings.Contains('fromPush')) {
        Say ("从推到临时分支到出报告：{0:N1} 分钟" -f ($script:Timings.fromPush / 60))
        if ($exitCode -eq 0) { Say '手机上过了：给最后一个提交的说明末尾加「[真机测过]」（git commit --amend），再照常推到 ios-swift。' }
        else { Say '手机上没过：不加「[真机测过]」。改了再用 -Push 跑。' }
    }
    if (-not $NoOpen) { Invoke-Item $script:Run }
}
exit $exitCode

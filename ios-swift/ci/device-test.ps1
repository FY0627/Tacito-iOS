<#
在用户自己的 iPhone 上跑 UI 测试（docs/plans/device-tests.md R04，ADR 0031，指南 docs/guides/ios-swift-device-tests.md）。

在仓库根目录用 PowerShell 运行（手机插着电脑、解锁，跑的时候别动它）：
  .\ios-swift\ci\device-test.ps1               让 CI 编最新的 ios-swift，下载、装到手机上跑。一共大约 10 分钟
  .\ios-swift\ci\device-test.ps1 -SkipBuild    不编，用最近一次编好的（CI 只留 3 天）。大约 3 分钟
  .\ios-swift\ci\device-test.ps1 -RemoveApp    只把手机上的「Tacito 测试」和 runner 卸掉
  -Ref <分支>   编哪个分支，默认 ios-swift；-NoOpen   跑完不打开文件夹

做的事：CI 编测试版（com.fy0627.rec.devtest，名字「Tacito 测试」）→ 下载、解密 → 查 Bundle ID → 开隧道、挂开发者镜像
→ 卸掉旧的测试版、装新的和 runner → 放演示账本 → 跑 DeviceTests（8 步）→ 拷回截图和结果 → 卸 runner（测试版留着）→ 写中文报告。
结果在 C:\Users\<你>\TacitoDeviceTests\<日期-时间>\：report.md、screenshots\、steps.json、logs\。跑完打开这个文件夹。
退出码：8 步都过了是 0，没过或者没跑成是 1。

守则：go-ios 只对测试版和它的 runner 跑命令；不用 `ios kill`（它按可执行文件名杀进程，测试版和 TestFlight 版同名，探针里误杀过）；
装之前查 Bundle ID；手机的 UDID 不打印、不写进日志；截图是真机截的，只留在这台电脑上，不进仓库。
第一次在这台电脑上用要先做的三样（go-ios、Apple Root CA、加密包的密码）见指南。
#>
[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$RemoveApp,
    [switch]$NoOpen,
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

$script:Udid = $null
$script:TunnelProcess = $null
$script:Run = $null
$script:IosLog = $null
$script:GhLog = $null
$script:ToolLog = $null
$script:Gh = $null
$script:Python = $null
$script:Openssl = $null
$script:Tar = $null
$script:PhaseName = $null
$script:PhaseClock = $null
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
    param([string]$Exe, [string[]]$Arguments, [string]$Log)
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
    $result = [pscustomobject]@{ Code = $p.ExitCode; Out = (Hide-Udid $outTask.Result); Err = (Hide-Udid $errTask.Result) }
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
    $script:Timings.phases[$script:PhaseName] = $seconds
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
    $r = Invoke-Tool -Exe $Ios -Arguments @('list') -Log $null
    $list = @()
    if ($r.Code -eq 0 -and $r.Out.Trim()) { $list = @(($r.Out | ConvertFrom-Json).deviceList) }
    if ($list.Count -eq 0) { throw '没找到手机：用数据线插上电脑、解锁；第一次连这台电脑时手机上要点「信任」。' }
    if ($list.Count -gt 1) { throw "连着 $($list.Count) 台苹果设备，只留要测的那台 iPhone。" }
    $script:Udid = $list[0]
    $mode = Invoke-Ios @('devmode', 'get')
    if ($mode.Out -match 'false') { throw '手机上没开开发者模式：设置 › 隐私与安全性 › 开发者模式，打开后手机会重启。' }
}

function Start-Build {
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
                throw ("CI 没编成（{0}）：https://github.com/{1}/actions/runs/{2}" -f $info.conclusion, $Repo, $runId)
            }
            return $runId
        }
        Start-Sleep -Seconds 20
    }
    throw "等了 45 分钟 CI 还没编完：https://github.com/$Repo/actions/runs/$runId"
}

function Find-LastBuild {
    $list = Invoke-Gh @('run', 'list', '--repo', $Repo, '--workflow', $Workflow, '--status', 'success',
        '--limit', '1', '--json', 'databaseId,number,createdAt')
    $parsed = $list.Out | ConvertFrom-Json
    $runs = @($parsed | Where-Object { $_ })
    if ($runs.Count -eq 0) { throw '没有编好的测试版：去掉 -SkipBuild 重跑。' }
    if (([datetime]$runs[0].createdAt) -lt (Get-Date).AddDays(-3)) { throw '最近一次编好的已经过了 3 天，CI 上删了：去掉 -SkipBuild 重跑。' }
    $script:Timings.run = $runs[0].number
    $script:Timings.skipBuild = $true
    Say ("    用 CI 第 {0} 次运行编好的（{1}）" -f $runs[0].number, ([datetime]$runs[0].createdAt).ToString('MM-dd HH:mm'))
    return $runs[0].databaseId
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
            if ($script:TunnelProcess.HasExited) { throw '隧道开不起来，看 TacitoDeviceTests\work\tunnel.log。' }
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

function Install-TestApp($pack) {
    # 先卸掉旧的测试版：每次都是干净的容器，只有这次放的演示账本。只卸测试版的两个 ID
    foreach ($id in $RunnerId, $TestId) { Invoke-Ios @('uninstall', $id) | Out-Null }
    foreach ($ipa in 'Tacito-devtest.ipa', 'Tacito-devtest-UITests-Runner.ipa') {
        $r = Invoke-Ios @('install', ("--path=" + (Join-Path $pack $ipa)))
        if ($r.Code -ne 0) { throw "装 $ipa 失败，看 logs\ios.log。" }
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
}

function Invoke-Test {
    $r = Invoke-Tool -Exe $Ios -Arguments @('runtest', "--bundle-id=$TestId", "--test-runner-bundle-id=$RunnerId",
        '--xctest-config=BookkeepingUITests.xctest', "--test-to-run=$TestToRun", '--log-output=-') -Log $null
    Write-Utf8 (Join-Path $script:Run 'logs\runtest.log') ($r.Out + "`r`n" + $r.Err)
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
    Test-Tools
    Find-Phone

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

    if ($SkipBuild) {
        Start-Phase 'build' '[1/8] 找最近一次编好的测试版'
        $runId = Find-LastBuild
    } else {
        Start-Phase 'build' "[1/8] 让 CI 编测试版（$Ref，大约 6 分钟，前面有别的在跑要排队）"
        $runId = Start-Build
    }
    Stop-Phase

    Start-Phase 'download' '[2/8] 下载、解密、查 Bundle ID'
    $pack = Get-Package $runId
    Test-Package $pack
    Stop-Phase

    Start-Phase 'tunnel' '[3/8] 隧道、开发者镜像'
    Open-Tunnel
    Stop-Phase

    Start-Phase 'install' '[4/8] 装测试版和 runner'
    Install-TestApp $pack
    Stop-Phase

    Start-Phase 'fixture' '[5/8] 放演示账本'
    Copy-Fixture $pack
    Stop-Phase

    Start-Phase 'test' '[6/8] 在手机上跑测试（大约 1 分钟，别动手机）'
    Invoke-Test
    Stop-Phase

    Start-Phase 'pull' '[7/8] 拷回截图和结果'
    Get-Results
    Stop-Phase

    Start-Phase 'cleanup' '[8/8] 卸 runner（「Tacito 测试」留着）、关隧道'
    Invoke-Ios @('uninstall', $RunnerId) | Out-Null
    Close-Tunnel
    Stop-Phase
} catch {
    $message = $_.Exception.Message
    $script:Timings.error = $message
    Write-Host "没跑完：$message" -ForegroundColor Red
} finally {
    Close-Tunnel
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
    Say ("一共 {0:N0} 秒。报告：{1}" -f $script:Total.Elapsed.TotalSeconds, (Join-Path $script:Run 'report.md'))
    if (-not $NoOpen) { Invoke-Item $script:Run }
}
exit $exitCode

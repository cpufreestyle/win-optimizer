# ============================================================
#  更新检查（GitHub Releases）
#  说明：仓库地址优先从 config/optimization.json 的 "update_repo" 读取
#        （格式 "owner/repo"）；未配置时自动从 git remote 探测；
#        仍无法识别则返回 $null（不弹窗、不打扰）。
# ============================================================

function Get-GitHubRepo {
    # 返回 "owner/repo" 或 $null
    try {
        $cfgPath = Join-Path $script:ProjectRoot "config\optimization.json"
        if (Test-Path $cfgPath) {
            $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.update_repo) { return $cfg.update_repo }
        }
    } catch {
        Write-Log "读取更新仓库配置失败: $($_.Exception.Message)" "WARN"
    }
    # 从 git remote 自动探测
    try {
        $remote = & git -C $script:ProjectRoot remote get-url origin 2>$null
        if ($remote) {
            if ($remote -match 'github\.com[:/]([^/]+)/(.+?)(?:\.git)?$') {
                return ($Matches[1] + '/' + $Matches[2])
            }
        }
    } catch {
        Write-Log "从 git remote 探测仓库失败: $($_.Exception.Message)" "WARN"
    }
    return $null
}

function Get-GitHubLatestRelease {
    $repo = Get-GitHubRepo
    if ([string]::IsNullOrWhiteSpace($repo)) {
        Write-Log "未配置 update_repo 且无法从 git remote 探测，跳过更新检查。" "INFO"
        return $null
    }
    try {
        $url = "https://api.github.com/repos/$repo/releases/latest"
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "PC-Optimizer")
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $json = $wc.DownloadString($url)
        $release = $json | ConvertFrom-Json
        if ($release -and $release.tag_name) {
            return $release
        }
        return $null
    } catch {
        Write-Log "获取最新版本信息失败: $($_.Exception.Message)" "WARN"
        return $null
    }
}

function Show-UpdatePrompt {
    param(
        [Parameter(Mandatory=$true)] $Release,
        [switch]$QuietWhenLatest
    )
    $latest = $Release.tag_name -replace '^v', ''
    $current = $script:Version
    $hasUpdate = $false
    try {
        $v1 = [version]($latest -replace '[^\d.]', '')
        $v2 = [version]($current -replace '[^\d.]', '')
        $hasUpdate = ($v1 -gt $v2)
    } catch {
        $hasUpdate = ($latest -ne $current)
    }
    if ($hasUpdate) {
        # 读取 EXE 资产大小供展示
        $sizeInfo = ""
        if ($Release.assets) {
            foreach ($a in $Release.assets) {
                if ($a.name -match '^PC-Optimizer.*\.exe$') {
                    $sizeMB = [Math]::Round($a.size / 1MB, 1)
                    $sizeInfo = "`n文件大小：约 ${sizeMB} MB"
                    break
                }
            }
        }
        $msg = "发现新版本：$($Release.tag_name)`n`n当前版本：$current$sizeInfo`n`n[是] 立即下载并安装（无需打开网页）`n[否] 稍后再说`n[取消] 打开发布页面"
        $r = [System.Windows.Forms.MessageBox]::Show($msg, "发现更新", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Information)
        if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
            Invoke-AppAutoUpdate -Release $Release
        } elseif ($r -eq [System.Windows.Forms.DialogResult]::Cancel) {
            # 只有用户主动点「取消」才打开网页；默认路径完全不跳浏览器
            Start-Process $Release.html_url
        }
        # No = 稍后再说，不动作
    } elseif (-not $QuietWhenLatest) {
        [System.Windows.Forms.MessageBox]::Show("当前已是最新版本 ($current)。", "检查更新", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    }
}

function Start-BackgroundUpdateCheck {
    param([int]$DelaySeconds = 5)
    # 启动后延迟几秒静默检查一次，仅发现新版本时弹窗（不阻塞界面、无新版不打扰）
    #
    # ⚠️ 线程模型安全说明：
    #    任何在非 UI 线程或 ThreadPool 线程上执行 PowerShell 脚本块的操作（例如
    #    WebClient.DownloadStringCompleted 或裸 Thread），都会因该线程 TLS 中缺少
    #    Runspace 而抛出无法被用户代码捕获的 PSInvalidOperationException，导致静默崩溃闪退。
    #    因此采用安全架构：
    #    1. 使用专属的 [PowerShell]::Create() 实例在独立专用 Runspace 中异步发起网络请求；
    #    2. 主 UI 线程上的计时器按秒轮询 IAsyncResult.IsCompleted；
    #    3. 结果就绪后，在主 UI 线程上调用 EndInvoke 并安全弹窗，避免跨线程 PowerShell 崩溃。
    if ($script:UpdateCheckTimer -or $script:UpdateCheckPS) { return }

    $repo = Get-GitHubRepo
    if ([string]::IsNullOrWhiteSpace($repo)) {
        Write-Log "未配置 update_repo 且无法从 git remote 探测，跳过更新检查。" "INFO"
        return
    }

    try {
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript({
            param($r)
            try {
                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]'Tls12'
                $wc = New-Object System.Net.WebClient
                $wc.Headers.Add("User-Agent", "PC-Optimizer")
                $wc.Encoding = [System.Text.Encoding]::UTF8
                $json = $wc.DownloadString("https://api.github.com/repos/$r/releases/latest")
                return ($json | ConvertFrom-Json)
            } catch {
                return $null
            }
        }).AddParameter("r", $repo)

        $asyncResult = $ps.BeginInvoke()
        $script:UpdateCheckPS = $ps
        $script:UpdateCheckAsync = $asyncResult
        $script:UpdateCheckTicks = 0

        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 1000
        $script:UpdateCheckTimer = $timer

        $timer.Add_Tick({
            param($Sender, $EventArgs)
            $targetTimer = if ($Sender -is [System.Windows.Forms.Timer]) { $Sender } elseif ($script:UpdateCheckTimer) { $script:UpdateCheckTimer } else { $null }
            try {
                $script:UpdateCheckTicks++
                if ($script:UpdateCheckTicks -lt $DelaySeconds) { return }
                $shouldStop = ($script:UpdateCheckAsync -and $script:UpdateCheckAsync.IsCompleted) -or ($script:UpdateCheckTicks -gt [math]::Max(30, $DelaySeconds))
                if (-not $shouldStop) { return }

                if ($targetTimer) {
                    try { $targetTimer.Stop() } catch { }
                }
                if ($script:UpdateCheckTimer) { $script:UpdateCheckTimer = $null }

                $ps = $script:UpdateCheckPS
                $asyncResult = $script:UpdateCheckAsync
                $script:UpdateCheckPS = $null
                $script:UpdateCheckAsync = $null

                $results = $null
                if ($ps -and $asyncResult -and $asyncResult.IsCompleted) {
                    try { $results = $ps.EndInvoke($asyncResult) } catch { }
                }
                if ($ps) {
                    try { $ps.Dispose() } catch { }
                }
                if ($targetTimer) {
                    try { $targetTimer.Dispose() } catch { }
                }

                if ($results -and $results.Count -gt 0) {
                    $release = $results[0]
                    if ($release -and $release.tag_name -and $script:MainForm -and -not $script:MainForm.IsDisposed) {
                        Show-UpdatePrompt -Release $release -QuietWhenLatest
                    }
                }
            } catch {
                Write-Log "后台检查更新处理失败: $($_.Exception.Message)" "WARN"
                if ($targetTimer) {
                    try { $targetTimer.Stop() } catch { }
                    try { $targetTimer.Dispose() } catch { }
                }
                if ($script:UpdateCheckTimer) { $script:UpdateCheckTimer = $null }
                if ($script:UpdateCheckPS) {
                    try { $script:UpdateCheckPS.Dispose() } catch { }
                    $script:UpdateCheckPS = $null
                }
                $script:UpdateCheckAsync = $null
            }
        })
        $timer.Start()
    } catch {
        Write-Log "初始化后台更新检查失败: $($_.Exception.Message)" "WARN"
        if ($script:UpdateCheckTimer) {
            try { $script:UpdateCheckTimer.Dispose() } catch { }
            $script:UpdateCheckTimer = $null
        }
        if ($script:UpdateCheckPS) {
            try { $script:UpdateCheckPS.Dispose() } catch { }
            $script:UpdateCheckPS = $null
        }
        $script:UpdateCheckAsync = $null
    }
}

# ============================================================
#  自动更新：下载 EXE → 退出当前实例 → helper 替换文件 → 重启
# ============================================================

function Get-AppUpdateAssetUrl {
    param($Release)
    if (-not $Release.assets) { return $null }
    foreach ($a in $Release.assets) {
        if ($a.name -match '^PC-Optimizer.*\.exe$') {
            return $a.browser_download_url
        }
    }
    return $null
}

function Invoke-AppAutoUpdate {
    param([Parameter(Mandatory=$true)]$Release)

    # EXE 模式：helper 等当前进程退出后自替换；源码模式：直接把新版 EXE 下载到项目目录并启动
    # 两种模式都不跳转浏览器
    $procName = [System.Diagnostics.Process]::GetCurrentProcess().ProcessName
    $isExeMode = ($procName -eq 'PC-Optimizer')

    $url = Get-AppUpdateAssetUrl -Release $Release
    if (-not $url) {
        [System.Windows.Forms.MessageBox]::Show(
            "当前 Release 未提供 PC-Optimizer.exe 下载文件。",
            "无法自动更新",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning)
        return
    }

    $tempExe    = Join-Path $env:TEMP "PC-Optimizer-update-$([guid]::NewGuid().ToString('N')).exe"
    $targetExe  = if ($isExeMode) {
        [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    } else {
        Join-Path $script:ProjectRoot "PC-Optimizer.exe"
    }
    $currentPid = [System.Diagnostics.Process]::GetCurrentProcess().Id

    # ---- 进度窗体 ----
    $progForm = New-Object System.Windows.Forms.Form
    $progForm.Text = "程序更新"
    $progForm.Size = New-Object System.Drawing.Size(420, 150)
    $progForm.StartPosition = 'CenterParent'
    $progForm.FormBorderStyle = 'FixedDialog'
    $progForm.MaximizeBox = $false
    $progForm.MinimizeBox = $false
    $progForm.ControlBox = $false
    $progForm.TopMost = $true

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = "正在下载更新..."
    $lblStatus.Location = New-Object System.Drawing.Point(20, 18)
    $lblStatus.Size = New-Object System.Drawing.Size(370, 22)
    $progForm.Controls.Add($lblStatus)

    $pb = New-Object System.Windows.Forms.ProgressBar
    $pb.Location = New-Object System.Drawing.Point(20, 48)
    $pb.Size = New-Object System.Drawing.Size(370, 22)
    $pb.Maximum = 100
    $pb.Value = 0
    $progForm.Controls.Add($pb)

    $lblPct = New-Object System.Windows.Forms.Label
    $lblPct.Text = "准备中..."
    $lblPct.Location = New-Object System.Drawing.Point(20, 78)
    $lblPct.Size = New-Object System.Drawing.Size(370, 20)
    $progForm.Controls.Add($lblPct)

    # 初始化状态（Timer handler 通过 $script: 作用域访问）
    $script:_updDL = @{
        PS        = $null
        Async     = $null
        Timer     = $null
        Ticks     = 0
        Form      = $progForm
        PB        = $pb
        LblPct    = $lblPct
        TempExe   = $tempExe
        TargetExe = $targetExe
        CurrentPid = $currentPid
        Url       = $url
        Done      = $false
        Success   = $false
        Error     = $null
    }

    # ---- 后台下载（独立 PS Runspace，避免跨线程 PS 崩溃）----
    try {
        $dps = [PowerShell]::Create()
        [void]$dps.AddScript({
            param($DlUrl, $Dest)
            try {
                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]'Tls12'
                $wc = New-Object System.Net.WebClient
                $wc.Headers.Add("User-Agent", "PC-Optimizer-Updater")
                $wc.DownloadFile($DlUrl, $Dest)
                if ((Test-Path $Dest) -and (Get-Item $Dest).Length -gt 0) {
                    return @{ ok = $true; bytes = (Get-Item $Dest).Length }
                }
                return @{ ok = $false; error = "下载完成但文件为空" }
            } catch {
                return @{ ok = $false; error = $_.Exception.Message }
            }
        }).AddParameter("DlUrl", $url).AddParameter("Dest", $tempExe)

        $script:_updDL.PS    = $dps
        $script:_updDL.Async = $dps.BeginInvoke()
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "启动下载失败: $($_.Exception.Message)",
            "错误",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error)
        $script:_updDL = $null
        return
    }

    # ---- UI 定时器（500 ms 轮询）----
    $tmr = New-Object System.Windows.Forms.Timer
    $tmr.Interval = 500
    $script:_updDL.Timer = $tmr

    $tmr.Add_Tick({
        $st = $script:_updDL
        if (-not $st -or $st.Done) { return }
        $st.Ticks++

        # 进度条：无实时回调，按时间线性模拟，封顶 90%
        $pct = [Math]::Min(90, $st.Ticks * 2)
        $st.PB.Value = $pct
        $st.LblPct.Text = "${pct}%"

        # 超时 60 秒
        if ($st.Ticks -gt 120) {
            $st.Done  = $true
            $st.Error = "下载超时"
            try { $st.Timer.Stop(); $st.Timer.Dispose() } catch { }
            try { $st.PS.Dispose() } catch { }
            if (Test-Path $st.TempExe) { Remove-Item $st.TempExe -Force -ErrorAction SilentlyContinue }
            $st.Form.Close()
            return
        }

        # 下载完成
        if ($st.Async.IsCompleted) {
            $st.Done = $true
            try { $st.Timer.Stop(); $st.Timer.Dispose() } catch { }

            $result = $null
            try { $result = $st.PS.EndInvoke($st.Async) } catch { }
            try { $st.PS.Dispose() } catch { }

            $ok = ($result -and $result.Count -gt 0 -and $result[0].ok)
            if ($ok) {
                $st.PB.Value = 100
                $st.LblPct.Text = "100%"
                $st.Success = $true
            } else {
                $st.Error = if ($result -and $result.Count -gt 0 -and $result[0].error) { $result[0].error } else { "未知错误" }
                if (Test-Path $st.TempExe) { Remove-Item $st.TempExe -Force -ErrorAction SilentlyContinue }
            }
            $st.Form.Close()
        }
    })

    $tmr.Start()
    $progForm.ShowDialog($script:MainForm) | Out-Null

    # ---- ShowDialog 返回后处理结果 ----
    $st = $script:_updDL
    if ($st -and $st.Success) {
        if (-not $isExeMode) {
            # 源码模式：当前进程不是 EXE，可直接覆盖项目目录里的 PC-Optimizer.exe 并启动
            try {
                Copy-Item $st.TempExe $st.TargetExe -Force -ErrorAction Stop
                Remove-Item $st.TempExe -Force -ErrorAction SilentlyContinue
                Start-Process $st.TargetExe
                [System.Windows.Forms.MessageBox]::Show(
                    "更新已下载并安装到：`n$($st.TargetExe)`n`n新版已启动。",
                    "更新完成",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information)
            } catch {
                [System.Windows.Forms.MessageBox]::Show(
                    "下载成功，但写入 $($st.TargetExe) 失败：`n$($_.Exception.Message)`n`n请关闭正在运行的旧版后重试。",
                    "更新失败",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Error)
            }
            $script:_updDL = $null
            return
        }

        # 写出 helper 脚本到 %TEMP%（单引号 here-string，内容完全字面）
        $helperScript = @'
param(
    [Parameter(Mandatory=$true)][string]$NewExe,
    [Parameter(Mandatory=$true)][string]$Target,
    [string]$Backup = '',
    [int]$WaitPid = 0,
    [switch]$Restart
)
$maxWait = 30; $waited = 0
while ($waited -lt $maxWait) {
    if ($WaitPid -gt 0) {
        $p = Get-Process -Id $WaitPid -ErrorAction SilentlyContinue
        if (-not $p) { break }
    }
    try {
        $fs = [System.IO.File]::Open($Target, 'Open', 'ReadWrite', 'None')
        $fs.Close()
        break
    } catch {
        Start-Sleep -Milliseconds 500
        $waited += 0.5
    }
}
if ($waited -ge $maxWait) { exit 1 }
if ($Backup) { Copy-Item $Target $Backup -Force }
Copy-Item $NewExe $Target -Force
Remove-Item $NewExe -Force -ErrorAction SilentlyContinue
if ($Restart) { Start-Process $Target }
'@
        $helperPath = Join-Path $env:TEMP "PC-Optimizer-ApplyUpdate.ps1"
        [System.IO.File]::WriteAllText($helperPath, $helperScript,
            (New-Object System.Text.UTF8Encoding($false)))

        # 启动 helper 进程：等当前进程退出 → 备份旧 EXE → 替换 → 重启
        $pwsh  = Get-Command pwsh.exe -ErrorAction SilentlyContinue
        $psExe = if ($pwsh) { $pwsh.Source } else { "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }

        Start-Process $psExe -ArgumentList @(
            '-ExecutionPolicy', 'Bypass', '-NoProfile', '-WindowStyle', 'Hidden',
            '-File', $helperPath,
            '-NewExe',   $st.TempExe,
            '-Target',   $st.TargetExe,
            '-Backup',   "$($st.TargetExe).old",
            '-WaitPid',  $st.CurrentPid,
            '-Restart'
        ) -WindowStyle Hidden

        # 关闭主窗体（触发应用退出，helper 接管后续）
        if ($script:MainForm -and -not $script:MainForm.IsDisposed) {
            $script:MainForm.Close()
        }

    } elseif ($st -and $st.Error) {
        [System.Windows.Forms.MessageBox]::Show(
            "下载更新失败：`n$($st.Error)",
            "更新失败",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error)
    }

    $script:_updDL = $null
}

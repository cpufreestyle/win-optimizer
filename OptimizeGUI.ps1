<#
.SYNOPSIS
    PC-Optimizer-7thGen GUI 版本
.DESCRIPTION
    基于 Windows Forms 的现代化深色主题 GUI，兼容 PowerShell 5.1。
#>

# ============================================================
#  加载程序集（必须在 trap 之前，否则 trap 中无法使用 WinForms）
# ============================================================
[void][System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms")
[void][System.Reflection.Assembly]::LoadWithPartialName("System.Drawing")
[void][System.Reflection.Assembly]::LoadWithPartialName("System.Data")

# ============================================================
#  高 DPI 支持（必须在创建任何窗口/控件之前执行）
#  未声明 DPI 感知时，150% 缩放由 Windows 位图拉伸 96 DPI 的界面：
#  文字发虚，且固定高度装不下按 DPI 放大后的字体（10pt 在 144 DPI 下高 26px），
#  列表行距被压扁、控件互相覆盖。先声明系统级 DPI 感知，再按实际比例重排所有控件。
# ============================================================
$script:UiDpi = 96
$script:UiScale = 1.0
$script:DpiAware = $false
# 优先用 .NET 原生 API（.NET Framework 4.7+ / .NET Core 自带）：不编译 C#，省约 0.55 秒启动。
# 系统级感知：窗口拖到其他缩放比例的显示器时由系统整体缩放，比例不会失真。
try {
    if ([System.Windows.Forms.Application]::SetHighDpiMode([System.Windows.Forms.HighDpiMode]::SystemAware)) {
        $script:DpiAware = $true
    }
} catch { }
# 老系统（.NET 4.6 及更早）没有 SetHighDpiMode：回退 P/Invoke 编译
if (-not $script:DpiAware) {
    try {
        if (-not ("PCOpt.DpiNative" -as [type])) {
            Add-Type -Namespace PCOpt -Name DpiNative -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetProcessDPIAware();
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetProcessDpiAwarenessContext(System.IntPtr value);
'@ -ErrorAction Stop
        }
    } catch { }
    try {
        if ("PCOpt.DpiNative" -as [type]) {
            try { $script:DpiAware = [PCOpt.DpiNative]::SetProcessDPIAware() } catch { }
        }
    } catch { }
}
# 进程已声明感知后，屏幕 DC 的 DpiY 就是实际缩放后的 DPI（96=100%，144=150%）
try {
    $dpiProbe = [System.Drawing.Graphics]::FromHwnd([System.IntPtr]::Zero)
    try { $script:UiDpi = [int]$dpiProbe.DpiY } finally { $dpiProbe.Dispose() }
} catch { $script:UiDpi = 96 }
if ($script:UiDpi -lt 96) { $script:UiDpi = 96 }
$script:UiScale = [math]::Round($script:UiDpi / 96.0, 3)
# 允许显式覆盖缩放比例（布局审计脚本用 1.0/1.25/1.5 模拟不同 DPI 显示器）
$uiScaleOverride = 0.0
if ([double]::TryParse(([string]$env:PCOPT_UI_SCALE), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$uiScaleOverride)) {
    if ($uiScaleOverride -ge 1.0 -and $uiScaleOverride -le 3.0) {
        $script:UiScale = [math]::Round($uiScaleOverride, 3)
        $script:UiDpi = [int][math]::Round(96 * $script:UiScale)
    }
}
try { [System.Windows.Forms.Application]::EnableVisualStyles() } catch { }
try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch { }

# ============================================================
#  编码环境初始化（PowerShell 5.1 中文乱码根治）
#  PS 5.1 捕获外部命令行工具（schtasks/sc/netsh/powercfg 等）输出时，
#  默认按 UTF-8 解码系统 ANSI(GBK) 输出，导致中文变问号。
#  这里将标准输出/管道编码统一设为系统默认(GBK)，保证读取到的中文正确。
# ============================================================
try {
    $ansi = [System.Text.Encoding]::Default
    [System.Console]::OutputEncoding = $ansi
    $OutputEncoding = $ansi
} catch {}
# 提供统一的编码校正辅助函数：把可能被错误解码的字符串还原为正确中文
function Repair-StringEncoding {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        return [System.Text.Encoding]::Default.GetString($bytes)
    } catch {
        return $Text
    }
}

# ============================================================
#  全局错误捕获（PS2EXE -noConsole 模式下静默崩溃的防护）
# ============================================================
trap {
    $errFile = Join-Path ([System.AppDomain]::CurrentDomain.BaseDirectory.TrimEnd('\', '/')) "crash.log"
    $errMsg = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] CRASH: $($_.Exception.Message)`r`nLine: $($_.InvocationInfo.ScriptLineNumber)`r`nText: $($_.InvocationInfo.Line)`r`n`r`n"
    try { [System.IO.File]::AppendAllText($errFile, $errMsg, [System.Text.Encoding]::UTF8) } catch {}
    try {
        [System.Windows.Forms.MessageBox]::Show("程序出错: $($_.Exception.Message)", "错误", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
    } catch {}
    break
}

# ============================================================
#  全局变量
# ============================================================
# PS2EXE 兼容：多级回退获取项目根目录
if ($PSScriptRoot) {
    $script:ProjectRoot = $PSScriptRoot
} elseif ($MyInvocation.MyCommand.Path) {
    $script:ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
} else {
    # PS2EXE 编译后最终回退：使用 AppDomain 基目录
    $script:ProjectRoot = [System.AppDomain]::CurrentDomain.BaseDirectory.TrimEnd('\', '/')
}
$script:ScriptsDir  = Join-Path $script:ProjectRoot "scripts"
$script:BackupDir   = Join-Path $script:ProjectRoot "backups"
$script:LogFile     = Join-Path $script:ProjectRoot "optimize.log"
$script:Version     = if (Get-Command Get-OptVersion -ErrorAction SilentlyContinue) { Get-OptVersion } else { "3.11.0" }

# ============================================================
#  Win7 兼容性检测
# ============================================================
$script:OSVersion = [System.Environment]::OSVersion.Version
$script:IsWin7 = $script:OSVersion.Major -eq 6 -and $script:OSVersion.Minor -le 1
$script:PSVersion = $PSVersionTable.PSVersion.Major

# ============================================================
#  兼容性辅助函数（Win7/PS2 回退）
# ============================================================
function Get-CimData {
    param([string]$Class, [string]$Filter = $null)
    # 仪表盘的后台线程预取结果：命中时直接用，避免 UI 线程再查一次 CIM
    if ($null -ne $script:DashboardCimCache -and $script:DashboardCimCache.ContainsKey($Class)) {
        return @($script:DashboardCimCache[$Class])
    }
    if ($script:PSVersion -ge 3) {
        if ($Filter) { return @(Get-CimInstance -ClassName $Class -Filter $Filter -ErrorAction SilentlyContinue) }
        else { return @(Get-CimInstance -ClassName $Class -ErrorAction SilentlyContinue) }
    } else {
        if ($Filter) { return @(Get-WmiObject -Class $Class -Filter $Filter -ErrorAction SilentlyContinue) }
        else { return @(Get-WmiObject -Class $Class -ErrorAction SilentlyContinue) }
    }
}

function Invoke-UIRefresh {
    # 防止 UI 卡死：在长操作中调用
    try { [System.Windows.Forms.Application]::DoEvents() } catch {}
    try { Start-Sleep -Milliseconds 10 } catch {}
}

function Clear-RecycleBinCompat {
    if ($script:PSVersion -ge 5) {
        try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch {}
    } else {
        # Win7/PS2 回退：用 COM 对象清空回收站
        try {
            $shell = New-Object -ComObject Shell.Application
            $recycleBin = $shell.Namespace(0xa)
            if ($recycleBin) {
                $items = $recycleBin.Items()
                foreach ($item in $items) {
                    try { Remove-Item -Path $item.Path -Recurse -Force -ErrorAction SilentlyContinue } catch {}
                }
            }
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null
        } catch {}
    }
}

function Get-PhysicalDiskCompat {
    # Win7 回退：用 WMI
    return @(Get-CimData Win32_DiskDrive | Select-Object @{N='DeviceId';E={$_.Index}}, @{N='FriendlyName';E={$_.Model}}, @{N='MediaType';E={ if($_.MediaType -like '*Fixed*' -or $_.MediaType -like '*Hard*') { 'HDD' } else { 'Unknown' } }}, @{N='Size';E={$_.Size}})
}

function Get-VolumeCompat {
    return @(Get-CimData Win32_LogicalDisk -Filter "DriveType=3" | Select-Object @{N='DriveLetter';E={$_.DeviceID.Substring(0,1)}}, @{N='DriveType';E={'Fixed'}}, @{N='Size';E={$_.Size}}, @{N='SizeRemaining';E={$_.FreeSpace}})
}

function Optimize-VolumeCompat {
    param([string]$DriveLetter, [switch]$ReTrim, [switch]$Defrag)
    $drive = "$($DriveLetter):"
    if ($ReTrim) {
        # SSD TRIM - 用 defrag /L (Win7 不支持，静默跳过)
        if (-not $script:IsWin7) {
            try { defrag $drive /L /O 2>&1 | Out-Null } catch {}
        }
    }
    if ($Defrag) {
        try { defrag $drive /D 2>&1 | Out-Null } catch {}
    }
}

function Get-NetAdapterCompat {
    return @(Get-CimData Win32_NetworkAdapter -Filter "NetEnabled=True" | Select-Object @{N='Name';E={$_.NetConnectionID}}, @{N='ifIndex';E={$_.InterfaceIndex}}, @{N='InterfaceDescription';E={$_.Description}})
}

function Set-DnsCompat {
    param([string]$InterfaceName, [string[]]$DnsServers)
    if ($DnsServers -and $DnsServers.Count -gt 0) {
        $dnsStr = $DnsServers -join ','
        # 用 netsh 设置 DNS（Win7 兼容）
        netsh interface ip set dns name="$InterfaceName" static $DnsServers[0] 2>&1 | Out-Null
        if ($DnsServers.Count -gt 1) {
            netsh interface ip add dns name="$InterfaceName" $DnsServers[1] index=2 2>&1 | Out-Null
        }
    }
}

function Get-DnsClientServerAddressCompat {
    $result = @()
    $adapters = Get-CimData Win32_NetworkAdapterConfiguration -Filter "IPEnabled=True"
    foreach ($adapter in $adapters) {
        if ($adapter.DNSServerSearchOrder -and $adapter.DNSServerSearchOrder.Count -gt 0) {
            $result += [PSCustomObject]@{
                InterfaceAlias = $adapter.Description
                ServerAddresses = $adapter.DNSServerSearchOrder
            }
        }
    }
    return $result
}

function Enable-NetAdapterRssCompat {
    # Win7 回退：用 netsh
    try { netsh int tcp set global rss=enabled 2>&1 | Out-Null } catch {}
}

function Enable-NetAdapterRscCompat {
    # Win7 回退：用 netsh
    try { netsh int tcp set global rsc=enabled 2>&1 | Out-Null } catch {}
}

function Clear-DnsClientCacheCompat {
    try { ipconfig /flushdns 2>&1 | Out-Null } catch {}
}

# ============================================================
#  颜色主题（浅色苹果风）
# ============================================================
# 浅色苹果风主题：与 webui/templates/index.html 的 :root 变量保持同一套语义
# 取值对齐 Apple 系统色（systemBlue #007AFF、systemGray6 #F2F2F7、label #1D1D1F 等），
# 沿用原有键名（BgDark/BgCard/TextBright...）以免改动各页面，只换配色语义：
#   BgDark   = 窗口底色（浅灰）      BgCard  = 卡片/输入框（白）
#   BgPanel  = 次级面板（浅灰）      BgInput = 输入框/表格行（白）
#   TextBright = 高对比标题文字      TextDim = 次要说明文字
# ButtonText 单独给强调色/彩色按钮的前景，避免浅色主题下蓝底白字对比度下降
$script:Theme = @{
    BgDark       = [System.Drawing.Color]::FromArgb(245, 245, 247)
    BgPanel      = [System.Drawing.Color]::FromArgb(242, 242, 247)
    BgCard       = [System.Drawing.Color]::FromArgb(255, 255, 255)
    BgInput      = [System.Drawing.Color]::FromArgb(255, 255, 255)
    Accent       = [System.Drawing.Color]::FromArgb(0, 122, 255)
    AccentDark   = [System.Drawing.Color]::FromArgb(0, 90, 200)
    AccentHover  = [System.Drawing.Color]::FromArgb(10, 132, 255)
    TextMain     = [System.Drawing.Color]::FromArgb(29, 29, 31)
    TextDim      = [System.Drawing.Color]::FromArgb(110, 110, 115)
    TextBright   = [System.Drawing.Color]::FromArgb(29, 29, 31)
    ButtonText   = [System.Drawing.Color]::FromArgb(255, 255, 255)
    Success      = [System.Drawing.Color]::FromArgb(36, 138, 61)
    Warning      = [System.Drawing.Color]::FromArgb(154, 103, 0)
    Error        = [System.Drawing.Color]::FromArgb(215, 0, 21)
    SideActive   = [System.Drawing.Color]::FromArgb(0, 122, 255)
    SideHover    = [System.Drawing.Color]::FromArgb(233, 233, 239)
}

# ============================================================
#  字体
# ============================================================
$script:Fonts = @{
    Title   = New-Object System.Drawing.Font("Microsoft YaHei UI", 20, [System.Drawing.FontStyle]::Bold)
    Header  = New-Object System.Drawing.Font("Microsoft YaHei UI", 14, [System.Drawing.FontStyle]::Bold)
    Sub     = New-Object System.Drawing.Font("Microsoft YaHei UI", 11, [System.Drawing.FontStyle]::Regular)
    Body    = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Regular)
    Small   = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Regular)
    Mono    = New-Object System.Drawing.Font("Consolas", 9, [System.Drawing.FontStyle]::Regular)
}

# ============================================================
#  工具函数
# ============================================================

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$timestamp] [$Level] $Message"
    # PS2EXE 兼容：用 .NET 方法替代 Add-Content
    try { [System.IO.File]::AppendAllText($script:LogFile, "$line`r`n", [System.Text.Encoding]::UTF8) } catch {}
    # 同时输出到 GUI 日志（必须检查 IsHandleCreated，否则 PS2EXE 启动时崩溃）
    if ($script:LogTextBox -and -not $script:LogTextBox.IsDisposed -and $script:LogTextBox.IsHandleCreated) {
        $color = switch ($Level) {
            "ERROR"   { $Theme.Error }
            "WARN"    { $Theme.Warning }
            "SUCCESS" { $Theme.Success }
            default   { $Theme.TextDim }
        }
        try {
            $script:LogTextBox.Invoke([Action]{
                $script:LogTextBox.SelectionStart = $script:LogTextBox.TextLength
                $script:LogTextBox.SelectionColor = $color
                $script:LogTextBox.AppendText("$line`n")
                $script:LogTextBox.ScrollToCaret()
                $script:LogTextBox.Update()
            })
        } catch {}
    }
}

# ============================================================
#  重定向控制台输出到 GUI 日志窗口（根治 PS2EXE 下弹窗与文字不可见问题）
#  当脚本模块调用 Write-Host 时，自动捕获并写入 GUI 操作日志，
#  同时防止 PS2EXE -noConsole 模式将 Write-Host 转换为阻断性的 MessageBox 弹窗。
# ============================================================
function Write-Host {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
        $Object,
        $ForegroundColor,
        $BackgroundColor,
        [switch]$NoNewline,
        $Separator
    )
    if ($null -eq $Object) { return }
    $text = if ($Object -is [string]) { $Object } else { ($Object | Out-String).TrimEnd("`r`n") }
    if ([string]::IsNullOrWhiteSpace($text)) { return }
    # 忽略纯控制台横线装饰（如连续10个以上的减号或等号），避免日志刷屏与弹窗
    if ($text -match '^[ \t]*[-=]{10,}[ \t]*$') { return }

    $level = "INFO"
    if ($ForegroundColor) {
        $c = $ForegroundColor.ToString()
        if ($c -match "Red") { $level = "ERROR" }
        elseif ($c -match "Yellow") { $level = "WARN" }
        elseif ($c -match "Green") { $level = "SUCCESS" }
    }
    Write-Log $text $level
}

function Read-Host {
    param([string]$Prompt)
    # GUI 环境下被调用的子脚本若有确认询问，自动确认 "Y"
    return "Y"
}

function Test-Administrator {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal(
        [Security.Principal.WindowsIdentity]::GetCurrent()
    )
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Get-FolderSize / Remove-FolderContent 统一由共享库 lib/Optimize.Core.ps1 提供（见上方加载段）

function Invoke-ScriptModule {
    param([string]$ScriptName)
    $scriptPath = Join-Path $script:ScriptsDir $ScriptName
    if (Test-Path $scriptPath) {
        Write-Log "执行模块: $ScriptName"
        & $scriptPath
        Write-Log "模块 $ScriptName 完成" "SUCCESS"
    } else {
        Write-Log "找不到模块文件: $scriptPath" "ERROR"
    }
}

# ============================================================
#  UI 辅助函数
# ============================================================
# 把 96 DPI 设计值换算成当前 DPI 下的像素值
function Get-UiPx {
    param([double]$Value)
    $scale = $script:UiScale
    if (-not $scale -or $scale -le 0) { $scale = 1.0 }
    return [int][math]::Round($Value * $scale)
}

# 表格单元格可用的文本宽度（像素）。
# 页面构建时表格还没挂到窗体上，拿不到最终列宽；这里按最小窗口下最保守的
# 列宽估算（Fill 列实际宽度约为 760*scale*0.60*权重），保证任意窗口/DPI 下都不越界。
function Get-GridTextBudget {
    param([int]$FillWeight, [int]$TotalWeight, [double]$Factor = 0.60, [int]$Padding = 28)
    if ($FillWeight -le 0 -or $TotalWeight -le 0) { return 0 }
    $scale = $script:UiScale
    if (-not $scale -or $scale -le 0) { $scale = 1.0 }
    $physical = 760.0 * $scale * $Factor * ($FillWeight / [double]$TotalWeight)
    return [int][math]::Max(24, $physical - ($Padding * $scale))
}

# 按像素宽度截断文本，超出部分用省略号收尾（完整文本由悬停提示展示）
function Get-UiEllipsisText {
    param([string]$Text, $Font, [int]$MaxWidth)
    if ([string]::IsNullOrEmpty($Text) -or $null -eq $Font -or $MaxWidth -le 0) { return $Text }
    $flags = [System.Windows.Forms.TextFormatFlags]::SingleLine -bor [System.Windows.Forms.TextFormatFlags]::NoPadding
    $probe = New-Object System.Drawing.Size(0, 0)
    $full = [System.Windows.Forms.TextRenderer]::MeasureText($Text, $Font, $probe, $flags).Width
    if ($full -le $MaxWidth) { return $Text }
    $ellipsis = [string][char]0x2026
    $lo = 0
    $hi = $Text.Length - 1
    while ($lo -lt $hi) {
        $mid = [int][math]::Ceiling(($lo + $hi) / 2)
        $cand = $Text.Substring(0, $mid) + $ellipsis
        $w = [System.Windows.Forms.TextRenderer]::MeasureText($cand, $Font, $probe, $flags).Width
        if ($w -le $MaxWidth) { $lo = $mid } else { $hi = $mid - 1 }
    }
    if ($lo -le 0) { return $ellipsis }
    return $Text.Substring(0, $lo).TrimEnd() + $ellipsis
}

# 给表格挂悬停提示：被截断的单元格显示完整文本。
# 注意：DataGridViewCellStyle 没有 ToolTipText 属性（在 CellFormatting 里写 $e.CellStyle.ToolTipText 会抛异常），
# 必须走 CellToolTipTextNeeded 事件参数。
function Enable-GridCellTips {
    param($Grid, [hashtable]$FullTextMap)
    if ($null -eq $Grid -or $null -eq $FullTextMap) { return }
    # 事件处理脚本块不会保留函数局部变量（局部作用域随函数返回销毁），
    # 必须把完整文本表放到脚本作用域，表格释放时再清理。
    if ($null -eq $script:GridTipMaps) { $script:GridTipMaps = @{} }
    foreach ($k in @($script:GridTipMaps.Keys)) {
        if ($null -eq $k -or $k.IsDisposed) { $script:GridTipMaps.Remove($k) }
    }
    $script:GridTipMaps[$Grid] = $FullTextMap
    $Grid.Add_Disposed({
        param($s, $e)
        try { $script:GridTipMaps.Remove($s) } catch { }
    })
    $Grid.Add_CellToolTipTextNeeded({
        param($Sender, $e)
        if ($null -eq $e -or $e.RowIndex -lt 0 -or $e.ColumnIndex -lt 0) { return }
        try {
            $map = $script:GridTipMaps[$Sender]
            if ($null -eq $map) { return }
            $col = $Sender.Columns[$e.ColumnIndex]
            $texts = $map[[string]$col.Name]
            if ($null -eq $texts) { $texts = $map[[string]$col.HeaderText] }
            if ($null -eq $texts) { return }
            $list = @($texts)
            if ($e.RowIndex -ge $list.Count) { return }
            $full = [string]$list[$e.RowIndex]
            if ([string]::IsNullOrEmpty($full)) { return }
            $shown = [string]$Sender.Rows[$e.RowIndex].Cells[$e.ColumnIndex].Value
            if ($full -ne $shown) { $e.ToolTipText = $full }
        } catch {
            # 悬停提示属于增强功能，任何异常都不应影响主界面
        }
    })
}

function New-Label {
    param([string]$Text, [int]$X, [int]$Y, [int]$W=200, [int]$H=24, $Font=$null, $Color=$null)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point([int]$X, [int]$Y)
    $lbl.Size = New-Object System.Drawing.Size([int]$W, [int]$H)
    $lbl.Text = $Text
    $lbl.Font = if ($Font) { $Font } else { $Fonts.Body }
    $lbl.ForeColor = if ($Color) { $Color } else { $Theme.TextMain }
    $lbl.BackColor = [System.Drawing.Color]::Transparent
    $lbl.AutoEllipsis = $true

    $hasNewline = ($Text -match "`n")

    if ($W -ge 500) {
        if ($hasNewline) {
            # 含换行：按实际行数自动计算高度，避免第二行被裁切
            $lbl.AutoSize = $true
            $lbl.AutoEllipsis = $false
            $lbl.MaximumSize = New-Object System.Drawing.Size([int]$W, 0)
            $lbl.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
        } else {
            # 宽 Label（描述/说明类，单行）跟随父容器宽度自适应
            # 避免窗口拉窄时被右侧裁切，也不会被不当地横向拉伸
            $lbl.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
            $lbl.AutoSize = $false
            # 高度 0 表示不限，让其按内容自动纵向扩展
            $lbl.MaximumSize = New-Object System.Drawing.Size(0, 0)
        }
    } elseif ($hasNewline) {
        # 窄 Label 但含换行：同样自动高度
        $lbl.AutoSize = $true
        $lbl.AutoEllipsis = $false
        $lbl.MaximumSize = New-Object System.Drawing.Size([int]$W, 0)
    }
    return $lbl
}

function New-Button {
    param([string]$Text, [int]$X, [int]$Y, [int]$W=160, [int]$H=40, $Color=$null, [int]$FontSize=10)
    $btn = New-Object System.Windows.Forms.Button
    $btn.Location = New-Object System.Drawing.Point([int]$X, [int]$Y)
    $btn.Size = New-Object System.Drawing.Size([int]$W, [int]$H)
    $btn.Text = $Text
    $btn.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", $FontSize, [System.Drawing.FontStyle]::Bold)
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.FlatAppearance.MouseOverBackColor = $Theme.AccentHover
    $btn.BackColor = if ($Color) { $Color } else { $Theme.Accent }
    # 浅色主题下强调色/彩色按钮一律用白字，保持与 WebUI .btn 一致的对比度
    $btn.ForeColor = $Theme.ButtonText
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btn.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    return $btn
}

function New-SideButton {
    param([string]$Text, [int]$Y)
    $btn = New-Object System.Windows.Forms.Button
    $btn.Location = New-Object System.Drawing.Point(0, [int]$Y)
    $btn.Size = New-Object System.Drawing.Size(230, 40)
    $btn.Text = "  $Text"
    $btn.Font = $Fonts.Sub
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.FlatAppearance.MouseOverBackColor = $Theme.SideHover
    $btn.BackColor = $Theme.BgDark
    $btn.ForeColor = $Theme.TextDim
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btn.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $btn.Padding = New-Object System.Windows.Forms.Padding(20, 0, 0, 0)
    return $btn
}

function New-Card {
    param([int]$X, [int]$Y, [int]$W, [int]$H, [string]$Title, [string]$Desc)
    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point([int]$X, [int]$Y)
    $card.Size = New-Object System.Drawing.Size([int]$W, [int]$H)
    $card.BackColor = $Theme.BgCard

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Location = New-Object System.Drawing.Point(16, 12)
    $lblTitle.Size = New-Object System.Drawing.Size([int]($W - 32), 28)
    $lblTitle.Text = $Title
    $lblTitle.Font = $Fonts.Header
    $lblTitle.ForeColor = $Theme.TextMain
    $lblTitle.BackColor = [System.Drawing.Color]::Transparent
    $card.Controls.Add($lblTitle)

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Location = New-Object System.Drawing.Point(16, 42)
    $lblDesc.Size = New-Object System.Drawing.Size([int]($W - 32), [int]($H - 58))
    $lblDesc.Text = $Desc
    $lblDesc.Font = $Fonts.Body
    $lblDesc.ForeColor = $Theme.TextDim
    $lblDesc.BackColor = [System.Drawing.Color]::Transparent
    $card.Controls.Add($lblDesc)

    return $card
}

# ============================================================
#  DPI 缩放：把 96 DPI 下写死的像素尺寸整体放大到实际 DPI
#  字体用 point 定义，会随 DPI 变大；若控件仍按 96 DPI 的像素摆位，
#  文字就会被固定高度裁切、控件互相覆盖（125%/150% 下的主要故障）。
# ============================================================
$script:UiScaledControls = @{}

function Expand-UiControl {
    param($Control, [double]$Scale = 1.0)
    if ($null -eq $Control) { return }
    if ($script:UiScaledControls.ContainsKey($Control)) { return }
    $script:UiScaledControls[$Control] = $true
    if ($Scale -le 1.0001) { return }

    try {
        if ($Control -is [System.Windows.Forms.Form]) {
            # 主窗体：放大初始尺寸，但不能超出屏幕工作区
            $maxW = 0
            $maxH = 0
            try {
                $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
                $maxW = [int][math]::Floor($wa.Width * 0.96)
                $maxH = [int][math]::Floor($wa.Height * 0.96)
            } catch { }
            $newW = [int][math]::Round($Control.Width * $Scale)
            $newH = [int][math]::Round($Control.Height * $Scale)
            if ($maxW -gt 0 -and $newW -gt $maxW) { $newW = $maxW }
            if ($maxH -gt 0 -and $newH -gt $maxH) { $newH = $maxH }
            $Control.Size = New-Object System.Drawing.Size($newW, $newH)
            $minSize = $Control.MinimumSize
            if ($minSize.Width -gt 0 -or $minSize.Height -gt 0) {
                $minW = [int][math]::Round($minSize.Width * $Scale)
                $minH = [int][math]::Round($minSize.Height * $Scale)
                if ($minW -gt $newW) { $minW = $newW }
                if ($minH -gt $newH) { $minH = $newH }
                $Control.MinimumSize = New-Object System.Drawing.Size($minW, $minH)
            }
            return
        }

        $dock = [System.Windows.Forms.DockStyle]::None
        try { $dock = $Control.Dock } catch { }

        $loc = $Control.Location
        $size = $Control.Size
        if ($dock -eq [System.Windows.Forms.DockStyle]::None) {
            $Control.Location = New-Object System.Drawing.Point(
                [int][math]::Round($loc.X * $Scale),
                [int][math]::Round($loc.Y * $Scale))
        }

        # AutoSize 的 Label 高度由内容决定，再改 Size 会被 WinForms 覆盖，只挪位置即可
        $resize = $true
        if ($Control -is [System.Windows.Forms.Label] -and $Control.AutoSize) { $resize = $false }

        if ($resize -and $dock -ne [System.Windows.Forms.DockStyle]::Fill) {
            $newW = $size.Width
            $newH = $size.Height
            if ($dock -eq [System.Windows.Forms.DockStyle]::Top -or $dock -eq [System.Windows.Forms.DockStyle]::Bottom) {
                $newH = [int][math]::Round($size.Height * $Scale)
            } elseif ($dock -eq [System.Windows.Forms.DockStyle]::Left -or $dock -eq [System.Windows.Forms.DockStyle]::Right) {
                $newW = [int][math]::Round($size.Width * $Scale)
            } else {
                $newW = [int][math]::Round($size.Width * $Scale)
                $newH = [int][math]::Round($size.Height * $Scale)
            }
            if ($newW -ne $size.Width -or $newH -ne $size.Height) {
                $Control.Size = New-Object System.Drawing.Size($newW, $newH)
            }
        }

        # 内边距 / 外边距
        $pad = $Control.Padding
        if ($pad.Left -ne 0 -or $pad.Top -ne 0 -or $pad.Right -ne 0 -or $pad.Bottom -ne 0) {
            $Control.Padding = New-Object System.Windows.Forms.Padding(
                [int][math]::Round($pad.Left * $Scale),
                [int][math]::Round($pad.Top * $Scale),
                [int][math]::Round($pad.Right * $Scale),
                [int][math]::Round($pad.Bottom * $Scale))
        }
        $margin = $Control.Margin
        if ($margin.Left -ne 0 -or $margin.Top -ne 0 -or $margin.Right -ne 0 -or $margin.Bottom -ne 0) {
            $Control.Margin = New-Object System.Windows.Forms.Padding(
                [int][math]::Round($margin.Left * $Scale),
                [int][math]::Round($margin.Top * $Scale),
                [int][math]::Round($margin.Right * $Scale),
                [int][math]::Round($margin.Bottom * $Scale))
        }

        # 自动换行 Label 的最大宽度
        $maxSize = $Control.MaximumSize
        if ($maxSize.Width -gt 0 -or $maxSize.Height -gt 0) {
            $maxW2 = if ($maxSize.Width -gt 0) { [int][math]::Round($maxSize.Width * $Scale) } else { 0 }
            $maxH2 = if ($maxSize.Height -gt 0) { [int][math]::Round($maxSize.Height * $Scale) } else { 0 }
            $Control.MaximumSize = New-Object System.Drawing.Size($maxW2, $maxH2)
        }

        # 可滚动容器的虚拟内容高度（侧边栏导航）
        if ($Control -is [System.Windows.Forms.Panel] -and $Control.AutoScroll) {
            $asm = $Control.AutoScrollMinSize
            if ($asm.Width -gt 0 -or $asm.Height -gt 0) {
                $Control.AutoScrollMinSize = New-Object System.Drawing.Size(
                    $(if ($asm.Width -gt 0) { [int][math]::Round($asm.Width * $Scale) } else { 0 }),
                    $(if ($asm.Height -gt 0) { [int][math]::Round($asm.Height * $Scale) } else { 0 }))
            }
        }

        # 表格布局的绝对行列宽高
        if ($Control -is [System.Windows.Forms.TableLayoutPanel]) {
            foreach ($col in $Control.ColumnStyles) {
                if ($col.SizeType -eq [System.Windows.Forms.SizeType]::Absolute -and $col.Width -gt 0) {
                    $col.Width = [float][math]::Round($col.Width * $Scale)
                }
            }
            foreach ($row in $Control.RowStyles) {
                if ($row.SizeType -eq [System.Windows.Forms.SizeType]::Absolute -and $row.Height -gt 0) {
                    $row.Height = [float][math]::Round($row.Height * $Scale)
                }
            }
        }

        # 分隔条与两个面板的最小尺寸（不碰 SplitterDistance，避免构造期越界）
        if ($Control -is [System.Windows.Forms.SplitContainer]) {
            $Control.SplitterWidth = [int][math]::Max(1, [math]::Round($Control.SplitterWidth * $Scale))
            if ($Control.Panel1MinSize -gt 0) { $Control.Panel1MinSize = [int][math]::Round($Control.Panel1MinSize * $Scale) }
            if ($Control.Panel2MinSize -gt 0) { $Control.Panel2MinSize = [int][math]::Round($Control.Panel2MinSize * $Scale) }
        }

        # 表格的表头/行高是固定像素，不随字体放大 -> 150% 下表头文字会被裁掉一半
        if ($Control -is [System.Windows.Forms.DataGridView]) {
            try {
                $hdrFont = $Control.ColumnHeadersDefaultCellStyle.Font
                if ($null -eq $hdrFont) { $hdrFont = $Control.Font }
                $hdrNeed = [System.Windows.Forms.TextRenderer]::MeasureText('名称Ag', $hdrFont).Height +
                    [int][math]::Round(10 * $Scale)
                $hdrH = [int][math]::Round($Control.ColumnHeadersHeight * $Scale)
                if ($hdrNeed -gt $hdrH) { $hdrH = $hdrNeed }
                $Control.ColumnHeadersHeightSizeMode = [System.Windows.Forms.DataGridViewColumnHeadersHeightSizeMode]::DisableResizing
                $Control.ColumnHeadersHeight = $hdrH
                $rowH = [int][math]::Round($Control.RowTemplate.Height * $Scale)
                if ($rowH -gt 0) {
                    $rowFont = $Control.DefaultCellStyle.Font
                    if ($null -eq $rowFont) { $rowFont = $Control.Font }
                    $rowNeed = [System.Windows.Forms.TextRenderer]::MeasureText('国Ag', $rowFont).Height +
                        [int][math]::Round(10 * $Scale)
                    if ($rowNeed -gt $rowH) { $rowH = $rowNeed }
                    $Control.RowTemplate.Height = $rowH
                    foreach ($row in $Control.Rows) {
                        try { $row.Height = $rowH } catch { }
                    }
                }
            } catch { }
        }
    } catch { }
}

function Invoke-UiScalePass {
    param($Root, [double]$Scale = 0)
    if ($null -eq $Root) { return }
    if ($Scale -le 0) { $Scale = $script:UiScale }
    if ($Scale -le 1.0001) { return }
    try {
        $stack = New-Object System.Collections.Stack
        $stack.Push($Root)
        while ($stack.Count -gt 0) {
            $ctrl = $stack.Pop()
            Expand-UiControl -Control $ctrl -Scale $Scale
            try {
                foreach ($child in @($ctrl.Controls)) { $stack.Push($child) }
            } catch { }
        }
        $Root.PerformLayout()
    } catch { }
}

# ============================================================
#  管理员权限检查
# ============================================================
# 离屏渲染模式：通过命令行参数开启（UAC 提权会丢失调用方环境变量，
# 因此已编译 EXE 必须用参数而不是 $env: 传递渲染目录）
$script:HeadlessRender = ($env:PCOPT_HEADLESS_RENDER -eq "1")
$script:RenderOutDir = $env:PCOPT_RENDER_OUT
if ($args) {
    for ($argIndex = 0; $argIndex -lt $args.Count; $argIndex++) {
        $currentArg = [string]$args[$argIndex]
        if ($currentArg -eq "-HeadlessRender") {
            $script:HeadlessRender = $true
        } elseif ($currentArg -like "-RenderOut=*") {
            $script:RenderOutDir = $currentArg.Substring("-RenderOut=".Length)
        } elseif ($currentArg -eq "-RenderOut" -and ($argIndex + 1) -lt $args.Count) {
            $script:RenderOutDir = [string]$args[$argIndex + 1]
            $argIndex++
        }
    }
}
if ($script:HeadlessRender) { $env:PCOPT_HEADLESS_RENDER = "1" }
if ($script:RenderOutDir) { $env:PCOPT_RENDER_OUT = $script:RenderOutDir }

# 隐藏宿主控制台黑窗口（pwsh 托管 GUI 时会多出一个空白控制台，关掉它 GUI 也会退出）。
# 只在控制台仅属于本进程时隐藏（GetConsoleProcessList <= 1）：
# 从已有终端里手动运行 .\OptimizeGUI.ps1 时控制台还属于父 shell，不动用户的终端。
if (-not $script:HeadlessRender) {
    try {
        if (-not ("PCOpt.ConsoleNative" -as [type])) {
            Add-Type -Namespace PCOpt -Name ConsoleNative -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern System.IntPtr GetConsoleWindow();
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern uint GetConsoleProcessList(uint[] processList, uint processCount);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@ -ErrorAction Stop
        }
        $hCon = [PCOpt.ConsoleNative]::GetConsoleWindow()
        if ($hCon -ne [System.IntPtr]::Zero) {
            $conProcs = New-Object 'uint32[]' 8
            $conCount = [PCOpt.ConsoleNative]::GetConsoleProcessList($conProcs, 8)
            if ($conCount -le 1) { [void][PCOpt.ConsoleNative]::ShowWindow($hCon, 0) }
        }
    } catch { }
}

if (-not (Test-Administrator) -and -not $script:HeadlessRender) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'pwsh.exe'
    if (-not (Get-Command pwsh.exe -ErrorAction SilentlyContinue)) { $psi.FileName = 'powershell.exe' }
    # 提权重启同样隐藏控制台，否则管理员 pwsh 会留下一个空白黑窗口
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $MyInvocation.MyCommand.Path + '"'
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $psi.Verb = 'RunAs'
    $psi.WorkingDirectory = $script:ProjectRoot
    $psi.UseShellExecute = $true
    try {
        $elevated = [System.Diagnostics.Process]::Start($psi)
        if ($elevated -and -not $elevated.HasExited) {
            exit 0
        }
    } catch {
    }
    [System.Windows.Forms.MessageBox]::Show(
        "需要管理员权限才能运行此程序！`n`n请右键以管理员身份运行 PowerShell。`n然后执行: .\OptimizeGUI.ps1",
        "权限不足",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    )
    exit 1
}

# ============================================================
#  创建主窗体
# ============================================================
$MainForm = New-Object System.Windows.Forms.Form
$MainForm.Text = "PC-Optimizer-7thGen  v$($script:Version)"
$MainForm.Size = New-Object System.Drawing.Size(1024, 720)
$MainForm.MinimumSize = New-Object System.Drawing.Size(900, 640)
$MainForm.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$MainForm.BackColor = $Theme.BgDark
$MainForm.ForeColor = $Theme.TextMain
$MainForm.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
$MainForm.Font = $Fonts.Body
$MainForm.Icon = $null
# 缩放由 Expand-UiControl 统一处理，禁用 WinForms 自己的自动缩放以免二次放大
$MainForm.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None

# ============================================================
#  主布局：TableLayoutPanel（根除 Dock Z-Order 遮挡问题）
#  WinUI 原则：导航面板与内容面板使用明确的列分隔，不依赖 Dock 顺序
# ============================================================
$mainLayout = New-Object System.Windows.Forms.TableLayoutPanel
$mainLayout.Dock = [System.Windows.Forms.DockStyle]::Fill
$mainLayout.ColumnCount = 2
$mainLayout.RowCount = 1
# 注意：ColumnStyles.Add() 返回插入索引(int)，必须抑制，否则脚本顶层会向管道输出 "0"/"1"
[void]$mainLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 230)))
[void]$mainLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$mainLayout.BackColor = $Theme.BgDark
$mainLayout.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
$MainForm.Controls.Add($mainLayout)

# ============================================================
#  侧边栏面板
# ============================================================
$sidePanel = New-Object System.Windows.Forms.Panel
$sidePanel.Dock = [System.Windows.Forms.DockStyle]::Fill
$sidePanel.BackColor = $Theme.BgDark
$sidePanel.AutoScroll = $true
$sidePanel.AutoScrollMinSize = New-Object System.Drawing.Size(0, 650)
$mainLayout.Controls.Add($sidePanel, 0, 0)

# 侧边栏 Logo
$lblLogo = New-Object System.Windows.Forms.Label
$lblLogo.Location = New-Object System.Drawing.Point(0, 16)
$lblLogo.Size = New-Object System.Drawing.Size(230, 36)
$lblLogo.Text = "  PC OPTIMIZER"
$lblLogo.Font = $Fonts.Header
$lblLogo.ForeColor = $Theme.Accent
$lblLogo.BackColor = $Theme.BgDark
$lblLogo.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$sidePanel.Controls.Add($lblLogo)

$lblSubtitle = New-Object System.Windows.Forms.Label
$lblSubtitle.Location = New-Object System.Drawing.Point(0, 54)
$lblSubtitle.Size = New-Object System.Drawing.Size(230, 18)
$lblSubtitle.Text = "  7代老电脑优化 | Michaelqiu 出品"
$lblSubtitle.Font = $Fonts.Small
$lblSubtitle.ForeColor = $Theme.TextDim
$lblSubtitle.BackColor = $Theme.BgDark
$sidePanel.Controls.Add($lblSubtitle)

# 分隔线
$sepLine = New-Object System.Windows.Forms.Panel
$sepLine.Location = New-Object System.Drawing.Point(20, 78)
$sepLine.Size = New-Object System.Drawing.Size(180, 2)
$sepLine.BackColor = $Theme.BgPanel
$sidePanel.Controls.Add($sepLine)

# 侧边栏按钮（高度40，间距3；13 个按钮共 559px，从 Y=88 到 Y=644）
# 几何值收紧是为了让第 13 项「关于」也留在 720px 窗口首屏内（sidePanel.AutoScrollMinSize=680），
# 否则加「一键向导」后最后一项要滚动才看得见。
$script:NavButtons = @{}
$btnY = 88
$btnH = 40
$btnGap = 3
$navItems = @(
    @{Key="Dashboard"; Text="系统仪表盘"}
    @{Key="Guided";    Text="一键向导"}
    @{Key="Health";    Text="系统体检"}
    @{Key="Clean";     Text="垃圾清理"}
    @{Key="Services";  Text="服务优化"}
    @{Key="Startup";   Text="启动项"}
    @{Key="Visual";    Text="视觉效果"}
    @{Key="Power";     Text="电源计划"}
    @{Key="Disk";      Text="磁盘优化"}
    @{Key="Network";   Text="网络优化"}
    @{Key="Backup";    Text="备份恢复"}
    @{Key="Update";    Text="更新与功能"}
    @{Key="About";     Text="关于"}
)
foreach ($item in $navItems) {
    $item.Y = $btnY
    $btnY += $btnH + $btnGap
}

foreach ($item in $navItems) {
    $btn = New-SideButton $item.Text $item.Y
    $btn.Tag = $item.Key
    $btn.Add_Click({
        param($s, $e)
        foreach ($k in $script:NavButtons.Keys) {
            $script:NavButtons[$k].BackColor = $Theme.BgDark
            $script:NavButtons[$k].ForeColor = $Theme.TextDim
        }
        $s.BackColor = $Theme.Accent
        $s.ForeColor = $Theme.ButtonText
        $key = $s.Tag
        foreach ($pn in $script:Pages.Keys) {
            $script:Pages[$pn].Visible = ($pn -eq $key)
        }
        $script:CurrentPage = $key
        # 切换到目标页面时重置其滚动位置，避免残留偏移导致内容被裁
        $script:Pages[$key].AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
        # 更新顶部标题
        if ($script:HeaderTitles.ContainsKey($key)) {
            $script:HeaderLabel.Text = $script:HeaderTitles[$key]
        }
    })
    $script:NavButtons[$item.Key] = $btn
    $sidePanel.Controls.Add($btn)
}

# 切换到指定页面（供页面内按钮调用，避免侧边栏按钮与页面逻辑各写一份）
function Switch-ToPage {
    param([string]$Key)
    if (-not $script:Pages.ContainsKey($Key)) { return }
    foreach ($k in $script:NavButtons.Keys) {
        $script:NavButtons[$k].BackColor = $Theme.BgDark
        $script:NavButtons[$k].ForeColor = $Theme.TextDim
    }
    if ($script:NavButtons.ContainsKey($Key)) {
        $script:NavButtons[$Key].BackColor = $Theme.Accent
        $script:NavButtons[$Key].ForeColor = $Theme.ButtonText
    }
    foreach ($pn in $script:Pages.Keys) {
        $script:Pages[$pn].Visible = ($pn -eq $Key)
    }
    $script:CurrentPage = $Key
    $script:Pages[$Key].AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
    if ($script:HeaderTitles.ContainsKey($Key)) {
        $script:HeaderLabel.Text = $script:HeaderTitles[$Key]
    }
}

# 默认选中仪表盘
$script:NavButtons["Dashboard"].BackColor = $Theme.Accent
$script:NavButtons["Dashboard"].ForeColor = $Theme.ButtonText

# ============================================================
#  内容区域（右侧主面板）— 用 SplitContainer 上下分区，根除遮挡
#  Panel1（上）: 页面区（标题栏 + 页面宿主），自动占满剩余空间
#  Panel2（下）: 日志面板（固定 140px），与页面区完全独立、互不重叠
# ============================================================
$contentPanel = New-Object System.Windows.Forms.SplitContainer
$contentPanel.Orientation = [System.Windows.Forms.Orientation]::Horizontal
$contentPanel.Dock = [System.Windows.Forms.DockStyle]::Fill
$contentPanel.BackColor = $Theme.BgDark
$contentPanel.SplitterWidth = 1
$contentPanel.Panel1.BackColor = [System.Drawing.Color]::Transparent
$contentPanel.Panel2.BackColor = $Theme.BgDark
$contentPanel.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel2
$contentPanel.Panel2MinSize = 140
# 不手动设 SplitterDistance（避免构造期宽度未定导致越界异常），
# 依赖 FixedPanel=Panel2 + Panel2MinSize=140 让日志面板固定 140px、页面区占满剩余空间
$mainLayout.Controls.Add($contentPanel, 1, 0)

# 页面容器（分层：顶部标题栏 + 页面宿主，互不重叠，避免遮挡页面内容）
$pageContainer = New-Object System.Windows.Forms.Panel
# 在 SplitContainer.Panel1 中 Dock=Fill，占满页面区（已与底部日志 Panel2 完全独立）
$pageContainer.BackColor = [System.Drawing.Color]::Transparent
$pageContainer.Dock = [System.Windows.Forms.DockStyle]::Fill
$contentPanel.Panel1.Controls.Add($pageContainer)

# 顶部标题栏（常驻 pageContainer 顶部；pagesHost 后添加 Dock=Fill 会自动避让到其下方）
# 只创建一次 headerPanel，避免重复创建导致两个 Dock=Top 控件堆叠占用 100px 顶部空间（视觉上形成空色块）
$headerPanel = New-Object System.Windows.Forms.Panel
$headerPanel.Location = New-Object System.Drawing.Point(0, 0)
$headerPanel.Size = New-Object System.Drawing.Size(804, 50)
$headerPanel.BackColor = $Theme.BgPanel
$headerPanel.Dock = [System.Windows.Forms.DockStyle]::Top
$pageContainer.Controls.Add($headerPanel)

$lblHeader = New-Object System.Windows.Forms.Label
$lblHeader.Location = New-Object System.Drawing.Point(20, 0)
$lblHeader.Size = New-Object System.Drawing.Size(400, 50)
$lblHeader.Text = "系统仪表盘"
$lblHeader.Font = $Fonts.Header
$lblHeader.ForeColor = $Theme.TextBright
$lblHeader.BackColor = $Theme.BgPanel
$lblHeader.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$headerPanel.Controls.Add($lblHeader)

$lblAuthorHeader = New-Object System.Windows.Forms.Label
$lblAuthorHeader.Location = New-Object System.Drawing.Point(420, 0)
$lblAuthorHeader.Size = New-Object System.Drawing.Size(360, 50)
$lblAuthorHeader.Text = "Michaelqiu 出品"
$lblAuthorHeader.Font = $Fonts.Small
$lblAuthorHeader.ForeColor = $Theme.TextDim
$lblAuthorHeader.BackColor = $Theme.BgPanel
$lblAuthorHeader.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblAuthorHeader.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
$headerPanel.Controls.Add($lblAuthorHeader)

# 页面宿主（位于标题栏之下，承载所有页面；Dock=Fill 在 headerPanel 之后添加，自动避让到其下方）
$pagesHost = New-Object System.Windows.Forms.Panel
$pagesHost.BackColor = [System.Drawing.Color]::Transparent
$pagesHost.Dock = [System.Windows.Forms.DockStyle]::Fill
$pageContainer.Controls.Add($pagesHost)

# ============================================================
#  页面集合
# ============================================================
$script:Pages = @{}

# ============================================================
#  加载共享核心库 lib/Optimize.Core.ps1
#  开发模式 dot-source；编译模式 lib 已由 Build-EXE 内联，路径不存在时自动跳过
# ============================================================
$coreLib = Join-Path $script:ProjectRoot "lib\Optimize.Core.ps1"
if (Test-Path $coreLib) { . $coreLib }
# 版本号单一来源：运行时从 config/optimization.json 读取（回退保留 $script:Version 初值）
if (Get-Command Get-OptVersion -ErrorAction SilentlyContinue) {
    $script:Version = Get-OptVersion
    if ($MainForm) { $MainForm.Text = "PC-Optimizer-7thGen  v$($script:Version)" }
}
# 兜底：共享库异常不可用时提供最小实现，避免 Get-FolderSize 未定义导致崩溃
if (-not (Get-Command Get-FolderSize -ErrorAction SilentlyContinue)) {
    function Get-FolderSize {
        param([string]$Path)
        if ([string]::IsNullOrWhiteSpace($Path)) { return 0 }
        try {
            if (-not (Test-Path -LiteralPath $Path)) { return 0 }
            $s = (Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue |
                  Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
            if ($null -eq $s) { return 0 }
            return [double]$s
        } catch { return 0 }
    }
}

# ============================================================
#  加载页面函数（开发模式 dot-source；编译模式函数已内联，自动跳过）
# ============================================================
# 注意：Build-EXE.ps1 依赖下面的 #region/#endregion 标记来剥离本段，
# 请勿删除或修改标记名称（标记内注释文字可随意修改）。
#region GUI-PAGE-LOADER
$pageLoader = @(
    "gui/pages/Dashboard.ps1", "gui/pages/Clean.ps1", "gui/pages/Services.ps1",
    "gui/pages/Startup.ps1", "gui/pages/Visual.ps1", "gui/pages/Power.ps1",
    "gui/pages/Disk.ps1", "gui/pages/Network.ps1", "gui/pages/Backup.ps1",
    "gui/pages/Update.ps1", "gui/pages/About.ps1", "gui/pages/Health.ps1", "gui/UpdateCheck.ps1",
    "gui/pages/Guided.ps1", "gui/pages/GuidedActions.ps1"
)
foreach ($pf in $pageLoader) {
    $pfPath = Join-Path $script:ProjectRoot $pf
    if (Test-Path $pfPath) { . $pfPath }
}
#endregion


# --- 辅助：创建页面面板 ---
function New-Page {
    param([string]$Title)
    $page = New-Object System.Windows.Forms.Panel
    # 不设置 Dock，由 Reposition-PageControls 在 Resize/Shown 时按 pagesHost.ClientSize 主动定位 (0,0) 并铺满
    # （必须显式赋 Location+Size，否则页面将保持默认 (0,0,200,100)，所有页面会叠在 pagesHost 左上角遮挡标题栏）
    $page.AutoScroll = $true
    $page.AutoScrollMinSize = New-Object System.Drawing.Size(0, 0)
    $page.BackColor = [System.Drawing.Color]::Transparent
    $page.Visible = $false
    return $page
}

# ============================================================
#  页面 1: 系统仪表盘
# ============================================================
$pageDash = New-Page "Dashboard"
$script:Pages["Dashboard"] = $pageDash


# ============================================================
#  页面 2: 垃圾清理
# ============================================================
$pageClean = New-Page "Clean"
$script:Pages["Clean"] = $pageClean


# ============================================================
#  页面 3: 服务优化
# ============================================================
$pageSvc = New-Page "Services"
$script:Pages["Services"] = $pageSvc


# ============================================================
#  页面 4: 启动项
# ============================================================
$pageStartup = New-Page "Startup"
$script:Pages["Startup"] = $pageStartup


# ============================================================
#  页面 5: 视觉效果
# ============================================================
$pageVisual = New-Page "Visual"
$script:Pages["Visual"] = $pageVisual


# ============================================================
#  页面 6: 电源计划
# ============================================================
$pagePower = New-Page "Power"
$script:Pages["Power"] = $pagePower


# ============================================================
#  页面 7: 磁盘优化
# ============================================================
$pageDisk = New-Page "Disk"
$script:Pages["Disk"] = $pageDisk


# ============================================================
#  页面 8: 网络优化
# ============================================================
$pageNet = New-Page "Network"
$script:Pages["Network"] = $pageNet


# ============================================================
#  页面 9: 备份恢复
# ============================================================
$pageBackup = New-Page "Backup"
$script:Pages["Backup"] = $pageBackup


# ============================================================
#  页面 9.5: 更新与功能
# ============================================================
$pageUpdate = New-Page "Update"
$script:Pages["Update"] = $pageUpdate


# ============================================================
#  页面 10: 关于
# ============================================================
$pageAbout = New-Page "About"
$script:Pages["About"] = $pageAbout

# ============================================================
#  页面 11: 系统体检
# ============================================================
$pageHealth = New-Page "Health"
$script:Pages["Health"] = $pageHealth


# ============================================================
#  页面 12: 一键向导
# ============================================================
$pageGuided = New-Page "Guided"
$script:Pages["Guided"] = $pageGuided

# 一键向导页状态（由 gui/pages/Guided.ps1 与 GuidedActions.ps1 读写）
# 显式置空，避免首次进入向导页时读到上一轮残留或未定义变量
$script:GuidedPlan = $null
$script:GuidedBefore = $null
$script:GuidedAfter = $null
$script:GuidedBusy = $false
$script:GuidedBackBtn = $null



# ============================================================
#  日志面板
# ============================================================
$logSplit = New-Object System.Windows.Forms.SplitContainer
$logSplit.Dock = [System.Windows.Forms.DockStyle]::Fill
$logSplit.BackColor = $Theme.BgDark
$logSplit.SplitterWidth = 1
$logSplit.Panel1.BackColor = $Theme.BgDark
$logSplit.Panel2.BackColor = $Theme.BgDark
$logSplit.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel1
$logSplit.Panel1MinSize = 80
$logSplit.SplitterDistance = 80
# 日志面板放到 SplitContainer.Panel2（固定 140px），与页面区完全独立、互不遮挡
$contentPanel.Panel2.Controls.Add($logSplit)

# 日志标题
$lblLogTitle = New-Object System.Windows.Forms.Label
$lblLogTitle.Dock = [System.Windows.Forms.DockStyle]::Top
$lblLogTitle.Height = 24
$lblLogTitle.Text = "  操作日志"
$lblLogTitle.Font = $Fonts.Sub
$lblLogTitle.ForeColor = $Theme.Accent
$lblLogTitle.BackColor = $Theme.BgPanel
$logSplit.Panel1.Controls.Add($lblLogTitle)

# 清空日志按钮
$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Dock = [System.Windows.Forms.DockStyle]::Fill
$btnClearLog.Text = "清空"
$btnClearLog.Font = $Fonts.Small
$btnClearLog.ForeColor = $Theme.TextDim
$btnClearLog.BackColor = $Theme.BgPanel
$btnClearLog.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnClearLog.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnClearLog.Add_Click({
    $script:LogTextBox.Clear()
})
$logSplit.Panel1.Controls.Add($btnClearLog)

# 日志文本框
$script:LogTextBox = New-Object System.Windows.Forms.RichTextBox
$script:LogTextBox.Dock = [System.Windows.Forms.DockStyle]::Fill
$script:LogTextBox.BackColor = $Theme.BgCard
$script:LogTextBox.ForeColor = $Theme.TextDim
$script:LogTextBox.Font = $Fonts.Mono
$script:LogTextBox.ReadOnly = $true
$script:LogTextBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$script:LogTextBox.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical
$logSplit.Panel2.Controls.Add($script:LogTextBox)

# ============================================================
#  构建所有页面
# ============================================================
Build-Dashboard
Build-CleanPage
Build-ServicesPage
Build-StartupPage
Build-VisualPage
Build-PowerPage
Build-DiskPage
Build-NetworkPage
Build-BackupPage
Build-UpdatePage
Build-AboutPage
Build-HealthPage
Build-GuidedPage

# 将所有页面添加到页面宿主（pagesHost 位于标题栏之下、日志之上，互不遮挡）
foreach ($key in $script:Pages.Keys) {
    $pagesHost.Controls.Add($script:Pages[$key])
    $script:Pages[$key].Visible = ($key -eq "Dashboard")
}
$script:CurrentPage = "Dashboard"
$script:Pages["Dashboard"].BringToFront()

# 所有页面与控件建好后，统一按当前 DPI 放大固定像素尺寸
Invoke-UiScalePass -Root $MainForm

# ============================================================
#  侧边栏标题映射
# ============================================================
$script:HeaderTitles = @{
    "Dashboard" = "系统仪表盘"
    "Guided"    = "一键向导"
    "Health"    = "系统体检"
    "Clean"     = "垃圾清理"
    "Services"  = "服务优化"
    "Startup"   = "启动项管理"
    "Visual"    = "视觉效果"
    "Power"     = "电源计划"
    "Disk"      = "磁盘优化"
    "Network"   = "网络优化"
    "Backup"    = "备份恢复"
    "Update"    = "更新与功能"
    "About"     = "关于"
}
$script:HeaderLabel = $lblHeader

# ============================================================
#  启动
# ============================================================
Write-Log "===== PC-Optimizer-7thGen GUI v$Version 启动 ====="
Write-Log "GUI 已就绪，请选择左侧功能进行优化操作。"

# 主窗体 Resize 时强制所有页面按当前尺寸重排（让内容自适应、不被裁切）
function Reposition-PageControls {
    param($Page)
    if (-not $Page) { return }
    try {
        # 页面可能被动态重建（备份列表、启动项等），补一次增量缩放；已缩放过的控件会跳过
        Invoke-UiScalePass -Root $Page
        # 使用父容器（pagesHost）的实际客户区宽度，避免写死尺寸导致 ClientSize 失真
        $parentW = if ($Page.Parent) { $Page.Parent.ClientSize.Width } else { $Page.ClientSize.Width }
        $parentH = if ($Page.Parent) { $Page.Parent.ClientSize.Height } else { $Page.ClientSize.Height }
        # 先把页面本身定位到 (0,0) 并撑满整个 pagesHost —— 否则所有页面会保持默认 (0,0,200,100) 叠在 pagesHost 左上角
        if ($Page.Parent) {
            $Page.Location = New-Object System.Drawing.Point(0, 0)
            $Page.Size = New-Object System.Drawing.Size($parentW, $parentH)
        }
        $avail = [math]::Max((Get-UiPx 300), $parentW - (Get-UiPx 40))
        $maxW  = [math]::Min((Get-UiPx 760), $avail)
        foreach ($ctrl in $Page.Controls) {
            # 重排靠左的“宽”控件（卡片、宽 Label、列表等）
            if ($ctrl.Left -le (Get-UiPx 30) -and $ctrl.Width -ge (Get-UiPx 400)) {
                $ctrl.Width = $maxW
            }
        }
        # 双列卡片（Tag = col-left / col-right）：按可用宽度平分，避免右侧卡片在小窗口被裁掉
        $colLeft = @($Page.Controls | Where-Object { $_.Tag -eq 'col-left' })
        $colRight = @($Page.Controls | Where-Object { $_.Tag -eq 'col-right' })
        if ($colLeft.Count -gt 0 -and $colRight.Count -gt 0) {
            $gap = Get-UiPx 25
            $half = [int][math]::Floor(($maxW - $gap) / 2)
            if ($half -gt (Get-UiPx 200)) {
                $colLeft[0].Left = Get-UiPx 20
                $colLeft[0].Width = $half
                $colRight[0].Left = $colLeft[0].Left + $half + $gap
                $colRight[0].Width = $half
            }
        }
        # 右对齐控件（Tag = pin-right）：贴住当前可用宽度，避免被锚定推到可视区外
        foreach ($ctrl in $Page.Controls) {
            if ($ctrl.Tag -eq 'pin-right') {
                $ctrl.Left = [int][math]::Max((Get-UiPx 20), ($maxW + (Get-UiPx 20) - $ctrl.Width))
            }
        }
        # 计算内容总高（最底端控件的 Bottom + 边距），确保 AutoScroll 滚动条正确出现
        $maxBottom = 0
        foreach ($ctrl in $Page.Controls) {
            $bottom = $ctrl.Bottom
            if ($bottom -gt $maxBottom) { $maxBottom = $bottom }
        }
        # 内容总高 + 40 底部余量，作为 AutoScrollMinSize.Height，保证内容超出时一定显示滚动条
        $contentH = $maxBottom + (Get-UiPx 40)
        $Page.AutoScrollMinSize = New-Object System.Drawing.Size(0, [int]$contentH)
        # 重置滚动位置到顶部，避免切换页面后内容偏移导致顶部被裁
        $Page.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
        $Page.PerformLayout()
    } catch {}
}

$MainForm.Add_Resize({
    foreach ($key in $script:Pages.Keys) {
        Reposition-PageControls $script:Pages[$key]
    }
})

# 首次显示前按当前 ClientSize 重排（防止初始尺寸下被裁切）
foreach ($key in $script:Pages.Keys) {
    Reposition-PageControls $script:Pages[$key]
}

# 启动后后台自动检查程序本体更新（静默，仅发现新版本时提示）
$MainForm.Add_Shown({ Start-BackgroundUpdateCheck })

# 显示窗口
if ($script:HeadlessRender) {
    $MainForm.ShowInTaskbar = $false
    $MainForm.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $MainForm.Location = New-Object System.Drawing.Point(-4000, -4000)
    $MainForm.Visible = $true
    if ($script:Pages.ContainsKey("Dashboard")) {
        $script:Pages["Dashboard"].Visible = $true
        $script:Pages["Dashboard"].BringToFront()
    }
    [System.Windows.Forms.Application]::DoEvents()

    # 可选：把每个页面渲染成 PNG，用于对已编译 EXE 做真实的像素级回归验证
    # 用法：.\PC-Optimizer.exe -HeadlessRender -RenderOut "<目录>"
    # （脚本方式：$env:PCOPT_HEADLESS_RENDER="1"; $env:PCOPT_RENDER_OUT="<目录>"; .\OptimizeGUI.ps1）
    if ($script:RenderOutDir) {
        try {
            [System.IO.Directory]::CreateDirectory($script:RenderOutDir) | Out-Null
            foreach ($key in @($script:Pages.Keys)) {
                $renderPage = $script:Pages[$key]
                if (-not $renderPage) { continue }
                Write-Log "离屏渲染: $key 开始"
                $renderPage.Visible = $true
                $renderPage.BringToFront()
                [System.Windows.Forms.Application]::DoEvents()
                $bitmap = New-Object System.Drawing.Bitmap($renderPage.Width, $renderPage.Height)
                try {
                    $renderPage.DrawToBitmap($bitmap, (New-Object System.Drawing.Rectangle(0, 0, $renderPage.Width, $renderPage.Height)))
                    $pngPath = Join-Path $script:RenderOutDir ("{0}.png" -f $key)
                    $bitmap.Save($pngPath, [System.Drawing.Imaging.ImageFormat]::Png)
                } finally {
                    $bitmap.Dispose()
                }
                Write-Log "离屏渲染: $key 完成"
            }
            foreach ($key in @($script:Pages.Keys)) {
                $script:Pages[$key].Visible = ($key -eq "Dashboard")
            }
        } catch {
            Write-Log "离屏渲染失败: $($_.Exception.Message)"
        }
    }

    Write-Log "===== GUI 离屏渲染完成 ====="
    # 编译成 EXE 时消息循环不会随脚本返回而结束，必须显式退出进程；
    # 被 harness dot-source 时只 return，把控制权交回验证脚本继续做布局审计。
    # 注意：pwsh -File 下 GetEntryAssembly().Location 指向 pwsh.dll，不能用它判断，
    # 必须按当前进程名区分（ps2exe 产物进程名为 PC-Optimizer）。
    $procName = ''
    try { $procName = [string][System.Diagnostics.Process]::GetCurrentProcess().ProcessName } catch { }
    if ($procName -and $procName -notmatch '(?i)^(pwsh|powershell)$') {
        [System.Environment]::Exit(0)
    }
    return
}

$MainForm.ShowDialog() | Out-Null
Write-Log "===== GUI 退出 ====="

# 清理
$MainForm.Dispose()

function Build-AboutPage {
    $page = $script:Pages["About"]
    $page.Controls.Clear()

    $lblAboutTitle = New-Label "PC-Optimizer-7thGen" 20 30 760 36 $Fonts.Title $Theme.Accent
    $page.Controls.Add($lblAboutTitle)

    $lblVer = New-Label "版本 v$Version  |  Michaelqiu 出品" 20 72 760 24 $Fonts.Sub $Theme.TextDim
    $page.Controls.Add($lblVer)

    $aboutText = @"
专为老电脑设计
出品: Michaelqiu
兼容 Windows 7 / 8 / 10 / 11 (PS 2.0+)

功能特性:
  - 垃圾文件清理（临时文件、缓存、回收站等）
  - 服务优化（禁用遥测、Xbox、传感器等非必要服务）
  - 启动项管理（扫描注册表和启动文件夹）
  - 视觉效果优化（最佳性能/平衡/自定义）
  - 电源计划优化（高性能/卓越性能/平衡）
  - 磁盘优化（SSD TRIM / HDD 碎片整理 / 系统压缩）
  - 网络优化（DNS 设置 / TCP 调优 / RSS RSC）
  - 备份恢复（服务/启动项/电源计划备份）

Win7 兼容性:
  - 自动检测操作系统版本
  - PS 2.0 下回退到 Get-WmiObject
  - Win7 下用 netsh 替代 NetAdapter cmdlet
  - Win7 下用 schtasks 替代 ScheduledTask cmdlet
  - Win7 下用 COM 对象清空回收站

安全特性:
  - 所有操作前自动创建备份
  - 不修改系统核心文件
  - 不安装第三方软件
  - 操作日志记录在 optimize.log

使用提示:
  - 优化前建议先创建备份
  - 优化后重启电脑使更改生效
  - 笔记本电池模式建议使用平衡电源计划
"@ 

    $txtAbout = New-Object System.Windows.Forms.TextBox
    $txtAbout.Location = New-Object System.Drawing.Point(20, 120)
    $txtAbout.Size = New-Object System.Drawing.Size(760, 300)
    $txtAbout.Text = $aboutText
    $txtAbout.Font = $Fonts.Body
    $txtAbout.ForeColor = $Theme.TextMain
    $txtAbout.BackColor = $Theme.BgCard
    $txtAbout.Multiline = $true
    $txtAbout.ReadOnly = $true
    $txtAbout.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtAbout.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    # 只保留 Top|Left|Right：锚定 Bottom 会在 Reposition-PageControls 每次重排时把高度累加
    # （实测 420 -> 2183px），把下方按钮推到可视区外点不到。高度由固定值决定。
    $txtAbout.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $page.Controls.Add($txtAbout)

    # 检查更新按钮
    $btnCheckUpdate = New-Object System.Windows.Forms.Button
    $btnCheckUpdate.Text = "检查更新"
    $btnCheckUpdate.Location = New-Object System.Drawing.Point(20, 432)
    $btnCheckUpdate.Size = New-Object System.Drawing.Size(140, 36)
    $btnCheckUpdate.Font = $Fonts.Body
    $btnCheckUpdate.ForeColor = $Theme.ButtonText
    $btnCheckUpdate.BackColor = $Theme.Accent
    $btnCheckUpdate.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCheckUpdate.Cursor = [System.Windows.Forms.Cursors]::Hand
    # 必须带 Top：仅 Left 的控件会被页面 AutoScroll 复位推得逐次下移
    $btnCheckUpdate.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $btnCheckUpdate.Add_Click({
        $this.Enabled = $false
        $this.Text = "检查中..."
        [System.Windows.Forms.Application]::DoEvents()
        $release = Get-GitHubLatestRelease
        if ($null -eq $release) {
            [System.Windows.Forms.MessageBox]::Show("无法连接到更新服务器，请检查网络或稍后重试。详情见日志。", "检查失败", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        } else {
            Show-UpdatePrompt -Release $release
        }
        if ($script:MainForm -and -not $script:MainForm.IsDisposed) {
            $this.Enabled = $true
            $this.Text = "检查更新"
        }
    })
    $page.Controls.Add($btnCheckUpdate)

    # 立即更新：一键检查 + 自动下载安装（不打开网页）
    $btnAutoUpdate = New-Object System.Windows.Forms.Button
    $btnAutoUpdate.Text = "立即更新"
    $btnAutoUpdate.Location = New-Object System.Drawing.Point(170, 432)
    $btnAutoUpdate.Size = New-Object System.Drawing.Size(140, 36)
    $btnAutoUpdate.Font = $Fonts.Body
    $btnAutoUpdate.ForeColor = $Theme.ButtonText
    $btnAutoUpdate.BackColor = $Theme.Success
    $btnAutoUpdate.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnAutoUpdate.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnAutoUpdate.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $btnAutoUpdate.Add_Click({
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "将检查最新版本，并在发现新版本时自动下载安装（无需打开网页）。`n`n继续吗？",
            "立即更新",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $this.Enabled = $false
        $this.Text = "检查中..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $release = Get-GitHubLatestRelease
            if ($null -eq $release) {
                [System.Windows.Forms.MessageBox]::Show("无法连接到更新服务器，请检查网络或稍后重试。详情见日志。", "检查失败", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            } else {
                $latest = ([string]$release.tag_name) -replace '^v', ''
                $hasUpdate = $false
                try {
                    $hasUpdate = ([version]($latest -replace '[^\d.]', '')) -gt ([version]($script:Version -replace '[^\d.]', ''))
                } catch {
                    $hasUpdate = ($latest -ne $script:Version)
                }
                if ($hasUpdate) {
                    Invoke-AppAutoUpdate -Release $release
                } else {
                    [System.Windows.Forms.MessageBox]::Show("当前已是最新版本 ($($script:Version))。", "立即更新", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
                }
            }
        } catch {
            Write-Log "立即更新失败: $($_.Exception.Message)" "ERROR"
            [System.Windows.Forms.MessageBox]::Show("更新失败：$($_.Exception.Message)", "错误", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        } finally {
            if ($script:MainForm -and -not $script:MainForm.IsDisposed) {
                $this.Enabled = $true
                $this.Text = "立即更新"
            }
        }
    })
    $page.Controls.Add($btnAutoUpdate)
}

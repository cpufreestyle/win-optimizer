function Build-CleanPage {
    $page = $script:Pages["Clean"]
    # 重建页面时先停掉上一轮的后台体积统计，避免两个 Runspace 同时扫盘
    if (Get-Command Stop-CleanSizeScan -ErrorAction SilentlyContinue) { Stop-CleanSizeScan }
    $page.Controls.Clear()

    $lblTitle = New-Label "垃圾文件清理" 20 56 500 30 $Fonts.Header $Theme.TextBright
    $page.Controls.Add($lblTitle)

    $lblDesc = New-Label "清理系统临时文件、更新缓存、缩略图缓存、回收站等，释放磁盘空间" 20 90 760 24 $Fonts.Small $Theme.TextDim
    $lblDesc.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $page.Controls.Add($lblDesc)

    # 扫描结果
    $lblScan = New-Label "可清理项目:" 20 126 120 24 $Fonts.Sub $Theme.Accent
    $lblScan.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
    $page.Controls.Add($lblScan)

    # 用 script 作用域保存变量供事件处理器使用
    # 清理清单与 CLI/WebUI 走同一份数据源（config/optimization.json + lib/Optimize.Core.ps1 回退），
    # 配置增删目标时三端自动生效，不再各自维护硬编码清单。
    $script:CleanAllItems = @(Get-CleanTargets -All)
    $script:CleanItems = @($script:CleanAllItems)
    # 勾选状态按 key 记忆：切换分组筛选后重建列表也不丢勾选
    $script:CleanChecked = @{}
    foreach ($it in $script:CleanAllItems) { $script:CleanChecked[$it.key] = $true }

    $script:CleanListBox = New-Object System.Windows.Forms.CheckedListBox
    $script:CleanListBox.Location = New-Object System.Drawing.Point(20, 156)
    # 高度固定为「列表首行 156 -> 操作区 340」之间的可用空间，避免列表盖住下方复选框/按钮
    # 锚定只保留 Top|Left|Right（不要 Bottom）。原因：Reposition-PageControls 每次重排都会把
    # 「靠左且宽度 >= 400」的控件宽度改成 $maxW，而 WinForms 会把锚定 Bottom 控件的这次宽度
    # 变化当成一次纵向缩放，Height 随每次 Resize 累加（实测 830 -> 1814 -> 2552px），最终吞掉
    # 下方复选框与按钮。去掉 Bottom 后高度只由本行数值决定。
    $script:CleanListBox.Size = New-Object System.Drawing.Size(760, 182)
    $script:CleanListBox.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $script:CleanListBox.BackColor = $Theme.BgInput
    $script:CleanListBox.ForeColor = $Theme.TextMain
    $script:CleanListBox.Font = $Fonts.Body
    $script:CleanListBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:CleanListBox.CheckOnClick = $true
    $script:CleanListBox.IntegralHeight = $false
    $page.Controls.Add($script:CleanListBox)

    # 分组筛选：清理目标已扩展到 20+ 项，按类别过滤比在长列表里滚动更好用
    $groups = @('全部')
    foreach ($g in ($script:CleanAllItems | ForEach-Object { $_.group } | Where-Object { $_ } | Select-Object -Unique)) {
        $groups += $g
    }
    $script:CmbGroup = New-Object System.Windows.Forms.ComboBox
    $script:CmbGroup.Location = New-Object System.Drawing.Point(140, 122)
    $script:CmbGroup.Size = New-Object System.Drawing.Size(150, 26)
    $script:CmbGroup.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $script:CmbGroup.Font = $Fonts.Body
    $script:CmbGroup.ForeColor = $Theme.TextMain
    $script:CmbGroup.BackColor = $Theme.BgInput
    foreach ($g in $groups) { $script:CmbGroup.Items.Add($g) | Out-Null }
    $script:CmbGroup.SelectedIndex = 0
    $script:CmbGroup.Add_SelectedIndexChanged({ Update-CleanListItems -Group $script:CmbGroup.SelectedItem })
    $page.Controls.Add($script:CmbGroup)

    # 全选 / 全不选
    $script:BtnCheckAll = New-Button "全选" 300 122 70 26 $Theme.Accent 9
    $script:BtnCheckAll.Add_Click({ Set-CleanCheckedAll -Value $true })
    $page.Controls.Add($script:BtnCheckAll)
    $script:BtnCheckNone = New-Button "全不选" 380 122 80 26 $Theme.Accent 9
    $script:BtnCheckNone.Add_Click({ Set-CleanCheckedAll -Value $false })
    $page.Controls.Add($script:BtnCheckNone)

    # 空间占用 TOP：先知道空间被谁吃了，才知道该清什么
    $script:BtnSpaceTop = New-Button "空间占用 TOP" 470 122 130 26 $Theme.Accent 9
    $script:BtnSpaceTop.Add_Click({ Show-DiskSpaceTop })
    # 程序迁移到 D 盘：入口在「磁盘优化」页底部，从清理页直接跳过去（少一次找入口）
    $script:BtnGoMigrate = New-Button "程序迁移到 D 盘" 610 122 150 26 $Theme.Accent 9
    $script:BtnGoMigrate.Add_Click({
        Switch-ToPage -Key 'Disk'
        # 切到磁盘页后自动跑一次迁移扫描，列表直接有内容
        try {
            if (Get-Command Refresh-MigrationList -ErrorAction SilentlyContinue) { Refresh-MigrationList }
            elseif ($script:RefreshMigList) { & $script:RefreshMigList }
        } catch { }
    })
    $page.Controls.Add($script:BtnGoMigrate)

    $page.Controls.Add($script:BtnSpaceTop)

    # 先用占位文本建列表（体积统计要遍历目录，放到界面显示后再算，避免拖慢启动）
    Update-CleanListItems -Group '全部'

    # 额外选项
    # 这里只写 96 DPI 设计值，实际像素由 OptimizeGUI.ps1 的 Invoke-UiScalePass 统一放大，
    # 避免页面内再做一次局部 DPI 计算导致控件间距被重复放大。
    $chkH = 24
    $btnH = 44
    $lblH = 24
    $listBottom = $script:CleanListBox.Bottom
    $chkTop = $listBottom + 14
    $agedTop = $chkTop + $chkH + 8
    $deepTop = $agedTop + $chkH + 8
    $staleTop = $deepTop + $chkH + 8
    $btnTop = $staleTop + $chkH + 16
    $lblTop = $btnTop + $btnH + 12

    $script:ChkRecycle = New-Object System.Windows.Forms.CheckBox
    $script:ChkRecycle.Location = New-Object System.Drawing.Point(20, $chkTop)
    $script:ChkRecycle.Size = New-Object System.Drawing.Size(200, $chkH)
    $script:ChkRecycle.Text = "清空回收站"
    $script:ChkRecycle.Checked = $true
    $script:ChkRecycle.Font = $Fonts.Body
    $script:ChkRecycle.ForeColor = $Theme.TextMain
    $script:ChkRecycle.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkRecycle)

    $script:ChkDNS = New-Object System.Windows.Forms.CheckBox
    $script:ChkDNS.Location = New-Object System.Drawing.Point(230, $chkTop)
    $script:ChkDNS.Size = New-Object System.Drawing.Size(200, $chkH)
    $script:ChkDNS.Text = "清除 DNS 缓存"
    $script:ChkDNS.Checked = $true
    $script:ChkDNS.Font = $Fonts.Body
    $script:ChkDNS.ForeColor = $Theme.TextMain
    $script:ChkDNS.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkDNS)

    $script:ChkDump = New-Object System.Windows.Forms.CheckBox
    $script:ChkDump.Location = New-Object System.Drawing.Point(440, $chkTop)
    $script:ChkDump.Size = New-Object System.Drawing.Size(200, $chkH)
    $script:ChkDump.Text = "删除内存转储文件"
    $script:ChkDump.Tag = 'pin-right'
    $script:ChkDump.Checked = $true
    $script:ChkDump.Font = $Fonts.Body
    $script:ChkDump.ForeColor = $Theme.TextMain
    $script:ChkDump.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkDump)

    $script:ChkAgedOnly = New-Object System.Windows.Forms.CheckBox
    $script:ChkAgedOnly.Location = New-Object System.Drawing.Point(20, $agedTop)
    $script:ChkAgedOnly.Size = New-Object System.Drawing.Size(420, $chkH)
    $script:ChkAgedOnly.Text = "只清理 7 天前的旧文件（保留最近写入的文件）"
    $script:ChkAgedOnly.Checked = $false
    $script:ChkAgedOnly.Font = $Fonts.Body
    $script:ChkAgedOnly.ForeColor = $Theme.TextMain
    $script:ChkAgedOnly.BackColor = $Theme.BgDark
    $script:ChkAgedOnly.Add_CheckedChanged({ Update-CleanSizes })
    $page.Controls.Add($script:ChkAgedOnly)

    # 自动关闭占用程序：清理后有文件被占用时，询问是否结束持有者进程并重试
    # 仅作用于用户勾选的清理项，系统关键进程（explorer / 本工具自身等）一律拒绝
    $script:ChkAutoClose = New-Object System.Windows.Forms.CheckBox
    $script:ChkAutoClose.Location = New-Object System.Drawing.Point(440, $agedTop)
    $script:ChkAutoClose.Size = New-Object System.Drawing.Size(340, $chkH)
    $script:ChkAutoClose.Text = "被占用时自动关闭占用程序并清空重试"
    $script:ChkAutoClose.Checked = $true
    $script:ChkAutoClose.Font = $Fonts.Body
    $script:ChkAutoClose.ForeColor = $Theme.TextMain
    $script:ChkAutoClose.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkAutoClose)

    # 深度清理：Windows 组件存储（WinSxS）+ 旧版驱动包
    # 老机器的 WinSxS 常有十几 GB，但**绝不能手工删目录**，只能走 DISM 官方流程。
    $script:ChkComponentStore = New-Object System.Windows.Forms.CheckBox
    $script:ChkComponentStore.Location = New-Object System.Drawing.Point(20, $deepTop)
    $script:ChkComponentStore.Size = New-Object System.Drawing.Size(420, $chkH)
    $script:ChkComponentStore.Text = "深度清理：Windows 组件存储与旧版驱动（DISM，可能几分钟）"
    $script:ChkComponentStore.Checked = $false
    $script:ChkComponentStore.Font = $Fonts.Body
    $script:ChkComponentStore.ForeColor = $Theme.TextMain
    $script:ChkComponentStore.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkComponentStore)

    $script:ChkResetBase = New-Object System.Windows.Forms.CheckBox
    $script:ChkResetBase.Location = New-Object System.Drawing.Point(440, $deepTop)
    $script:ChkResetBase.Size = New-Object System.Drawing.Size(340, $chkH)
    $script:ChkResetBase.Text = "同时删除更新回滚副本（释放更多，旧更新不可卸载）"
    $script:ChkResetBase.Checked = $false
    $script:ChkResetBase.Enabled = $false
    $script:ChkResetBase.Font = $Fonts.Body
    $script:ChkResetBase.ForeColor = $Theme.TextMain
    $script:ChkResetBase.BackColor = $Theme.BgDark
    $script:ChkComponentStore.Add_CheckedChanged({
        $script:ChkResetBase.Enabled = $script:ChkComponentStore.Checked
        if (-not $script:ChkComponentStore.Checked) { $script:ChkResetBase.Checked = $false }
    })
    $page.Controls.Add($script:ChkResetBase)

    # 旧版本目录：Edge / Chromium 内核浏览器每个补丁版本各存一份，旧的可以回收
    $script:ChkStaleVersion = New-Object System.Windows.Forms.CheckBox
    $script:ChkStaleVersion.Location = New-Object System.Drawing.Point(20, $staleTop)
    $script:ChkStaleVersion.Size = New-Object System.Drawing.Size(420, $chkH)
    $script:ChkStaleVersion.Text = "清理自更新应用的旧版本目录（Edge 等，保留最新版本）"
    $script:ChkStaleVersion.Checked = $false
    $script:ChkStaleVersion.Font = $Fonts.Body
    $script:ChkStaleVersion.ForeColor = $Theme.TextMain
    $script:ChkStaleVersion.BackColor = $Theme.BgDark
    $page.Controls.Add($script:ChkStaleVersion)

    # 执行按钮
    $script:BtnClean = New-Button "开始清理" 20 $btnTop 200 $btnH $Theme.Success 11
    # 取消按钮：仅在清理进行中可用，解决大目录清理时界面长时间无响应且无法中断的问题
    $script:BtnCancelClean = New-Button "取消" 240 $btnTop 120 $btnH $Theme.Accent 11
    $script:BtnCancelClean.Enabled = $false
    $script:CleanCancel = $false
    $script:BtnCancelClean.Add_Click({
        $script:CleanCancel = $true
        $script:LblCleanProgress.Text = "正在取消，等待当前项目收尾..."
    })
    # 进度提示：整体项目进度 [n/m] + 当前项目的百分比
    $script:LblCleanProgress = New-Label "就绪" 20 $lblTop 760 $lblH $Fonts.Small $Theme.TextDim
    $script:LblCleanProgress.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right

    $script:BtnClean.Add_Click({
        try {
        # 开始清理前停掉后台体积统计：既避免两个任务同时扫盘，也避免旧结果回填列表
        Stop-CleanSizeScan
        # 清理会改变各目录占用，旧的体积缓存作废
        $script:CleanSizeCache = $null
        $this.Enabled = $false
        $this.Text = "正在清理..."
        $script:CleanCancel = $false
        $script:BtnCancelClean.Enabled = $true
        $script:LblCleanProgress.Text = "准备中..."
        Invoke-UIRefresh

        $totalFreed = 0
        $filesDeleted = 0
        $filesFailed = 0
        $ageDays = if ($script:ChkAgedOnly.Checked) { 7 } else { 0 }
        $cancelled = $false
        $script:CleanFailedPaths = [System.Collections.Generic.List[string]]::new()
        $failedItemIdx = [System.Collections.Generic.List[int]]::new()
        $script:itemFirstFailed = @{}
        $autoCloseRefused = @()

        # 先统计本次勾选的项目，用于整体进度 [n/m]
        $checkedIdx = @()
        for ($k = 0; $k -lt $script:CleanItems.Count; $k++) {
            if ($script:CleanListBox.GetItemChecked($k)) {
                $checkedIdx += $k
                # 记住勾选状态：切换分组筛选后重建列表不丢
                $script:CleanChecked[$script:CleanItems[$k].key] = $true
            } else {
                $script:CleanChecked[$script:CleanItems[$k].key] = $false
            }
        }
        $totalItems = $checkedIdx.Count
        $doneItems = 0

        foreach ($i in $checkedIdx) {
            if ($script:CleanCancel) { $cancelled = $true; break }
            $doneItems++
            $item = $script:CleanItems[$i]
            $script:LblCleanProgress.Text = "[$doneItems/$totalItems] 正在统计 $($item.Name) ..."
            Invoke-UIRefresh

            $tick = {
                param($done, $total, $phase)
                $unit = if ($phase -eq 'dirs') { ' 个目录' } else { ' 个文件' }
                if ($total -gt 0) {
                    $pct = [math]::Round(($done / $total) * 100)
                    $script:LblCleanProgress.Text = "[$doneItems/$totalItems] $($item.Name)：$done/$total（$pct%）"
                } else {
                    # 流式遍历事先不知道总数（传 -1），只报已处理量，避免为了算总数多扫一遍盘
                    $script:LblCleanProgress.Text = "[$doneItems/$totalItems] $($item.Name)：已处理 $done$unit"
                }
                Invoke-UIRefresh
                return (-not $script:CleanCancel)
            }
            $res = Remove-FolderContent -Path $item.Path -OlderThanDays $ageDays -Tick $tick
            $filesDeleted += $res.deleted
            $filesFailed += $res.failed
            $totalFreed += $res.bytes
            $script:itemFirstFailed[$i] = $res.failed
            if ($res.failedPaths) {
                foreach ($fp in @($res.failedPaths)) {
                    $script:CleanFailedPaths.Add($fp) | Out-Null
                    $failedItemIdx.Add($i) | Out-Null
                }
            }
            if ($res.cancelled) { $cancelled = $true; break }
            Write-Log "[清理] $($item.Name): 释放 $([math]::Round($res.bytes/1MB,2)) MB，删除 $($res.deleted) 个，失败 $($res.failed) 个" "SUCCESS"
            Invoke-UIRefresh
        }

        $script:BtnCancelClean.Enabled = $false

        # 被占用文件：预览可关闭的持有者进程，用户确认后结束并重试失败过的清理项
        if (-not $cancelled -and ($script:CleanFailedPaths.Count -gt 0) -and $script:ChkAutoClose.Checked) {
            $lockPaths = @($script:CleanFailedPaths | Select-Object -Unique)
            $probe = Close-CleanLockOwners -LockPaths $lockPaths -WhatIf
            $willClose = @($probe.closed)
            if ($willClose.Count -gt 0) {
                $names = ($willClose | ForEach-Object { $_ }) -join '、'
                $yes = [System.Windows.Forms.MessageBox]::Show(
                    ("检测到占用文件，将关闭以下程序后重试清理：`n" + $names + "`n`n确定继续吗？"),
                    "自动关闭占用程序",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Question)
                # WinForms 的 MessageBox 返回 DialogResult（MessageBoxResult 是 WPF 类型，WinForms 下不存在）
                if ($yes -eq [System.Windows.Forms.DialogResult]::Yes) {
                    $kill = Close-CleanLockOwners -LockPaths $lockPaths -Confirm
                    $autoCloseRefused = @($kill.refused)
                    if (@($kill.closed).Count -gt 0) {
                        Start-Sleep -Milliseconds 1500
                        $retrySet = @($failedItemIdx | Sort-Object -Unique)
                        $retriedFirstFailed = 0
                        $retryStillFailed = 0
                        foreach ($ri in $retrySet) {
                            $ritem = $script:CleanItems[$ri]
                            $script:LblCleanProgress.Text = "重试清理 $($ritem.Name) ..."
                            Invoke-UIRefresh
                            $rres = Remove-FolderContent -Path $ritem.Path -OlderThanDays $ageDays
                            $retriedFirstFailed += $script:itemFirstFailed[$ri]
                            $retryStillFailed  += $rres.failed
                            $totalFreed   += $rres.bytes
                            $filesDeleted += $rres.deleted
                            Write-Log ("[清理] 重试 $($ritem.Name)：补删 $($rres.deleted) 个，释放 $([math]::Round($rres.bytes/1MB,2)) MB，仍失败 $($rres.failed) 个") "SUCCESS"
                            Invoke-UIRefresh
                        }
                        # 首次失败数被「重试后仍失败数」替换
                        $filesFailed = [math]::Max(0, $filesFailed - $retriedFirstFailed + $retryStillFailed)
                    } else {
                        $refuseText = @($kill.refused) -join '、'
                        Write-Log ("[清理] 占用文件无法自动关闭（保护进程/结束失败）：$refuseText") "WARN"
                        $script:LblCleanProgress.Text = ("$($script:CleanFailedPaths.Count) 个文件被占用，无法关闭：$refuseText")
                    }
                } else {
                    Write-Log "[清理] 用户取消自动关闭占用程序，跳过重试" "WARN"
                }
            } else {
                $refuseText = @($probe.refused) -join '、'
                $autoCloseRefused = @($probe.refused)
                Write-Log ("[清理] 占用文件无法自动关闭（系统关键程序/无主文件）$refuseText") "WARN"
                if ($refuseText) {
                    $script:LblCleanProgress.Text = ("$($script:CleanFailedPaths.Count) 个文件被占用，无法关闭：$refuseText")
                } else {
                    $script:LblCleanProgress.Text = ("$($script:CleanFailedPaths.Count) 个文件被占用且无用户态进程可关闭")
                }
            }
        }


        if ($cancelled) {
            $script:LblCleanProgress.Text = "已取消（已删除 $filesDeleted 个文件）"
            Write-Log "[清理] 用户取消，本次已删除 $filesDeleted 个文件" "WARN"
            $this.Enabled = $true
            $this.Text = "开始清理"
            return
        }

        if ($script:ChkRecycle.Checked) {
            Clear-RecycleBinCompat
            Write-Log "[清理] 回收站已清空" "SUCCESS"
        }
        if ($script:ChkDNS.Checked) {
            try { ipconfig /flushdns | Out-Null; Write-Log "[清理] DNS 缓存已清除" "SUCCESS" } catch {}
        }
        if ($script:ChkDump.Checked) {
            $dumpFiles = @("C:\Windows\MEMORY.DMP")
            $dumpFiles += (Get-ChildItem "C:\Windows\Minidump" -ErrorAction SilentlyContinue).FullName
            foreach ($dump in $dumpFiles) {
                if ($dump -and (Test-Path $dump)) {
                    $totalFreed += (Get-Item $dump).Length
                    Remove-Item $dump -Force -ErrorAction SilentlyContinue
                    Write-Log "[清理] 删除转储文件: $(Split-Path $dump -Leaf)" "SUCCESS"
                }
            }
        }

        # 深度清理：Windows 组件存储（WinSxS）+ 旧版驱动包
        # 必须在后台 Runspace 跑：DISM 可能要十几分钟，放 UI 线程会把窗口卡死。
        $deepNote = ''
        if ($script:ChkComponentStore -and $script:ChkComponentStore.Checked) {
            $deepResult = Invoke-DeepComponentStoreClean -ResetBase:([bool]($script:ChkResetBase -and $script:ChkResetBase.Checked))
            if ($deepResult -and $deepResult.ok) {
                $freedNote = ''
                if ($deepResult.freedMB -gt 0) {
                    $freedNote = "，C 盘可用空间增加 $([math]::Round($deepResult.freedMB/1024, 2)) GB"
                }
                $deepNote = "`n深度清理：$($deepResult.message)$freedNote"
                $totalFreed += [double]($deepResult.freedMB * 1MB)
                Write-Log "[清理] 深度清理完成：$($deepResult.message)$freedNote" "SUCCESS"
            } elseif ($deepResult) {
                $deepNote = "`n深度清理失败：$($deepResult.error)"
                Write-Log "[清理] 深度清理失败：$($deepResult.error)" "ERROR"
            }
        }

        # 旧版本目录：Edge / Chromium 内核浏览器每个补丁版本各存一份
        if ($script:ChkStaleVersion -and $script:ChkStaleVersion.Checked) {
            $staleRoots = @(
                'C:\Program Files (x86)\Microsoft\EdgeCore',
                'C:\Program Files\Google\Chrome'
            )
            $staleFreed = 0.0
            foreach ($sr in $staleRoots) {
                $srRes = Invoke-StaleAppVersionCleanup -Root $sr
                if ($srRes -and $srRes.removed -gt 0) {
                    $staleFreed += [double]$srRes.freedMB
                    $names = @($srRes.details | Where-Object { $_.removed } | ForEach-Object { $_.name })
                    Write-Log ("[清理] 已删除旧版本目录 {0}（{1} MB）" -f ($names -join '、'), $srRes.freedMB) "SUCCESS"
                }
            }
            if ($staleFreed -gt 0) {
                $totalFreed += $staleFreed * 1MB
                $deepNote += "`n旧版本目录：释放 $([math]::Round($staleFreed/1024, 2)) GB"
            }
        }

        # 迁移孤儿副本：noJunction 可自动删；duplicate 需逐项人工确认
        $orphans = @(Get-OrphanMigrationCopies)
        $autoOrphans = @($orphans | Where-Object { $_.Kind -eq 'noJunction' })
        $manualOrphans = @($orphans | Where-Object { $_.Kind -ne 'noJunction' })
        if ($autoOrphans.Count -gt 0) {
            $orphanNames = @($autoOrphans | ForEach-Object { "$($_.Name) ($([math]::Round($_.SizeMB/1024,2)) GB)" })
            $yes = [System.Windows.Forms.MessageBox]::Show(
                ("D 盘发现已失效的迁移副本，白占约 {0} GB：`n{1}`n`n删除后对应程序不受影响（程序已装在别处）。确定删除吗？" -f [math]::Round((($autoOrphans | Measure-Object -Property SizeMB -Sum).Sum) / 1024, 2), ($orphanNames -join '、')),
                "清理失效迁移副本", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($yes -eq [System.Windows.Forms.DialogResult]::Yes) {
                $paths = @($autoOrphans | ForEach-Object { $_.Path })
                $del = Remove-OrphanMigrationCopies -Paths $paths
                if ($del -and $del.removed -gt 0) {
                    $totalFreed += [double]($del.freedMB * 1MB)
                    $deepNote += "`n失效迁移副本：释放 $([math]::Round($del.freedMB/1024, 2)) GB"
                    Write-Log ("[迁移] 已清理失效副本 {0} 个（{1} MB）" -f $del.removed, $del.freedMB) "SUCCESS"
                }
            }
        }
        foreach ($item in $manualOrphans) {
            $q = [System.Windows.Forms.MessageBox]::Show(
                ("D 盘副本「{0}」占 {1} GB，但 C 盘另一个 Program Files 下存在同名真实目录，无法自动判断哪一份在用。`n`n路径：{2}`n`n只有当你确认该程序已重装到 C 盘、D 盘这份不再使用时，才点「是」删除；不确定请点「否」保留。" -f $item.Name, [math]::Round($item.SizeMB/1024, 2), $item.Path),
                "需人工确认的迁移副本", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                $del = Remove-OrphanMigrationCopies -Paths @($item.Path)
                if ($del -and $del.removed -gt 0) {
                    $totalFreed += [double]($del.freedMB * 1MB)
                    $deepNote += "`n人工确认副本「$($item.Name)」：释放 $([math]::Round($del.freedMB/1024, 2)) GB"
                    Write-Log ("[迁移] 人工确认后删除副本 {0}（{1} MB）" -f $item.Name, $item.SizeMB) "SUCCESS"
                }
            }
        }

        # 迁移残留自清：上次「C 盘程序迁移」没删干净的 *.pcopt-old 目录
        $leftover = Remove-StaleMigrationBackups
        if ($leftover -and $leftover.removed -gt 0) {
            $totalFreed += [double]($leftover.freedMB * 1MB)
            Write-Log ("[清理] 已清理 {0} 个迁移残留目录（{1} MB）" -f $leftover.removed, $leftover.freedMB) "SUCCESS"
        }

        $totalMB = [math]::Round($totalFreed / 1MB, 2)
        $totalGB = [math]::Round($totalFreed / 1GB, 2)
        $msg = if ($totalGB -ge 1) { "共释放 ${totalGB} GB 空间" } else { "共释放 ${totalMB} MB 空间" }
        $failedNote = if ($filesFailed -gt 0) { "，$filesFailed 个被占用未能删除" } else { "" }
        $refusedNote = if (@($autoCloseRefused).Count -gt 0) { "`n未能关闭的占用程序：" + (@($autoCloseRefused) -join '、') } else { "" }
        Write-Log "清理完成！$msg，删除 $filesDeleted 个文件$failedNote" "SUCCESS"
        $script:LblCleanProgress.Text = "清理完成"

        $this.Enabled = $true
        $this.Text = "开始清理"

        [System.Windows.Forms.MessageBox]::Show("清理完成！`n$msg`n删除 $filesDeleted 个文件$failedNote$deepNote$refusedNote", "完成", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        } catch {
            Write-Log "清理出错: $($_.Exception.Message)" "ERROR"
            $script:BtnCancelClean.Enabled = $false
            $this.Enabled = $true
            $this.Text = "开始清理"
            [System.Windows.Forms.MessageBox]::Show("清理出错: $($_.Exception.Message)", "错误", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        }
    })
    $page.Controls.Add($script:BtnClean)
    $page.Controls.Add($script:BtnCancelClean)
    $page.Controls.Add($script:LblCleanProgress)

    # 列表显示后再统计各目录体积：启动阶段不遍历磁盘。
    # 统计本身必须放到后台 Runspace：C:\Windows\SoftwareDistribution\Download 这类目录
    # 在老机器上可能有十几万个空子目录，单是枚举就要十几秒，同步跑会让窗口直接「未响应」。
    if ($null -ne $script:CleanSizeTimer) {
        try { $script:CleanSizeTimer.Stop(); $script:CleanSizeTimer.Dispose() } catch { }
        $script:CleanSizeTimer = $null
    }
    $script:CleanSizeTimer = New-Object System.Windows.Forms.Timer
    $script:CleanSizeTimer.Interval = 250
    $script:CleanSizeTimer.Add_Tick({
        param($Sender, $e)
        try { $Sender.Stop(); $Sender.Dispose() } catch { }
        $script:CleanSizeTimer = $null
        Update-CleanSizes
    })
    $script:CleanSizeTimer.Start()
}

# 停掉后台体积统计（切换页面 / 重建页面 / 开始清理时调用）
function Stop-CleanSizeScan {
    if ($null -ne $script:CleanSizeLoader) {
        try { $script:CleanSizeLoader.PowerShell.Stop() } catch { }
        try { $script:CleanSizeLoader.PowerShell.Dispose() } catch { }
        $script:CleanSizeLoader = $null
    }
    if ($null -ne $script:CleanSizePollTimer) {
        try { $script:CleanSizePollTimer.Stop(); $script:CleanSizePollTimer.Dispose() } catch { }
        $script:CleanSizePollTimer = $null
    }
}

# 按分组重建清理列表（保留勾选状态），随后触发体积统计
function Get-CleanItemLabel {
    param($Item)
    if ($null -eq $Item) { return '' }
    if ($Item.group) { return "[$($Item.group)] $($Item.Name)" }
    return $Item.Name
}

function Update-CleanListItems {
    param([string]$Group = '全部')
    if ($null -eq $script:CleanAllItems -or $null -eq $script:CleanListBox) { return }
    if (-not $Group -or $Group -eq '全部') {
        $script:CleanItems = @($script:CleanAllItems)
    } else {
        $script:CleanItems = @($script:CleanAllItems | Where-Object { $_.group -eq $Group })
    }
    $script:CleanListBox.Items.Clear()
    foreach ($item in $script:CleanItems) {
        $text = Get-CleanItemLabel -Item $item
        $checked = $true
        if ($script:CleanChecked.ContainsKey($item.key)) { $checked = [bool]$script:CleanChecked[$item.key] }
        $script:CleanListBox.Items.Add("$text — 计算中…", $checked) | Out-Null
    }
    Update-CleanSizes
}

# 全选 / 全不选（只作用于当前视图）
function Set-CleanCheckedAll {
    param([bool]$Value)
    if ($null -eq $script:CleanItems -or $null -eq $script:CleanListBox) { return }
    for ($i = 0; $i -lt $script:CleanItems.Count; $i++) {
        if ($i -ge $script:CleanListBox.Items.Count) { break }
        $script:CleanChecked[$script:CleanItems[$i].key] = $Value
        $script:CleanListBox.SetItemChecked($i, $Value)
    }
}

# 刷新清理列表里的目录体积（保留勾选状态）。体积在后台算，界面只负责显示「计算中…」。
function Update-CleanSizes {
    if ($null -eq $script:CleanListBox -or $null -eq $script:CleanItems) { return }
    $ageDays = if ($script:ChkAgedOnly -and $script:ChkAgedOnly.Checked) { 7 } else { 0 }
    $groupKey = '全部'
    if ($null -ne $script:CmbGroup -and $script:CmbGroup.SelectedItem) { $groupKey = [string]$script:CmbGroup.SelectedItem }
    # 10 分钟内同一口径的统计结果直接复用：切换「只清理旧文件」时不必反复扫盘
    $cache = $script:CleanSizeCache
    if ($null -ne $cache -and $cache.aged -eq $ageDays -and $cache.group -eq $groupKey -and
        $null -ne $cache.at -and ((Get-Date) - $cache.at).TotalMinutes -lt 10) {
        Apply-CleanSizeResults -Results $cache.items
        return
    }
    Stop-CleanSizeScan
    for ($i = 0; $i -lt $script:CleanItems.Count; $i++) {
        if ($i -lt $script:CleanListBox.Items.Count) {
            $script:CleanListBox.Items[$i] = "$(Get-CleanItemLabel -Item $script:CleanItems[$i]) — 计算中…"
        }
    }
    if ($null -ne $script:LblCleanProgress) { $script:LblCleanProgress.Text = '正在后台统计各目录体积…' }
    $paths = @($script:CleanItems | ForEach-Object { $_.Path })
    $libPath = Join-Path $script:ProjectRoot 'lib\Optimize.Core.ps1'
    $scanScript = @'
param($LibPath, $Paths, $AgedDays)
$ErrorActionPreference = 'SilentlyContinue'
if (Test-Path -LiteralPath $LibPath) { . $LibPath }
# 单独拷走 EXE、没有 lib 目录时的兜底实现（EXE 里函数是内联的，但 Runspace 是独立作用域）
if (-not (Get-Command Measure-FolderContent -ErrorAction SilentlyContinue)) {
    function Measure-FolderContent {
        param([string]$Path, [int]$OlderThanDays = 0)
        $m = [PSCustomObject]@{ bytes = [double]0; files = 0; dirs = 0; error = $null }
        if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return $m }
        $cutoff = if ($OlderThanDays -gt 0) { (Get-Date).AddDays(-$OlderThanDays) } else { [DateTime]::MinValue }
        try {
            foreach ($f in (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue)) {
                try {
                    if ($cutoff -ne [DateTime]::MinValue -and $f.LastWriteTime -ge $cutoff) { continue }
                    $m.files++
                    $m.bytes += [double]$f.Length
                } catch { continue }
            }
        } catch { $m.error = $_.Exception.Message }
        return $m
    }
}
for ($i = 0; $i -lt $Paths.Count; $i++) {
    $p = $Paths[$i]
    $bytes = [double]0
    $fileCount = 0
    $err = $null
    try {
        $m = Measure-FolderContent -Path $p -OlderThanDays $AgedDays
        if ($null -ne $m) { $bytes = [double]$m.bytes; $fileCount = [int]$m.files; $err = $m.error }
    } catch { $err = $_.Exception.Message }
    # 每算完一项立刻输出：界面可以逐项回填，不必等最慢的目录扫完才看到结果
    [PSCustomObject]@{ index = $i; bytes = $bytes; files = $fileCount; error = $err }
}
'@
    $ps = $null
    $script:CleanSizeRows = New-Object System.Collections.ArrayList
    try {
        $ps = [powershell]::Create()
        $ps.AddScript($scanScript) | Out-Null
        $ps.AddParameter('LibPath', $libPath) | Out-Null
        $ps.AddParameter('Paths', $paths) | Out-Null
        $ps.AddParameter('AgedDays', $ageDays) | Out-Null
        $input = New-Object 'System.Management.Automation.PSDataCollection[psobject]'
        $output = New-Object 'System.Management.Automation.PSDataCollection[psobject]'
        # BeginInvoke(输入, 输出)：输出集合是增量可见的，定时器里可以边跑边取
        $script:CleanSizeLoader = @{
            PowerShell = $ps
            Handle     = $ps.BeginInvoke($input, $output)
            Output     = $output
            Received   = 0
        }
    } catch {
        try { if ($null -ne $ps) { $ps.Dispose() } } catch { }
        $script:CleanSizeLoader = $null
        Apply-CleanSizeResults -Results $null
        return
    }
    $script:CleanSizePollTimer = New-Object System.Windows.Forms.Timer
    $script:CleanSizePollTimer.Interval = 350
    $script:CleanSizePollTimer.Add_Tick({
        param($Sender, $e)
        $loader = $script:CleanSizeLoader
        if ($null -eq $loader) {
            try { $Sender.Stop(); $Sender.Dispose() } catch { }
            $script:CleanSizePollTimer = $null
            return
        }
        $state = $loader.PowerShell.InvocationStateInfo.State
        if ($state -eq [System.Management.Automation.PSInvocationState]::Running -or
            $state -eq [System.Management.Automation.PSInvocationState]::NotStarted) {
            $script:CleanSizeLoader = Receive-CleanSizeRows -Loader $loader
            return
        }
        try { $Sender.Stop(); $Sender.Dispose() } catch { }
        $script:CleanSizePollTimer = $null
        $loader = Receive-CleanSizeRows -Loader $loader
        try { if ($state -eq [System.Management.Automation.PSInvocationState]::Completed) { [void]$loader.PowerShell.EndInvoke($loader.Handle) } } catch { }
        try { $loader.PowerShell.Dispose() } catch { }
        $script:CleanSizeLoader = $null
        if ($script:CleanSizeRows.Count -gt 0) {
            $script:CleanSizeCache = @{ aged = $ageDays; group = $groupKey; items = @($script:CleanSizeRows); at = (Get-Date) }
        }
        if ($null -ne $script:LblCleanProgress) { $script:LblCleanProgress.Text = '就绪' }
    })
    $script:CleanSizePollTimer.Start()
}

# 从后台 Runspace 的输出集合里取出新算好的条目并逐行回填
function Receive-CleanSizeRows {
    param($Loader)
    if ($null -eq $Loader) { return $Loader }
    $out = $Loader.Output
    while ($Loader.Received -lt $out.Count) {
        $item = $null
        try { $item = $out[$Loader.Received] } catch { break }
        $Loader.Received++
        if ($null -eq $item) { continue }
        $idx = -1
        try { $idx = [int]$item.index } catch { $idx = -1 }
        if ($idx -lt 0 -or $idx -ge $script:CleanItems.Count) { continue }
        while ($script:CleanSizeRows.Count -le $idx) { $script:CleanSizeRows.Add($null) | Out-Null }
        $script:CleanSizeRows[$idx] = $item
        Set-CleanSizeRow -Index $idx -Result $item
    }
    return $Loader
}

# 更新单行体积（保留该行原本的勾选状态）
function Set-CleanSizeRow {
    param([int]$Index, $Result)
    if ($null -eq $script:CleanListBox -or $null -eq $script:CleanItems) { return }
    if ($Index -lt 0 -or $Index -ge $script:CleanListBox.Items.Count) { return }
    $wasChecked = [bool]$script:CleanListBox.GetItemChecked($Index)
    $name = Get-CleanItemLabel -Item $script:CleanItems[$Index]
    if ($null -eq $Result) {
        $text = "$name — 未知"
    } elseif ($Result.error) {
        $text = "$name — 无法读取（$($Result.error)）"
    } else {
        $text = '{0} — {1} MB（{2} 个文件）' -f $name, [math]::Round([double]$Result.bytes / 1MB, 2), [int]$Result.files
    }
    $script:CleanListBox.Items[$Index] = $text
    $script:CleanListBox.SetItemChecked($Index, $wasChecked)
}

# 把后台统计结果填进列表（保留用户此前的勾选状态）
function Apply-CleanSizeResults {
    param($Results)
    if ($null -eq $script:CleanListBox -or $null -eq $script:CleanItems) { return }
    if ($null -ne $script:LblCleanProgress) { $script:LblCleanProgress.Text = '就绪' }
    $checked = @()
    for ($i = 0; $i -lt $script:CleanListBox.Items.Count; $i++) {
        $checked += [bool]$script:CleanListBox.GetItemChecked($i)
    }
    $arr = @($Results)
    for ($i = 0; $i -lt $script:CleanItems.Count; $i++) {
        if ($i -ge $script:CleanListBox.Items.Count) { break }
        $name = Get-CleanItemLabel -Item $script:CleanItems[$i]
        if ($arr.Count -le $i -or $null -eq $arr[$i]) {
            $script:CleanListBox.Items[$i] = "$name — 未知"
            continue
        }
        $it = $arr[$i]
        if ($it.error) {
            $script:CleanListBox.Items[$i] = "$name — 无法读取（$($it.error)）"
            continue
        }
        $mb = [math]::Round([double]$it.bytes / 1MB, 2)
        $script:CleanListBox.Items[$i] = "{0} — {1} MB（{2} 个文件）" -f $name, $mb, [int]$it.files
    }
    for ($i = 0; $i -lt $script:CleanListBox.Items.Count; $i++) {
        if ($i -lt $checked.Count) { $script:CleanListBox.SetItemChecked($i, $checked[$i]) }
    }
}

# ============================================================
#  深度清理（组件存储 / 旧版驱动）——后台 Runspace 执行
#
#  DISM /Online /Cleanup-Image /StartComponentCleanup 在老机器上可能跑十几分钟，
#  必须放到后台 Runspace；主线程用 Invoke-UIRefresh（DoEvents）保持界面可响应，
#  这样「取消」按钮能点（点了会发 DISM /Cancel 请求中止）。
# ============================================================
function Invoke-DeepComponentStoreClean {
    param([switch]$ResetBase)
    $libPath = Join-Path $script:ProjectRoot 'lib\Optimize.Core.ps1'
    $deepScript = @'
param($LibPath, $ResetBase)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $LibPath) { . $LibPath }
if (Get-Command Invoke-ComponentStoreCleanup -ErrorAction SilentlyContinue) {
    Invoke-ComponentStoreCleanup -ResetBase:$ResetBase
} else {
    [PSCustomObject]@{ ok = $false; message = ''; exitCode = 1; freedMB = 0; output = ''; error = '未找到共享核心库 lib\Optimize.Core.ps1' }
}
'@
    $ps = $null
    try {
        $ps = [powershell]::Create()
        $ps.AddScript($deepScript) | Out-Null
        $ps.AddParameter('LibPath', $libPath) | Out-Null
        $ps.AddParameter('ResetBase', [bool]$ResetBase) | Out-Null
        $handle = $ps.BeginInvoke()
    } catch {
        try { if ($null -ne $ps) { $ps.Dispose() } } catch { }
        return [PSCustomObject]@{ ok = $false; message = ''; exitCode = 1; freedMB = 0; output = ''; error = $_.Exception.Message }
    }

    $script:CleanCancel = $false
    $cancelSent = $false
    $result = $null
    try {
        while ($true) {
            $state = $ps.InvocationStateInfo.State
            if ($state -ne [System.Management.Automation.PSInvocationState]::Running -and
                $state -ne [System.Management.Automation.PSInvocationState]::NotStarted) { break }
            if ($script:CleanCancel -and -not $cancelSent) {
                $cancelSent = $true
                $script:LblCleanProgress.Text = '正在中止组件存储清理...'
                try { & dism.exe /Online /Cleanup-Image /StartComponentCleanup /Cancel 2>&1 | Out-Null } catch { }
            }
            $script:LblCleanProgress.Text = '深度清理中（Windows 组件存储与旧版驱动，可能需要几分钟，可点「取消」中止）...'
            Invoke-UIRefresh
            Start-Sleep -Milliseconds 300
        }
        try {
            $out = $ps.EndInvoke($handle)
            if (@($out).Count -gt 0) { $result = $out[0] }
        } catch { }
    } finally {
        try { $ps.Dispose() } catch { }
    }
    if ($null -eq $result) {
        return [PSCustomObject]@{ ok = $false; message = ''; exitCode = 1; freedMB = 0; output = ''; error = '深度清理没有返回结果' }
    }
    return $result
}

# 扫描「我的目录」各一级子目录占用（后台 Runspace，耗时较长但界面不卡）
function Show-DiskSpaceTop {
    if ($null -ne $script:SpaceTopLoader) { return }
    $libPath = Join-Path $script:ProjectRoot 'lib\Optimize.Core.ps1'
    $scanScript = @'
param($LibPath, $Root)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $LibPath) { . $LibPath }
Get-DiskSpaceReport -Root $Root -Top 10
'@
    $ps = $null
    try {
        $ps = [powershell]::Create()
        $ps.AddScript($scanScript) | Out-Null
        $ps.AddParameter('LibPath', $libPath) | Out-Null
        $ps.AddParameter('Root', $env:USERPROFILE) | Out-Null
        $script:SpaceTopLoader = @{ PowerShell = $ps; Handle = $ps.BeginInvoke() }
    } catch {
        try { if ($null -ne $ps) { $ps.Dispose() } } catch { }
        $script:SpaceTopLoader = $null
        [System.Windows.Forms.MessageBox]::Show("空间扫描失败：$($_.Exception.Message)", "错误", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return
    }
    $script:SpaceTopTimer = New-Object System.Windows.Forms.Timer
    $script:SpaceTopTimer.Interval = 400
    $script:SpaceTopTimer.Add_Tick({
        param($Sender, $e)
        $loader = $script:SpaceTopLoader
        if ($null -eq $loader) {
            try { $Sender.Stop(); $Sender.Dispose() } catch { }
            $script:SpaceTopTimer = $null
            return
        }
        $state = $loader.PowerShell.InvocationStateInfo.State
        if ($state -eq [System.Management.Automation.PSInvocationState]::Running -or
            $state -eq [System.Management.Automation.PSInvocationState]::NotStarted) {
            if ($null -ne $script:LblCleanProgress) {
                $script:LblCleanProgress.Text = '正在统计空间占用（较慢，可稍候）...'
            }
            return
        }
        try { $Sender.Stop(); $Sender.Dispose() } catch { }
        $script:SpaceTopTimer = $null
        $rep = $null
        try {
            if ($state -eq [System.Management.Automation.PSInvocationState]::Completed) {
                $out = $loader.PowerShell.EndInvoke($loader.Handle)
                if (@($out).Count -gt 0) { $rep = $out[0] }
            }
        } catch { }
        try { $loader.PowerShell.Dispose() } catch { }
        $script:SpaceTopLoader = $null
        if ($null -ne $script:LblCleanProgress) { $script:LblCleanProgress.Text = '就绪' }
        if ($null -eq $rep -or -not $rep.ok) {
            $err = if ($rep) { $rep.error } else { '没有返回结果' }
            [System.Windows.Forms.MessageBox]::Show("空间扫描失败：$err", "错误", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
            return
        }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add(("占用 TOP（{0}，合计 {1} GB）：" -f $rep.root, $rep.totalGB))
        foreach ($it in @($rep.items)) {
            $lines.Add(("  {0,-28} {1,8:N2} GB  ({2} 个文件)" -f $it.name, $it.sizeGB, $it.files))
        }
        $text = ($lines -join "`n")
        Write-Log ("[清理] 空间占用 TOP：" + (($rep.items | ForEach-Object { "$($_.name)=$($_.sizeGB)GB" }) -join '、')) "INFO"
        [System.Windows.Forms.MessageBox]::Show($text, "空间占用 TOP", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    })
    $script:SpaceTopTimer.Start()
}

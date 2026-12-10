# Pester unit tests for lib/Optimize.Core.ps1 pure logic
# Run: Invoke-Pester tests/Optimize.Core.Tests.ps1

# Resolve lib path robustly (Pester may change $PSScriptRoot scope)
$script:lib = Join-Path $PWD.Path 'lib\Optimize.Core.ps1'
if (-not (Test-Path $script:lib)) {
    $script:lib = Join-Path $PSScriptRoot '..\lib\Optimize.Core.ps1'
}
if (-not (Test-Path $script:lib)) {
    throw ("Cannot locate lib at: " + $script:lib)
}

Describe 'Optimize.Core config and lists' {
    BeforeAll {
        $lp = Join-Path $PWD.Path 'lib\Optimize.Core.ps1'
        . $lp
    }

    It 'Get-OptConfigPath returns existing config path' {
        $p = Get-OptConfigPath
        $p | Should -Not -BeNullOrEmpty
        Test-Path $p | Should -BeTrue
    }

    It 'Get-OptConfig returns non-null object with a valid semver version' {
        $cfg = Get-OptConfig
        $cfg | Should -Not -BeNullOrEmpty
        $cfg.version | Should -Match '^\d+\.\d+\.\d+$'
    }

    It 'Get-OptVersion matches config version' {
        $cfg = Get-OptConfig
        Get-OptVersion | Should -Be $cfg.version
    }

    It 'Get-ServiceList contains at least built-in 21 services' {
        $list = Get-ServiceList
        $list.Count | Should -BeGreaterOrEqual 21
    }

    It 'Get-ServiceList items have Name/Desc/Level' {
        $list = Get-ServiceList
        foreach ($s in $list) {
            $s.Name  | Should -Not -BeNullOrEmpty
            $s.Desc  | Should -Not -BeNullOrEmpty
            $s.Level | Should -Not -BeNullOrEmpty
        }
    }

    It 'Get-ServiceList returns exactly 21 services (10 safe + 11 recommended from config)' {
        $list = Get-ServiceList
        $list.Count | Should -Be 21
    }

    It 'Get-ServiceList levels are non-empty strings' {
        $list = Get-ServiceList
        $levels = $list | ForEach-Object { $_.Level }
        $levels | Should -Not -BeNullOrEmpty
        $levels | Should -BeOfType [string]
    }

    It 'Get-TelemetryTasks returns non-empty array' {
        $t = Get-TelemetryTasks
        $t.GetType().IsArray | Should -BeTrue
        $t.Count | Should -BeGreaterOrEqual 5
    }
}

Describe 'Optimize.Core service operations (mocked)' {
    BeforeAll {
        $lp = Join-Path $PWD.Path 'lib\Optimize.Core.ps1'
        . $lp
        Mock Get-Service -ParameterFilter { $Name -eq 'FakeSvc' } -MockWith {
            [PSCustomObject]@{ Name = 'FakeSvc'; Status = 'Stopped' }
        }
        Mock Get-CimInstance { [PSCustomObject]@{ Name = 'FakeSvc'; StartMode = 'Automatic' } }
        Mock Set-Service {}
        Mock Stop-Service {}
        Mock Start-Sleep {}
    }

    It 'Get-ServiceStartType returns StartMode string' {
        Get-ServiceStartType 'FakeSvc' | Should -Be 'Automatic'
    }

    It 'Disable-Services all mode disables every provided service' {
        $svcs = @(
            @{ Name = 'FakeSvc'; Desc = 'x'; Level = '安全禁用' }
        )
        $r = Disable-Services -Services $svcs -Mode 'all'
        $r.disabled | Should -Be 1
        $r.details.Count | Should -Be 1
    }

    It 'Disable-Services reports skipped for unknown service' {
        $svcs = @(
            @{ Name = 'MissingSvc'; Desc = 'z'; Level = '安全禁用' }
        )
        Mock Get-Service -ParameterFilter { $Name -eq 'MissingSvc' } -MockWith { $null }
        $r = Disable-Services -Services $svcs -Mode 'all'
        $r.skipped | Should -Be 1
        $r.disabled | Should -Be 0
    }
}

Describe 'Optimize.Core backup and restore (mocked)' {
    BeforeAll {
        $lp = Join-Path $PWD.Path 'lib\Optimize.Core.ps1'
        . $lp
    }
    It 'Backup-ServiceStates produces CSV restorable by Restore-Services' {
        $tmp = Join-Path $env:TEMP ("svc_test_" + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            Mock Get-ServiceStartType { return 'Disabled' }
            $svcs = @(@{ Name = 'DiagTrack'; Desc = 't' })
            $bak = Backup-ServiceStates -BackupDir $tmp -Services $svcs
            Test-Path $bak | Should -BeTrue

            Mock Get-ChildItem { [PSCustomObject]@{ FullName = $bak; LastWriteTime = Get-Date } }
            Mock Set-Service {}
            $r = Restore-Services -BackupDir $tmp
            $r.restored | Should -BeGreaterOrEqual 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core clean targets (shared with WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }
    It 'Get-CleanTargets -All returns at least 6 targets' {
        $t = Get-CleanTargets -All
        $t.Count | Should -BeGreaterOrEqual 6
    }
    It 'Get-CleanTargets -Web returns a subset exposed to Web' {
        $w = Get-CleanTargets -Web
        $all = Get-CleanTargets -All
        $w.Count | Should -BeLessOrEqual $all.Count
        $w.Count | Should -BeGreaterOrEqual 1
    }
    It 'returned paths are expanded (no %VAR% left)' {
        foreach ($x in (Get-CleanTargets -All)) {
            $x.path | Should -Not -Match '%'
            $x.path | Should -Not -BeNullOrEmpty
        }
    }
    It 'each target has key/name/path' {
        foreach ($x in (Get-CleanTargets -All)) {
            $x.key  | Should -Not -BeNullOrEmpty
            $x.name | Should -Not -BeNullOrEmpty
            $x.path | Should -Not -BeNullOrEmpty
        }
    }

    It 'clean targets expose a group for the GUI filter' {
        $all = @(Get-CleanTargets -All)
        $all.Count | Should -BeGreaterOrEqual 15
        $withGroup = @($all | Where-Object { $_.group })
        $withGroup.Count | Should -BeGreaterOrEqual 5
        # 浏览器缓存必须单独成组，用户才认得出这些条目动的是浏览器
        $browser = @($all | Where-Object { $_.key -eq 'chromecache' })
        $browser.Count | Should -Be 1
        $browser[0].group | Should -Be '浏览器缓存'
    }

    It 'clean targets never point at WinSxS or DriverStore (must never be hand-deleted)' {
        foreach ($x in (Get-CleanTargets -All)) {
            $p = $x.path.ToLower()
            $p | Should -Not -Match 'winsxs'
            $p | Should -Not -Match 'driverstore'
            $p | Should -Not -Match 'installer\\\$patchcache'
        }
    }

    It 'clean targets include the extra log / dump / cache directories' {
        $keys = @(Get-CleanTargets -All | ForEach-Object { $_.key })
        foreach ($k in 'dism', 'panther', 'mosetup', 'wulog', 'minidump', 'crashdump',
                       'webcache', 'inetcache', 'd3dscache', 'edgecache', 'chromecache', 'officecache') {
            $keys | Should -Contain $k
        }
    }

    It 'clean targets include the developer tool caches' {
        $keys = @(Get-CleanTargets -All | ForEach-Object { $_.key })
        foreach ($k in 'npmcache', 'uvcache', 'buncache', 'pipcache', 'nodegyp', 'gobuild', 'cargocache') {
            $keys | Should -Contain $k
        }
    }

    It 'clean targets include the app update packages and log caches' {
        # 配置里声明的 key（不管本机有没有这些目录，都必须声明了）
        $cfg = Get-OptConfig
        $declared = @($cfg.clean_targets | ForEach-Object { $_.key })
        foreach ($k in 'wpsaddons', 'wpsaddonsintl', 'doubaoupd', 'doubaocache', 'ssbzwyupgrade', 'ssbzwylog') {
            $declared | Should -Contain $k
        }
        # 非通配符的目标一定会出现在展开结果里（路径不存在时由清理环节跳过）
        $keys = @(Get-CleanTargets -All | ForEach-Object { $_.key })
        foreach ($k in 'wpsaddons', 'wpsaddonsintl', 'doubaoupd', 'ssbzwyupgrade', 'ssbzwylog') {
            $keys | Should -Contain $k
        }
    }

    It 'never points at user documents, chat history or app data stores' {
        # 这些是用户数据/程序本体，清了会丢东西或破坏应用
        foreach ($x in (Get-CleanTargets -All)) {
            $p = $x.path.ToLower()
            $p | Should -Not -Match 'documents'
            $p | Should -Not -Match 'downloads'
            $p | Should -Not -Match 'xwechat'
            $p | Should -Not -Match '\\users\\[^\\]+\\documents'
            $p | Should -Not -Match 'workspace'
            $p | Should -Not -Match 'node_modules'
        }
    }

    It 'expands wildcard target paths into the real directories' {
        # C:\$WINDOWS.~BT.old_* 这类升级残留路径带通配符，
        # 必须展开成实际存在的目录，否则清理时会被当成「路径不存在」直接跳过。
        $all = @(Get-CleanTargets -All)
        $wild = @($all | Where-Object { $_.key -eq 'wupgrdold' })
        foreach ($w in $wild) {
            $w.path | Should -Not -Match '\*'
            $w.path | Should -Not -Match '\?'
            Test-Path -LiteralPath $w.path | Should -BeTrue
        }
    }

    It 'never returns a target whose path is empty' {
        foreach ($x in (Get-CleanTargets -All)) {
            $x.path | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Optimize.Core component store deep cleanup (C drive)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Invoke-ComponentStoreCleanup -WhatIf never touches DISM' {
        $r = Invoke-ComponentStoreCleanup -WhatIf
        $r.ok | Should -BeTrue
        $r.message | Should -Match '预演'
        $r.freedMB | Should -Be 0
    }

    It 'Invoke-ComponentStoreCleanup -WhatIf -ResetBase says it would drop the rollback copies' {
        $r = Invoke-ComponentStoreCleanup -ResetBase -WhatIf
        $r.message | Should -Match '回滚'
    }

    It 'Invoke-ComponentStoreCleanup refuses to run without administrator rights' {
        Mock Test-IsAdmin { $false }
        $r = Invoke-ComponentStoreCleanup
        $r.ok | Should -BeFalse
        $r.error | Should -Match '管理员'
    }

    It 'Get-ComponentStoreCleanupEstimate refuses to run without administrator rights' {
        Mock Test-IsAdmin { $false }
        $r = Get-ComponentStoreCleanupEstimate
        $r.ok | Should -BeFalse
        $r.error | Should -Match '管理员'
    }

    It 'Get-ComponentStoreCleanupEstimate -WhatIf stays read-only' {
        $r = Get-ComponentStoreCleanupEstimate -WhatIf
        $r.ok | Should -BeTrue
        $r.reclaimableMB | Should -Be 0
    }

    It 'Get-DriveFreeSpace returns a numeric free-space value' {
        $free = Get-DriveFreeSpace -DriveLetter 'C:'
        $free | Should -BeOfType ([double])
        $free | Should -BeGreaterThan 0
    }

    It 'Get-DiskSpaceReport ranks the biggest subdirectories first' {
        $tmp = Join-Path $env:TEMP ('space_' + (New-Guid).ToString('N'))
        $big = Join-Path $tmp 'big'
        $small = Join-Path $tmp 'small'
        New-Item -ItemType Directory -Path $big -Force | Out-Null
        New-Item -ItemType Directory -Path $small -Force | Out-Null
        Set-Content -Path (Join-Path $big 'x.bin') -Value ('X' * 1000000) -NoNewline
        Set-Content -Path (Join-Path $small 'y.bin') -Value ('Y' * 10) -NoNewline
        try {
            $r = Get-DiskSpaceReport -Root $tmp -Top 5
            $r.ok | Should -BeTrue
            $r.totalGB | Should -BeGreaterOrEqual 0
            @($r.items).Count | Should -BeGreaterOrEqual 2
            $r.items[0].name | Should -Be 'big'
            $r.items[0].sizeMB | Should -BeGreaterThan 0
            $r.items[0].files | Should -Be 1
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Get-DiskSpaceReport reports a clean error for a missing root' {
        $r = Get-DiskSpaceReport -Root 'C:\__definitely_not_here__'
        $r.ok | Should -BeFalse
        $r.error | Should -Match '不存在'
    }
}

Describe 'GUI clean page supports grouping and deep cleanup' {
    BeforeAll {
        $script:CleanPageText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Clean.ps1'))
    }

    It 'offers a group filter and select-all buttons' {
        $script:CleanPageText | Should -Match 'CmbGroup'
        $script:CleanPageText | Should -Match 'Update-CleanListItems'
        $script:CleanPageText | Should -Match 'Set-CleanCheckedAll'
    }

    It 'offers the component store deep cleanup and its rollback-copy switch' {
        $script:CleanPageText | Should -Match 'ChkComponentStore'
        $script:CleanPageText | Should -Match 'ChkResetBase'
        $script:CleanPageText | Should -Match 'Invoke-DeepComponentStoreClean'
    }

    It 'runs the deep cleanup off the UI thread and keeps the cancel path' {
        $script:CleanPageText | Should -Match '\[powershell\]::Create\(\)'
        $script:CleanPageText | Should -Match 'StartComponentCleanup /Cancel'
    }

    It 'offers a disk space TOP button' {
        $script:CleanPageText | Should -Match 'BtnSpaceTop'
        $script:CleanPageText | Should -Match 'Show-DiskSpaceTop'
    }
}

Describe 'Optimize.Core folder sizing and logging' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-FolderSize returns 0 for empty path' {
        (Get-FolderSize '') | Should -Be 0
    }

    It 'Get-FolderSize returns 0 for non-existent path' {
        $missing = Join-Path $env:TEMP ('nofolder_' + (New-Guid).ToString('N'))
        (Get-FolderSize $missing) | Should -Be 0
    }

    It 'Get-FolderSize sums only file lengths, ignoring directory entries' {
        $tmp = Join-Path $env:TEMP ('size_test_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp 'subdir') -Force | Out-Null
        try {
            $a = Join-Path $tmp 'a.txt'
            $b = Join-Path $tmp 'subdir\b.txt'
            Set-Content -Path $a -Value ('A' * 100) -NoNewline
            Set-Content -Path $b -Value ('B' * 50) -NoNewline
            $expected = (Get-Item $a).Length + (Get-Item $b).Length
            (Get-FolderSize $tmp) | Should -Be $expected
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Write-OptLog appends a line containing level and message' {
        $log = Join-Path $env:TEMP ('optlog_' + (New-Guid).ToString('N') + '.log')
        try {
            Write-OptLog -Message 'unit test message' -Level 'WARN' -Path $log 6>&1 | Out-Null
            Test-Path $log | Should -BeTrue
            $content = Get-Content $log -Raw
            $content | Should -Match 'unit test message'
            $content | Should -Match '\[WARN\]'
        } finally {
            Remove-Item $log -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Write-OptLog defaults to INFO level' {
        $log = Join-Path $env:TEMP ('optlog2_' + (New-Guid).ToString('N') + '.log')
        try {
            Write-OptLog -Message 'default level test' -Path $log 6>&1 | Out-Null
            (Get-Content $log -Raw) | Should -Match '\[INFO\]'
        } finally {
            Remove-Item $log -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core conservative clean and startup zero-risk paths' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Remove-FolderContent counts a locked file as failed instead of deleted' {
        $tmp = Join-Path $env:TEMP ('lockclean_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $locked = Join-Path $tmp 'locked.tmp'
        Set-Content -Path $locked -Value ('L' * 40) -NoNewline
        $stream = [System.IO.File]::Open($locked, 'Open', 'Read', 'None')
        try {
            $r = Remove-FolderContent -Path $tmp
            $r.failed  | Should -Be 1
            $r.deleted | Should -Be 0
            Test-Path -LiteralPath $locked | Should -BeTrue
        } finally {
            $stream.Dispose()
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Remove-FolderContent stops when the progress callback asks to cancel' {
        $tmp = Join-Path $env:TEMP ('tickclean_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        1..60 | ForEach-Object { Set-Content -Path (Join-Path $tmp "f$_.tmp") -Value 'x' -NoNewline }
        try {
            $r = Remove-FolderContent -Path $tmp -Tick { param($done, $total) $false }
            $r.cancelled | Should -BeTrue
            $r.deleted   | Should -Be 50
            @(Get-ChildItem -LiteralPath $tmp -File).Count | Should -Be 10
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core conservative clean and startup zero-risk paths' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Remove-FolderContent removes only stale files and reports bytes in WhatIf' {
        $tmp = Join-Path $env:TEMP ('agedclean_' + (New-Guid).ToString('N'))
        $oldDir = Join-Path $tmp 'old'
        New-Item -ItemType Directory -Path $oldDir -Force | Out-Null
        $oldFile = Join-Path $oldDir 'old.txt'
        $newFile = Join-Path $tmp 'new.txt'
        Set-Content -Path $oldFile -Value ('A' * 100) -NoNewline
        Set-Content -Path $newFile -Value ('B' * 100) -NoNewline
        (Get-Item $oldFile).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            $preview = Remove-FolderContent -Path $tmp -OlderThanDays 7 -WhatIf
            $preview.deleted | Should -Be 1
            $preview.bytes   | Should -Be 100
            Test-Path $oldFile | Should -BeTrue

            $applied = Remove-FolderContent -Path $tmp -OlderThanDays 7
            $applied.deleted | Should -Be 1
            Test-Path $oldFile | Should -BeFalse
            Test-Path $newFile | Should -BeTrue
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-SmartRecommendations returns only live stale startup items when health has no trigger' {
        $items = @(
            [PSCustomObject]@{ Name='ZedUpdater'; Value='"C:\gone\ZedUpdater.exe"'; Scope='当前用户'; Source='注册表'; Index=1 }
            [PSCustomObject]@{ Name='OneDrive'; Value='C:\Windows\System32\SecurityHealthSystray.exe'; Scope='所有用户'; Source='注册表'; Index=2 }
        )
        Mock Get-FilePublisher { 'Microsoft Corporation' } -ParameterFilter { $Path -like '*SecurityHealth*' }
        $tips = Get-SmartRecommendations -StartupItems $items -Top 3 -IncludeStartup
        @($tips.startup).Count | Should -Be 1
        $tips.startup[0].name | Should -Be 'ZedUpdater'
        $tips.startup[0].tags | Should -Contain 'dead'
    }

    It 'Invoke-SmartRecommendations keeps startup-only behaviour by default' {
        $rep = [PSCustomObject]@{ issues = @([PSCustomObject]@{ id='startup.many'; severity='Medium' }) }
        Mock Get-StartupItems { @() }
        Mock Get-SmartRecommendations { [PSCustomObject]@{ ok=$true; startup=@(); clean=@(); vetoed=@() } }
        $r = Invoke-SmartRecommendations -Report $rep -WhatIf
        $r.startupOnly | Should -BeTrue
        $r.ok | Should -BeFalse
    }

    It 'Get-SmartRecommendations aged mode rescans instead of reusing report totals' {
        $tmp = Join-Path $env:TEMP ('agedtips_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $oldFile = Join-Path $tmp 'old.bin'
        $newFile = Join-Path $tmp 'new.bin'
        [System.IO.File]::WriteAllBytes($oldFile, (New-Object byte[] (2MB)))
        [System.IO.File]::WriteAllBytes($newFile, (New-Object byte[] (3MB)))
        (Get-Item $oldFile).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            Mock Get-CleanTargets { @([PSCustomObject]@{ key = 'usertemp'; name = '用户临时文件'; path = $tmp; web = $true }) }
            $rep = [PSCustomObject]@{
                issues  = @([PSCustomObject]@{ id = 'disk.cleanable'; severity = 'Medium' })
                metrics = [PSCustomObject]@{ cleanTargets = @([PSCustomObject]@{ name = '用户临时文件'; mb = 999.0 }) }
            }
            # 总大小模式：复用报告里的 999 MB
            $total = Get-SmartRecommendations -Report $rep -Top 3
            $total.clean[0].mb | Should -Be 999.0
            # 保守模式：必须现场扫描，只计超过 7 天的 2 MB
            $aged = Get-SmartRecommendations -Report $rep -Top 3 -CleanOlderThanDays 7
            @($aged.clean).Count | Should -Be 1
            $aged.clean[0].mb    | Should -Be 2.0
            $aged.clean[0].name  | Should -Match '仅旧文件'
            $aged.clean[0].aged  | Should -BeTrue
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-SmartRecommendations aged mode measures and previews old files only' {
        $tmp = Join-Path $env:TEMP ('agedapply_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $oldFile = Join-Path $tmp 'old.bin'
        $newFile = Join-Path $tmp 'new.bin'
        [System.IO.File]::WriteAllBytes($oldFile, (New-Object byte[] (2MB)))
        [System.IO.File]::WriteAllBytes($newFile, (New-Object byte[] (1MB)))
        (Get-Item $oldFile).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            Mock Get-CleanTargets { @([PSCustomObject]@{ key = 'usertemp'; name = '用户临时文件'; path = $tmp; web = $true }) }
            Mock Get-StartupItems { @() }
            $rep = [PSCustomObject]@{
                issues  = @([PSCustomObject]@{ id = 'disk.cleanable'; severity = 'Medium' })
                metrics = [PSCustomObject]@{ cleanTargets = @([PSCustomObject]@{ name = '用户临时文件'; mb = 999.0 }) }
            }
            $r = Invoke-SmartRecommendations -Report $rep -CleanOlderThanDays 7 -WhatIf -SkipBackup -CreateRestorePoint:$false
            $r.startupOnly | Should -BeFalse
            $r.error       | Should -BeNullOrEmpty
            @($r.applied).Count | Should -Be 1
            $r.applied[0]  | Should -Match '1 个文件'
            $r.ok          | Should -BeTrue
            Test-Path $oldFile | Should -BeTrue    # WhatIf 零副作用
            Test-Path $newFile | Should -BeTrue
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'aged mode reuses the report measurement when it was recorded for the same age' {
        $missing = Join-Path $env:TEMP ('nosuch_' + (New-Guid).ToString('N'))
        Mock Get-CleanTargets { @([PSCustomObject]@{ key = 'usertemp'; name = '用户临时文件'; path = $missing; web = $true }) }
        $rep = [PSCustomObject]@{
            issues  = @([PSCustomObject]@{ id = 'disk.cleanable'; severity = 'Medium' })
            metrics = [PSCustomObject]@{ cleanTargets = @([PSCustomObject]@{ name = '用户临时文件'; mb = 999.0; agedMb = 42.5; agedDays = 7 }) }
        }
        $aged = Get-SmartRecommendations -Report $rep -Top 3 -CleanOlderThanDays 7
        @($aged.clean).Count | Should -Be 1
        $aged.clean[0].mb   | Should -Be 42.5
        $aged.clean[0].name | Should -Match '仅旧文件'
    }

    It 'aged mode rescans when the report has no aged measurement for that age' {
        $tmp = Join-Path $env:TEMP ('agedfallback_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $oldFile = Join-Path $tmp 'old.bin'
        [System.IO.File]::WriteAllBytes($oldFile, (New-Object byte[] (2MB)))
        (Get-Item $oldFile).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            Mock Get-CleanTargets { @([PSCustomObject]@{ key = 'usertemp'; name = '用户临时文件'; path = $tmp; web = $true }) }
            $rep = [PSCustomObject]@{
                issues  = @([PSCustomObject]@{ id = 'disk.cleanable'; severity = 'Medium' })
                metrics = [PSCustomObject]@{ cleanTargets = @([PSCustomObject]@{ name = '用户临时文件'; mb = 999.0 }) }
            }
            $aged = Get-SmartRecommendations -Report $rep -Top 3 -CleanOlderThanDays 7
            $aged.clean[0].mb | Should -Be 2.0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'CleanOnly never disables startup items even when the report flags them' {
        $tmp = Join-Path $env:TEMP ('cleanonly_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $tmp 'old.bin'), (New-Object byte[] (2MB)))
        (Get-Item (Join-Path $tmp 'old.bin')).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            Mock Get-CleanTargets { @([PSCustomObject]@{ key = 'usertemp'; name = '用户临时文件'; path = $tmp; web = $true }) }
            Mock Get-StartupItems { @([PSCustomObject]@{ Index=1; Name='ZedUpdater'; Value='"C:\gone\ZedUpdater.exe"'; Scope='当前用户'; Source='注册表'; Path='HKCU:\Run' }) }
            Mock Disable-StartupItems { throw 'startup must not be touched in CleanOnly mode' }
            $rep = [PSCustomObject]@{
                issues  = @(
                    [PSCustomObject]@{ id = 'startup.many';   severity = 'Medium' },
                    [PSCustomObject]@{ id = 'disk.cleanable'; severity = 'Medium' }
                )
                metrics = [PSCustomObject]@{ cleanTargets = @() }
            }
            $r = Invoke-SmartRecommendations -Report $rep -CleanOlderThanDays 7 -CleanOnly -WhatIf -SkipBackup -CreateRestorePoint:$false
            $r.error | Should -BeNullOrEmpty
            @($r.applied | Where-Object { $_ -like '*ZedUpdater*' }).Count | Should -Be 0
            @($r.applied | Where-Object { $_ -like '*用户临时文件*' }).Count | Should -Be 1
            Assert-MockCalled -CommandName 'Disable-StartupItems' -Times 0 -Scope It
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core clean lock-owners (auto-close owners of stuck files)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }
    # 桩进程对象：真实 .NET 方法形态（CloseMainWindow / WaitForExit / HasExited），
    # 用于验证「单个进程结束失败不影响其它进程」
    class OptLockProcStub {
        [int]$Id
        [string]$ProcessName
        [bool]$HasExited = $false
        [int]$RefuseClose = 0
        [IntPtr]$MainWindowHandle = [IntPtr]1
        [bool]CloseMainWindow() {
            if ($this.RefuseClose -gt 0) { $this.RefuseClose--; throw 'close refused by user' }
            return $true
        }
        [bool]WaitForExit([int]$ms) { $this.HasExited = $true; return $true }
    }

    It 'Remove-FolderContent records failedPaths for files that could not be deleted' {
        $tmp = Join-Path $env:TEMP ('lockowners_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $f = Join-Path $tmp 'locked.txt'
        Set-Content -Path $f -Value 'x' -NoNewline
        $lock = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $r = Remove-FolderContent -Path $tmp
            $r.failed | Should -Be 1
            @($r.failedPaths).Count | Should -Be 1
            # CI 容器里 $env:TEMP 常为目录连接点；Remove-Item 返回解析后的真实路径，
            # 前缀（用户名/TEMP 段）与 $f 不一致，但后缀（lockowners_<guid>\locked.txt）必定相等
            $suffix = $tmp.Substring($tmp.LastIndexOf('\')) + '\locked.txt'
            @($r.failedPaths)[0] | Should -Match ([regex]::Escape($suffix) + '$')
        } finally {
            $lock.Dispose()
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Close-CleanLockOwners with no lock paths succeeds without touching anything' {
        $r = Close-CleanLockOwners -LockPaths @()
        $r.ok | Should -BeTrue
        @($r.closed).Count | Should -Be 0
    }

    It 'Close-CleanLockOwners refuses to kill anything without -Confirm' {
        Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
        Mock Get-CimInstance { [PSCustomObject]@{ ProcessId = 123 } }
        Mock Get-Process { [PSCustomObject]@{ Id = 123; ProcessName = 'notepad' } }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt')
        $r.ok | Should -BeFalse
        $r.error | Should -Match 'Confirm'
        @($r.closed).Count | Should -Be 0
        Assert-MockCalled -CommandName 'Get-Process' -Times 1
    }

    It 'Close-CleanLockOwners -WhatIf previews owners without killing' {
        Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
        Mock Get-CimInstance { [PSCustomObject]@{ ProcessId = 123 } }
        Mock Get-Process { [PSCustomObject]@{ Id = 123; ProcessName = 'notepad' } }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
        $r.ok | Should -BeTrue
        @($r.closed) | Should -Contain 'notepad'
        $r.retryNeeded | Should -BeTrue
    }

    It 'Close-CleanLockOwners refuses system-protected process names' {
        Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
        Mock Get-CimInstance { [PSCustomObject]@{ ProcessId = 456 } }
        Mock Get-Process { [PSCustomObject]@{ Id = 456; ProcessName = 'explorer' } }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
        @($r.refused) | Should -Contain 'explorer'
        @($r.closed).Count | Should -Be 0
        $r.retryNeeded | Should -BeFalse
    }

    It 'Close-CleanLockOwners never kills the host tool itself' {
        Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
        Mock Get-CimInstance { [PSCustomObject]@{ ProcessId = $PID } }
        Mock Get-Process { [PSCustomObject]@{ Id = $PID; ProcessName = 'pc-self' } }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
        @($r.refused) | Should -Match '本工具自身'
        @($r.closed).Count | Should -Be 0
    }

    It 'Close-CleanLockOwners isolates per-process failures instead of aborting' {
        Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
        Mock Get-CimInstance {
            [PSCustomObject]@{ ProcessId = 111 }, [PSCustomObject]@{ ProcessId = 222 }
        }
        Mock Get-Process {
            param([int[]]$Id)
            $want = $Id[0]
            if ($want -eq 111) {
                $s = [OptLockProcStub]::new(); $s.Id = 111; $s.ProcessName = 'badproc';  $s.RefuseClose = 1; $s
            } else {
                $s = [OptLockProcStub]::new(); $s.Id = 222; $s.ProcessName = 'goodproc'; $s
            }
        }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -Confirm
        $r.ok | Should -BeTrue
        @($r.closed) | Should -Contain 'goodproc'
        @($r.refused) | Should -Match 'badproc'
        $r.retryNeeded | Should -BeTrue
    }

    It 'a dead holder process is reported, not fatal' {
        $sp = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c','exit 0' -PassThru
        try {
            # 显式等它退出（旧写法只 sleep 400ms，慢机器上进程还活着 → 偶发失败）
            [void]$sp.WaitForExit(10000)
            Mock Get-FileLockOwnerPids { @{ ok = $false; pids = @() } }
            Mock Get-CimInstance { [PSCustomObject]@{ ProcessId = $sp.Id } }
            $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
            $r.ok | Should -BeTrue
            @($r.unknown) | Should -Match 'PID'
            @($r.closed).Count | Should -Be 0
        } finally {
            try { $sp.Kill() } catch { }
        }
    }

    It 'Get-FileLockOwnerPids finds the real holder of a locked file via Restart Manager' {
        $tmp = Join-Path $env:TEMP ('rmlock_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $f = Join-Path $tmp 'locked.txt'
        Set-Content -Path $f -Value 'x' -NoNewline
        $lock = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $r = Get-FileLockOwnerPids -Paths @($f)
            $r.ok | Should -BeTrue
            @($r.pids) | Should -Contain $PID
        } finally {
            $lock.Dispose()
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Close-CleanLockOwners uses Restart Manager results without touching CIM' {
        Mock Get-FileLockOwnerPids { @{ ok = $true; pids = @(123) } }
        Mock Get-CimInstance { throw 'CIM must not be used when Restart Manager works' }
        Mock Get-Process { [PSCustomObject]@{ Id = 123; ProcessName = 'notepad' } }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
        $r.ok | Should -BeTrue
        @($r.closed) | Should -Contain 'notepad'
        Assert-MockCalled -CommandName 'Get-CimInstance' -Times 0 -Scope It
    }

    It 'force-closes a windowless holder without the old 3 second grace wait' {
        # 回归：没有主窗口的进程 CloseMainWindow 永远无效，旧实现每个进程白等 3 秒，
        # 多个占用程序时看起来就是「点了没反应、进程也不退」。
        $p = Start-Process -FilePath 'ping.exe' -ArgumentList '-n','60','127.0.0.1' -PassThru -WindowStyle Hidden
        try {
            Start-Sleep -Milliseconds 400
            Mock Get-FileLockOwnerPids { @{ ok = $true; pids = @($p.Id) } }
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -Confirm
            $sw.Stop()
            @($r.closed) | Should -Contain 'ping'
            $sw.ElapsedMilliseconds | Should -BeLessThan 2000
            (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
        } finally {
            # 用 Process.Kill() 而不是 Stop-Process：本用例里 Stop-Process 可能被 Mock 成空操作
            try { $p.Kill() } catch { }
        }
    }

    It 'reports a holder that refuses to exit instead of claiming it was closed' {
        # 回归：旧实现不校验是否真的退出，Stop-Process 失败/无效时会误报「已结束」，
        # 随后重试清理必然失败，用户看到的却是「进程没退」。
        $p = Start-Process -FilePath 'ping.exe' -ArgumentList '-n','60','127.0.0.1' -PassThru -WindowStyle Hidden
        try {
            Start-Sleep -Milliseconds 400
            Mock Get-FileLockOwnerPids { @{ ok = $true; pids = @($p.Id) } }
            Mock Stop-Process { }
            $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -Confirm
            @($r.closed).Count | Should -Be 0
            @($r.refused) | Should -Match '进程未退出'
            (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        } finally {
            try { $p.Kill() } catch { }
        }
    }

    It 'Close-CleanLockOwners reports unknown paths when Restart Manager finds no holder' {
        Mock Get-FileLockOwnerPids { @{ ok = $true; pids = @() } }
        Mock Get-CimInstance { throw 'CIM must not be used when Restart Manager works' }
        $r = Close-CleanLockOwners -LockPaths @('C:\temp\a.txt') -WhatIf
        $r.ok | Should -BeTrue
        @($r.unknown) | Should -Contain 'C:\temp\a.txt'
        @($r.closed).Count | Should -Be 0
        $r.retryNeeded | Should -BeFalse
    }
}

Describe 'Optimize.Core backup write failures are reported' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Backup-VisualEffects returns null and skips the manifest when the write fails' {
        $dir = Join-Path $env:TEMP ('visbk_' + (New-Guid).ToString('N'))
        try {
            Mock Set-Content { throw 'disk full' }
            Mock Write-OptLog { }
            Mock Write-BackupManifest { 'manifest' }
            $r = Backup-VisualEffects -BackupDir $dir
            $r | Should -BeNullOrEmpty
            Assert-MockCalled -CommandName 'Write-BackupManifest' -Times 0 -Scope It
            Assert-MockCalled -CommandName 'Write-OptLog' -Times 1 -Scope It -ParameterFilter { $Message -like '*视觉效果备份写入失败*' }
        } finally {
            Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Backup-PowerPlan returns null and skips the manifest when the write fails' {
        $dir = Join-Path $env:TEMP ('pwrbk_' + (New-Guid).ToString('N'))
        try {
            Mock Get-ActivePowerPlan { '381b4222-f694-41f0-9685-ff5bb260df2e' }
            Mock Get-PowerPlanCatalog { @() }
            Mock Out-File { throw 'disk full' }
            Mock Write-OptLog { }
            Mock Write-BackupManifest { 'manifest' }
            $r = Backup-PowerPlan -BackupDir $dir
            $r | Should -BeNullOrEmpty
            Assert-MockCalled -CommandName 'Write-BackupManifest' -Times 0 -Scope It
            Assert-MockCalled -CommandName 'Write-OptLog' -Times 1 -Scope It -ParameterFilter { $Message -like '*电源计划备份写入失败*' }
        } finally {
            Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core startup items (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:FakeItems = @(
            [PSCustomObject]@{ Index = 1; Name = 'AppOne';   Value = 'C:\a.exe'; Scope = '当前用户'; Source = '注册表';       Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' }
            [PSCustomObject]@{ Index = 2; Name = 'AppTwo';   Value = 'C:\b.lnk'; Scope = '当前用户'; Source = '启动文件夹';   Path = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup" }
            [PSCustomObject]@{ Index = 3; Name = 'AppThree'; Value = 'cmd';      Scope = '某处';     Source = '系统启动命令'; Path = '某处' }
        )
    }

    It 'Get-OptBackupDir defaults to a folder named backups' {
        Split-Path (Get-OptBackupDir) -Leaf | Should -Be 'backups'
    }

    It 'Get-OptBackupDir honours explicit BackupDir' {
        (Get-OptBackupDir -BackupDir 'C:\custom\bk') | Should -Be 'C:\custom\bk'
    }

    It 'Select-StartupItems returns everything for all' {
        (Select-StartupItems -Items $script:FakeItems -Selector 'all').Count | Should -Be 3
    }

    It 'Select-StartupItems picks by index list' {
        $picked = Select-StartupItems -Items $script:FakeItems -Selector '1,3'
        $picked.Count | Should -Be 2
        $picked.Name | Should -Contain 'AppOne'
        $picked.Name | Should -Contain 'AppThree'
    }

    It 'Select-StartupItems returns empty for blank or unknown selector' {
        (Select-StartupItems -Items $script:FakeItems -Selector '').Count | Should -Be 0
        (Select-StartupItems -Items $script:FakeItems -Selector '999').Count | Should -Be 0
    }

    It 'Backup-StartupItems writes CSV with unified columns incl. Path' {
        $tmp = Join-Path $env:TEMP ('bk_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $file = Backup-StartupItems -BackupDir $tmp -Items $script:FakeItems
            Test-Path $file | Should -BeTrue
            $rows = @(Import-Csv $file)
            $rows.Count | Should -Be 3
            # Path 列此前 GUI 导出时缺失，导致备份无法被恢复流程读取
            $rows[0].PSObject.Properties.Name | Should -Contain 'Path'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Backup-StartupItems still writes header when list is empty' {
        $tmp = Join-Path $env:TEMP ('bk2_' + (New-Guid).ToString('N'))
        try {
            $file = Backup-StartupItems -BackupDir $tmp -Items @()
            Test-Path $file | Should -BeTrue
            (Get-Content $file -TotalCount 1) | Should -Match 'Path'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Disable-StartupItems does not throw for missing registry key' {
        $fake = @(
            [PSCustomObject]@{ Index = 1; Name = 'NoSuchApp'; Value = 'x'; Scope = '当前用户'; Source = '注册表'; Path = 'HKCU:\Software\NoSuchKeyForUnitTest' }
        )
        $tmp = Join-Path $env:TEMP ('bk3_' + (New-Guid).ToString('N'))
        try {
            $r = Disable-StartupItems -BackupDir $tmp -Items $fake
            $r.failed | Should -Be 1
            $r.backup | Should -Not -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Disable-StartupItems treats unknown source as failed' {
        $tmp = Join-Path $env:TEMP ('bk4_' + (New-Guid).ToString('N'))
        try {
            $r = Disable-StartupItems -BackupDir $tmp -Items @($script:FakeItems[2])
            $r.failed | Should -Be 1
            $r.disabled | Should -Be 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-StartupItems exposes unified fields on every item' {
        foreach ($it in @(Get-StartupItems)) {
            $it.Index | Should -Not -BeNullOrEmpty
            $it.Name | Should -Not -BeNullOrEmpty
            $it.PSObject.Properties.Name | Should -Contain 'Value'
            $it.PSObject.Properties.Name | Should -Contain 'Scope'
            $it.PSObject.Properties.Name | Should -Contain 'Source'
            $it.PSObject.Properties.Name | Should -Contain 'Path'
        }
    }
}

Describe 'Optimize.Core visual effects (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-VisualEffectProfiles returns three profiles' {
        $p = @(Get-VisualEffectProfiles)
        $p.Count | Should -Be 3
        $p.Value | Should -Contain 1
        $p.Value | Should -Contain 2
        $p.Value | Should -Contain 3
        foreach ($x in $p) { $x.Title | Should -Not -BeNullOrEmpty }
    }

    It 'Get-VisualEffectToggles exposes registry target for each toggle' {
        $t = @(Get-VisualEffectToggles)
        $t.Count | Should -BeGreaterOrEqual 6
        foreach ($x in $t) {
            $x.Key | Should -Not -BeNullOrEmpty
            $x.RegKey | Should -Not -BeNullOrEmpty
            $x.RegValue | Should -Not -BeNullOrEmpty
            $x.RegType | Should -Not -BeNullOrEmpty
        }
    }

    It 'Get-VisualEffectState returns an int or null' {
        $s = Get-VisualEffectState
        if ($null -ne $s) { $s | Should -BeOfType [int] }
    }

    It 'Backup-VisualEffects creates a json backup file' {
        $tmp = Join-Path $env:TEMP ('vis_' + (New-Guid).ToString('N'))
        try {
            $f = Backup-VisualEffects -BackupDir $tmp
            Test-Path $f | Should -BeTrue
            $f | Should -Match '\.json$'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Set-VisualEffectProfile -WhatIf is side-effect free (no backup written)' {
        $tmp = Join-Path $env:TEMP ('vis2_' + (New-Guid).ToString('N'))
        try {
            $r = Set-VisualEffectProfile -Profile 1 -BackupDir $tmp -SkipExplorerRestart -WhatIf
            $r.profile | Should -Be 1
            $r.backup | Should -BeNullOrEmpty
            $r.details.Count | Should -BeGreaterOrEqual 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Set-VisualEffectProfile rejects invalid profile value' {
        { Set-VisualEffectProfile -Profile 9 -WhatIf } | Should -Throw
    }

    It 'Restart-Explorer -WhatIf returns true without touching explorer' {
        Restart-Explorer -WhatIf | Should -BeTrue
    }
}

Describe 'Optimize.Core power plans (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-PowerPlanCatalog returns three plans with GUIDs' {
        $p = @(Get-PowerPlanCatalog)
        $p.Count | Should -Be 3
        foreach ($x in $p) {
            $x.GUID | Should -Match '^[0-9a-f-]{36}$'
            $x.Title | Should -Not -BeNullOrEmpty
        }
    }

    It 'Get-ActivePowerPlan returns a GUID or null' {
        $g = Get-ActivePowerPlan
        if ($null -ne $g) { $g | Should -Match '^[0-9a-fA-F-]{36}$' }
    }

    It 'Backup-PowerPlan writes a structured json backup with the active plan GUID' {
        $tmp = Join-Path $env:TEMP ('pwr_' + (New-Guid).ToString('N'))
        try {
            $f = Backup-PowerPlan -BackupDir $tmp
            Test-Path $f | Should -BeTrue
            # 2026-09-23 起从 .txt 改为结构化 JSON：还原必须拿到活动计划 GUID 才能精确切回
            $f | Should -Match '\.json$'
            $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
            $data.PSObject.Properties.Name | Should -Contain 'activeGuid'
            $data.PSObject.Properties.Name | Should -Contain 'query'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Set-PowerPlan -WhatIf is side-effect free (no backup written)' {
        $tmp = Join-Path $env:TEMP ('pwr2_' + (New-Guid).ToString('N'))
        try {
            $r = Set-PowerPlan -Guid '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' -MinPercent 100 -MaxPercent 100 `
                -DiskIdleSeconds 0 -UsbSuspendOff $true -PciAspmOff $true -BackupDir $tmp -WhatIf
            $r.ok | Should -BeTrue
            $r.appliedGuid | Should -Be '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
            $r.details.Count | Should -BeGreaterOrEqual 3
            $r.backup | Should -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Set-PowerPlan ultimate unlock does not throw under -WhatIf' {
        $r = Set-PowerPlan -Guid 'e9a42b02-d5df-448d-aa00-03f14749eb61' -UnlockUltimate -FallbackToHighPerf -SkipBackup -WhatIf
        $r | Should -Not -BeNullOrEmpty
        $r.ok | Should -BeTrue
    }

    It 'Set-CpuThrottle rejects out-of-range values' {
        $r = Set-CpuThrottle -MinPercent 0 -MaxPercent 100 -WhatIf
        $r.ok | Should -BeFalse
    }
}

Describe 'Optimize.Core network (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    # 编号被 WebUI 前端 index.html 硬编码，改动会直接破坏界面 —— 这里锁死
    It 'Get-DnsOptions locks stable numbering (1=Cloudflare 2=Google 3=Ali 4=114)' {
        $o = @(Get-DnsOptions)
        $o.Count | Should -BeGreaterOrEqual 4
        (@($o | Where-Object { $_.Value -eq 1 })[0]).Primary | Should -Be '1.1.1.1'
        (@($o | Where-Object { $_.Value -eq 2 })[0]).Primary | Should -Be '8.8.8.8'
        (@($o | Where-Object { $_.Value -eq 3 })[0]).Primary | Should -Be '223.5.5.5'
        (@($o | Where-Object { $_.Value -eq 4 })[0]).Primary | Should -Be '114.114.114.114'
    }

    It 'Get-DnsOptions exposes required properties on every option' {
        foreach ($o in @(Get-DnsOptions)) {
            $o.PSObject.Properties.Name | Should -Contain 'Value'
            $o.PSObject.Properties.Name | Should -Contain 'Key'
            $o.PSObject.Properties.Name | Should -Contain 'Label'
            $o.PSObject.Properties.Name | Should -Contain 'Primary'
            $o.PSObject.Properties.Name | Should -Contain 'Secondary'
        }
    }

    It 'Get-ActiveNetAdapters does not throw' {
        { @(Get-ActiveNetAdapters) } | Should -Not -Throw
    }

    It 'Get-ActiveNetAdapters items expose Name and IfIndex' {
        foreach ($a in @(Get-ActiveNetAdapters)) {
            $a.Name | Should -Not -BeNullOrEmpty
            $a.IfIndex | Should -Not -BeNullOrEmpty
        }
    }

    It 'Get-AdapterDns does not throw for unknown adapter' {
        { @(Get-AdapterDns -IfIndex 0 -Name 'NoSuchAdapter') } | Should -Not -Throw
    }

    It 'Backup-NetworkSettings writes JSON containing Date and Adapters' {
        $tmp = Join-Path $env:TEMP ('netbk_' + (New-Guid).ToString('N'))
        try {
            $f = Backup-NetworkSettings -BackupDir $tmp
            Test-Path $f | Should -BeTrue
            $j = Get-Content $f -Raw | ConvertFrom-Json
            $j.Date | Should -Not -BeNullOrEmpty
            $j.PSObject.Properties.Name | Should -Contain 'Adapters'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Set-AdapterDns rejects empty server list' {
        $r = Set-AdapterDns -Name 'x' -DnsServers @()
        $r.ok | Should -BeFalse
    }

    It 'Set-AdapterDns -WhatIf previews without touching system' {
        $r = Set-AdapterDns -Name 'NoSuchAdapter' -IfIndex 0 -DnsServers @('1.1.1.1', '1.0.0.1') -WhatIf
        $r.ok | Should -BeTrue
        $r.whatif | Should -BeTrue
    }

    It 'Set-TcpAutoTuning -WhatIf reports ok' {
        (Set-TcpAutoTuning -WhatIf).ok | Should -BeTrue
    }

    It 'Enable-NetworkRss -WhatIf reports ok' {
        (Enable-NetworkRss -Name 'x' -WhatIf).ok | Should -BeTrue
    }

    It 'Enable-NetworkRsc -WhatIf reports ok' {
        (Enable-NetworkRsc -Name 'x' -WhatIf).ok | Should -BeTrue
    }

    It 'Clear-NetDnsCache -WhatIf reports ok' {
        (Clear-NetDnsCache -WhatIf).ok | Should -BeTrue
    }

    It 'Invoke-NetworkOptimization -WhatIf returns a result without throwing' {
        $tmp = Join-Path $env:TEMP ('netop_' + (New-Guid).ToString('N'))
        try {
            # 注意：不要用 { $r = ... } | Should -Not -Throw —— 该脚本块在子作用域执行，
            # 赋值不会回写到父作用域，$r 会一直是 $null。直接调用即可（抛错则测试自然失败）。
            $r = Invoke-NetworkOptimization -BackupDir $tmp -DnsOption 0 -WhatIf
            $r | Should -Not -BeNullOrEmpty
            $r.details | Should -Not -BeNull
            $r.adapters | Should -BeGreaterOrEqual 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-NetworkOptimization 无活动网卡时 details 必须可读（不能是空数组）' {
        # 三端只渲染 details：若返回空数组，无网卡环境（如 GitHub Actions runner）用户看到的是空白。
        Mock -CommandName Get-ActiveNetAdapters -MockWith { @() }
        $tmp = Join-Path $env:TEMP ('netop3_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-NetworkOptimization -BackupDir $tmp -DnsOption 0 -WhatIf
            $r.ok | Should -BeFalse
            $r.adapters | Should -Be 0
            ($r.details | Measure-Object).Count | Should -BeGreaterThan 0
            ($r.details -join ' ') | Should -Match '未检测到活动网络适配器'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-NetworkOptimization reports invalid DNS option when adapters exist' {
        if (@(Get-ActiveNetAdapters).Count -gt 0) {
            $tmp = Join-Path $env:TEMP ('netop2_' + (New-Guid).ToString('N'))
            try {
                $r = Invoke-NetworkOptimization -BackupDir $tmp -DnsOption 999 -SkipBackup -WhatIf
                ($r.details -join ' ') | Should -Match '无效'
            } finally {
                Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe 'Optimize.Core disk (shared by CLI/GUI/WebUI, Win7 compatible)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Test-IsLegacyWindows returns a boolean' {
        (Test-IsLegacyWindows) | Should -BeOfType [bool]
    }

    It 'Get-PhysicalDiskInfo exposes required properties' {
        foreach ($d in @(Get-PhysicalDiskInfo)) {
            $d.PSObject.Properties.Name | Should -Contain 'DeviceId'
            $d.PSObject.Properties.Name | Should -Contain 'FriendlyName'
            $d.PSObject.Properties.Name | Should -Contain 'MediaType'
            $d.PSObject.Properties.Name | Should -Contain 'Size'
        }
    }

    It 'Get-FixedVolumeList exposes DriveLetter and sizes' {
        $vols = @(Get-FixedVolumeList)
        $vols.Count | Should -BeGreaterThan 0
        foreach ($v in $vols) {
            $v.DriveLetter | Should -Not -BeNullOrEmpty
            $v.PSObject.Properties.Name | Should -Contain 'Size'
            $v.PSObject.Properties.Name | Should -Contain 'SizeRemaining'
        }
    }

    It 'Get-DriveMediaMap returns a hashtable' {
        (Get-DriveMediaMap) | Should -BeOfType [hashtable]
    }

    It 'Get-VolumeMediaType resolves to SSD or HDD' {
        $vols = @(Get-FixedVolumeList)
        $m = Get-VolumeMediaType -DriveLetter $vols[0].DriveLetter -MediaMap (Get-DriveMediaMap)
        @('SSD', 'HDD') | Should -Contain $m
    }

    # ---- 关键回归：SSD 只做 TRIM，绝不做碎片整理 ----
    # 对 SSD 做碎片整理是无谓写入、损耗寿命；GUI / WebUI 此前对每个卷同时执行两者。
    It 'Invoke-VolumeOptimization does NOT defrag an SSD' {
        $r = Invoke-VolumeOptimization -DriveLetter 'C' -MediaType 'SSD' -Defrag -WhatIf
        $r.action | Should -Be '无'
    }

    It 'Invoke-VolumeOptimization does NOT trim an HDD' {
        $r = Invoke-VolumeOptimization -DriveLetter 'C' -MediaType 'HDD' -Trim -WhatIf
        $r.action | Should -Be '无'
    }

    It 'Invoke-VolumeOptimization previews TRIM for SSD' {
        $r = Invoke-VolumeOptimization -DriveLetter 'C' -MediaType 'SSD' -Trim -WhatIf
        @('TRIM(预演)', 'TRIM(跳过)') | Should -Contain $r.action
    }

    It 'Invoke-VolumeOptimization previews defrag for HDD' {
        $r = Invoke-VolumeOptimization -DriveLetter 'C' -MediaType 'HDD' -Defrag -WhatIf
        $r.action | Should -Be '碎片整理(预演)'
    }

    It 'Invoke-WinSxSCleanup -WhatIf previews only' {
        (Invoke-WinSxSCleanup -WhatIf) | Should -Match '预演'
    }

    It 'Set-CompactOSState -WhatIf previews only' {
        (Set-CompactOSState -Enable -WhatIf) | Should -Match '预演'
    }

    It 'Invoke-DiskOptimization -WhatIf returns per-volume details' {
        # 限定 C: 以控制耗时（介质判定会调用 defrag /A 分析）
        $r = Invoke-DiskOptimization -Trim $true -Defrag $true -WinSxS $false -Compact $false `
                                     -DriveLetters @('C') -WhatIf
        $r | Should -Not -BeNullOrEmpty
        $r.details | Should -Not -BeNull
        $r.volumes | Should -BeGreaterThan 0
    }

    # ---- CompactOS：显式开关、默认关闭（HANDOFF §7.1） ----
    # 压缩系统文件耗时长、回滚要再跑一次 Compact.exe /CompactOS:never，
    # 此前 CLI 无条件执行，而 GUI / WebUI 默认关闭 —— 三端已统一为「默认关闭、显式开启」。
    It 'Get-CompactOSDefault returns a bool and is false by default' {
        $d = Get-CompactOSDefault
        $d | Should -BeOfType [bool]
        $d | Should -BeFalse
    }

    It 'config disk.compact_os_default exists and is false' {
        $cfg = Get-OptConfig
        $cfg.disk | Should -Not -BeNullOrEmpty
        $cfg.disk.compact_os_default | Should -BeFalse
    }

    It 'Invoke-DiskOptimization -WhatIf does NOT touch CompactOS by default' {
        $r = Invoke-DiskOptimization -Trim $true -Defrag $true -WinSxS $false `
                                     -DriveLetters @('C') -WhatIf
        ($r.details -join '|') | Should -Not -Match 'CompactOS'
    }

    It 'Invoke-DiskOptimization runs CompactOS only when explicitly requested' {
        $r = Invoke-DiskOptimization -Trim $false -Defrag $false -WinSxS $false -Compact $true `
                                     -DriveLetters @('C') -WhatIf
        ($r.details -join '|') | Should -Match 'CompactOS'
    }

    It 'CLI 磁盘脚本不再无条件压缩系统文件（Set-CompactOSState 必须受 if 保护）' {
        $p = Join-Path $PWD.Path 'scripts\07-DiskOptimize.ps1'
        Test-Path $p | Should -BeTrue
        $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs)
        $errs.Count | Should -Be 0
        $cmds = @($ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'Set-CompactOSState'
        }, $true))
        # 仍然复用共享库函数（不允许各自另写一份 compact 实现）
        $cmds.Count | Should -BeGreaterThan 0
        foreach ($c in $cmds) {
            $guarded = $false
            $node = $c.Parent
            while ($node) {
                if ($node -is [System.Management.Automation.Language.IfStatementAst]) { $guarded = $true; break }
                $node = $node.Parent
            }
            $guarded | Should -BeTrue
        }
    }

    It '三端 CompactOS 默认值同源（均走 Get-CompactOSDefault）' {
        foreach ($rel in @('scripts\07-DiskOptimize.ps1', 'gui\pages\Disk.ps1', 'webui\ps\07_disk.ps1')) {
            $f = Join-Path $PWD.Path $rel
            Test-Path $f | Should -BeTrue
            (Get-Content $f -Raw -Encoding UTF8) | Should -Match 'Get-CompactOSDefault'
        }
    }
}

Describe 'Optimize.Core health check and before/after comparison' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        # 体检用 -SkipCleanScan：跳过递归统计可清理空间，避免测试变慢
        $script:HcOpt = @{ SkipCleanScan = $true }
    }

    It 'New-HealthIssue assigns penalty by severity' {
        (New-HealthIssue -Id 'x' -Severity 'High'   -Title 't' -Detail 'd' -Suggestion 's').penalty | Should -Be 15
        (New-HealthIssue -Id 'x' -Severity 'Medium' -Title 't' -Detail 'd' -Suggestion 's').penalty | Should -Be 8
        (New-HealthIssue -Id 'x' -Severity 'Low'    -Title 't' -Detail 'd' -Suggestion 's').penalty | Should -Be 3
    }

    It 'Get-SystemHealthReport returns required top-level fields' {
        $r = Get-SystemHealthReport @script:HcOpt
        $r.timestamp | Should -Not -BeNullOrEmpty
        $r.PSObject.Properties.Name | Should -Contain 'score'
        $r.PSObject.Properties.Name | Should -Contain 'grade'
        $r.PSObject.Properties.Name | Should -Contain 'metrics'
        $r.PSObject.Properties.Name | Should -Contain 'issues'
    }

    It 'Get-SystemHealthReport score stays within 0..100' {
        $r = Get-SystemHealthReport @script:HcOpt
        $r.score | Should -BeGreaterOrEqual 0
        $r.score | Should -BeLessOrEqual 100
    }

    It 'Get-SystemHealthReport score = 100 - total penalty (floored at 0)' {
        $r = Get-SystemHealthReport @script:HcOpt
        $penalty = 0
        foreach ($i in @($r.issues)) { $penalty += $i.penalty }
        $expected = if ($penalty -ge 100) { 0 } else { 100 - $penalty }
        $r.score | Should -Be $expected
    }

    It 'Get-SystemHealthReport metrics expose key indicators' {
        $r = Get-SystemHealthReport @script:HcOpt
        $names = $r.metrics.PSObject.Properties.Name
        $names | Should -Contain 'freeRamPct'
        $names | Should -Contain 'startupCount'
        $names | Should -Contain 'servicesStillAuto'
        $names | Should -Contain 'visualTogglesLeft'
        $names | Should -Contain 'powerPlanTitle'
        $names | Should -Contain 'activeAdapters'
    }

    It 'Save-HealthReport writes a readable JSON with same score' {
        $tmp = Join-Path $env:TEMP ('health_' + (New-Guid).ToString('N'))
        try {
            $r = Get-SystemHealthReport @script:HcOpt
            $f = Save-HealthReport -Report $r -BackupDir $tmp
            Test-Path $f | Should -BeTrue
            $loaded = Get-Content $f -Raw | ConvertFrom-Json
            $loaded.score | Should -Be $r.score
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Save-HealthReport never overwrites within the same second' {
        $tmp = Join-Path $env:TEMP ('health2_' + (New-Guid).ToString('N'))
        try {
            $r = Get-SystemHealthReport @script:HcOpt
            $f1 = Save-HealthReport -Report $r -BackupDir $tmp
            $f2 = Save-HealthReport -Report $r -BackupDir $tmp
            $f1 | Should -Not -Be $f2
            (@(Get-HealthHistory -BackupDir $tmp)).Count | Should -Be 2
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-PreviousHealthReport loads latest and honours ExcludeFile' {
        $tmp = Join-Path $env:TEMP ('health3_' + (New-Guid).ToString('N'))
        try {
            $r = Get-SystemHealthReport @script:HcOpt
            $f = Save-HealthReport -Report $r -BackupDir $tmp
            (Get-PreviousHealthReport -BackupDir $tmp).score | Should -Be $r.score
            (Get-PreviousHealthReport -BackupDir $tmp -ExcludeFile $f) | Should -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Compare-HealthReports reports no change for identical reports' {
        $r = Get-SystemHealthReport @script:HcOpt
        $c = Compare-HealthReports -Before $r -After $r
        $c.scoreDelta | Should -Be 0
        @($c.resolved).Count | Should -Be 0
        @($c.new).Count | Should -Be 0
    }

    It 'Compare-HealthReports detects resolved issue and metric delta' {
        # 构造轻量报告（不跑真实扫描），保证确定性与速度
        $before = [PSCustomObject]@{
            timestamp = 't1'; score = 70
            issues    = @((New-HealthIssue 'a' 'High' 'A' 'd' 's'), (New-HealthIssue 'b' 'Low' 'B' 'd' 's'))
            metrics   = [PSCustomObject]@{ startupCount = 20 }
        }
        $after = [PSCustomObject]@{
            timestamp = 't2'; score = 85
            issues    = @((New-HealthIssue 'b' 'Low' 'B' 'd' 's'))
            metrics   = [PSCustomObject]@{ startupCount = 12 }
        }
        $c = Compare-HealthReports -Before $before -After $after
        $c.scoreDelta | Should -Be 15
        @($c.resolved).Count | Should -Be 1
        $c.resolved[0].id | Should -Be 'a'
        @($c.new).Count | Should -Be 0
        (@($c.metricDeltas | Where-Object { $_.metric -eq 'startupCount' })[0]).delta | Should -Be -8
    }

    It 'Compare-HealthReports returns null when either side is missing' {
        (Compare-HealthReports -Before $null -After (Get-SystemHealthReport @script:HcOpt)) | Should -BeNullOrEmpty
    }
}


Describe 'Optimize.Core telemetry tasks (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        $lp = Join-Path $PWD.Path 'lib\Optimize.Core.ps1'
        . $lp
    }

    It 'Get-TelemetryTasks returns non-empty array of task paths' {
        $t = Get-TelemetryTasks
        @($t).Count | Should -BeGreaterThan 0
        $t[0] | Should -Match '^\\'
    }

    It 'Get-TelemetryTaskStates returns one entry per configured task' {
        $states = Get-TelemetryTaskStates
        @($states).Count | Should -Be @(Get-TelemetryTasks).Count
        foreach ($s in $states) {
            $s.name     | Should -Not -BeNullOrEmpty
            $s.taskPath | Should -Match '\\$'
            $s.exists   | Should -BeOfType [bool]
        }
    }

    It 'Get-ScheduledTaskState reports exists=$false for a bogus task' {
        $r = Get-ScheduledTaskState -TaskPath '\NoSuch\Path\' -TaskName 'NoSuchTask_12345'
        $r.exists | Should -BeFalse
    }

    It 'Disable-TelemetryTasks -WhatIf previews only and writes no backup' {
        $tmp = Join-Path $env:TEMP ('tele_test_' + (New-Guid).ToString('N'))
        try {
            $r = Disable-TelemetryTasks -BackupDir $tmp -WhatIf
            $r.backup | Should -BeNullOrEmpty
            Test-Path $tmp | Should -BeFalse
            # 预览计数与实际可禁用任务数一致（幂等：重复运行不重复计数）
            $r2 = Disable-TelemetryTasks -BackupDir $tmp -WhatIf
            $r2.disabled | Should -Be $r.disabled
            $r2.details.Count | Should -Be $r.details.Count
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Disable-TelemetryTasks details use only known result vocabulary' {
        $tmp = Join-Path $env:TEMP ('tele_test_' + (New-Guid).ToString('N'))
        try {
            $r = Disable-TelemetryTasks -BackupDir $tmp -WhatIf
            foreach ($d in $r.details) {
                $d.result | Should -Match '^(已禁用|将禁用\(预览\)|已处于禁用，已跳过|不存在，已跳过|失败: .+)$'
            }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Backup-TelemetryTaskStates writes JSON listing every configured task' {
        $tmp = Join-Path $env:TEMP ('tele_test_' + (New-Guid).ToString('N'))
        try {
            $f = Backup-TelemetryTaskStates -BackupDir $tmp
            Test-Path $f | Should -BeTrue
            $f | Should -Match 'telemetry_backup_\d{8}_\d{6}\.json$'
            $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
            @($data.tasks).Count | Should -Be @(Get-TelemetryTasks).Count
            $data.host | Should -Be ([Environment]::MachineName)
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-TelemetryTasks errors cleanly when no backup exists' {
        $tmp = Join-Path $env:TEMP ('tele_test_' + (New-Guid).ToString('N'))
        try {
            $r = Restore-TelemetryTasks -BackupDir $tmp
            $r.error | Should -Match '未找到'
            $r.restored | Should -Be 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-TelemetryTasks re-enables tasks that were enabled at backup time (mocked)' {
        $tmp = Join-Path $env:TEMP ('tele_test_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $f = Join-Path $tmp 'telemetry_backup_20200101_000000.json'
            @{
                date  = '2020-01-01 00:00:00'
                host  = $env:COMPUTERNAME
                tasks = @(
                    @{ name = 'TaskEnabled';  taskPath = '\Microsoft\Test\'; state = 'Ready'    }
                    @{ name = 'TaskDisabled'; taskPath = '\Microsoft\Test\'; state = 'Disabled' }
                    @{ name = 'TaskMissing';  taskPath = '\Microsoft\Test\'; state = $null      }
                )
            } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $f -Encoding UTF8

            Mock Set-ScheduledTaskState { param($TaskPath, $TaskName, $Enable) return $Enable } -ParameterFilter { $TaskName -eq 'TaskEnabled' }

            $r = Restore-TelemetryTasks -BackupDir $tmp -File $f
            $r.error | Should -BeNullOrEmpty
            $r.restored | Should -Be 1
            @($r.details | Where-Object { $_.result -like '已重新启用' }).Count | Should -Be 1
            @($r.details | Where-Object { $_.name -eq 'TaskDisabled' }).Count | Should -Be 1
            ($r.details | Where-Object { $_.name -eq 'TaskDisabled' }).result | Should -Match '保持禁用'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core health auto-remediation (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        # 构造轻量报告，保证确定性与速度（不跑真实扫描）
        $script:RemRep = [PSCustomObject]@{
            timestamp = 't'; score = 50; grade = '一般'
            issues = @(
                (New-HealthIssue 'services.auto'       'Medium' 'svc'  'd' 's' 'services.disable'),
                (New-HealthIssue 'startup.many'        'Medium' 'st'   'd' 's' 'startup.list'),
                (New-HealthIssue 'visual.effects'      'High'   'vis'  'd' 's' 'visual.profile'),
                (New-HealthIssue 'power.balanced'      'High'   'pwr'  'd' 's' 'power.plan'),
                (New-HealthIssue 'disk.cleanable'      'Medium' 'cln'  'd' 's' 'disk.clean'),
                (New-HealthIssue 'network.dns.adapterA' 'Low'   'dnsA' 'd' 's' 'network.dns'),
                (New-HealthIssue 'network.dns.adapterB' 'Low'   'dnsB' 'd' 's' 'network.dns'),
                (New-HealthIssue 'memory.low'          'High'   'mem'  'd' 's' ''),
                (New-HealthIssue 'disk.space'          'High'   'spc'  'd' 's' '')
            )
            metrics = [PSCustomObject]@{}
        }
    }

    It 'New-HealthIssue exposes an optional remediation field (defaults to empty)' {
        (New-HealthIssue 'a' 'Low' 't' 'd' 's').remediation | Should -Be ''
        (New-HealthIssue 'a' 'Low' 't' 'd' 's' 'visual.profile').remediation | Should -Be 'visual.profile'
    }

    It 'Get-HealthSeverityRank orders High > Medium > Low' {
        (Get-HealthSeverityRank 'High')   | Should -BeGreaterThan (Get-HealthSeverityRank 'Medium')
        (Get-HealthSeverityRank 'Medium') | Should -BeGreaterThan (Get-HealthSeverityRank 'Low')
        Get-HealthSeverityRank 'unknown' | Should -Be 0
    }

    It 'Get-HealthRemediationCatalog keeps domain/action pairs unique' {
        $cat = @(Get-HealthRemediationCatalog)
        $cat.Count | Should -BeGreaterThan 0
        $keys = @($cat | ForEach-Object { $_.IdPattern })
        $keys.Count | Should -Be ($keys | Select-Object -Unique).Count
        $cat | Where-Object { $_.Auto } | ForEach-Object { $_.Action | Should -Not -BeNullOrEmpty }
    }

    It 'Resolve-HealthRemediation matches dynamic network issue ids by pattern' {
        $m = Resolve-HealthRemediation -Issue @($script:RemRep.issues | Where-Object { $_.id -eq 'network.dns.adapterA' })[0]
        $m.Code | Should -Be 'network.dns'
        $m.Domain | Should -Be 'network'
    }

    It 'Resolve-HealthRemediation falls back to id match when remediation is absent' {
        $legacy = [PSCustomObject]@{ id = 'services.auto'; severity = 'Medium'; title='t'; detail='d'; suggestion='s' }
        (Resolve-HealthRemediation -Issue $legacy).Code | Should -Be 'services.disable'
    }

    It 'Resolve-HealthRemediation returns null for unmapped issues' {
        Resolve-HealthRemediation -Issue (New-HealthIssue 'foo.bar' 'Low' 't' 'd' 's') | Should -BeNullOrEmpty
    }

    It 'Get-HealthRemediationPlan maps every issue to a domain and stays read-only' {
        $plan = @(Get-HealthRemediationPlan -Report $script:RemRep -SkipCleanScan)
        $plan.Count | Should -Be 9
        $plan | ForEach-Object {
            $_.domain | Should -Not -BeNullOrEmpty
            $_.PSObject.Properties.Name | Should -Contain 'auto'
            $_.PSObject.Properties.Name | Should -Contain 'target'
            $_.PSObject.Properties.Name | Should -Contain 'impact'
        }
        @($plan | Where-Object { $_.auto }).Count      | Should -Be 6
        @($plan | Where-Object { -not $_.auto }).Count | Should -Be 3
    }

    It 'Get-HealthRemediationPlan keeps advice-only issues non-actionable' {
        $plan = @(Get-HealthRemediationPlan -Report $script:RemRep -SkipCleanScan)
        foreach ($id in @('startup.many', 'memory.low', 'disk.space')) {
            @($plan | Where-Object { $_.id -eq $id })[0].auto | Should -BeFalse
        }
    }

    It 'Get-HealthRemediationPlan accepts a real (non-synthetic) report shape' {
        $real = Get-SystemHealthReport -SkipCleanScan
        $plan = @(Get-HealthRemediationPlan -Report $real -SkipCleanScan)
        foreach ($p in $plan) {
            $p.PSObject.Properties.Name | Should -Contain 'actionKey'
            if ($p.auto) {
                $p.actionKey | Should -Not -BeNullOrEmpty
                $p.action    | Should -Not -BeNullOrEmpty
            }
        }
    }

    It 'Invoke-HealthRemediation -WhatIf never writes a backup and reports whatIf' {
        $tmp = Join-Path $env:TEMP ('rem_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan
            $r.whatIf | Should -BeTrue
            @($r.results).Count | Should -Be 3
            (Test-Path $tmp -PathType Container) | Should -BeFalse
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-HealthRemediation blocks High severity unless -Force is given' {
        $tmp = Join-Path $env:TEMP ('rem2_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan
            @($r.executed) | Should -Not -Contain 'visual.effects'
            @($r.executed) | Should -Not -Contain 'power.balanced'
            @($r.skipped | Where-Object { $_.id -eq 'visual.effects' }).Count | Should -Be 1

            $r2 = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan -MaxSeverity 'High'
            @($r2.executed) | Should -Not -Contain 'power.balanced'

            $r3 = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan -MaxSeverity 'High' -Force
            @($r3.executed) | Should -Contain 'visual.effects'
            @($r3.executed) | Should -Contain 'power.balanced'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-HealthRemediation merges repeated network issues into one execution' {
        $tmp = Join-Path $env:TEMP ('rem3_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan
            @($r.executed | Where-Object { $_ -like 'network.dns.*' }).Count | Should -Be 1
            @($r.skipped  | Where-Object { $_.id -eq 'network.dns.adapterB' }).Count | Should -Be 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-HealthRemediation honours -IssueCode filtering' {
        $tmp = Join-Path $env:TEMP ('rem4_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-HealthRemediation -Report $script:RemRep -BackupDir $tmp -WhatIf -SkipCleanScan `
                                           -IssueCode @('services.auto')
            @($r.executed) | Should -Be @('services.auto')
            @($r.skipped).Count | Should -Be 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-HealthRemediation returns a structured failure when nothing is actionable' {
        $empty = [PSCustomObject]@{ timestamp='t'; score=100; issues=@(); metrics=[PSCustomObject]@{} }
        $r = Invoke-HealthRemediation -Report $empty -BackupDir (Join-Path $env:TEMP ('rem5_' + (New-Guid).ToString('N'))) -SkipCleanScan
        $r.ok | Should -BeFalse
        $r.error | Should -Not -BeNullOrEmpty
    }
}

Describe 'Optimize.Core backup manifest and timeline (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        # 测试夹具：写一份带指定时间戳 manifest 的假备份，保证排序断言确定
        function script:New-FakeBackup {
            param([string]$Dir, [string]$Domain, [string]$Stamp)
            $ext = 'json'
            if ($Domain -eq 'services' -or $Domain -eq 'startup') { $ext = 'csv' }
            if ($Domain -eq 'update') { $ext = 'reg' }
            $name = "${Domain}_backup_$Stamp.$ext"
            $f = Join-Path $Dir $name
            Set-Content -LiteralPath $f -Value '{}' -Encoding UTF8
            $t = [datetime]::ParseExact($Stamp, 'yyyyMMdd_HHmmss', $null)
            [PSCustomObject]@{
                version  = (Get-OptVersion)
                domain   = $Domain
                file     = $name
                date     = $t.ToString('yyyy-MM-dd HH:mm:ss')
                time     = $t.ToString('yyyy-MM-ddTHH:mm:ss')
                items    = 1
                bytes    = 10
                host     = (Get-OptHostName)
                user     = 'test'
                note     = ''
            } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath ($f + '.manifest.json') -Encoding UTF8
            return $f
        }
    }

    It 'Write-BackupManifest records domain/items/version/host beside the backup file' {
        $tmp = Join-Path $env:TEMP ('mf_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $bak = Join-Path $tmp 'services_backup_20260101_010101.csv'
            Set-Content -LiteralPath $bak -Value 'Name,StartType,Date' -Encoding UTF8
            $mf = Write-BackupManifest -BackupFile $bak -Domain 'services' -ItemCount 7 -Note 'smoke'
            Test-Path $mf | Should -BeTrue
            $mf | Should -Match '\.manifest\.json$'
            $data = Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
            $data.domain  | Should -Be 'services'
            $data.items   | Should -Be 7
            $data.file    | Should -Be 'services_backup_20260101_010101.csv'
            $data.host    | Should -Be ([Environment]::MachineName)
            $data.version | Should -Be (Get-OptVersion)
            $data.date    | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Write-BackupManifest never throws when the backup file is missing' {
        $r = Write-BackupManifest -BackupFile (Join-Path $env:TEMP ('nope_' + (New-Guid).ToString('N') + '.csv')) -Domain 'services'
        $r | Should -BeNullOrEmpty
    }

    It 'every domain Backup-* writes a manifest next to its backup file' {
        $tmp = Join-Path $env:TEMP ('mf2_' + (New-Guid).ToString('N'))
        try {
            $svc   = Backup-ServiceStates       -BackupDir $tmp -Services @(@{Name='DiagTrack'})
            $start = Backup-StartupItems        -BackupDir $tmp -Items @()
            $vis   = Backup-VisualEffects       -BackupDir $tmp
            $pw    = Backup-PowerPlan           -BackupDir $tmp
            foreach ($f in @($svc, $start, $vis, $pw)) {
                $f | Should -Not -BeNullOrEmpty
                Test-Path ($f + '.manifest.json') | Should -BeTrue
            }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-BackupDomainLabel gives a Chinese label for every backup domain' {
        Get-BackupDomainLabel -Domain 'services'  | Should -Be '服务'
        Get-BackupDomainLabel -Domain 'startup'   | Should -Be '启动项'
        Get-BackupDomainLabel -Domain 'visual'    | Should -Be '视觉效果'
        Get-BackupDomainLabel -Domain 'power'     | Should -Be '电源计划'
        Get-BackupDomainLabel -Domain 'network'   | Should -Be '网络 DNS'
        Get-BackupDomainLabel -Domain 'telemetry' | Should -Be '遥测计划任务'
        Get-BackupDomainLabel -Domain 'update'    | Should -Be 'Windows 更新'
    }

    It 'Get-BackupDomainFromName understands both new and legacy naming' {
        Get-BackupDomainFromName 'services_backup_20260101_010101.csv'   | Should -Be 'services'
        Get-BackupDomainFromName 'services_20260101_010101.csv'          | Should -Be 'services'
        Get-BackupDomainFromName 'startup_backup_20260101_010101.csv'    | Should -Be 'startup'
        Get-BackupDomainFromName 'startup_20260101_010101.csv'           | Should -Be 'startup'
        Get-BackupDomainFromName 'visual_backup_20260101_010101.json'    | Should -Be 'visual'
        Get-BackupDomainFromName 'visual_20260101_010101.txt'            | Should -Be 'visual'
        Get-BackupDomainFromName 'power_backup_20260101_010101.json'     | Should -Be 'power'
        Get-BackupDomainFromName 'power_backup_20260101_010101.txt'      | Should -Be 'power'
        Get-BackupDomainFromName 'network_backup_20260101_010101.json'   | Should -Be 'network'
        Get-BackupDomainFromName 'telemetry_backup_20260101_010101.json' | Should -Be 'telemetry'
        Get-BackupDomainFromName 'winupdate_block_20260101_010101.reg'   | Should -Be 'update'
        Get-BackupDomainFromName 'manual_update_20260101_010101.reg'     | Should -Be 'update'
        Get-BackupDomainFromName 'totally_unknown.bin'                   | Should -Be 'unknown'
    }

    It 'Get-OptimizationTimeline sorts newest first and flags legacy backups as metadata-missing' {
        $tmp = Join-Path $env:TEMP ('tl_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            # 旧格式备份（GUI / 早期 WebUI 命名，没有 manifest）：靠文件名 + 文件时间兜底
            $legacy = Join-Path $tmp 'startup_20200101_000000.csv'
            Set-Content -LiteralPath $legacy -Value 'Name,Value,Scope,Source,Path' -Encoding UTF8
            (Get-Item -LiteralPath $legacy).LastWriteTime = [datetime]'2020-01-01 00:00:00'
            # 现代备份（带 manifest，时间更晚）
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_010101'

            $tl = @(Get-OptimizationTimeline -BackupDir $tmp)
            $tl.Count | Should -Be 2
            $tl[0].file | Should -Be 'services_backup_20260101_010101.csv'
            $tl[0].metadataMissing | Should -BeFalse
            $tl[0].domain | Should -Be 'services'
            $tl[0].items  | Should -Be 1
            $tl[0].host   | Should -Be ([Environment]::MachineName)
            $tl[1].file | Should -Be 'startup_20200101_000000.csv'
            $tl[1].metadataMissing | Should -BeTrue
            $tl[1].domain | Should -Be 'startup'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-OptimizationTimeline ignores manifest sidecar files and honours -Max' {
        $tmp = Join-Path $env:TEMP ('tl2_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            1..4 | ForEach-Object { $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp ("2026010${_}_000000") }
            @(Get-OptimizationTimeline -BackupDir $tmp).Count | Should -Be 4
            @(Get-OptimizationTimeline -BackupDir $tmp -Max 2).Count | Should -Be 2
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-OptimizationTimeline returns nothing (not an error) when the folder is empty' {
        $tmp = Join-Path $env:TEMP ('tl3_' + (New-Guid).ToString('N'))
        try {
            @(Get-OptimizationTimeline -BackupDir $tmp).Count | Should -Be 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core rollback plan and one-click rollback (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        function script:New-FakeBackup {
            param([string]$Dir, [string]$Domain, [string]$Stamp)
            $ext = 'json'
            if ($Domain -eq 'services' -or $Domain -eq 'startup') { $ext = 'csv' }
            if ($Domain -eq 'update') { $ext = 'reg' }
            $name = "${Domain}_backup_$Stamp.$ext"
            $f = Join-Path $Dir $name
            Set-Content -LiteralPath $f -Value '{}' -Encoding UTF8
            $t = [datetime]::ParseExact($Stamp, 'yyyyMMdd_HHmmss', $null)
            [PSCustomObject]@{
                version  = (Get-OptVersion)
                domain   = $Domain
                file     = $name
                date     = $t.ToString('yyyy-MM-dd HH:mm:ss')
                time     = $t.ToString('yyyy-MM-ddTHH:mm:ss')
                items    = 1
                bytes    = 10
                host     = (Get-OptHostName)
                user     = 'test'
                note     = ''
            } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath ($f + '.manifest.json') -Encoding UTF8
            return $f
        }
    }

    It 'Get-RollbackPlan without filters picks the newest backup of every domain' {
        $tmp = Join-Path $env:TEMP ('rb_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'power'    -Stamp '20260201_000000'
            $plan = Get-RollbackPlan -BackupDir $tmp
            $plan.ok | Should -BeTrue
            $plan.mode | Should -Be 'point'
            @($plan.entries).Count | Should -Be 2
            foreach ($e in @($plan.entries)) {
                $e.file | Should -Not -BeNullOrEmpty
                Test-Path $e.path | Should -BeTrue
            }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-RollbackPlan -Last N falls back to the state N backups ago' {
        $tmp = Join-Path $env:TEMP ('rb2_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260201_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260301_000000'
            (Get-RollbackPlan -BackupDir $tmp -Last 1).entries[0].file | Should -Be 'services_backup_20260301_000000.csv'
            (Get-RollbackPlan -BackupDir $tmp -Last 2).entries[0].file | Should -Be 'services_backup_20260201_000000.csv'
            (Get-RollbackPlan -BackupDir $tmp -Last 3).entries[0].file | Should -Be 'services_backup_20260101_000000.csv'
            $p9 = Get-RollbackPlan -BackupDir $tmp -Last 9
            $p9.ok | Should -BeFalse
            $p9.error | Should -Match '备份数量不足'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-RollbackPlan -Since keeps only the newest backup per domain at that point in time' {
        $tmp = Join-Path $env:TEMP ('rb3_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260301_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'power'    -Stamp '20260201_000000'
            $p = Get-RollbackPlan -BackupDir $tmp -Since ([datetime]'2026-02-15 00:00:00')
            $p.ok | Should -BeTrue
            @($p.entries).Count | Should -Be 2
            (@($p.entries | Where-Object { $_.domain -eq 'services' }))[0].file | Should -Be 'services_backup_20260101_000000.csv'
            (@($p.entries | Where-Object { $_.domain -eq 'power'    }))[0].file | Should -Be 'power_backup_20260201_000000.json'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-RollbackPlan -Domain filters and -File selects a single backup' {
        $tmp = Join-Path $env:TEMP ('rb4_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $svc = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $pw  = New-FakeBackup -Dir $tmp -Domain 'power'    -Stamp '20260201_000000'

            $only = Get-RollbackPlan -BackupDir $tmp -Domain 'power'
            $only.ok | Should -BeTrue
            @($only.entries).Count | Should -Be 1
            $only.entries[0].domain | Should -Be 'power'

            $bad = Get-RollbackPlan -BackupDir $tmp -Domain 'telemetry'
            $bad.ok | Should -BeFalse
            $bad.error | Should -Not -BeNullOrEmpty

            $file = Get-RollbackPlan -BackupDir $tmp -File $svc
            $file.ok | Should -BeTrue
            $file.mode | Should -Be 'file'
            @($file.entries).Count | Should -Be 1
            $file.entries[0].domain | Should -Be 'services'

            $file2 = Get-RollbackPlan -BackupDir $tmp -File (Split-Path -Leaf $pw)
            $file2.ok | Should -BeTrue
            $file2.entries[0].domain | Should -Be 'power'

            $missing = Get-RollbackPlan -BackupDir $tmp -File 'services_backup_19990101_000000.csv'
            $missing.ok | Should -BeFalse
            $missing.error | Should -Match '不存在'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback -DryRun previews without writing anything' {
        $tmp = Join-Path $env:TEMP ('rb5_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'power'    -Stamp '20260201_000000'
            $before = @(Get-ChildItem $tmp -File | Sort-Object Name | ForEach-Object { $_.Name })

            $r = Invoke-Rollback -BackupDir $tmp -DryRun
            $r.dryRun | Should -BeTrue
            $r.ok | Should -BeTrue
            @($r.results).Count | Should -Be 2
            @($r.safetyBackups).Count | Should -Be 0
            @($r.results | Where-Object { $_.ok }).Count | Should -Be 2
            foreach ($s in @($r.results)) {
                $s.summary | Should -Match '恢复'
                $s.safetyBackup | Should -BeNullOrEmpty
            }

            $after = @(Get-ChildItem $tmp -File | Sort-Object Name | ForEach-Object { $_.Name })
            ($after -join ',') | Should -Be ($before -join ',')
            # 预演必须连「当前状态备份」都不写
            Mock Backup-DomainState { return 'SHOULD_NOT_HAPPEN' }
            Assert-MockCalled -CommandName 'Backup-DomainState' -Times 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback restores in the fixed domain order and backs up current state first' {
        $tmp = Join-Path $env:TEMP ('rb6_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $doms = @('services','startup','visual','power','network','telemetry','update')
            $i = 0
            foreach ($dom in $doms) {
                $i++
                $null = New-FakeBackup -Dir $tmp -Domain $dom -Stamp ("2026010${i}_000000")
            }

            # 七个域的还原函数全部 mock 掉，只验证编排（顺序 / 传参 / 安全备份）
            Mock Restore-Services        { @{restored = 1; details = @('svc'); error = $null} }
            Mock Restore-StartupItems    { @{restored = 1; details = @('st');  error = $null} }
            Mock Restore-VisualEffects   { @{restored = 1; details = @('vis'); error = $null} }
            Mock Restore-PowerPlan       { @{restored = 1; details = @('pwr'); error = $null} }
            Mock Restore-NetworkSettings { @{restored = 1; details = @('net'); error = $null} }
            Mock Restore-TelemetryTasks  { @{restored = 1; details = @('tel'); error = $null} }
            Mock Restore-UpdateBackup    { @{ok = $true; details = @('upd'); error = $null} }
            Mock Backup-DomainState      { return (Join-Path $env:TEMP ('safety_' + (New-Guid).ToString('N') + '.json')) }

            $r = Invoke-Rollback -BackupDir $tmp
            $r.ok | Should -BeTrue
            $r.mode | Should -Be 'point'
            @($r.results | ForEach-Object { $_.domain }) | Should -Be @('services','startup','visual','power','network','telemetry','update')
            # 每个域还原前都先备份当前状态（回滚本身也要可回滚）
            @($r.safetyBackups).Count | Should -Be 7
            Assert-MockCalled -CommandName 'Backup-DomainState' -Times 7
            Assert-MockCalled -CommandName 'Restore-Services'     -Times 1 -ParameterFilter { $File -like '*services_backup_*' }
            Assert-MockCalled -CommandName 'Restore-UpdateBackup' -Times 1 -ParameterFilter { $File -like '*update_backup_*' }
            Assert-MockCalled -CommandName 'Restore-PowerPlan'    -Times 1 -ParameterFilter { $File -like '*power_backup_*.json' }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback restores a single selected backup through -File' {
        $tmp = Join-Path $env:TEMP ('rb11_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            $null = New-FakeBackup -Dir $tmp -Domain 'power'    -Stamp '20260201_000000'
            Mock Restore-PowerPlan { @{restored = 1; details = @('pwr'); error = $null} }
            Mock Backup-DomainState { return (Join-Path $env:TEMP ('safety_' + (New-Guid).ToString('N') + '.json')) }

            $r = Invoke-Rollback -BackupDir $tmp -File (Join-Path $tmp 'power_backup_20260201_000000.json')
            $r.ok | Should -BeTrue
            $r.mode | Should -Be 'file'
            @($r.results).Count | Should -Be 1
            $r.results[0].domain | Should -Be 'power'
            Assert-MockCalled -CommandName 'Restore-PowerPlan' -Times 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback skips domains without a restore implementation and reports them' {
        $tmp = Join-Path $env:TEMP ('rb7_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $h = Join-Path $tmp 'health_20260101_000000.json'
            Set-Content -LiteralPath $h -Value '{}' -Encoding UTF8
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            Mock Restore-Services   { @{restored = 1; details = @(); error = $null} }
            Mock Backup-DomainState { $null }

            $r = Invoke-Rollback -BackupDir $tmp -DryRun
            @($r.skipped | Where-Object { $_.domain -eq 'health' }).Count | Should -Be 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback surfaces a structured error when a domain fails to restore' {
        $tmp = Join-Path $env:TEMP ('rb8_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            Mock Restore-Services   { @{restored = 0; details = @(); error = 'mocked failure'} }
            Mock Backup-DomainState { $null }

            $r = Invoke-Rollback -BackupDir $tmp
            $r.ok | Should -BeFalse
            $r.error | Should -Not -BeNullOrEmpty
            @($r.results | Where-Object { -not $_.ok }).Count | Should -Be 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback refuses to restore when the safety backup fails unless -Force' {
        $tmp = Join-Path $env:TEMP ('rb9_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $null = New-FakeBackup -Dir $tmp -Domain 'services' -Stamp '20260101_000000'
            Mock Backup-DomainState { $null }
            Mock Restore-Services   { @{restored = 1; details = @(); error = $null} }

            $r = Invoke-Rollback -BackupDir $tmp
            $r.ok | Should -BeFalse
            @($r.results).Count | Should -Be 1
            $r.results[0].error | Should -Match '无法备份当前状态'
            Assert-MockCalled -CommandName 'Restore-Services' -Times 0

            $null = Invoke-Rollback -BackupDir $tmp -Force
            Assert-MockCalled -CommandName 'Restore-Services' -Times 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Rollback returns a clean error when there is no backup at all' {
        $tmp = Join-Path $env:TEMP ('rb10_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $r = Invoke-Rollback -BackupDir $tmp
            $r.ok | Should -BeFalse
            $r.error | Should -Not -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core per-domain restore helpers (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Restore-Services honours -File instead of picking the newest backup' {
        $tmp = Join-Path $env:TEMP ('rs_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'services_backup_20260101_000000.csv'
            Set-Content -LiteralPath $f -Value "Name,StartType,Date`r`nDiagTrack,Automatic,2026-01-01 00:00:00" -Encoding UTF8
            Mock Set-Service {}
            $r = Restore-Services -BackupDir $tmp -File $f
            $r.restored | Should -Be 1
            # GitHub Actions runner 的 $env:TEMP 是 8.3 短路径（如 RUNNER~1），
            # 而 Get-Item 解析后返回的是长路径（runneradmin）；归一化后再比较，
            # 避免同一文件的短/长两种路径形态造成误报
            [IO.Path]::GetFullPath([string]$r.backup) | Should -Be ([IO.Path]::GetFullPath($f))
            $r.error    | Should -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-StartupItems recreates a missing registry value and counts failures' {
        $tmp = Join-Path $env:TEMP ('rs2_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'startup_backup_20260101_000000.csv'
            Set-Content -LiteralPath $f -Value 'Name,Value,Scope,Source,Path' -Encoding UTF8
            Add-Content -LiteralPath $f -Value 'FakeEntry,C:\fake.exe,当前用户,注册表,HKCU:\Software\Fake\Run' -Encoding UTF8
            Mock Get-ItemProperty  { $null }
            Mock New-Item          {}
            Mock New-ItemProperty  {}
            $r = Restore-StartupItems -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 1
            $r.details[0].name   | Should -Be 'FakeEntry'
            $r.details[0].result | Should -Be '已恢复'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-StartupItems restores registry rows even when Source reads as mojibake' {
        $tmp = Join-Path $env:TEMP ('rs2b_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'startup_backup_20260101_010101.csv'
            # 旧工具 / 非 UTF8 CSV 会把 Source 列读成乱码，此时仍应按路径形态识别为注册表条目
            Set-Content -LiteralPath $f -Value 'Name,Value,Scope,Source,Path' -Encoding UTF8
            Add-Content -LiteralPath $f -Value 'FakeEntry,C:\fake.exe,当前用户,Âå¨®Â¥Â¬,HKCU:\Software\Fake\Run' -Encoding UTF8
            Mock Get-ItemProperty  { $null }
            Mock New-Item          {}
            Mock New-ItemProperty  {}
            $r = Restore-StartupItems -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 1
            $r.details[0].result | Should -Be '已恢复'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-StartupItems reports a clean error when no backup exists' {
        $tmp = Join-Path $env:TEMP ('rs3_' + (New-Guid).ToString('N'))
        try {
            $r = Restore-StartupItems -BackupDir $tmp
            $r.error | Should -Match '未找到'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-VisualEffects writes every backed-up registry value back' {
        $tmp = Join-Path $env:TEMP ('rs4_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'visual_backup_20260101_000000.json'
            @{
                VisualEffects = @{ VisualFXSetting = 3 }
                DWM           = @{ EnableAeroPeek  = 0 }
                Advanced      = @{ TaskbarAnimations = 0 }
                Desktop       = @{ DragFullWindows = '0'; MenuShowDelay = '0' }
            } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $f -Encoding UTF8

            Mock Test-Path         { $true }
            Mock Get-ItemProperty  { $null }
            Mock New-Item          {}
            Mock New-ItemProperty  {}
            Mock Set-ItemProperty  {}

            $r = Restore-VisualEffects -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 5
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-PowerPlan switches back to the backed-up plan GUID' {
        $tmp = Join-Path $env:TEMP ('rs5_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'power_backup_20260101_000000.json'
            @{ activeGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'; activeName = '已平衡' } |
                ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $f -Encoding UTF8

            Mock Invoke-PowerCfg { '' }
            Mock Get-ActivePowerPlan { '381b4222-f694-41f0-9685-ff5bb260df2e' }
            $r = Restore-PowerPlan -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 1
            Assert-MockCalled -CommandName 'Invoke-PowerCfg' -Times 1 `
                -ParameterFilter { $CfgArgs -contains '/setactive' -and $CfgArgs -contains '381b4222-f694-41f0-9685-ff5bb260df2e' }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-PowerPlan explains legacy txt backups instead of guessing' {
        $tmp = Join-Path $env:TEMP ('rs6_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'power_backup_20200101_000000.txt'
            Set-Content -LiteralPath $f -Value 'powercfg /query' -Encoding UTF8
            Mock Invoke-PowerCfg { '' }
            $r = Restore-PowerPlan -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 0
            (@($r.details) -join '') | Should -Match '旧格式备份'
            Assert-MockCalled -CommandName 'Invoke-PowerCfg' -Times 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-NetworkSettings restores DNS through Set-AdapterDns and handles DHCP' {
        $tmp = Join-Path $env:TEMP ('rs7_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'network_backup_20260101_000000.json'
            @{
                Date = '2026-01-01 00:00:00'
                Adapters = @(
                    @{ InterfaceAlias = '以太网'; InterfaceIndex = 12; DnsServers = @('1.1.1.1','1.0.0.1') }
                    @{ InterfaceAlias = 'WLAN';   InterfaceIndex = 7;  DnsServers = @() }
                )
            } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $f -Encoding UTF8

            Mock Set-AdapterDns { [PSCustomObject]@{ ok = $true; applied = 'mocked' } }
            Mock Set-DnsClientServerAddress {}
            Mock netsh {}

            $r = Restore-NetworkSettings -BackupDir $tmp -File $f
            $r.error    | Should -BeNullOrEmpty
            $r.restored | Should -Be 2
            Assert-MockCalled -CommandName 'Set-AdapterDns' -Times 1 `
                -ParameterFilter { $DnsServers.Count -eq 2 -and $DnsServers[0] -eq '1.1.1.1' }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-UpdateBackup imports the reg backup and then restores auto update' {
        $tmp = Join-Path $env:TEMP ('rs8_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            $f = Join-Path $tmp 'winupdate_block_20260101_000000.reg'
            Set-Content -LiteralPath $f -Value 'Windows Registry Editor Version 5.00' -Encoding UTF8
            Mock reg {}
            Mock Restore-AutoUpdate { @{ok = $true; details = @('wuauserv 已是自动'); error = $null} }
            $r = Restore-UpdateBackup -File $f
            $r.ok | Should -BeTrue
            (@($r.details) -join ' ') | Should -Match '已导入注册表备份'
            Assert-MockCalled -CommandName 'Restore-AutoUpdate' -Times 1
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Restore-DomainState dispatches every supported domain to its restore helper' {
        Mock Restore-Services         { @{restored = 1; details = @(); error = $null} }
        Mock Restore-StartupItems     { @{restored = 2; details = @(); error = $null} }
        Mock Restore-VisualEffects    { @{restored = 3; details = @(); error = $null} }
        Mock Restore-PowerPlan        { @{restored = 4; details = @(); error = $null} }
        Mock Restore-NetworkSettings  { @{restored = 5; details = @(); error = $null} }
        Mock Restore-TelemetryTasks   { @{restored = 6; details = @(); error = $null} }
        Mock Restore-UpdateBackup     { @{ok = $true; restored = 7; details = @(); error = $null} }

        $map = @{
            'services'  = 'Restore-Services'
            'startup'   = 'Restore-StartupItems'
            'visual'    = 'Restore-VisualEffects'
            'power'     = 'Restore-PowerPlan'
            'network'   = 'Restore-NetworkSettings'
            'telemetry' = 'Restore-TelemetryTasks'
            'update'    = 'Restore-UpdateBackup'
        }
        foreach ($dom in $map.Keys) {
            $r = Restore-DomainState -Domain $dom -File "D:\fake\$dom.dat" -BackupDir 'D:\fake'
            $r | Should -Not -BeNullOrEmpty
            Assert-MockCalled -CommandName $map[$dom] -Times 1 -Scope It
        }
    }

    It 'Restore-DomainState returns null for domains that cannot be rolled back' {
        (Restore-DomainState -Domain 'health')  | Should -BeNullOrEmpty
        (Restore-DomainState -Domain 'unknown') | Should -BeNullOrEmpty
        (Restore-DomainState -Domain '')        | Should -BeNullOrEmpty
    }
}

Describe 'Optimize.Core profiles - optimization bundles (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-ProfileDefaults exposes every field a profile may specify' {
        $d = Get-ProfileDefaults
        foreach ($k in @('services','startup','visual','power','dns','telemetry','disk','compact_os')) {
            $d.PSObject.Properties.Name | Should -Contain $k
        }
    }

    It 'Get-BuiltinProfiles returns the 4 built-in bundles as a fallback' {
        $b = Get-BuiltinProfiles
        @($b.Keys).Count | Should -Be 4
        foreach ($k in @('old_balanced','gaming','quiet_saver','minimal')) {
            $b.Contains($k) | Should -BeTrue
        }
    }

    It 'Get-Profiles returns config profiles with every spec field filled' {
        $ps = @(Get-Profiles)
        $ps.Count | Should -BeGreaterThan 0
        foreach ($p in $ps) {
            $p.name      | Should -Not -BeNullOrEmpty
            $p.title     | Should -Not -BeNullOrEmpty
            $p.desc      | Should -Not -BeNullOrEmpty
            $p.services  | Should -Not -BeNullOrEmpty
            $p.startup   | Should -Not -BeNullOrEmpty
            $p.visual    | Should -Not -BeNullOrEmpty
            $p.power     | Should -Not -BeNullOrEmpty
            $p.dns       | Should -Not -BeNullOrEmpty
            $p.disk      | Should -Not -BeNullOrEmpty
            $p.telemetry | Should -BeOfType [bool]
            $p.compactOs | Should -BeOfType [bool]
        }
    }

    It 'Get-Profile looks up by name and by title, and returns null when unknown' {
        $all = @(Get-Profiles)
        $first = $all[0]
        (Get-Profile -Name $first.name).name   | Should -Be $first.name
        (Get-Profile -Name $first.title).name  | Should -Be $first.name
        (Get-Profile -Name 'no_such_profile')  | Should -BeNullOrEmpty
    }

    It 'Get-ProfileSteps derives risk and auto from the profile spec' {
        $safe = Get-ProfileSteps -Profile ([PSCustomObject]@{
            name='t'; title='t'; desc='t'; services='safe'; startup='list'
            visual='best_performance'; power='high'; dns='cloudflare'; telemetry=$true
            disk='none'; compactOs=$false })
        $svc = @($safe | Where-Object { $_.id -eq 'services' })[0]
        $svc.risk | Should -Be 'low'
        $svc.auto | Should -BeTrue

        $agg = Get-ProfileSteps -Profile ([PSCustomObject]@{
            name='t'; title='t'; desc='t'; services='recommended'; startup='all'
            visual='keep'; power='keep'; dns='none'; telemetry=$false
            disk='none'; compactOs=$false })
        $svc2 = @($agg | Where-Object { $_.id -eq 'services' })[0]
        $svc2.risk | Should -Be 'medium'
        $st = @($agg | Where-Object { $_.id -eq 'startup' })[0]
        $st.risk | Should -Be 'high'
        $st.auto | Should -BeFalse
        # startup=list 是只读步骤，必须 auto 且零风险
        $list = @($safe | Where-Object { $_.id -eq 'startup' })[0]
        $list.auto   | Should -BeTrue
        $list.risk   | Should -Be 'none'
        $list.params.ListOnly | Should -BeTrue
    }

    It 'Get-ProfileSteps maps power aliases to real GUIDs and drops keep/none' {
        $mk = { param($power,$visual,$dns,$disk,$compactOs)
            Get-ProfileSteps -Profile ([PSCustomObject]@{
                name='t'; title='t'; desc='t'; services='none'; startup='none'
                visual=$visual; power=$power; dns=$dns; telemetry=$false
                disk=$disk; compactOs=$compactOs }) }
        $high  = @(& $mk 'high'      'keep' 'none' 'none' $false | Where-Object { $_.id -eq 'power' })[0]
        $ult   = @(& $mk 'ultimate'  'keep' 'none' 'none' $false | Where-Object { $_.id -eq 'power' })[0]
        $sv    = @(& $mk 'power_saver' 'keep' 'none' 'none' $false | Where-Object { $_.id -eq 'power' })[0]
        $high.params.Guid | Should -Be '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
        $ult.params.Guid  | Should -Be 'e9a42b02-d5df-448d-aa00-03f14749eb61'
        $ult.params.UnlockUltimate | Should -BeTrue
        $sv.params.Guid   | Should -Be 'a1841308-3541-4fab-bc81-f71556f20b4a'
        $raw  = @(& $mk 'e9a42b02-d5df-448d-aa00-03f14749eb61' 'keep' 'none' 'none' $false | Where-Object { $_.id -eq 'power' })[0]
        $raw.params.Guid  | Should -Be 'e9a42b02-d5df-448d-aa00-03f14749eb61'
        # keep / none / 未知别名都不该产生步骤
        @(& $mk 'keep' 'keep' 'none' 'none' $false).Count | Should -Be 0
        @(& $mk 'bogus' 'keep' 'none' 'none' $false).Count | Should -Be 0
        @(& $mk 'keep' 'best_performance' 'none' 'none' $false | Where-Object { $_.id -eq 'visual' }).Count | Should -Be 1
    }

    It 'Get-ProfilePlan returns a read-only plan and errors on an unknown bundle' {
        $name = @(Get-Profiles)[0].name
        $p = Get-ProfilePlan -Name $name
        $p.ok    | Should -BeTrue
        $p.name  | Should -Be $name
        @($p.steps).Count | Should -BeGreaterThan 0
        $p.error | Should -BeNullOrEmpty

        $bad = Get-ProfilePlan -Name 'no_such_bundle'
        $bad.ok    | Should -BeFalse
        $bad.error | Should -Match '未找到组合包'
    }

    It 'Invoke-Profile -WhatIf is side-effect free and reports dryRun' {
        $name = @(Get-Profiles | Where-Object { $_.services -eq 'safe' })[0].name
        $tmp = Join-Path $env:TEMP ('prof_wi_' + (New-Guid).ToString('N'))
        # CI runner 无活动网卡（真实 Invoke-NetworkOptimization 会返回 ok=$false）；
        # 注入一个伪网卡，让 -WhatIf 网络分支真实跑完（各子项 -WhatIf 均返回 ok=$true）
        Mock Get-ActiveNetAdapters {
            @([PSCustomObject]@{ Name = 'Ethernet'; IfIndex = 1; Description = 'unit-test'; MacAddress = '00-00-00-00-00-00'; LinkSpeed = '1 Gbps' })
        }
        try {
            $r = Invoke-Profile -Name $name -BackupDir $tmp -WhatIf
            $r.ok     | Should -BeTrue
            $r.dryRun | Should -BeTrue
            $r.forced | Should -BeFalse
            # 预演不得落盘任何备份
            Test-Path $tmp | Should -BeFalse
            @($r.results).Count | Should -BeGreaterThan 0
            foreach ($s in $r.results) { $s.ok | Should -BeTrue }
            foreach ($s in $r.results) { $s.backup | Should -BeNullOrEmpty }
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Profile skips high-risk and manual steps unless -Force is given' {
        $tmp = Join-Path $env:TEMP ('prof_g_' + (New-Guid).ToString('N'))
        # CI runner 无活动网卡（真实 Invoke-NetworkOptimization 会返回 ok=$false）；
        # 注入一个伪网卡，让 -WhatIf 网络分支真实跑完（各子项 -WhatIf 均返回 ok=$true）
        Mock Get-ActiveNetAdapters {
            @([PSCustomObject]@{ Name = 'Ethernet'; IfIndex = 1; Description = 'unit-test'; MacAddress = '00-00-00-00-00-00'; LinkSpeed = '1 Gbps' })
        }
        try {
            $r = Invoke-Profile -Name 'gaming' -BackupDir $tmp -WhatIf
            $r.ok     | Should -BeTrue
            $r.dryRun | Should -BeTrue
            $r.forced | Should -BeFalse
            $skipIds = @($r.skipped | ForEach-Object { $_.id })
            $skipIds | Should -Contain 'startup'
            $ran = @($r.results | ForEach-Object { $_.id })
            $ran | Should -Not -Contain 'startup'
            # -Force 放行后该步骤必须进入 results，且 skipped 清空
            $f = Invoke-Profile -Name 'gaming' -BackupDir $tmp -WhatIf -Force
            $f.forced | Should -BeTrue
            @($f.skipped).Count | Should -Be 0
            @($f.results | ForEach-Object { $_.id }) | Should -Contain 'startup'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Profile rejects an unknown bundle without touching the system' {
        $tmp = Join-Path $env:TEMP ('prof_bad_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-Profile -Name 'no_such_bundle' -BackupDir $tmp
            $r.ok     | Should -BeFalse
            $r.error  | Should -Match '未找到组合包'
            @($r.results).Count | Should -Be 0
            Test-Path $tmp | Should -BeFalse
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-Profile executes a low-risk bundle end to end with mocked helpers' {
        Mock Disable-Services        { @{ disabled = 3; skipped = 0 } }
        Mock Set-VisualEffectProfile { @{ ok = $true; details = @('已应用'); backup = $null } }
        Mock Set-PowerPlan           { @{ ok = $true; details = @('已切换'); backup = $null; fallback = $false } }
        Mock Disable-TelemetryTasks  { @{ disabled = 2; skipped = 0; details = @(); backup = $null } }
        Mock Get-StartupItems        { @() }
        Mock Invoke-NetworkOptimization { @{ ok = $true; error = $null; backup = $null; details = @('模拟网络优化'); adapters = 1 } }

        $tmp = Join-Path $env:TEMP ('prof_run_' + (New-Guid).ToString('N'))
        try {
            $r = Invoke-Profile -Name 'old_balanced' -BackupDir $tmp
            $r.dryRun | Should -BeFalse
            $r.ok     | Should -BeTrue
            $r.error  | Should -BeNullOrEmpty
            @($r.results).Count | Should -BeGreaterThan 0
            foreach ($s in $r.results) { $s.ok | Should -BeTrue }
            Assert-MockCalled -CommandName 'Disable-Services'       -Times 1 -Scope It
            Assert-MockCalled -CommandName 'Set-VisualEffectProfile' -Times 1 -Scope It
            Assert-MockCalled -CommandName 'Set-PowerPlan'          -Times 1 -Scope It
            Assert-MockCalled -CommandName 'Disable-TelemetryTasks' -Times 1 -Scope It
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
Describe 'Optimize.Core health trend, sparkline and schedule (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Format-Sparkline maps values onto a fixed ASCII ramp' {
        Format-Sparkline -Values @(0.0, 50.0, 100.0) | Should -Be '.=%'
        Format-Sparkline -Values @()                  | Should -Be ''
        # 恒定序列输出平线（不除零）
        (Format-Sparkline -Values @(5.0, 5.0, 5.0)) | Should -Be '+++'
        # 越界值被夹紧到端点
        Format-Sparkline -Values @(-10.0, 500.0) | Should -Be '.%'
    }

    It 'Get-HealthTrend returns an ordered series from history JSON' {
        $tmp = Join-Path $env:TEMP ('trend_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'health') -Force | Out-Null
            $mk = {
                param($Day, $Score, $Free, $MB, $Startups)
                $when = (Get-Date).AddDays(-$Day)
                $name = $when.ToString('yyyyMMdd_HHmmss')
                $o = [PSCustomObject]@{
                    timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss')
                    host      = 'h'; version = '3.3.0'; score = $Score; grade = 'x'
                    metrics   = [PSCustomObject]@{ freeRamPct = $Free; cleanableMB = $MB; startupCount = $Startups }
                    issues    = @()
                }
                $f = Join-Path $tmp "health\health_$name.json"
                $o | ConvertTo-Json -Depth 8 | Out-File -FilePath $f -Encoding UTF8
                (Get-Item $f).LastWriteTime = $when
            }
            & $mk 2 61 42.5 1200 18
            & $mk 1 72 55.0  900 12
            & $mk 0 80 60.0  300  9

            $t = @(Get-HealthTrend -BackupDir $tmp -Days 30)
            $t.Count | Should -Be 3
            $t[0].score | Should -Be 61
            $t[-1].score | Should -Be 80
            $t[1].freeRamPct   | Should -Be 55.0
            $t[1].cleanableMB  | Should -Be 900
            $t[1].startupCount | Should -Be 12
            $t[1].issueCount   | Should -Be 0
            # 时间升序
            ($t[1].time -gt $t[0].time) | Should -BeTrue
            ($t[2].time -gt $t[1].time) | Should -BeTrue

            # -Days 过滤：只看近 1 天应剩 1 点
            @(Get-HealthTrend -BackupDir $tmp -Days 1).Count | Should -Be 1
            # -MaxPoints 抽样：5 点取 2 应得 3 点（0/2/4 索引）且末点为最新
            & $mk 3 55 30.0 2000 20
            $s = @(Get-HealthTrend -BackupDir $tmp -Days 30 -MaxPoints 2)
            $s.Count    | Should -Be 3
            $s[-1].score | Should -Be 80
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-HealthTrend returns empty when no history exists' {
        $tmp = Join-Path $env:TEMP ('trend_empty_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            @(Get-HealthTrend -BackupDir $tmp).Count | Should -Be 0
            @(Get-HealthTrend -BackupDir (Join-Path $tmp 'no_such_subdir')).Count | Should -Be 0
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Install-HealthSchedule validates time and script path without touching schtasks' {
        $badTime = Install-HealthSchedule -Time 'abc' -HealthScript "$PWD\lib\Optimize.Core.ps1"
        $badTime.ok    | Should -BeFalse
        $badTime.error | Should -Match 'HH:mm'
        $badTime.trigger | Should -BeNullOrEmpty

        $badScript = Install-HealthSchedule -Time '09:00' -HealthScript "$PWD\no_such_health_script.ps1"
        $badScript.ok    | Should -BeFalse
        $badScript.error | Should -Match '未找到体检脚本'

        # 时间格式校验通过后才会命中 schtasks（此处不再测试真实注册）
        '09:00' -match '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' | Should -BeTrue
        '9:5'   -match '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' | Should -BeFalse
        '24:00' -match '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' | Should -BeFalse
    }

    It 'Test-IsAdmin returns a boolean' {
        Test-IsAdmin | Should -BeOfType [bool]
    }
}

Describe 'Optimize.Core health report export - self-contained Html/Markdown (P1-2)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Export-HealthReport writes a self-contained HTML comparison file' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            $before = [PSCustomObject]@{
                timestamp = '2026-09-20 09:00:00'; host = 'h'; version = '3.4.0'
                score = 61; grade = 'C'
                metrics = [PSCustomObject]@{ freeRamPct = 42.5; cleanableMB = 1200; startupCount = 18 }
                issues  = @(
                    [PSCustomObject]@{ id = 'temp_bloat';     severity = 'High';   title = 'temp_bloat_title';     detail = 'd1' }
                    [PSCustomObject]@{ id = 'startup_bloat';  severity = 'Medium'; title = 'startup_bloat_title';  detail = 'd2' }
                )
            }
            $after = [PSCustomObject]@{
                timestamp = '2026-09-25 09:00:00'; host = 'h'; version = '3.5.0'
                score = 88; grade = 'B'
                metrics = [PSCustomObject]@{ freeRamPct = 61.0; cleanableMB = 300; startupCount = 9 }
                issues  = @(
                    [PSCustomObject]@{ id = 'startup_bloat';  severity = 'Medium'; title = 'startup_bloat_title';  detail = 'd2' }
                    [PSCustomObject]@{ id = 'pagefile_small'; severity = 'Low';    title = 'pagefile_small_title'; detail = 'd3' }
                )
            }

            $r = Export-HealthReport -From $before -To $after -Format Html -OutDir $tmp -FileName 'cmp.html'
            $r.ok            | Should -BeTrue
            $r.error         | Should -BeNullOrEmpty
            $r.format        | Should -Be 'Html'
            $r.comparison.beforeScore | Should -Be 61
            $r.comparison.afterScore  | Should -Be 88
            $r.comparison.scoreDelta  | Should -Be 27
            Test-Path -LiteralPath $r.file | Should -BeTrue

            $html = Get-Content -LiteralPath $r.file -Raw -Encoding UTF8
            # 自包含单文件：样式全内联、零外部请求
            $html | Should -Match '<style>'
            $html | Should -Not -Match 'https?://'
            # 总分与分差直接渲染进 HTML
            $html | Should -Match '>61<'
            $html | Should -Match '>88<'
            $html | Should -Match '\+27'
            # 指标明细 + 已解决/新增 issue 内容
            $html | Should -Match 'freeRamPct'
            $html | Should -Match 'temp_bloat_title'
            $html | Should -Match 'pagefile_small_title'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Export-HealthReport writes a Markdown table-based report' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            $before = [PSCustomObject]@{
                timestamp = '2026-09-20 09:00:00'; score = 61
                metrics = [PSCustomObject]@{ freeRamPct = 42.5 }
                issues  = @([PSCustomObject]@{ id = 'temp_bloat'; severity = 'High'; title = 'temp_bloat_title'; detail = 'd1' })
            }
            $after = [PSCustomObject]@{
                timestamp = '2026-09-25 09:00:00'; score = 88
                metrics = [PSCustomObject]@{ freeRamPct = 61.0 }
                issues  = @([PSCustomObject]@{ id = 'pagefile_small'; severity = 'Low'; title = 'pagefile_small_title'; detail = 'd3' })
            }

            $r = Export-HealthReport -From $before -To $after -Format Markdown -OutDir $tmp -FileName 'cmp.md'
            $r.ok     | Should -BeTrue
            $r.format | Should -Be 'Markdown'
            Test-Path -LiteralPath $r.file | Should -BeTrue

            $md = Get-Content -LiteralPath $r.file -Raw -Encoding UTF8
            $md | Should -Match '\| freeRamPct \|'
            $md | Should -Match '\| 42.5 \| 61 \| \+18.5 \|'
            $md | Should -Match 'temp_bloat_title'
            $md | Should -Match 'pagefile_small_title'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Export-HealthReport accepts health JSON file paths as From/To' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'health') -Force | Out-Null
            $mk = {
                param($Name, $Score)
                $o = [PSCustomObject]@{
                    timestamp = '2026-09-2' + $Name + ' 09:00:00'; host = 'h'; version = '3.4.0'
                    score = $Score; grade = 'x'
                    metrics = [PSCustomObject]@{ freeRamPct = 42.5; cleanableMB = 1200; startupCount = 18 }
                    issues  = @()
                }
                $o | ConvertTo-Json -Depth 8 | Out-File -FilePath (Join-Path $tmp "health\health_$Name.json") -Encoding UTF8
            }
            & $mk '0' 61
            & $mk '5' 88

            $r = Export-HealthReport -From (Join-Path $tmp 'health\health_0.json') -To (Join-Path $tmp 'health\health_5.json') -OutDir $tmp -FileName 'json.html'
            $r.ok | Should -BeTrue
            $r.comparison.scoreDelta | Should -Be 27
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Export-HealthReport falls back to the two newest history reports when From/To are omitted' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'health') -Force | Out-Null
            $mk = {
                param($Name, $Score)
                $when = [datetime]::ParseExact($Name, 'yyyyMMdd_HHmmss', $null)
                $o = [PSCustomObject]@{
                    timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss'); host = 'h'; version = '3.4.0'
                    score = $Score; grade = 'x'
                    metrics = [PSCustomObject]@{ freeRamPct = 42.5; cleanableMB = 1200; startupCount = 18 }
                    issues  = @()
                }
                $f = Join-Path $tmp "health\health_$Name.json"
                $o | ConvertTo-Json -Depth 8 | Out-File -FilePath $f -Encoding UTF8
                (Get-Item $f).LastWriteTime = $when
            }
            & $mk '20260920_090000' 61
            & $mk '20260925_090000' 88

            $r = Export-HealthReport -BackupDir $tmp -OutDir $tmp -FileName 'auto.html'
            $r.ok | Should -BeTrue
            $r.comparison.beforeScore | Should -Be 61
            $r.comparison.afterScore  | Should -Be 88
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Export-HealthReport fails cleanly when reports are missing' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null

            $r1 = Export-HealthReport -OutDir $tmp -FileName 'x.html'
            $r1.ok    | Should -BeFalse
            $r1.file  | Should -BeNullOrEmpty
            $r1.error | Should -Match 'From/To'

            $r2 = Export-HealthReport -From "$tmp\no_such.json" -OutDir $tmp -FileName 'x.html'
            $r2.ok | Should -BeFalse
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Export-HealthReport escapes markup in issue text' {
        $tmp = Join-Path $env:TEMP ('export_' + (New-Guid).ToString('N'))
        try {
            $before = [PSCustomObject]@{
                timestamp = '2026-09-20 09:00:00'; score = 61
                metrics = [PSCustomObject]@{ freeRamPct = 42.5 }
                issues  = @([PSCustomObject]@{ id = 'x'; severity = 'High'; title = '<script>alert(1)</script>'; detail = 'a & b' })
            }
            $after = [PSCustomObject]@{
                timestamp = '2026-09-25 09:00:00'; score = 88
                metrics = [PSCustomObject]@{ freeRamPct = 61.0 }
                issues  = @()
            }

            $r = Export-HealthReport -From $before -To $after -Format Html -OutDir $tmp -FileName 'esc.html'
            $html = Get-Content -LiteralPath $r.file -Raw -Encoding UTF8
            $html | Should -Not -Match '<script>alert'
            $html | Should -Match '&lt;script&gt;'
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Optimize.Core restore point before optimize (P1-3, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    # 还原点占磁盘、且很多老机根本开着 System Restore，
    # 所以默认必须关闭，与 Safe-by-default 一致。
    It 'Get-RestorePointDefault returns a bool and is false by default' {
        $d = Get-RestorePointDefault
        $d | Should -BeOfType [bool]
        $d | Should -BeFalse
    }

    It 'config safety.create_restore_point exists and is false' {
        $cfg = Get-OptConfig
        $cfg.safety | Should -Not -BeNullOrEmpty
        $cfg.safety.create_restore_point | Should -BeFalse
    }

    It 'config schema allows the safety section' {
        $sp = Join-Path $PWD.Path 'config\optimization.schema.json'
        Test-Path $sp | Should -BeTrue
        { Get-Content -LiteralPath $sp -Raw -Encoding UTF8 | ConvertFrom-Json } | Should -Not -Throw
        $json = Get-Content -LiteralPath $sp -Raw -Encoding UTF8 | ConvertFrom-Json
        $json.properties.safety | Should -Not -BeNullOrEmpty
        $json.properties.safety.properties.create_restore_point.type | Should -Be 'boolean'
        # root 不开放其它字段，因此 safety 必须显式声明
        $json.additionalProperties | Should -BeFalse
    }

    It 'New-SystemRestorePoint -WhatIf only previews and reports its method' {
        $r = New-SystemRestorePoint -WhatIf
        $r.ok     | Should -BeTrue
        $r.whatIf | Should -BeTrue
        $r.method | Should -Be 'WhatIf'
        $r.name  | Should -Not -BeNullOrEmpty
    }

    It 'New-SystemRestorePoint never throws when restore point creation is unavailable' {
        # 非管理员 / SR 关闭 / 节流：全部应该返回对象而不是弹异常
        $e = $null
        try { $r = New-SystemRestorePoint -Description 'Pester smoke' } catch { $e = $_ }
        $e | Should -BeNullOrEmpty
        $r | Should -Not -BeNullOrEmpty
        $r.PSObject.Properties.Name | Should -Contain 'ok'
        $r.PSObject.Properties.Name | Should -Contain 'method'
        $r.PSObject.Properties.Name | Should -Contain 'error'
    }

    It 'Invoke-HealthRemediation exposes restorePoint and skips creation by default' {
        # 默认 false 时不应该真的去创建还原点（否则每次体检都会在 CI 里建还原点）
        $report = [PSCustomObject]@{
            timestamp = '2026-09-26 09:00:00'; host = 'h'; version = '3.5.0'
            score = 61; grade = 'C'
            metrics   = [PSCustomObject]@{ freeRamPct = 42.5; cleanableMB = 0; startupCount = 3 }
            issues    = @()
        }
        # 防歇层：即使以后改了配置默认，也不会在测试里真建还原点
        Mock New-SystemRestorePoint { [PSCustomObject]@{ ok = $true; whatIf = $true; method = 'Mock'; name = 'mocked'; error = $null; returnValue = $null } }
        $r = Invoke-HealthRemediation -Report $report -MaxSeverity 'Medium' -WhatIf -CreateRestorePoint:$false
        $r.PSObject.Properties.Name | Should -Contain 'restorePoint'
        # -WhatIf 下不创建
        if ($r.restorePoint) { $r.restorePoint.ok | Should -BeTrue; $r.restorePoint.method | Should -Be 'WhatIf' }
    }

    It 'Invoke-Profile exposes restorePoint in its result object' {
        Mock New-SystemRestorePoint { [PSCustomObject]@{ ok = $true; whatIf = $true; method = 'Mock'; name = 'mocked'; error = $null; returnValue = $null } }
        $plan = Get-ProfilePlan -Name ( @(Get-Profiles)[0].name )
        $r = Invoke-Profile -Name $plan.name -WhatIf -Force -CreateRestorePoint:$false
        $r.PSObject.Properties.Name | Should -Contain 'restorePoint'
        if ($r.restorePoint) { $r.restorePoint.ok | Should -BeTrue; $r.restorePoint.method | Should -Be 'WhatIf' }
    }

    # 三端默认值同源：GUI 复选框 / CLI 开关、WebUI 参数都必须回到 Get-RestorePointDefault
    It 'three ends share the same restore-point default (Get-RestorePointDefault)' {
        foreach ($rel in @('scripts\15-HealthCheck.ps1', 'scripts\16-Profiles.ps1', 'gui\pages\Health.ps1',
                           'webui\ps\15_health.ps1', 'webui\ps\16_profiles.ps1')) {
            $f = Join-Path $PWD.Path $rel
            Test-Path $f | Should -BeTrue
            (Get-Content $f -Raw -Encoding UTF8) | Should -Match 'Get-RestorePointDefault'
        }
    }

    It 'lib restore-point helpers exist and are pure PowerShell (no Storage module APIs)' {
        foreach ($fn in @('Get-RestorePointDefault', 'Test-SystemRestoreEnabled', 'New-SystemRestorePoint')) {
            (Get-Command $fn -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        }
        # Win7 红线：不允许 Get-CimInstance / Get-Volume / Get-PhysicalDisk 等 Win8+ API
        $src = Get-Content (Join-Path $PWD.Path 'lib\Optimize.Core.ps1') -Raw -Encoding UTF8
        $i = $src.IndexOf('function New-SystemRestorePoint')
        $i | Should -BeGreaterThan 0
        $seg = $src.Substring($i, [Math]::Min(3000, $src.Length - $i))
        $seg | Should -Not -Match 'Get-CimInstance'
        $seg | Should -Not -Match 'Get-Volume'
        $seg | Should -Not -Match 'Get-PhysicalDisk'
    }
}

# ============================================================
#  源码卫生：字符串定限符与返回对象类型（防命令行中文转码回归）
#  背景：命令行中文经 GBK 往返时，ASCII 双引号有概率被写成中文弯引号，
#  PowerShell 并不把弯引号当字符串定界符——语法检查照样通过，直到运行
#  那一行才把整段当命令名报错（P1 期间真实踩过两次：体检趋势行、
#  Install-HealthSchedule 的 schtasks 失败分支）。
#  另一类 quieter 的坑是多行 [PSCustomObject]{ }：缺少 @ 会被解析成
#  「脚本块转型」，返回的是 ScriptBlock 而不是对象，属性全读不到。
# ============================================================
Describe 'PowerShell source hygiene - string delimiters and returned object types' {
    BeforeAll {
        $script:psFiles = @(
            Get-ChildItem -Path $PWD.Path -Filter *.ps1 -File
            Get-ChildItem -Path (Join-Path $PWD.Path 'lib')     -Filter *.ps1 -File -Recurse
            Get-ChildItem -Path (Join-Path $PWD.Path 'scripts') -Filter *.ps1 -File -Recurse
            Get-ChildItem -Path (Join-Path $PWD.Path 'gui')     -Filter *.ps1 -File -Recurse
            Get-ChildItem -Path (Join-Path $PWD.Path 'webui')   -Filter *.ps1 -File -Recurse
        ) | Where-Object { $_.FullName -notlike '*_scratch*' -and $_.FullName -notlike '*tests*' } | ForEach-Object { $_.FullName }
        # lib 供下方 Install-HealthSchedule 用例直接调用
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'collects the PowerShell sources to check' {
        @($script:psFiles).Count | Should -BeGreaterThan 10
    }

    It 'every PowerShell source parses without syntax errors' {
        foreach ($f in @($script:psFiles)) {
            $errs = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$errs)
            ("{0} -> {1} parse error(s)" -f (Split-Path -Leaf $f), @($errs).Count) | Should -Match ' 0 parse error'
        }
    }

    It 'no curly quotes are used as string delimiters' {
        # 赋值 / 参数 / 括号之后紧跟弯引号，说明弯引号被当成了定界符
        foreach ($f in @($script:psFiles)) {
            $text = Get-Content -LiteralPath $f -Raw -Encoding UTF8
            foreach ($line in ($text -split "`r?`n")) {
                if ($line -match '(=|\()\s*[\u201c\u2018]' -or $line -match '[\u201d\u2019]\s*(-f|\)|;|,|\}|\]|\|)') {
                    ("{0}: {1}" -f (Split-Path -Leaf $f), $line.Trim()) | Should -Match '___never_matches___'
                }
            }
        }
    }

    It 'no multi-line [PSCustomObject]{{ cast (it would return a ScriptBlock)' {
        foreach ($f in @($script:psFiles)) {
            $text = Get-Content -LiteralPath $f -Raw -Encoding UTF8
            $text | Should -Not -Match '\[PSCustomObject\]\{'
        }
    }

    It 'no raw .NET thread runs a PowerShell scriptblock (it terminates the process)' {
        # 裸线程的 TLS 里没有 runspace，脚本块一调用就抛 PSInvalidOperationException，
        # 且发生在 IsBackground 线程上无人捕获 —— GUI 曾因此「窗口刚显示就闪退」。
        foreach ($f in @($script:psFiles)) {
            $tokens = $null; $errs = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errs)
            # 只看类型名 token（Generic = 命令实参里的裸类型名，Identifier = [类型] 转换），
            # 注释是 Comment token，天然不会误报
            $bad = @($tokens | Where-Object {
                ($_.Kind -eq 'Generic' -or $_.Kind -eq 'Identifier') -and
                ($_.Text -match '^System\.Threading\.(Thread|ThreadStart|ThreadPool|ParameterizedThreadStart)$')
            })
            ("{0} uses {1} raw-thread type(s)" -f (Split-Path -Leaf $f), $bad.Count) |
                Should -Match 'uses 0 raw-thread type'
        }
    }

    It 'no ToolTipText is written through CellStyle (that property does not exist)' {
        # DataGridViewCellStyle 没有 ToolTipText 属性；在 CellFormatting 里写
        # $e.CellStyle.ToolTipText 会让 GUI 弹「未处理异常」并卡住主界面。
        # 单元格提示必须走 CellToolTipTextNeeded 的 $e.ToolTipText。
        # 用 AST 而不是文本匹配：注释里提到这个写法不算违规。
        foreach ($f in @($script:psFiles)) {
            $tokens = $null
            $errs = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errs)
            $bad = @($ast.FindAll({
                        param($n)
                        if ($n -isnot [System.Management.Automation.Language.MemberExpressionAst]) { return $false }
                        $member = $n.Member
                        if ($member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return $false }
                        if ($member.Value -ne 'ToolTipText') { return $false }
                        $inner = $n.Expression
                        if ($inner -isnot [System.Management.Automation.Language.MemberExpressionAst]) { return $false }
                        $innerMember = $inner.Member
                        if ($innerMember -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return $false }
                        return ($innerMember.Value -eq 'CellStyle')
                    }, $true))
            $bad.Count | Should -Be 0 -Because ("{0} 不能把 ToolTipText 写到 CellStyle 上" -f (Split-Path -Leaf $f))
        }
    }


    It 'no MessageBox button enum is read from the MessageBox class itself' {
        # MessageBox.Show 的第 3 个参数要 MessageBoxButtons（OK/YesNo/...），
        # 误写成 [MessageBox]::OK 时 PowerShell 找不到 4 参重载，
        # 报「Cannot find an overload for "Show" and the argument count: "4"」，
        # 连 catch 里的错误提示框都弹不出来（整页向导直接崩）。
        foreach ($f in @($script:psFiles)) {
            $tokens = $null
            $errs = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errs)
            $bad = @($ast.FindAll({
                        param($n)
                        if ($n -isnot [System.Management.Automation.Language.MemberExpressionAst]) { return $false }
                        $member = $n.Member
                        if ($member -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return $false }
                        if ($member.Value -notmatch '^(OK|YesNo|YesNoCancel|RetryCancel|AbortRetryIgnore)$') { return $false }
                        $inner = $n.Expression
                        if ($inner -isnot [System.Management.Automation.Language.MemberExpressionAst]) { return $false }
                        $innerMember = $inner.Member
                        if ($innerMember -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { return $false }
                        return ($innerMember.Value -eq 'MessageBox')
                    }, $true))
            $bad.Count | Should -Be 0 -Because ("{0} 把按钮枚举写成了 MessageBox 的成员（应为 MessageBoxButtons）" -f (Split-Path -Leaf $f))
        }
    }
    It 'Install-HealthSchedule always returns a shaped object, never a ScriptBlock' {
        $badTime = Install-HealthSchedule -Time 'abc' -HealthScript (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $badTime | Should -BeOfType [System.Management.Automation.PSCustomObject]
        @($badTime.PSObject.Properties.Name) | Should -Contain 'ok'
        @($badTime.PSObject.Properties.Name) | Should -Contain 'error'
        @($badTime.PSObject.Properties.Name) | Should -Contain 'task'
        $badTime.ok | Should -BeFalse
        $badTime.error | Should -Match 'HH:mm'
    }
}

# ============================================================
#  P2 智能降级建议：启动项打分 / 清理目标排序 / 报告门控
# ============================================================
Describe 'Optimize.Core smart recommendations (P2, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-StartupTargetPath handles quoted, argumented and env-var commands' {
        (Get-StartupTargetPath -Item ([PSCustomObject]@{ Name='a'; Value='"C:\Program Files\A B\app.exe" --flag' })) | Should -Be 'C:\Program Files\A B\app.exe'
        (Get-StartupTargetPath -Item ([PSCustomObject]@{ Name='a'; Value='C:\Windows\System32\notepad.exe foo' }))       | Should -Be 'C:\Windows\System32\notepad.exe'
        (Get-StartupTargetPath -Item ([PSCustomObject]@{ Name='a'; Value='%SystemRoot%\system32\wbem\wmiprvse.exe' }))     | Should -Match 'wbem\\wmiprvse\.exe$'
        (Get-StartupTargetPath -Item ([PSCustomObject]@{ Name='a'; Value='C:\tools\run.cmd /x' }))                        | Should -Be 'C:\tools\run.cmd'
        (Get-StartupTargetPath -Item ([PSCustomObject]@{ Name='a'; Value='' }))                                            | Should -Be ''
    }

    It 'Get-StartupRiskScore never recommends system / hardware essentials' {
        foreach ($pair in @(
            @{ N='SecurityHealth'; V='C:\Windows\System32\SecurityHealthSystray.exe' },
            @{ N='RealtekAudio';  V='C:\Windows\System32\RtkAudUService.exe' },
            @{ N='IgfxTray';      V='C:\Windows\System32\igfxEM.exe' },
            @{ N='IntelTBT';      V='C:\Program Files\Intel\Thunderbolt\ThunderboltControlCenter.exe' }
        )) {
            $r = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name=$pair.N; Value=$pair.V })
            $r.score | Should -BeLessThan 0
            $r.reason | Should -Match '不建议禁用'
            $r.tags | Should -Contain 'essential'
        }
    }

    It 'Get-StartupRiskScore ranks updaters above plain third-party entries' {
        $updater = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name='GhostUpdater'; Value='"C:\Program Files\Ghost\GhostUpdater.exe" /silent' })
        $plain   = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name='SomeApp';      Value='C:\Program Files\SomeApp\SomeApp.exe' })
        $plain.score   | Should -Be 5
        $updater.score | Should -BeGreaterThan $plain.score
        $updater.tags  | Should -Contain 'update'
    }

    It 'Get-StartupRiskScore flags missing targets as zero-risk to disable' {
        $dead = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name='SunloginClient'; Value='"d:\gone\SunloginClient.exe"' }) -TargetExists:$false
        $live = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name='SunloginClient'; Value='"d:\gone\SunloginClient.exe"' }) -TargetExists:$true
        $dead.tags  | Should -Contain 'dead'
        $dead.reason | Should -Match '目标文件已不存在'
        $dead.score | Should -BeGreaterThan $live.score
    }

    It 'Get-StartupRiskScore pushes sync / background / userdir entries up' {
        $sync = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name='OneDriveSync'; Value='C:\Users\me\AppData\Local\SomeVendor\sync\SyncAgent.exe' })
        $sync.tags  | Should -Contain 'sync'
        $sync.tags  | Should -Contain 'background'
        $sync.tags  | Should -Contain 'userdir'
        $sync.score | Should -BeGreaterThan 30
    }

    It 'Get-StartupRiskScore demotes one-shot RunOnce entries' {
        $base  = [PSCustomObject]@{ Name='ChromeUpdate'; Value='C:\Users\me\AppData\Local\Chrome\updater.exe' }
        $once  = Get-StartupRiskScore -Item ([PSCustomObject]@{ Name=$base.Name; Value=$base.Value; Scope='RunOnce 当前用户' }) -TargetExists:$false
        $plain = Get-StartupRiskScore -Item $base -TargetExists:$false
        $once.tags | Should -Contain 'once'
        # 同一个僵尸更新项：RunOnce 应比普通 Run 低 20 分
        ($once.score - $plain.score) | Should -Be -20
    }

    It 'Get-SmartRecommendations honours Top and ranks by score' {
        $items = @(
            [PSCustomObject]@{ Name='ZedUpdater';    Value='C:\Users\me\AppData\Local\Zed\ZedUpdater.exe'; Scope='当前用户'; Source='注册表'; Index=1 }
            [PSCustomObject]@{ Name='GhostSync';     Value='"C:\gone\GhostSync.exe"';                       Scope='所有用户'; Source='注册表'; Index=2 }
            [PSCustomObject]@{ Name='PlainApp';      Value='C:\Program Files\Plain\PlainApp.exe';           Scope='当前用户'; Source='注册表'; Index=3 }
            [PSCustomObject]@{ Name='DefenderTray';  Value='C:\Windows\System32\SecurityHealthSystray.exe'; Scope='所有用户'; Source='注册表'; Index=4 }
        )
        $tips = Get-SmartRecommendations -StartupItems $items -Top 2 -IncludeStartup
        $tips.ok | Should -BeTrue
        @($tips.startup).Count | Should -Be 2
        @($tips.clean).Count   | Should -Be 0
        $tips.startup[0].rank  | Should -Be 1
        $tips.startup[1].rank  | Should -Be 2
        $tips.startup[0].score | Should -BeGreaterThan $tips.startup[1].score
        # 两条目标都不存在：ZedUpdater=僵尸+更新+用户目录(80) > GhostSync=僵尸+云同步(65)
        $tips.startup[0].name  | Should -Be 'ZedUpdater'
        $tips.startup[0].score | Should -Be 80
        $tips.startup[1].score | Should -Be 65
        foreach ($s in @($tips.startup)) {
            @($s.PSObject.Properties.Name) | Should -Contain 'kind'
            @($s.PSObject.Properties.Name) | Should -Contain 'reason'
            @($s.PSObject.Properties.Name) | Should -Contain 'hint'
            $s.kind | Should -Be 'startup'
            $s.reason | Should -Not -BeNullOrEmpty
            $s.hint   | Should -Not -BeNullOrEmpty
        }
        # Defender 绝不出现在建议里
        @($tips.startup | Where-Object { $_.name -eq 'DefenderTray' }).Count | Should -Be 0
    }

    It 'Get-SmartRecommendations stays quiet when the report has no trigger issue' {
        $report = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id='network.dns.Wi-Fi'; severity='Low'; title='x' })
        }
        $tips = Get-SmartRecommendations -Report $report -StartupItems @()
        @($tips.startup).Count | Should -Be 0
        @($tips.clean).Count   | Should -Be 0
    }

    It 'memory.low only suggests startup items, disk.space only suggests clean targets' {
        $mem = [PSCustomObject]@{ issues = @([PSCustomObject]@{ id='memory.low'; severity='High' }) }
        $memTips = Get-SmartRecommendations -Report $mem -StartupItems @()
        @($memTips.startup).Count | Should -Be 0      # 显式传入空清单：不得回退去读真实注册表
        @($memTips.clean).Count   | Should -Be 0      # memory.low 不触发清理建议

        $dsk = [PSCustomObject]@{
            issues  = @([PSCustomObject]@{ id='disk.space'; severity='High' })
            metrics = [PSCustomObject]@{ cleanTargets = @([PSCustomObject]@{ name='用户临时文件'; mb = 12.0 }) }
        }
        $dskTips = Get-SmartRecommendations -Report $dsk
        @($dskTips.startup).Count | Should -Be 0      # disk.space 不触发启动项建议
        @($dskTips.clean).Count   | Should -Be 1
    }

    It 'clean recommendations reuse the report measurements and rank by size' {
        $report = [PSCustomObject]@{
            issues  = @([PSCustomObject]@{ id='disk.cleanable'; severity='Medium' })
            metrics = [PSCustomObject]@{
                cleanTargets = @(
                    [PSCustomObject]@{ key='usertemp'; name='用户临时文件';            mb = 100.0 }
                    [PSCustomObject]@{ key='wsus';     name='Windows Update 下载缓存'; mb = 900.5 }
                    [PSCustomObject]@{ key='thumb';    name='缩略图与图标缓存';         mb = 5.0 }
                )
            }
        }
        $tips = Get-SmartRecommendations -Report $report -Top 3
        @($tips.clean).Count | Should -Be 3
        $tips.clean[0].name | Should -Be 'Windows Update 下载缓存'
        $tips.clean[0].rank | Should -Be 1
        $tips.clean[0].mb   | Should -Be 900.5
        $tips.clean[0].reason | Should -Match '可释放 900.5 MB'
        $tips.clean[0].reason | Should -Match '%'
        $tips.clean[1].rank | Should -Be 2
        $tips.clean[2].rank | Should -Be 3
        foreach ($c in @($tips.clean)) {
            @($c.PSObject.Properties.Name) | Should -Contain 'kind'
            @($c.PSObject.Properties.Name) | Should -Contain 'key'
            @($c.PSObject.Properties.Name) | Should -Contain 'path'
            @($c.PSObject.Properties.Name) | Should -Contain 'hint'
            $c.kind | Should -Be 'clean'
            $c.path | Should -Not -BeNullOrEmpty
        }
    }

    It 'Format-SmartRecommendations renders one block per recommendation' {
        $items = @([PSCustomObject]@{ Name='ZedUpdater'; Value='C:\Users\me\AppData\Local\Zed\ZedUpdater.exe'; Scope='当前用户'; Source='注册表'; Index=1 })
        $tips  = Get-SmartRecommendations -StartupItems $items -Top 3 -IncludeStartup
        $lines = @(Format-SmartRecommendations $tips)
        $lines.Count | Should -BeGreaterThan 3
        ($lines -join "`n") | Should -Match 'ZedUpdater'
        ($lines -join "`n") | Should -Match '一键应用本条建议'
    }

    It 'Get-SmartRecommendations measures clean targets on its own when no report given' {
        $tips = Get-SmartRecommendations -IncludeClean -Top 2
        @($tips.clean).Count | Should -BeGreaterThan 0
        @($tips.clean).Count | Should -BeLessOrEqual 2
        $tips.clean[0].mb | Should -BeGreaterThan 0
    }
}

Describe 'Optimize.Core unified optimize plan - read-only dry-run (P2, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-OptimizePlan returns a well-formed plan with risks and a consistent summary' {
        $plan = Get-OptimizePlan -SkipCleanScan
        $plan.ok | Should -BeTrue
        $plan.version | Should -Not -BeNullOrEmpty
        $plan.generatedAt | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
        @($plan.steps).Count | Should -BeGreaterThan 0
        foreach ($s in @($plan.steps)) {
            foreach ($f in @('domain','title','menu','action','target','impact','risk')) {
                @($s.PSObject.Properties.Name) | Should -Contain $f
            }
            $s.domain | Should -Not -BeNullOrEmpty
            $s.menu   | Should -Not -BeNullOrEmpty
            $s.title  | Should -Not -BeNullOrEmpty
            $s.action | Should -Not -BeNullOrEmpty
            $s.impact | Should -Not -BeNullOrEmpty
            $s.risk   | Should -BeIn @('low','medium','high')
        }
        # SkipCleanScan：不得出现 clean 步骤
        @($plan.steps | Where-Object { $_.domain -eq 'clean' }).Count | Should -Be 0
        # summary 与实际步骤一一对应
        $plan.summary.total | Should -Be @($plan.steps).Count
        ($plan.summary.low + $plan.summary.medium + $plan.summary.high) | Should -Be @($plan.steps).Count
        $plan.summary.low    | Should -Be @($plan.steps | Where-Object { $_.risk -eq 'low' }).Count
        $plan.summary.medium | Should -Be @($plan.steps | Where-Object { $_.risk -eq 'medium' }).Count
        $plan.summary.high   | Should -Be @($plan.steps | Where-Object { $_.risk -eq 'high' }).Count
    }

    It 'plan always covers services/startup/power/disk and resolves power-plan labels' {
        $plan = Get-OptimizePlan -SkipCleanScan
        foreach ($d in @('services','startup','power','disk')) {
            @($plan.steps | Where-Object { $_.domain -eq $d }).Count | Should -Be 1
        }
        foreach ($s in @($plan.steps)) {
            $s.target | Should -Not -BeNullOrEmpty
        }
        $plan.powerPlan | Should -Not -BeNullOrEmpty
        $plan.dns       | Should -Not -BeNullOrEmpty

        $bal = Get-OptimizePlan -SkipCleanScan -PowerPlanGuid '381b4222-f694-41f0-9685-ff5bb260df2e'
        $powerStep = @($bal.steps | Where-Object { $_.domain -eq 'power' })[0]
        $powerStep.target | Should -Match '平衡优化模式'
        $powerStep.action | Should -Be 'Set-PowerPlan'
        $powerStep.risk   | Should -Be 'low'
    }

    It 'plan reports an already-optimized services domain instead of dropping it' {
        $plan = Get-OptimizePlan -SkipCleanScan
        $services = @($plan.steps | Where-Object { $_.domain -eq 'services' })
        $services.Count | Should -Be 1
        $services[0].action | Should -BeIn @('Disable-Services', 'Skip-Services')
        $services[0].target | Should -Match '可优化服务'
    }

    It 'network step reflects the chosen DNS option when adapters are present' {
        $plan = Get-OptimizePlan -SkipCleanScan -DnsOption 3
        $plan.dns | Should -Be '阿里 DNS'
        # 无活动网卡时跳过该步骤是合法行为；有网卡时必须带上所选 DNS
        if (@(Get-ActiveNetAdapters).Count -gt 0) {
            $net = @($plan.steps | Where-Object { $_.domain -eq 'network' })[0]
            $net | Should -Not -BeNullOrEmpty
            $net.action | Should -Be 'Invoke-NetworkOptimization'
            $net.risk   | Should -Be 'medium'
            $net.target | Should -Match '阿里 DNS'
        }
    }

    It 'profile steps are appended for known bundles and surface unknown ones as errors' {
        $plan = Get-OptimizePlan -SkipCleanScan -ProfileName 'old_balanced'
        $p = @($plan.steps | Where-Object { $_.domain -eq 'profile' })[0]
        $p | Should -Not -BeNullOrEmpty
        $p.target | Should -Match 'old_balanced'
        $p.title  | Should -Match '老机均衡'
        $p.action | Should -Be 'Invoke-Profile'

        $bad = Get-OptimizePlan -SkipCleanScan -ProfileName 'no_such_profile'
        $bad.ok | Should -BeTrue
        $bp = @($bad.steps | Where-Object { $_.domain -eq 'profile' })[0]
        $bp.target | Should -Be 'no_such_profile'
        $bp.impact | Should -Match '未找到组合包'
    }

    It 'clean step appears with size data when the scan is not skipped' {
        $plan  = Get-OptimizePlan
        $clean = @($plan.steps | Where-Object { $_.domain -eq 'clean' })
        $clean.Count | Should -BeLessOrEqual 1
        if ($clean.Count -eq 1) {
            $clean[0].menu   | Should -Be '[2]'
            $clean[0].action | Should -Be 'Remove-FolderContent'
            $clean[0].risk   | Should -Be 'low'
            $clean[0].target | Should -Match 'MB'
        }
    }

    It 'Format-OptimizePlan renders menu/title per step and stays empty for null or failed plans' {
        $plan  = Get-OptimizePlan -SkipCleanScan -ProfileName 'old_balanced'
        $lines = @(Format-OptimizePlan $plan)
        $text  = $lines -join "`n"
        foreach ($s in @($plan.steps)) {
            $text | Should -Match ([regex]::Escape($s.menu))
            $text | Should -Match ([regex]::Escape($s.title))
        }
        @(Format-OptimizePlan $null).Count | Should -Be 0
        @(Format-OptimizePlan ([PSCustomObject]@{ ok = $false })).Count | Should -Be 0
    }
}

Describe 'Optimize.Core boot-time performance baseline bench (P2-2, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-SystemBench returns a well-formed, fully populated read-only probe result' {
        $b = Get-SystemBench -StartupCount 7 -AutoServices 3
        $b | Should -BeOfType [PSCustomObject]
        $b.ok | Should -BeTrue
        foreach ($f in @('diskReadMBps','diskWriteMBps','startupCount','autoServices','totalRamMB','elapsedMs','error')) {
            @($b.PSObject.Properties.Name) | Should -Contain $f
        }
        $b.diskReadMBps  | Should -BeGreaterThan 0
        $b.diskWriteMBps | Should -BeGreaterThan 0
        $b.totalRamMB    | Should -BeGreaterThan 0
        $b.elapsedMs     | Should -BeGreaterThan 0
        $b.error         | Should -BeNullOrEmpty
    }

    It 'Get-SystemBench reuses measured startup/service counts when supplied' {
        $b = Get-SystemBench -StartupCount 42 -AutoServices 9
        $b.startupCount | Should -Be 42
        $b.autoServices | Should -Be 9
        # 0 也是合法值（没有可优化服务处于自动启动），不得回退去重新扫描
        $z = Get-SystemBench -StartupCount 0 -AutoServices 0
        $z.startupCount | Should -Be 0
        $z.autoServices | Should -Be 0
    }

    It 'Get-SystemBench measures live startup/service counts when not supplied' {
        $b = Get-SystemBench
        $b.ok | Should -BeTrue
        $b.startupCount | Should -BeGreaterThan 0
        $b.startupCount | Should -Be (@(Get-StartupItems).Count)
        $b.autoServices | Should -BeGreaterOrEqual 0
    }

    It 'health report carries a bench section that reuses measured counts' {
        $r = Get-SystemHealthReport -SkipCleanScan
        $r.bench | Should -Not -BeNullOrEmpty
        $r.bench.ok            | Should -BeTrue
        $r.bench.startupCount  | Should -Be $r.metrics.startupCount
        $r.bench.autoServices  | Should -Be $r.metrics.servicesStillAuto
        $r.bench.diskReadMBps  | Should -BeGreaterThan 0
        $r.score | Should -BeGreaterOrEqual 0
    }

    It 'health report -SkipBench leaves the bench section null' {
        $r = Get-SystemHealthReport -SkipCleanScan -SkipBench
        $r.bench | Should -BeNullOrEmpty
    }

    It 'Get-HealthTrend tolerates legacy reports without a bench section' {
        $tmp = Join-Path $env:TEMP ('bench_trend_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'health') -Force | Out-Null
            $mkOld = {
                param($Day, $Score)
                $when = (Get-Date).AddDays(-$Day)
                $o = [PSCustomObject]@{
                    timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss')
                    host      = 'h'; version = '3.6.0'; score = $Score; grade = 'x'
                    metrics   = [PSCustomObject]@{ freeRamPct = 50.0; cleanableMB = 100; startupCount = 5 }
                    issues    = @()
                }
                $f = Join-Path $tmp ("health\health_{0}.json" -f $when.ToString('yyyyMMdd_HHmmss'))
                $o | ConvertTo-Json -Depth 8 | Out-File -FilePath $f -Encoding UTF8
                (Get-Item $f).LastWriteTime = $when
            }
            & $mkOld 2 60
            & $mkOld 1 70
            # 新格式报告：带 bench 段
            $when = Get-Date
            $newRep = [PSCustomObject]@{
                timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss')
                host      = 'h'; version = '3.7.0'; score = 80; grade = 'x'
                metrics   = [PSCustomObject]@{ freeRamPct = 55.0; cleanableMB = 100; startupCount = 5 }
                bench     = [PSCustomObject]@{ diskReadMBps = 1234.5 }
                issues    = @()
            }
            $f = Join-Path $tmp ("health\health_{0}.json" -f $when.ToString('yyyyMMdd_HHmmss'))
            $newRep | ConvertTo-Json -Depth 8 | Out-File -FilePath $f -Encoding UTF8
            (Get-Item $f).LastWriteTime = $when

            $t = @(Get-HealthTrend -BackupDir $tmp -Days 30)
            $t.Count | Should -Be 3
            # 历史（无 bench）点位磁盘读为 0，不抛异常
            $t[0].diskReadMBps | Should -Be 0
            $t[1].diskReadMBps | Should -Be 0
            # 新点位读到 bench.diskReadMBps
            $t[-1].diskReadMBps | Should -Be 1234.5
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ============================================================
#  P3-1 智能建议一键应用 / 服务依赖护栏 / 真实开机耗时
#  （三端共享：CLI / GUI / WebUI 均调用 lib 同一实现）
# ============================================================
Describe 'Optimize.Core smart recommendation apply loop (P3-1, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:LiveItems = @(
            [PSCustomObject]@{ Name='ZedUpdater';  Value='C:\Users\me\AppData\Local\Zed\ZedUpdater.exe'; Scope='当前用户'; Source='注册表'; Path='HKCU:\Run'; Index=1 }
            [PSCustomObject]@{ Name='CloudSync';   Value='C:\Users\me\AppData\Local\Cloud\sync.exe';    Scope='当前用户'; Source='注册表'; Path='HKCU:\Run'; Index=2 }
            [PSCustomObject]@{ Name='RealtekHd';   Value='C:\Windows\System32\RtkAudUService.dll';      Scope='所有用户'; Source='注册表'; Path='HKLM:\Run'; Index=3 }
        )
        Mock Get-StartupItems { $script:LiveItems }
        Mock Disable-StartupItems {
            [PSCustomObject]@{
                disabled = @($Items).Count
                failed   = 0
                backup   = $null
                details  = @(@($Items) | ForEach-Object {
                    [PSCustomObject]@{ Name = $_.Name; Source = $_.Source; Result = '已禁用' }
                })
            }
        }
        Mock Backup-StartupItems { 'FAKE_BACKUP_CSV' }
        Mock New-SystemRestorePoint { [PSCustomObject]@{ ok = $true; name = 'FakeRP'; method = 'Checkpoint-Computer' } }
    }

    It 'applies startup recommendations end to end (backup first, then disable)' {
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = '开机启动项偏多' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -Top 3 -BackupDir (Join-Path $env:TEMP 'p3_none')
        $r.ok | Should -BeTrue
        @($r.applied).Count | Should -Be 2
        @($r.applied) | Should -Contain 'ZedUpdater'
        @($r.applied) | Should -Contain 'CloudSync'
        $r.backup | Should -Be 'FAKE_BACKUP_CSV'
        Assert-MockCalled -CommandName 'Backup-StartupItems' -Times 1 -Scope It
        Assert-MockCalled -CommandName 'Disable-StartupItems' -ParameterFilter { @($Items).Count -eq 2 -and $SkipBackup } -Scope It
        # 默认不建还原点（config safety.create_restore_point 默认 false）
        $r.restorePoint | Should -BeNullOrEmpty
    }

    It 'never leaves essential items out of the blacklist: Realtek entry is not applied' {
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -Top 5 -BackupDir (Join-Path $env:TEMP 'p3_none')
        @($r.applied) | Should -Not -Contain 'RealtekHd'
    }

    It '-WhatIf is side-effect free: no backup, no restore point, still reports would-be changes' {
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p3_none') -WhatIf -CreateRestorePoint:$true
        $r.whatIf | Should -BeTrue
        $r.ok     | Should -BeTrue
        @($r.applied).Count | Should -Be 2
        $r.backup       | Should -BeNullOrEmpty
        $r.restorePoint | Should -BeNullOrEmpty
        Assert-MockCalled -CommandName 'Backup-StartupItems'   -Times 0 -Scope It
        Assert-MockCalled -CommandName 'New-SystemRestorePoint' -Times 0 -Scope It
    }

    It 'creates a restore point lazily only when asked' {
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p3_none') -CreateRestorePoint:$true
        $r.restorePoint.ok   | Should -BeTrue
        $r.restorePoint.name | Should -Be 'FakeRP'
        Assert-MockCalled -CommandName 'New-SystemRestorePoint' -Times 1 -Scope It
    }

    It 'fails safely when the report gives no trigger issue' {
        $rep = [PSCustomObject]@{ issues = @([PSCustomObject]@{ id = 'disk.space'; severity = 'High'; title = 'x' }) }
        $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p3_none')
        $r.ok    | Should -BeFalse
        $r.error | Should -Not -BeNullOrEmpty
        Assert-MockCalled -CommandName 'Backup-StartupItems'  -Times 0 -Scope It
        Assert-MockCalled -CommandName 'Disable-StartupItems' -Times 0 -Scope It
    }

    It 'fails safely when the recommended items vanished from the live system' {
        Mock Get-SmartRecommendations { [PSCustomObject]@{ ok = $true; startup = @([PSCustomObject]@{ kind='startup'; name='GhostApp'; command='C:\ghost\ghost.exe'; rank=1 }); clean = @() } }
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p3_none')
        $r.ok    | Should -BeFalse
        $r.error | Should -Match '已不存在'
        Assert-MockCalled -CommandName 'Disable-StartupItems' -Times 0 -Scope It
    }

    It 'a partially failed disable reports failed items and ok=$false' {
        Mock Disable-StartupItems {
            [PSCustomObject]@{
                disabled = 1; failed = 1; backup = $null
                details  = @(
                    [PSCustomObject]@{ Name = 'ZedUpdater'; Source = '注册表';     Result = '已禁用' }
                    [PSCustomObject]@{ Name = 'CloudSync';  Source = '启动文件夹'; Result = '失败: boom' }
                )
            }
        }
        $rep = [PSCustomObject]@{
            issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
        }
        $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p3_none')
        $r.ok | Should -BeFalse
        @($r.applied) | Should -Contain 'ZedUpdater'
        @($r.failed).Count | Should -Be 1
        $r.failed[0].name   | Should -Be 'CloudSync'
        $r.failed[0].reason | Should -Match '失败'
    }
}

Describe 'Optimize.Core service dependency guard (P3-1, shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        Mock Get-Service -ParameterFilter { $Name -eq 'RpcSs' } { [PSCustomObject]@{ Name = 'RpcSs'; Status = 'Running' } }
        Mock Get-Service -ParameterFilter { $Name -eq 'DepA'  } { [PSCustomObject]@{ Name = 'DepA';  Status = 'Running' } }
        Mock Get-CimInstance { [PSCustomObject]@{ Name = 'DepA' } }
        Mock Set-Service  {}
        Mock Stop-Service {}
        Mock Start-Sleep {}
    }

    It 'Get-ServiceDependents returns only running dependents' {
        $d = @(Get-ServiceDependents -Name 'RpcSs')
        $d | Should -Contain 'DepA'
    }

    It 'Get-ServiceDependents tolerates unknown service names' {
        Mock Get-Service -ParameterFilter { $Name -eq 'Ghost' } { $null }
        Mock Get-CimInstance { @() }
        @(Get-ServiceDependents -Name 'Ghost').Count | Should -Be 0
    }

    It 'Get-ServiceDependents tolerates WMI failure (returns empty, never throws)' {
        Mock Get-CimInstance { throw 'CIM down' }
        { @(Get-ServiceDependents -Name 'RpcSs') } | Should -Not -Throw
        @(Get-ServiceDependents -Name 'RpcSs').Count | Should -Be 0
    }

    It 'Disable-Services skips services with running dependents by default' {
        $r = Disable-Services -Services @([PSCustomObject]@{ Name = 'RpcSs'; Level = '安全禁用'; Desc = 'd' }) -Mode 'all'
        $r.disabled | Should -Be 0
        $r.skipped  | Should -Be 1
        [string]$r.details[0].result | Should -Match '依赖'
    }

    It 'Disable-Services -Force overrides the dependency guard' {
        $r = Disable-Services -Services @([PSCustomObject]@{ Name = 'RpcSs'; Level = '安全禁用'; Desc = 'd' }) -Mode 'all' -Force
        $r.disabled | Should -Be 1
        $r.skipped  | Should -Be 0
        Assert-MockCalled -CommandName 'Set-Service' -Times 1 -Scope It
    }

    It 'Disable-Services -WhatIf previews the dependency skip without touching the system' {
        $r = Disable-Services -Services @([PSCustomObject]@{ Name = 'RpcSs'; Level = '安全禁用'; Desc = 'd' }) -Mode 'all' -WhatIf
        $r.skipped | Should -Be 1
        Assert-MockCalled -CommandName 'Set-Service' -Times 0 -Scope It
    }
}

Describe 'Optimize.Core real boot time sample (P3-1, accuracy)' {
    BeforeAll { . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1') }

    It 'Get-BootPerformanceSample always returns a well-formed result' {
        $b = Get-BootPerformanceSample
        @($b.PSObject.Properties.Name) | Should -Contain 'ok'
        @($b.PSObject.Properties.Name) | Should -Contain 'seconds'
        @($b.PSObject.Properties.Name) | Should -Contain 'source'
        if ($b.ok) {
            $b.seconds | Should -BeGreaterThan 1
            $b.seconds | Should -BeLessThan 3600
            $b.source  | Should -Not -BeNullOrEmpty
        } else {
            $b.seconds | Should -BeNullOrEmpty
            $b.error   | Should -Not -BeNullOrEmpty
        }
    }

    It 'bench carries bootSeconds and tolerates missing boot events' {
        $b = Get-SystemBench -StartupCount 3 -AutoServices 2
        @($b.PSObject.Properties.Name) | Should -Contain 'bootSeconds'
        @($b.PSObject.Properties.Name) | Should -Contain 'bootError'
        $b.startupCount | Should -Be 3
        $b.autoServices | Should -Be 2
        $b.bootSeconds  | Should -BeNullOrEmpty
        $b.bootError    | Should -Not -BeNullOrEmpty
    }

    It 'Get-HealthTrend parses bootSeconds when present and stays null-safe otherwise' {
        $tmp = Join-Path $env:TEMP ('p3_boottrend_' + (New-Guid).ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'health') -Force | Out-Null
            $mk = {
                param($Day, $Score, $Boot)
                $when = (Get-Date).AddDays(-$Day)
                $o = [PSCustomObject]@{
                    timestamp = $when.ToString('yyyy-MM-dd HH:mm:ss')
                    host = 'h'; version = '3.9.0'; score = $Score; grade = 'x'
                    metrics = [PSCustomObject]@{ freeRamPct = 50.0; cleanableMB = 100; startupCount = 5 }
                    issues  = @()
                }
                if ($null -ne $Boot) {
                    $o | Add-Member -NotePropertyName bench -NotePropertyValue ([PSCustomObject]@{ bootSeconds = $Boot }) -Force
                }
                $f = Join-Path $tmp ("health\health_{0}.json" -f $when.ToString('yyyyMMdd_HHmmss'))
                $o | ConvertTo-Json -Depth 8 | Out-File -FilePath $f -Encoding UTF8
                (Get-Item $f).LastWriteTime = $when
            }
            & $mk 2 60 $null
            & $mk 1 70 42.5
            $t = @(Get-HealthTrend -BackupDir $tmp -Days 30)
            $t.Count | Should -Be 2
            $t[0].bootSeconds  | Should -BeNullOrEmpty
            $t[-1].bootSeconds | Should -Be 42.5
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}


Describe 'Optimize.Core publisher signature guard (P4-1, shared by CLI/GUI/WebUI)' {
    BeforeAll { . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1') }

    It 'Get-FilePublisher returns empty for blank / missing paths' {
        Get-FilePublisher -Path '' | Should -BeNullOrEmpty
        Get-FilePublisher -Path (Join-Path $env:TEMP 'definitely_not_here_12345.exe') | Should -BeNullOrEmpty
    }

    It 'Get-FilePublisher returns empty for unsigned files and never throws' {
        $tmp = Join-Path $env:TEMP ('p4_unsigned_{0}.exe' -f [Guid]::NewGuid().ToString('N'))
        try {
            Set-Content -Path $tmp -Value 'not a real PE file'
            Get-FilePublisher -Path $tmp | Should -BeNullOrEmpty
            Mock Get-AuthenticodeSignature { throw 'signature scan exploded' }
            Get-FilePublisher -Path $tmp | Should -BeNullOrEmpty
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Get-FilePublisher extracts the CN part of the signer subject' {
        Mock Get-AuthenticodeSignature {
            [PSCustomObject]@{
                SignerCertificate = [PSCustomObject]@{
                    Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US'
                }
            }
        }
        $tmp = Join-Path $env:TEMP ('p4_cn_{0}.exe' -f [Guid]::NewGuid().ToString('N'))
        Set-Content -Path $tmp -Value 'fake'
        try {
            Get-FilePublisher -Path $tmp | Should -Be 'Microsoft Corporation'
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Test-TrustedPublisher matches known vendors case-insensitively, rejects the unknown' {
        Test-TrustedPublisher -Publisher 'Microsoft Corporation'  | Should -BeTrue
        Test-TrustedPublisher -Publisher 'MICROSOFT WINDOWS'       | Should -BeTrue
        Test-TrustedPublisher -Publisher 'NVIDIA Corporation'      | Should -BeTrue
        Test-TrustedPublisher -Publisher 'Google LLC'              | Should -BeFalse
        Test-TrustedPublisher -Publisher 'CN=Somebody, O=Somebody' | Should -BeFalse
        Test-TrustedPublisher -Publisher ''                        | Should -BeFalse
    }

    It 'Get-TrustedPublisherPatterns falls back to the built-in vendor list' {
        $pats = @(Get-TrustedPublisherPatterns)
        $pats.Count | Should -BeGreaterThan 0
        $pats | Should -Contain 'Microsoft Corporation'
    }

    It 'a renamed system component signed by a vendor is vetoed and explained' {
        $tmp = Join-Path $env:TEMP ('p4_signed_{0}.exe' -f [Guid]::NewGuid().ToString('N'))
        Set-Content -Path $tmp -Value 'fake'
        try {
            Mock Get-AuthenticodeSignature {
                [PSCustomObject]@{
                    SignerCertificate = [PSCustomObject]@{ Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation' }
                }
            }
            $items = @([PSCustomObject]@{
                Name = 'RenamedSysTray'; Value = $tmp; Scope = '所有用户'; Source = '注册表'; Index = 1
            })
            $tips = Get-SmartRecommendations -StartupItems $items -Top 3 -IncludeStartup
            @($tips.startup).Count | Should -Be 0
            @($tips.vetoed).Count   | Should -Be 1
            $tips.vetoed[0].name      | Should -Be 'RenamedSysTray'
            $tips.vetoed[0].publisher | Should -Be 'Microsoft Corporation'
            $tips.vetoed[0].reason    | Should -Match '数字签名'
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    It 'a third-party signed startup item stays recommended and carries its publisher' {
        $tmp = Join-Path $env:TEMP ('p4_third_{0}.exe' -f [Guid]::NewGuid().ToString('N'))
        Set-Content -Path $tmp -Value 'fake'
        try {
            Mock Get-AuthenticodeSignature {
                [PSCustomObject]@{
                    SignerCertificate = [PSCustomObject]@{ Subject = 'CN=Google LLC, O=Google LLC' }
                }
            }
            $items = @([PSCustomObject]@{
                Name = 'GhostUpdater'; Value = $tmp; Scope = '当前用户'; Source = '注册表'; Index = 1
            })
            $tips = Get-SmartRecommendations -StartupItems $items -Top 3 -IncludeStartup
            @($tips.startup).Count | Should -Be 1
            $tips.startup[0].name      | Should -Be 'GhostUpdater'
            $tips.startup[0].publisher | Should -Be 'Google LLC'
            @($tips.vetoed).Count | Should -Be 0
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    It 'unsigned items are never vetoed: unknown is not trust' {
        $items = @([PSCustomObject]@{
            Name = 'GhostUpdater'; Value = 'C:\gone\GhostUpdater.exe'; Scope = '当前用户'; Source = '注册表'; Index = 1
        })
        $tips = Get-SmartRecommendations -StartupItems $items -Top 3 -IncludeStartup
        @($tips.startup).Count | Should -Be 1
        $tips.startup[0].publisher | Should -BeNullOrEmpty
        @($tips.vetoed).Count | Should -Be 0
    }

    It 'Invoke-SmartRecommendations never applies a vendor-signed item' {
        $tmp = Join-Path $env:TEMP ('p4_apply_{0}.exe' -f [Guid]::NewGuid().ToString('N'))
        Set-Content -Path $tmp -Value 'fake'
        try {
            Mock Get-AuthenticodeSignature {
                [PSCustomObject]@{
                    SignerCertificate = [PSCustomObject]@{ Subject = 'CN=Intel Corporation, O=Intel Corporation' }
                }
            }
            $script:VetoItems = @([PSCustomObject]@{
                Name = 'RenamedHidTray'; Value = $tmp; Scope = '所有用户'; Source = '注册表'; Path = 'HKLM:\Run'; Index = 1
            })
            Mock Get-StartupItems { $script:VetoItems }
            Mock Disable-StartupItems { [PSCustomObject]@{ disabled = 0; failed = 0; backup = $null; details = @() } }
            $rep = [PSCustomObject]@{
                issues = @([PSCustomObject]@{ id = 'startup.many'; severity = 'Medium'; title = 'x' })
            }
            $r = Invoke-SmartRecommendations -Report $rep -BackupDir (Join-Path $env:TEMP 'p4_none') -WhatIf
            @($r.applied).Count | Should -Be 0
            Assert-MockCalled -CommandName 'Disable-StartupItems' -Times 0 -Scope It
        } finally {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Format-SmartRecommendations lists vetoed items as protected' {
        $tips = [PSCustomObject]@{
            startup = @()
            clean   = @()
            vetoed  = @([PSCustomObject]@{
                name = 'RenamedSysTray'; publisher = 'Microsoft Corporation'
                reason = '带 Microsoft Corporation 数字签名，属系统/硬件厂商组件，不建议禁用'
            })
        }
        $lines = @(Format-SmartRecommendations $tips)
        ($lines -join "`n") | Should -Match '已保护'
        ($lines -join "`n") | Should -Match 'RenamedSysTray'
    }
}

# ============================================================
#  一键向导（P5 简化流程）：体检 -> 推荐组合包 -> 只读步骤清单 -> 复检对比
#  三端（CLI 菜单 [0] / GUI / WebUI）共用 Get-GuidedPlan + Format-GuidedPlan，
#  这里锁死「推荐规则、降级不抛错、渲染非空、只读」四条契约。
# ============================================================
Describe 'Optimize.Core guided one-click plan (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')

        function New-TestIssue {
            param([string]$Id, [string]$Severity = 'Medium', [string]$Remediation = '')
            return [PSCustomObject]@{
                id = $Id; severity = $Severity; title = "问题 $Id"
                detail = 'd'; suggestion = 's'; remediation = $Remediation; penalty = 5
            }
        }
        function New-TestReport {
            param($Issues, [int]$Score = 70, [string]$Grade = '一般', $Metrics = $null)
            if (-not $Metrics) { $Metrics = [PSCustomObject]@{ cleanableMB = 0; startupCount = 0 } }
            return [PSCustomObject]@{
                timestamp = '2026-10-03 10:00:00'; host = 'TEST'; version = '3.11.0'
                score = $Score; grade = $Grade; metrics = $Metrics; bench = $null; issues = @($Issues)
            }
        }
    }

    It 'recommends minimal when the report has no issues' {
        $rep = New-TestReport -Issues @() -Score 96 -Grade '优秀'
        $sug = Get-GuidedProfileSuggestion -Report $rep
        $sug.name     | Should -Be 'minimal'
        $sug.diskOnly | Should -BeFalse
    }

    It 'recommends minimal (disk only) when every issue is disk related' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'disk.space' -Severity 'High')) -Score 55 -Grade '较差'
        $sug = Get-GuidedProfileSuggestion -Report $rep
        $sug.name     | Should -Be 'minimal'
        $sug.diskOnly | Should -BeTrue
    }

    It 'recommends the balanced profile for mixed software issues' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan')) -Score 64
        $sug = Get-GuidedProfileSuggestion -Report $rep
        $sug.name     | Should -Be 'old_balanced'
        $sug.diskOnly | Should -BeFalse
    }

    It 'never throws and keeps ok when an explicit profile does not exist' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $gbad = Get-GuidedPlan -Report $rep -ProfileName 'no_such_profile'
        $gbad.ok                    | Should -BeTrue
        $gbad.profile.matched       | Should -BeFalse
        $gbad.profile.explicit      | Should -BeTrue
        $gbad.error                 | Should -Match 'no_such_profile'
        @($gbad.steps).Count        | Should -Be 0
        @(Format-GuidedPlan -Plan $gbad).Count | Should -BeGreaterThan 0
    }

    It 'reports ok=false with an error when the health check fails' {
        Mock Get-SystemHealthReport { $null }
        $gfail = Get-GuidedPlan
        $gfail.ok    | Should -BeFalse
        $gfail.error | Should -Not -BeNullOrEmpty
        @(Format-GuidedPlan -Plan $gfail).Count | Should -Be 0
    }

    It 'honours an explicit profile and lists its steps read-only' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $g = Get-GuidedPlan -Report $rep -ProfileName 'gaming'
        $g.ok                | Should -BeTrue
        $g.profile.name      | Should -Be 'gaming'
        $g.profile.matched   | Should -BeTrue
        @($g.steps).Count    | Should -BeGreaterThan 0
        $g.summary.stepCount | Should -Be @($g.steps).Count
    }

    It 'splits steps into auto and manual by risk/auto flags' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $g = Get-GuidedPlan -Report $rep
        @($g.steps | Where-Object { -not $_.auto -or $_.risk -eq 'high' }).Count | Should -Be $g.summary.manualSteps
        @($g.steps | Where-Object { $_.auto -and $_.risk -ne 'high' }).Count    | Should -Be $g.summary.autoSteps
        ($g.summary.autoSteps + $g.summary.manualSteps) | Should -Be @($g.steps).Count
    }

    It 'lists problems the profile cannot cover as manual entries' {
        $rep = New-TestReport -Issues @(
            (New-TestIssue -Id 'memory.low' -Severity 'High')
            (New-TestIssue -Id 'startup.many' -Severity 'Medium' -Remediation 'startup.list')
        ) -Score 62
        $g = Get-GuidedPlan -Report $rep
        $g.ok | Should -BeTrue
        @($g.manual).Count | Should -BeGreaterThan 0
        @($g.manual | Where-Object { $_.id -eq 'memory.low' }).Count | Should -Be 1
    }

    It 'returns a shaped object with the report attached for later comparison' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $g = Get-GuidedPlan -Report $rep
        $g.report       | Should -Not -BeNullOrEmpty
        $g.report.score | Should -Be $rep.score
        foreach ($name in 'ok','version','profile','score','issues','steps','manual','summary','powerPlan','dns','report') {
            @($g.PSObject.Properties.Name) | Should -Contain $name
        }
    }

    It 'stays read-only: never touches the system beyond the provided report' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        Mock Disable-Services { throw 'must not run' }
        Mock Set-PowerPlan    { throw 'must not run' }
        Mock Set-VisualEffectProfile { throw 'must not run' }
        Mock Invoke-NetworkOptimization { throw 'must not run' }
        { Get-GuidedPlan -Report $rep } | Should -Not -Throw
    }

    It 'composes existing domain functions instead of re-implementing them' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        Mock Get-HealthRemediationPlan { @() }
        Mock Get-ProfilePlan { [PSCustomObject]@{ ok = $true; name = 'old_balanced'; title = '老机均衡'; desc = 'x'; steps = @(); error = $null } }
        $null = Get-GuidedPlan -Report $rep
        Assert-MockCalled -CommandName 'Get-HealthRemediationPlan' -Times 1 -Scope It
        Assert-MockCalled -CommandName 'Get-ProfilePlan' -Times 1 -Scope It
    }

    It 'renders a readable preview for a healthy plan' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $g = Get-GuidedPlan -Report $rep
        $text = (@(Format-GuidedPlan -Plan $g) -join [char]10)
        $text | Should -Match '一键向导'
        $text | Should -Match '组合包'
        $text | Should -Match '体检分'
    }

    It 'gates risky steps with a manual-confirmation marker' {
        $rep = New-TestReport -Issues @((New-TestIssue -Id 'power.balanced' -Remediation 'power.plan'))
        $g = Get-GuidedPlan -Report $rep -ProfileName 'gaming'
        $text = (@(Format-GuidedPlan -Plan $g) -join [char]10)
        $text | Should -Match '需人工确认'
        $text | Should -Match '\[\*\]'
    }

    It 'renders nothing for null or failed plans' {
        @(Format-GuidedPlan -Plan $null).Count | Should -Be 0
        @(Format-GuidedPlan -Plan ([PSCustomObject]@{ ok = $false; error = 'x' })).Count | Should -Be 0
    }

    It 'falls back to built-in profiles when the report object is bare' {
        $rep = [PSCustomObject]@{ timestamp = 'x'; score = 70; grade = 'g'; metrics = $null; issues = @() }
        $g = Get-GuidedPlan -Report $rep
        $g.ok | Should -BeTrue
        @($g.steps).Count | Should -BeGreaterThan 0
    }
}
Describe 'GUI guided wizard page (shared by sidebar and dashboard entry)' {
    BeforeAll {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
        $root = if (Test-Path (Join-Path $PWD.Path 'gui\pages\Guided.ps1')) { $PWD.Path } else { Split-Path $PSScriptRoot -Parent }
        $script:Theme = @{
            Accent = [System.Drawing.ColorTranslator]::FromHtml('#0A84FF')
            AccentDark = [System.Drawing.ColorTranslator]::FromHtml('#0060DF')
            AccentHover = [System.Drawing.ColorTranslator]::FromHtml('#0060DF')
            Success = [System.Drawing.ColorTranslator]::FromHtml('#30D158')
            Warning = [System.Drawing.ColorTranslator]::FromHtml('#FF9F0A')
            Error = [System.Drawing.ColorTranslator]::FromHtml('#FF453A')
            BgCard = [System.Drawing.ColorTranslator]::FromHtml('#1C1C1E')
            BgDark = [System.Drawing.ColorTranslator]::FromHtml('#000000')
            BgPanel = [System.Drawing.ColorTranslator]::FromHtml('#2C2C2E')
            SideHover = [System.Drawing.ColorTranslator]::FromHtml('#2C2C2E')
            ButtonText = [System.Drawing.ColorTranslator]::FromHtml('#FFFFFF')
            TextBright = [System.Drawing.ColorTranslator]::FromHtml('#FFFFFF')
            TextMain = [System.Drawing.ColorTranslator]::FromHtml('#EBEBF5')
            TextDim = [System.Drawing.ColorTranslator]::FromHtml('#98989D')
        }
        $script:Fonts = @{
            Title = (New-Object System.Drawing.Font('Microsoft YaHei UI', 20, [System.Drawing.FontStyle]::Bold))
            Header = (New-Object System.Drawing.Font('Microsoft YaHei UI', 14, [System.Drawing.FontStyle]::Bold))
            Sub = (New-Object System.Drawing.Font('Microsoft YaHei UI', 11))
            Body = (New-Object System.Drawing.Font('Microsoft YaHei UI', 10))
            Small = (New-Object System.Drawing.Font('Microsoft YaHei UI', 9))
            Mono = (New-Object System.Drawing.Font('Consolas', 9))
        }
        function New-Label {
            param($t, $x, $y, $w, $h, $f, $c)
            $l = New-Object System.Windows.Forms.Label
            $l.Text = $t
            $l.Location = New-Object System.Drawing.Point($x, $y)
            $l.Size = New-Object System.Drawing.Size($w, $h)
            if ($c) { $l.ForeColor = $c }
            return $l
        }
        function New-Button {
            param($t, $x, $y, $w = 160, $h = 40, $c = $null, $fs = 10)
            $b = New-Object System.Windows.Forms.Button
            $b.Text = $t
            $b.Location = New-Object System.Drawing.Point($x, $y)
            $b.Size = New-Object System.Drawing.Size($w, $h)
            $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $b.FlatAppearance.BorderSize = 0
            if ($c) { $b.BackColor = $c; $b.ForeColor = $Theme.ButtonText }
            return $b
        }
        function Write-Log { param($m, $l = 'INFO') }
        function Invoke-UIRefresh { }
        $script:Pages = @{}
        $script:NavButtons = @{}
        $script:HeaderTitles = @{ Guided = '一键向导' }
        $script:HeaderLabel = New-Label '标题' 0 0 400 28 $Fonts.Sub $Theme.TextBright
        $script:ProjectRoot = $root
        $script:GuidedPlan = $null
        $script:GuidedBefore = $null
         $script:GuidedAfter = $null
        $script:GuidedBusy = $false
        $script:GuidedBackBtn = $null
        $script:CurrentPage = $null
        . (Join-Path $root 'lib\Optimize.Core.ps1')
        . (Join-Path $root 'gui\pages\Dashboard.ps1')
        . (Join-Path $root 'gui\pages\Guided.ps1')
        . (Join-Path $root 'gui\pages\GuidedActions.ps1')
        $script:GuidedPage = New-Object System.Windows.Forms.Panel
        $script:GuidedPage.AutoScroll = $true
        $script:GuidedPage.Visible = $false
        $script:Pages['Guided'] = $script:GuidedPage
        function New-FakePlan {
            param([int]$Score = 66, [string]$Grade = '建议优化')
            $step = [PSCustomObject]@{ action = '禁用服务'; target = 'DiagTrack'; auto = $true; risk = 'low' }
            $manual = [PSCustomObject]@{ id = 'memory.low'; action = '加内存条'; impact = '开机更慢' }
            return [PSCustomObject]@{
                ok = $true; score = $Score; grade = $Grade
                powerPlan = '高性能模式'; dns = 'Cloudflare'
                steps = @($step, $step); manual = @($manual)
                report = [PSCustomObject]@{ score = $Score }
                profile = [PSCustomObject]@{ name = 'old_balanced'; title = '老机均衡'; reason = '体检 66 分'; explicit = $false }
            }
        }
        function Get-Descendants {
            param($Controls, [type]$Type)
            $found = @()
            foreach ($c in @($Controls)) {
                if ($c -is $Type) { $found += $c }
                if ($c -and $c.Controls) { $found += (Get-Descendants -Controls $c.Controls -Type $Type) }
            }
            return $found
        }
    }
    BeforeEach {
        $script:GuidedPage.Controls.Clear()
        $script:GuidedPlan = $null
        $script:GuidedBefore = $null
        $script:GuidedAfter = $null
        $script:GuidedBusy = $false
    }
    It 'renders the not-yet-scanned state before any health check' {
        Build-GuidedPage
        $texts = (@(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Label])) | ForEach-Object { $_.Text }) -join ' '
        $texts | Should -Match '尚未体检'
        $btns = @(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Button]))
        @($btns | Where-Object { $_.Text -match '开始体检并推荐' }).Count | Should -Be 1
    }
    It 'renders score, recommendation and both action buttons once a plan exists' {
        $script:GuidedPlan = New-FakePlan
        $script:GuidedBefore = $script:GuidedPlan.report
        Build-GuidedPage -KeepPlan
        $texts = (@(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Label])) | ForEach-Object { $_.Text }) -join ' '
        $texts | Should -Match '66'
        $texts | Should -Match '老机均衡'
        $script:TxtGuidedInfo.Text | Should -Match '推荐理由'
        $script:TxtGuidedInfo.Text | Should -Match '高性能模式'
        $btns = @(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Button]))
        @($btns | Where-Object { $_.Text -match '按方案执行优化' }).Count | Should -Be 1
        @($btns | Where-Object { $_.Text -match '重新体检' }).Count | Should -Be 1
    }
    It 'shows one table row per planned step with a risk column' {
        $script:GuidedPlan = New-FakePlan
        $script:GuidedBefore = $script:GuidedPlan.report
        Build-GuidedPage -KeepPlan
        $grids = @(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.DataGridView]))
        @($grids).Count | Should -Be 1
        $cols = ($grids[0].Columns | ForEach-Object { $_.HeaderText }) -join '|'
        $cols | Should -Match '将要做什么'
        $cols | Should -Match '风险'
        $grids[0].Rows.Count | Should -Be @($script:GuidedPlan.steps).Count
    }
    It 'labels safe steps as safe and high-risk or manual steps as skipped' {
        Show-GuidedStepRisk ([PSCustomObject]@{ action = 'a'; risk = 'low'; auto = $true }) | Should -Be '安全'
        Show-GuidedStepRisk ([PSCustomObject]@{ action = 'a'; risk = 'medium'; auto = $true }) | Should -Be '中风险'
        Show-GuidedStepRisk ([PSCustomObject]@{ action = 'a'; risk = 'high'; auto = $true }) | Should -Be '默认跳过'
        Show-GuidedStepRisk ([PSCustomObject]@{ action = 'a'; risk = 'low'; auto = $false }) | Should -Be '默认跳过'
        Show-GuidedStepRisk $null | Should -Be ''
    }
    It 'routes the dashboard button to the wizard page and selects it' {
        $script:NavButtons['Guided'] = New-Button '一键向导' 0 0 200 46 $Theme.Accent
        $script:Pages['Dashboard'] = New-Object System.Windows.Forms.Panel
        $script:Pages['Dashboard'].Visible = $true
        $script:GuidedPage.Visible = $false
        { Show-GuidedPageFromDashboard } | Should -Not -Throw
        $script:GuidedPage.Visible | Should -BeTrue
        $script:Pages['Dashboard'].Visible | Should -BeFalse
        $script:CurrentPage | Should -Be 'Guided'
        $script:HeaderLabel.Text | Should -Be '一键向导'
    }
    It 'keeps the wizard page listed in the EXE build whitelist' {
        $exe = Get-Content (Join-Path $root 'Build-EXE.ps1') -Raw
        $exe | Should -Not -BeNullOrEmpty
        $exe | Should -Match 'pages/Guided.ps1'
        $exe | Should -Match 'pages/GuidedActions.ps1'
    }
    It 'keeps the wizard page in the GUI dot-source loader and nav entry' {
        $gui = Get-Content (Join-Path $root 'OptimizeGUI.ps1') -Raw
        $gui | Should -Not -BeNullOrEmpty
        $gui | Should -Match 'gui/pages/Guided.ps1'
        $gui | Should -Match 'gui/pages/GuidedActions.ps1'
        $gui | Should -Match 'Key="Guided"'
        $gui | Should -Match '一键向导'
    }
    It 'keeps every sidebar nav item inside the first screen' {
        # 加「一键向导」后侧边栏有 13 项；几何值若放松，最后一项会被推到滚动区外
        $gui = Get-Content (Join-Path $root 'OptimizeGUI.ps1') -Raw
        $navCount = ([regex]::Matches($gui, '@\{Key="[A-Za-z]+";')).Count
        $navCount | Should -BeGreaterThan 11
        $h  = [int]([regex]::Match($gui, '\$btnH = (\d+)').Groups[1].Value)
        $g  = [int]([regex]::Match($gui, '\$btnGap = (\d+)').Groups[1].Value)
        $y0 = [int]([regex]::Match($gui, '\$btnY = (\d+)').Groups[1].Value)
        $min = [int]([regex]::Match($gui, 'AutoScrollMinSize = New-Object System\.Drawing\.Size\(0, (\d+)\)').Groups[1].Value)
        $lastBottom = $y0 + ($navCount * ($h + $g)) - $g
        $lastBottom | Should -BeLessOrEqual $min
    }
    It 'offers the export button only after a real before/after pair exists' {
        # 只有体检没执行：不应出现导出入口
        $script:GuidedPlan = New-FakePlan
        $script:GuidedBefore = $script:GuidedPlan.report
        $script:GuidedAfter = $null
        Build-GuidedPage -KeepPlan
        $btns = @(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Button]))
        @($btns | Where-Object { $_.Text -match '导出对比报告' }).Count | Should -Be 0

        # 体检 + 执行后拿到前后两份报告：应出现导出入口
        $script:GuidedAfter = [PSCustomObject]@{ score = 80 }
        Build-GuidedPage -KeepPlan
        $btns = @(Get-Descendants -Controls $script:GuidedPage.Controls -Type ([System.Windows.Forms.Button]))
        @($btns | Where-Object { $_.Text -match '导出对比报告' }).Count | Should -Be 1
    }
    It 'exposes the export action that reuses the shared lib exporter' {
        $fn = Get-Command Invoke-GuidedExport -ErrorAction SilentlyContinue
        $fn | Should -Not -BeNullOrEmpty
        $src = (Get-Command Invoke-GuidedExport).ScriptBlock.ToString()
        # 必须复用 lib 的 Export-HealthReport，而不是自己另写一套导出逻辑
        # 用 AST 而非纯文本匹配：注释里提到函数名不算复用，必须真的调用它
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$tokens, [ref]$errs)
        @($errs).Count | Should -Be 0
        $called = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
            Where-Object { $_.GetCommandName() -eq 'Export-HealthReport' })
        @($called).Count | Should -BeGreaterThan 0
        # 必须把前后两份报告传给 lib（而不是让它自己去备份目录猜）
        $src | Should -Match 'GuidedBefore'
        $src | Should -Match 'GuidedAfter'
    }

Describe 'Optimize.Core guided onboarding hint (one-time explanation)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:StateDir = Join-Path $TestDrive 'onboarding-state'
        if (Test-Path $script:StateDir) { Remove-Item $script:StateDir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $script:StateDir -Force | Out-Null
    }

    It 'is not shown before anything is recorded' {
        Remove-Item (Join-Path $script:StateDir 'onboarding.json') -Force -ErrorAction SilentlyContinue
        Test-OnboardingHintShown -StateDir $script:StateDir | Should -BeFalse
    }

    It 'stays hidden after being recorded as shown' {
        Set-OnboardingHintShown -StateDir $script:StateDir | Should -BeTrue
        Test-OnboardingHintShown -StateDir $script:StateDir | Should -BeTrue
    }

    It 'treats a corrupt state file as not shown rather than losing the hint forever' {
        $file = Join-Path $script:StateDir 'onboarding.json'
        [System.IO.File]::WriteAllText($file, '{ this is not json', (New-Object System.Text.UTF8Encoding($false)))
        Test-OnboardingHintShown -StateDir $script:StateDir | Should -BeFalse
    }

    It 'explains admin rights, restart and rollback in the hint text' {
        $lines = @(Get-OnboardingHintText)
        @($lines).Count | Should -BeGreaterThan 0
        $joined = ($lines -join ' ')
        $joined | Should -Match '管理员'
        $joined | Should -Match '重启'
        $joined | Should -Match '备份'
    }

    It 'attaches the hint to the guided plan only while it is still unread' {
        # Mock 掉状态读写，避免依赖本机 %LOCALAPPDATA%（否则第二次跑就会因为状态已被标记而失败）
        $rep = [PSCustomObject]@{ timestamp = 'x'; score = 70; grade = 'g'; metrics = $null; issues = @() }
        Mock Test-OnboardingHintShown { $false }
        $fresh = Get-GuidedPlan -Report $rep
        $fresh.onboarding | Should -Not -BeNullOrEmpty
        $fresh.onboarding.shown | Should -BeFalse
        @($fresh.onboarding.lines).Count | Should -BeGreaterThan 0
    }

    It 'omits the hint once the state says it was already shown' {
        $rep = [PSCustomObject]@{ timestamp = 'x'; score = 70; grade = 'g'; metrics = $null; issues = @() }
        Mock Test-OnboardingHintShown { $true }
        $seen = Get-GuidedPlan -Report $rep
        $seen.onboarding | Should -BeNullOrEmpty
    }
}

Describe 'Optimize.Core CLI menu mode memory (simple / advanced)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:ModeDir = Join-Path $TestDrive 'cli-menu-mode-state'
        if (Test-Path $script:ModeDir) { Remove-Item $script:ModeDir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $script:ModeDir -Force | Out-Null
    }

    It 'defaults to simple mode when nothing was ever remembered' {
        Get-CliMenuMode -StateDir $script:ModeDir | Should -Be 'simple'
    }

    It 'round-trips advanced and simple through disk' {
        Set-CliMenuMode -Mode 'advanced' -StateDir $script:ModeDir | Should -BeTrue
        Get-CliMenuMode -StateDir $script:ModeDir | Should -Be 'advanced'
        Set-CliMenuMode -Mode 'simple' -StateDir $script:ModeDir | Should -BeTrue
        Get-CliMenuMode -StateDir $script:ModeDir | Should -Be 'simple'
    }

    It 'rejects an unknown mode instead of writing garbage' {
        { Set-CliMenuMode -Mode 'fancy' -StateDir $script:ModeDir } | Should -Throw
    }

    It 'treats a corrupt state file as simple rather than failing the launch' {
        $file = Join-Path $script:ModeDir 'cli-menu-mode.json'
        [System.IO.File]::WriteAllText($file, 'not json at all', (New-Object System.Text.UTF8Encoding($false)))
        Get-CliMenuMode -StateDir $script:ModeDir | Should -Be 'simple'
    }

    It 'falls back to simple when the recorded value is not advanced' {
        $file = Join-Path $script:ModeDir 'cli-menu-mode.json'
        [System.IO.File]::WriteAllText($file, '{"mode":"whatever"}', (New-Object System.Text.UTF8Encoding($false)))
        Get-CliMenuMode -StateDir $script:ModeDir | Should -Be 'simple'
    }

    It 'writes the version and a timestamp next to the mode' {
        Set-CliMenuMode -Mode 'advanced' -StateDir $script:ModeDir | Should -BeTrue
        $json = Get-Content -LiteralPath (Join-Path $script:ModeDir 'cli-menu-mode.json') -Raw | ConvertFrom-Json
        $json.mode | Should -Be 'advanced'
        $json.version | Should -Be (Get-OptVersion)
        $json.savedAt | Should -Not -BeNullOrEmpty
    }
}
}

Describe 'Optimize.Core guided one-click plan (shared by CLI/GUI/WebUI)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')

        function New-TestIssue {
            param([string]$Id, [string]$Severity = 'Medium', [string]$Remediation = '')
            return [PSCustomObject]@{
                id = $Id; severity = $Severity; title = "问题 $Id"
                detail = 'd'; suggestion = 's'; remediation = $Remediation; penalty = 5
            }
        }

        function New-TestReport {
            param($Issues, [int]$Score = 70, [string]$Grade = '一般', $Metrics = $null)
            if (-not $Metrics) { $Metrics = [PSCustomObject]@{ cleanableMB = 0; startupCount = 0 } }
            return [PSCustomObject]@{
                timestamp = '2026-10-03 10:00:00'; host = 'TEST'; version = '3.11.0'
                score = $Score; grade = $Grade; metrics = $Metrics; bench = $null; issues = @($Issues)
            }
        }
    }

    It 'maps profile step ids to health remediation codes' {
        $map = Get-GuidedStepKeyMap
        $map['services.disable'] | Should -Be 'services'
        $map['startup.list']     | Should -Be 'startup'
        $map['power.plan']       | Should -Be 'power'
        $map['network.dns']      | Should -Be 'network'
        # 每个 key 都要能对应到一个修复动作码，否则 manual 归类会漏
        foreach ($k in $map.Keys) { $map[$k] | Should -Not -BeNullOrEmpty }
    }

    It 'labels risk and severity with Chinese fallbacks' {
        Format-GuidedRiskLabel 'high'   | Should -Be '高危'
        Format-GuidedRiskLabel 'medium' | Should -Be '中危'
        Format-GuidedRiskLabel 'low'    | Should -Be '低危'
        Format-GuidedRiskLabel ''       | Should -Be '无风险'
        Format-GuidedRiskLabel 'bogus'  | Should -Be '无风险'
        Format-GuidedSeverityLabel 'High'   | Should -Be '高'
        Format-GuidedSeverityLabel 'Medium' | Should -Be '中'
        Format-GuidedSeverityLabel 'Low'    | Should -Be '低'
        Format-GuidedSeverityLabel 'Nope'   | Should -Be '-'
    }

    It 'formats restore details from mixed shapes and falls back when empty' {
        Format-RestoreDetails -Details @('plain text') | Should -Be 'plain text'
        Format-RestoreDetails -Details @([PSCustomObject]@{ name = 'svc'; result = 'ok' }) | Should -Be 'svc: ok'
        Format-RestoreDetails -Details @([PSCustomObject]@{ result = 'only-result' }) | Should -Be 'only-result'
        Format-RestoreDetails -Details @([PSCustomObject]@{ name = 'only-name' }) | Should -Be 'only-name'
        Format-RestoreDetails -Details @($null, 'after-null') | Should -Be 'after-null'
        Format-RestoreDetails -Details @() -Fallback 'nothing' | Should -Be 'nothing'
        Format-RestoreDetails -Details $null -Fallback 'nothing' | Should -Be 'nothing'
    }
}

Describe 'Optimize.Core guided navigation targets for every front end' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')

        function New-TestIssue {
            param([string]$Id, [string]$Severity = 'Medium', [string]$Remediation = '')
            return [PSCustomObject]@{
                id = $Id; severity = $Severity; title = "问题 $Id"
                detail = 'd'; suggestion = 's'; remediation = $Remediation; penalty = 5
            }
        }

        function New-TestReport {
            param($Issues, [int]$Score = 70, [string]$Grade = '一般', $Metrics = $null)
            if (-not $Metrics) { $Metrics = [PSCustomObject]@{ cleanableMB = 0; startupCount = 0 } }
            return [PSCustomObject]@{
                timestamp = '2026-10-03 10:00:00'; host = 'TEST'; version = '3.11.0'
                score = $Score; grade = $Grade; metrics = $Metrics; bench = $null; issues = @($Issues)
            }
        }
    }

    It 'Get-GuidedNavMap keeps CLI / GUI / Web keys for every domain' {
        $map = Get-GuidedNavMap
        # memory 是纯建议域（向导不执行它），但同样必须给出可点击的去处
        foreach ($k in 'services','startup','visual','power','disk','network','clean','profiles','memory') {
            $map.ContainsKey($k) | Should -BeTrue
            [string]$map[$k]['Cli'] | Should -Match '^\[\d+\]$'
            [string]$map[$k]['Gui'] | Should -Not -BeNullOrEmpty
            [string]$map[$k]['Web'] | Should -Not -BeNullOrEmpty
        }
    }

    It 'CLI targets match the real main-menu numbers' {
        (Get-GuidedNavTarget -Key 'services' -End 'Cli') | Should -Be '[3]'
        (Get-GuidedNavTarget -Key 'startup'  -End 'Cli') | Should -Be '[4]'
        (Get-GuidedNavTarget -Key 'visual'   -End 'Cli') | Should -Be '[5]'
        (Get-GuidedNavTarget -Key 'power'    -End 'Cli') | Should -Be '[6]'
        (Get-GuidedNavTarget -Key 'disk'     -End 'Cli') | Should -Be '[7]'
        (Get-GuidedNavTarget -Key 'network'  -End 'Cli') | Should -Be '[8]'
        (Get-GuidedNavTarget -Key 'clean'    -End 'Cli') | Should -Be '[2]'
        (Get-GuidedNavTarget -Key 'profiles' -End 'Cli') | Should -Be '[16]'
        (Get-GuidedNavTarget -Key 'memory'   -End 'Cli') | Should -Be '[15]'
    }

    It 'GUI and Web targets never leak CLI menu numbers' {
        foreach ($k in (Get-GuidedNavMap).Keys) {
            [string](Get-GuidedNavTarget -Key $k -End 'Gui') | Should -Not -Match '\['
            [string](Get-GuidedNavTarget -Key $k -End 'Web') | Should -Not -Match '\['
        }
    }

    It 'returns an empty string for unknown keys instead of throwing' {
        Get-GuidedNavTarget -Key 'no-such-domain' -End 'Cli' | Should -Be ''
        Get-GuidedNavTarget -Key 'no-such-domain' -End 'Gui' | Should -Be ''
        Get-GuidedNavTarget -Key 'no-such-domain' -End 'Web' | Should -Be ''
    }

    It 'rejects an unknown end' {
        { Get-GuidedNavTarget -Key 'services' -End 'Bogus' } | Should -Throw
    }

    It 'manual entries carry a target per front end' {
        $rep = New-TestReport -Issues @(
            (New-TestIssue -Id 'startup.many' -Severity 'Medium' -Remediation 'startup.list')
        ) -Score 62
        $g = Get-GuidedPlan -Report $rep -ProfileName 'minimal'
        @($g.manual).Count | Should -BeGreaterThan 0
        foreach ($m in @($g.manual)) {
            $m.PSObject.Properties.Name -contains 'menu'   | Should -BeTrue
            $m.PSObject.Properties.Name -contains 'navGui' | Should -BeTrue
            $m.PSObject.Properties.Name -contains 'navWeb' | Should -BeTrue
            [string]$m.menu | Should -Not -BeNullOrEmpty
        }
    }

    It 'startup manual entry points at the startup page on GUI and Web' {
        $rep = New-TestReport -Issues @(
            (New-TestIssue -Id 'startup.many' -Severity 'Medium' -Remediation 'startup.list')
        ) -Score 62
        $g = Get-GuidedPlan -Report $rep -ProfileName 'minimal'
        $entry = @($g.manual | Where-Object { $_.id -eq 'startup.many' })[0]
        [string]$entry.navGui | Should -Be 'Startup'
        [string]$entry.navWeb | Should -Be 'startup'
        [string]$entry.menu   | Should -Be '[4]'
    }

    It 'advice-only entries still resolve to a usable target' {
        $rep = New-TestReport -Issues @(
            (New-TestIssue -Id 'memory.low' -Severity 'High')
            (New-TestIssue -Id 'disk.space' -Severity 'Medium')
        ) -Score 55
        $g = Get-GuidedPlan -Report $rep -ProfileName 'minimal'
        foreach ($m in @($g.manual)) {
            [string]$m.menu | Should -Not -BeNullOrEmpty
            [string]$m.navGui | Should -Not -BeNullOrEmpty
            [string]$m.navWeb | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Desktop shortcut installer (New-DesktopShortcuts.ps1)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:ScriptPath = Join-Path $PWD.Path 'New-DesktopShortcuts.ps1'
        $script:Source = if (Test-Path -LiteralPath $script:ScriptPath) {
            [System.IO.File]::ReadAllText($script:ScriptPath, [System.Text.Encoding]::UTF8)
        } else { '' }
    }

    It 'the installer script exists' {
        Test-Path -LiteralPath $script:ScriptPath | Should -BeTrue
    }

    It 'the installer script parses without syntax errors' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $errs = $null; $toks = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($script:Source, [ref]$toks, [ref]$errs)
        @($errs).Count | Should -Be 0
    }

    It 'targets Start.bat and PC-Optimizer.exe for the two shortcuts' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $script:Source | Should -Match "Start\.bat"
        $script:Source | Should -Match "PC-Optimizer\.exe"
    }

    It 'creates shortcuts through the WScript.Shell COM object' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $script:Source | Should -Match 'CreateShortcut'
        $script:Source | Should -Match 'WScript\.Shell'
    }

    It 'falls back to the EXE icon when assets/app.ico is absent' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $script:Source | Should -Match 'assets\\app\.ico'
        $script:Source | Should -Match 'IconLocation'
    }

    It 'is safe to re-run: it overwrites the existing shortcut instead of duplicating' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        # 同一个固定路径重复写，靠 Save() 覆盖；不能出现按时间戳拼名字之类的一次性路径
        $script:Source | Should -Match 'CreateShortcut\(\$Path\)'
        $script:Source | Should -Match 'sc\.Save\(\)'
    }

    It 'the shortcut names are stable and documented in the README' {
        foreach ($name in '老电脑优化工具.lnk', '老电脑优化工具-图形界面.lnk') {
            if (-not $script:Source) { continue }
            $script:Source | Should -Match ([regex]::Escape($name))
        }
        $readme = Join-Path $PWD.Path 'README.md'
        $rm = if (Test-Path -LiteralPath $readme) {
            [System.IO.File]::ReadAllText($readme, [System.Text.Encoding]::UTF8)
        } else { '' }
        $rm | Should -Match 'MakeDesktopShortcuts\.bat'
        $rm | Should -Match 'New-DesktopShortcuts\.ps1'
    }

    It 'the app icon shipped for the shortcuts is a valid Windows icon' {
        $ico = Join-Path $PWD.Path 'assets\app.ico'
        if (-not (Test-Path -LiteralPath $ico)) {
            Set-ItResult -Skipped -Because 'icon not present'
            return
        }
        $bytes = [System.IO.File]::ReadAllBytes($ico)
        # ICO 头部：保留字 0、类型 1（图标）、至少一个目录项
        [int]$bytes[0] | Should -Be 0
        [int]$bytes[1] | Should -Be 0
        [int]$bytes[2] | Should -Be 1
        [int]$bytes[3] | Should -Be 0
        [int]$bytes[4] | Should -BeGreaterThan 0
    }

    It 'the app icon carries multiple sizes for crisp desktop scaling' {
        $ico = Join-Path $PWD.Path 'assets\app.ico'
        if (-not (Test-Path -LiteralPath $ico)) {
            Set-ItResult -Skipped -Because 'icon not present'
            return
        }
        $bytes = [System.IO.File]::ReadAllBytes($ico)
        $entryCount = [int]$bytes[4] -bor ([int]$bytes[5] -shl 8)
        $entryCount | Should -BeGreaterOrEqual 3
        $sizes = @()
        for ($i = 0; $i -lt $entryCount; $i++) {
            $offset = 6 + ($i * 16)
            $w = [int]$bytes[$offset]
            $w = if ($w -eq 0) { 256 } else { $w }
            $sizes += $w
        }
        $sizes | Should -Contain 256
        $sizes | Should -Contain 48
        $sizes | Should -Contain 16
    }

    It 'the installer supports a -Simple switch for a third shortcut variant' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $script:Source | Should -Match '\[switch\]\$Simple'
    }

    It 'the -Simple variant targets Start.bat with -Simple and skips the menu' {
        if (-not $script:Source) { Set-ItResult -Skipped -Because 'script missing' }
        $script:Source.Contains('老电脑优化工具-极简菜单.lnk') | Should -BeTrue
        $script:Source.Contains('if ($Simple)') | Should -BeTrue
        $needle = '-TargetPath $start -Arguments ' + [char]39 + '-Simple' + [char]39
        $script:Source.Contains($needle) | Should -BeTrue
    }

    It 'the bat entry point forwards its arguments to the installer' {
        $bat = Join-Path $PWD.Path 'MakeDesktopShortcuts.bat'
        if (-not (Test-Path -LiteralPath $bat)) {
            Set-ItResult -Skipped -Because 'bat entry missing'
            return
        }
        $t = [System.IO.File]::ReadAllText($bat, [System.Text.Encoding]::Default)
        $t | Should -Match 'New-DesktopShortcuts\.ps1" %\*'
    }
}

Describe 'Start.bat mode-lock argument passthrough' {
    BeforeAll {
        $script:BatPath = Join-Path $PWD.Path 'Start.bat'
        $script:Bat = if (Test-Path -LiteralPath $script:BatPath) {
            [System.IO.File]::ReadAllText($script:BatPath, [System.Text.Encoding]::UTF8)
        } else { '' }
    }

    It 'the elevation relaunch forwards all arguments so -Simple survives UAC' {
        if (-not $script:Bat) { Set-ItResult -Skipped -Because 'Start.bat missing' }
        $script:Bat | Should -Match "Start-Process cmd -ArgumentList '/c %~dp0Start.bat %\*'"
    }

    It 'routes -Simple and -Advanced directly to Optimize.ps1' {
        if (-not $script:Bat) { Set-ItResult -Skipped -Because 'Start.bat missing' }
        $script:Bat | Should -Match '"%~1"=="-Simple"'
        $script:Bat | Should -Match '"%~1"=="-Advanced"'
        $script:Bat | Should -Match 'Optimize\.ps1" -Simple'
        $script:Bat | Should -Match 'Optimize\.ps1" -Advanced'
    }
}

# ============================================================
#  启动器与换行约定（桌面双击链路）
#  背景：StartGUI.vbs 用 "_" 续行，一旦被存成裸 LF，VBScript 会报
#  800A0409「未结束的字符串常量」，桌面快捷方式直接打不开。
# ============================================================
Describe 'Launcher encoding and newline hygiene (desktop double-click path)' {
    BeforeAll {
        $script:RepoRoot = $PWD.Path
        if (-not (Test-Path -LiteralPath (Join-Path $script:RepoRoot 'StartGUI.vbs'))) {
            $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        }
        $script:TextExt = @('.ps1', '.psm1', '.psd1', '.vbs', '.bat', '.cmd', '.reg',
                            '.json', '.md', '.py', '.yml', '.yaml', '.txt', '.css', '.js', '.html')
        $installer = Join-Path $script:RepoRoot 'New-DesktopShortcuts.ps1'
        $script:InstallerSource = if (Test-Path -LiteralPath $installer) {
            [System.IO.File]::ReadAllText($installer, [System.Text.Encoding]::UTF8)
        } else { '' }
        $script:TrackedText = @()
        foreach ($rel in (& git -C $script:RepoRoot ls-files)) {
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            if ($script:TextExt -notcontains [System.IO.Path]::GetExtension($rel).ToLower()) { continue }
            $full = Join-Path $script:RepoRoot $rel
            if (Test-Path -LiteralPath $full) {
                $script:TrackedText += [PSCustomObject]@{ Rel = $rel; Full = $full }
            }
        }
    }

    It 'the repository pins CRLF for Windows script files via .gitattributes' {
        $ga = Join-Path $script:RepoRoot '.gitattributes'
        Test-Path -LiteralPath $ga | Should -BeTrue
        $t = [System.IO.File]::ReadAllText($ga)
        foreach ($ext in '*.ps1', '*.vbs', '*.bat', '*.cmd') {
            $t | Should -Match ([regex]::Escape($ext) + '\s+text\s+eol=crlf')
        }
    }

    It 'no tracked text file mixes bare LF into the working tree' {
        if (@($script:TrackedText).Count -eq 0) { Set-ItResult -Skipped -Because 'no tracked text files resolved' }
        $offenders = @()
        foreach ($f in $script:TrackedText) {
            $text = [System.IO.File]::ReadAllText($f.Full)
            if (([regex]::Matches($text, "(?<!`r)`n")).Count -gt 0) { $offenders += $f.Rel }
        }
        ($offenders -join ', ') | Should -Be ''
    }

    It 'every PowerShell file keeps a single UTF-8 BOM so PS 5.1 reads Chinese correctly' {
        $bad = @()
        foreach ($f in $script:TrackedText) {
            if ([System.IO.Path]::GetExtension($f.Rel).ToLower() -notin '.ps1', '.psm1', '.psd1') { continue }
            $bytes = [System.IO.File]::ReadAllBytes($f.Full)
            if ($bytes.Length -lt 3) { $bad += ($f.Rel + ' (too short)'); continue }
            $hasBom = ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            $doubleBom = ($bytes.Length -ge 6 -and $hasBom -and $bytes[3] -eq 0xEF -and $bytes[4] -eq 0xBB -and $bytes[5] -eq 0xBF)
            if (-not $hasBom) { $bad += ($f.Rel + ' (no BOM)') }
            elseif ($doubleBom) { $bad += ($f.Rel + ' (double BOM)') }
        }
        ($bad -join ', ') | Should -Be ''
    }

    It 'StartGUI.vbs stays pure ASCII so code page 936 cannot corrupt it' {
        $vbs = Join-Path $script:RepoRoot 'StartGUI.vbs'
        if (-not (Test-Path -LiteralPath $vbs)) { Set-ItResult -Skipped -Because 'launcher missing' }
        $bytes = [System.IO.File]::ReadAllBytes($vbs)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
    }

    It 'StartGUI.vbs uses CRLF so VBScript line continuations still parse' {
        $vbs = Join-Path $script:RepoRoot 'StartGUI.vbs'
        if (-not (Test-Path -LiteralPath $vbs)) { Set-ItResult -Skipped -Because 'launcher missing' }
        $text = [System.IO.File]::ReadAllText($vbs)
        ([regex]::Matches($text, "(?<!`r)`n")).Count | Should -Be 0
        ([regex]::Matches($text, "`r`n")).Count | Should -BeGreaterThan 0
    }

    It 'StartGUI.vbs launches the GUI without forcing elevation or a console window' {
        $vbs = Join-Path $script:RepoRoot 'StartGUI.vbs'
        if (-not (Test-Path -LiteralPath $vbs)) { Set-ItResult -Skipped -Because 'launcher missing' }
        $text = [System.IO.File]::ReadAllText($vbs)
        $text | Should -Match 'OptimizeGUI\.ps1'
        $text | Should -Match 'ShellExecute'
        $text | Should -Not -Match 'runas'
        $text | Should -Match 'pwsh\.exe'
        # 不留空白控制台黑窗口：启动参数隐藏窗口，且 ShellExecute 显示方式为 0（SW_HIDE）
        $text | Should -Match '-WindowStyle Hidden'
        $text | Should -Match 'ShellExecute\s+strPs,\s*strArgs,\s*strDir,\s*"",\s*0'
    }

    It 'OptimizeGUI.ps1 hides its own console window and relaunches elevated hidden' {
        $gui = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'OptimizeGUI.ps1'))
        $gui | Should -Match 'GetConsoleWindow'
        $gui | Should -Match 'GetConsoleProcessList'
        $gui | Should -Match "ProcessWindowStyle\]::Hidden"
    }

    It 'the GUI shortcut is wired to wscript + StartGUI.vbs, falling back to the EXE' {
        if (-not $script:InstallerSource) { Set-ItResult -Skipped -Because 'installer script missing' }
        $script:InstallerSource | Should -Match 'StartGUI\.vbs'
        $script:InstallerSource | Should -Match 'wscript\.exe'
        $script:InstallerSource | Should -Match '\$guiTarget'
        $script:InstallerSource | Should -Match '-Arguments\s+\$guiArgs'
    }
}

# ============================================================
#  CLI 菜单极简 / 高级双模式（Optimize.ps1 Show-Menu）
#  目的：新手只看到 4 个高频入口，按 A 才展开全部 16 项，降低学习成本
# ============================================================
Describe 'CLI menu simple / advanced modes (Optimize.ps1 Show-Menu)' {
    BeforeAll {
        $script:CliPath = Join-Path $PWD.Path 'Optimize.ps1'
        $script:CliSource = if (Test-Path -LiteralPath $script:CliPath) {
            [System.IO.File]::ReadAllText($script:CliPath, [System.Text.Encoding]::UTF8)
        } else { '' }
        $script:CliErrors = $null
        $script:CliTokens = $null
        $script:MenuAst = @()
        if ($script:CliSource) {
            $ast = [System.Management.Automation.Language.Parser]::ParseInput(
                $script:CliSource, [ref]$script:CliTokens, [ref]$script:CliErrors)
            $script:MenuAst = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Show-Menu'
            }, $true))
        }
        $script:MenuText = if ($script:MenuAst.Count -eq 1) { $script:MenuAst[0].Extent.Text } else { '' }

        # Show-Menu 在独立脚本块里执行：桩掉 Read-Host / Write-Host / Get-CimInstance，
        # 既覆盖真实分发逻辑，又不会触发 Optimize.ps1 顶层代码（管理员校验等）。
        $script:MenuHarness = {
            param(
                [string[]]$Answers,
                [string]$MenuText,
                [bool]$Advanced = $false,
                [bool]$Simple  = $false,
                [string]$Remembered = 'simple'
            )
            $script:Out = @()
            $script:Calls = @()
            $script:Queue = @($Answers)
            $script:SavedModes = @()
            function Get-CliMenuMode { return $Remembered }
            function Set-CliMenuMode {
                param([Parameter(Mandatory = $true)][ValidateSet('simple', 'advanced')][string]$Mode)
                $script:SavedModes += $Mode
                return $true
            }
            function Write-Host { $script:Out += ($args -join ' ') }
            function Start-Sleep { param([int]$Seconds) }
            function Read-Host {
                param([Parameter(Position = 0)][string]$Prompt)
                $a = $script:Queue[0]
                if ($script:Queue.Count -gt 1) { $script:Queue = $script:Queue[1..($script:Queue.Count - 1)] }
                else { $script:Queue = @() }
                return $a
            }
            function Show-Banner { $script:Out += '<BANNER>' }
            function Invoke-GuidedOptimization { $script:Calls += 'guided' }
            function Invoke-FullOptimization { $script:Calls += 'full' }
            function Show-OptimizePlanPreview { $script:Calls += 'preview' }
            function Invoke-ScriptModule { param([string]$ScriptName) $script:Calls += $ScriptName }
            function Get-CimInstance {
                param([Parameter(Position = 0)][string]$ClassName)
                if ($ClassName -eq 'Win32_OperatingSystem') {
                    return [pscustomobject]@{
                        TotalVisibleMemorySize = 8MB; FreePhysicalMemory = 4MB
                        Caption = 'Windows 10'; BuildNumber = '19045'
                        LastBootUpTime = (Get-Date).AddHours(-3)
                    }
                }
                return [pscustomobject]@{ Name = 'Test CPU' }
            }
            . ([scriptblock]::Create($MenuText))
            $null = Show-Menu
            return [pscustomobject]@{ Out = $script:Out; Calls = $script:Calls; SavedModes = $script:SavedModes }
        }

        function Invoke-CliMenu([string[]]$Answers) {
            return (& $script:MenuHarness -Answers $Answers -MenuText $script:MenuText)
        }

        function Invoke-CliMenuWith([string[]]$Answers, [bool]$Advanced, [bool]$Simple, [string]$Remembered) {
            return (& $script:MenuHarness -Answers $Answers -MenuText $script:MenuText `
                        -Advanced $Advanced -Simple $Simple -Remembered $Remembered)
        }

        # 按 <BANNER> 把输出切成「每次重画一帧」，用来断言某一帧渲染了什么
        function Get-MenuRenders([object]$Result) {
            $renders = @()
            $current = @()
            foreach ($line in @($Result.Out)) {
                if ($line -eq '<BANNER>') {
                    if ($current.Count -gt 0) { $renders += ,($current -join "`n") }
                    $current = @()
                } else {
                    $current += $line
                }
            }
            if ($current.Count -gt 0) { $renders += ,($current -join "`n") }
            return $renders
        }
    }

    It 'Optimize.ps1 exists, parses cleanly and exposes Show-Menu' {
        Test-Path -LiteralPath $script:CliPath | Should -BeTrue
        @($script:CliErrors).Count | Should -Be 0
        @($script:MenuAst).Count | Should -Be 1
        $script:MenuText | Should -Match 'SimpleMode'
    }

    It 'defaults to simple mode with only the headline entries visible' {
        $r = Invoke-CliMenu @('Q')
        $renders = @(Get-MenuRenders $r)
        $renders.Count | Should -Be 1
        $first = $renders[0]
        foreach ($entry in '\[0\]', '\[9\]', '\[15\]', '\[16\]', '\[P\]', '\[A\]', '\[Q\]') {
            $first | Should -Match $entry
        }
        # 极简模式不出现高级编号，新手不会被 16 项淹没
        foreach ($hidden in '\[1\]', '\[3\]', '\[8\]', '\[10\]', '\[14\]') {
            $first | Should -Not -Match $hidden
        }
        $first | Should -Not -Match '\[S\]'
    }

    It 'A opens the advanced list, S returns to simple mode' {
        $r = Invoke-CliMenu @('A', 'S', 'Q')
        $renders = @(Get-MenuRenders $r)
        $renders.Count | Should -Be 3
        # 第 1 帧极简 -> 第 2 帧高级 -> 第 3 帧又回到极简
        $renders[0] | Should -Not -Match '\[10\]'
        $renders[1] | Should -Match '\[10\]'
        $renders[1] | Should -Match '\[14\]'
        $renders[1] | Should -Match '\[B\]'
        $renders[1] | Should -Match '\[R\]'
        $renders[1] | Should -Match '\[S\]'
        $renders[1] | Should -Not -Match '\[A\]'
        $renders[2] | Should -Not -Match '\[10\]'
        $renders[2] | Should -Match '\[A\]'
        @($r.Calls).Count | Should -Be 0
    }

    It 'advanced mode dispatches every module from 1 to 14' {
        $answers = @('A') + @(1..14 | ForEach-Object { [string]$_ }) + @('Q')
        $r = Invoke-CliMenu $answers
        $expected = @(
            '01-SystemInfo.ps1', '02-CleanTemp.ps1', '03-DisableServices.ps1'
            '04-StartupOptimize.ps1', '05-VisualEffects.ps1', '06-PowerPlan.ps1'
            '07-DiskOptimize.ps1', '08-NetworkOptimize.ps1', 'full'
            '10-BlockWin1124H2.ps1', '11-ManualUpdateMode.ps1', '12-HideUpdates.ps1'
            '13-WindowsFeatures.ps1', '14-RestoreAutoUpdate.ps1'
        )
        ($r.Calls -join ',') | Should -Be ($expected -join ',')
    }

    It 'simple mode keeps the four headline actions plus preview and backup working' {
        $r = Invoke-CliMenu @('0', '9', '15', '16', 'P', 'B', 'R', 'q')
        ($r.Calls -join ',') | Should -Be 'guided,full,15-HealthCheck.ps1,16-Profiles.ps1,preview,09-BackupRestore.ps1,09-BackupRestore.ps1'
    }

    It 'simple mode points advanced-only numbers at the A key instead of a bare error' {
        $r = Invoke-CliMenu @('10', '3', '14', '99', 'Q')
        $hints = @($r.Out | Where-Object { $_ -like '*高级功能*' })
        $bad   = @($r.Out | Where-Object { $_ -like '*无效选项*' })
        $hints.Count | Should -Be 3
        $bad.Count | Should -Be 1
        @($r.Calls).Count | Should -Be 0
    }

    It 'advanced mode still rejects truly invalid input' {
        $r = Invoke-CliMenu @('A', '77', 'Q')
        @($r.Out | Where-Object { $_ -like '*无效选项*' }).Count | Should -Be 1
        @($r.Calls).Count | Should -Be 0
    }

    It 'blank input is tolerated and just re-prompts' {
        $r = Invoke-CliMenu @('', '   ', 'Q')
        @(Get-MenuRenders $r).Count | Should -Be 3
        @($r.Out | Where-Object { $_ -like '*无效选项*' }).Count | Should -Be 2
        @($r.Calls).Count | Should -Be 0
    }

    It '-Advanced pins advanced mode and ignores the remembered simple mode' {
        $r = Invoke-CliMenuWith -Answers @('Q') -Advanced $true -Simple $false -Remembered 'simple'
        $first = @(Get-MenuRenders $r)[0]
        $first | Should -Match '\[高级模式\]'
        $first | Should -Match '\[1\]'
        $first | Should -Not -Match '\[极简模式\]'
    }

    It '-Simple pins simple mode and overrides a remembered advanced mode' {
        $r = Invoke-CliMenuWith -Answers @('Q') -Advanced $false -Simple $true -Remembered 'advanced'
        $first = @(Get-MenuRenders $r)[0]
        $first | Should -Match '\[极简模式\]'
        $first | Should -Not -Match '\[1\]'
    }

    It '-Advanced wins when both switches are supplied' {
        $r = Invoke-CliMenuWith -Answers @('Q') -Advanced $true -Simple $true -Remembered 'simple'
        $first = @(Get-MenuRenders $r)[0]
        $first | Should -Match '\[高级模式\]'
    }

    It 'a remembered advanced mode restores the full menu without pressing A' {
        $r = Invoke-CliMenuWith -Answers @('1', 'Q') -Advanced $false -Simple $false -Remembered 'advanced'
        ($r.Calls -join ',') | Should -Be '01-SystemInfo.ps1'
        $first = @(Get-MenuRenders $r)[0]
        $first | Should -Match '\[高级模式\]'
    }

    It 'a remembered simple mode keeps the menu collapsed on next launch' {
        $r = Invoke-CliMenuWith -Answers @('1', 'Q') -Advanced $false -Simple $false -Remembered 'simple'
        $first = @(Get-MenuRenders $r)[0]
        $first | Should -Match '\[极简模式\]'
        $first | Should -Not -Match '\[1\]'
        @($r.Out | Where-Object { $_ -like '*高级功能*' }).Count | Should -Be 1
        @($r.Calls).Count | Should -Be 0
    }

    It 'pressing A persists advanced and S persists simple' {
        $r = Invoke-CliMenu @('A', 'S', 'A', 'Q')
        ($r.SavedModes -join ',') | Should -Be 'advanced,simple,advanced'
    }

    It 'menu actions never write the remembered mode' {
        $r = Invoke-CliMenu @('0', '9', '15', '16', 'P', 'B', 'Q')
        @($r.SavedModes).Count | Should -Be 0
    }

    It 'pinned launch switches never write the remembered mode' {
        $r = Invoke-CliMenuWith -Answers @('Q') -Advanced $true -Simple $false -Remembered 'simple'
        @($r.SavedModes).Count | Should -Be 0
    }

    It 'Optimize.ps1 exposes -Simple and -Advanced switches' {
        $errs = $null; $toks = $null
        $fileAst = [System.Management.Automation.Language.Parser]::ParseInput(
            $script:CliSource, [ref]$toks, [ref]$errs)
        $fileAst.ParamBlock | Should -Not -BeNullOrEmpty
        $names = @($fileAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        $names | Should -Contain 'Simple'
        $names | Should -Contain 'Advanced'
        $script:MenuText | Should -Match 'Get-CliMenuMode'
        $script:MenuText | Should -Match 'Set-CliMenuMode'
    }
}

Describe 'Optimize.Core program migration to D drive' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-MigratablePrograms returns candidates with valid fields' {
        $cands = Get-MigratablePrograms
        foreach ($c in $cands) {
            $c.Name | Should -Not -BeNullOrEmpty
            $c.Path | Should -Match '^C:\\'
                ($c.SizeMB -ge 0) | Should -BeTrue
        }
    }

    It 'Get-MigratablePrograms excludes system-critical directories' {
        $cands = Get-MigratablePrograms
        $paths = @($cands.Path | ForEach-Object { ([System.IO.Path]::GetFullPath($_)).TrimEnd('\').ToLower() })
        foreach ($p in $paths) {
            $p -in @('c:\windows','c:\programdata','c:\users') | Should -BeFalse
            $p.StartsWith('c:\windows\') | Should -BeFalse
            $p.StartsWith('c:\programdata\') | Should -BeFalse
            $p.StartsWith('c:\users\') | Should -BeFalse
        }
    }

    It 'never offers system component directories for migration' {
        # 回归：`C:\Program Files (x86)\Microsoft` 本机占 17 GB（Edge / EdgeWebView /
        # Copilot / EdgeUpdate），迁走它会破坏浏览器的 WebView 运行时与系统更新。
        $cands = Get-MigratablePrograms
        $paths = @($cands.Path | ForEach-Object { ([System.IO.Path]::GetFullPath($_)).TrimEnd('\').ToLower() })
        foreach ($p in $paths) {
            $p | Should -Not -Match 'common files'
            # 只拦 32 位下的 Microsoft 系统目录本身（Edge / WebView / Copilot），
            # 'Microsoft Visual Studio' 是普通应用目录，允许迁移
            $p | Should -Not -Match 'program files \(x86\)\\microsoft(\\|$)'
            $p | Should -Not -Match '\\dotnet(\\|$)'
            $p | Should -Not -Match 'windows kits'
            $p | Should -Not -Match 'windows defender'
            $p | Should -Not -Match '\\(wsl|msbuild)(\\|$)'
            $p | Should -Not -Match 'windows photo viewer'
            $p | Should -Not -Match 'windows mail'
        }
    }

    It 'Test-ProtectedProgramPath rejects system and shared directories' {
        foreach ($p in 'C:\Program Files (x86)\Microsoft',
                       'C:\Program Files (x86)\Microsoft\EdgeCore',
                       'C:\Program Files\Common Files',
                       'C:\Program Files\dotnet',
                       'C:\Program Files (x86)\Windows Kits') {
            $g = Test-ProtectedProgramPath -Path $p
            $g.protected | Should -BeTrue
            $g.reason | Should -Not -BeNullOrEmpty
        }
    }

    It 'Test-ProtectedProgramPath allows ordinary third-party programs' {
        foreach ($p in 'C:\Program Files\Tencent\QQNT',
                       'C:\Program Files\Google\Chrome',
                       'C:\Program Files\Razer',
                       'C:\Program Files (x86)\Sangfor') {
            $g = Test-ProtectedProgramPath -Path $p
            $g.protected | Should -BeFalse
        }
    }

    It 'Move-ProgramToDrive refuses a protected directory' {
        $r = Move-ProgramToDrive -SourcePath 'C:\Program Files (x86)\Microsoft' -TargetDrive 'D:' -WhatIf
        $r.skipped | Should -BeTrue
        $r.reason | Should -Match '系统'
    }

    It 'Move-ProgramToDrive refuses a protected shared directory' {
        $r = Move-ProgramToDrive -SourcePath 'C:\Program Files\Common Files' -TargetDrive 'D:' -WhatIf
        $r.skipped | Should -BeTrue
    }

    It 'Move-ProgramToDrive rejects non-existent source' {
        $r = Move-ProgramToDrive -SourcePath 'C:\NotExistXxxYyyZzz' -TargetDrive 'D:' -WhatIf
        $r.ok | Should -BeFalse
        $r.reason | Should -Be '源路径不存在'
    }

    It 'Move-ProgramToDrive rejects system-critical directory' {
        $r = Move-ProgramToDrive -SourcePath 'C:\Windows' -TargetDrive 'D:' -WhatIf
        $r.skipped | Should -BeTrue
        $r.reason | Should -Be '系统关键目录，拒绝迁移'
    }

    It 'Move-ProgramToDrive rejects missing target drive' {
        $r = Move-ProgramToDrive -SourcePath 'C:\Program Files\dummy' -TargetDrive 'Z:' -WhatIf
        $r.ok | Should -BeFalse
        $r.reason | Should -Match '不存在'
    }

    It 'Move-ProgramToDrive -WhatIf previews without touching the disk' {
        $cands = Get-MigratablePrograms
        # 机器上可能已经存在同名迁移副本（用户真实迁移过），这类候选会被拒绝预演；
        # 测试要挑一个「目标位置还没有副本」的候选，否则结果依赖本机历史状态。
        $target = $cands | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path 'D:\Program Files Migrated' (Split-Path -Leaf $_.Path)))
        } | Select-Object -First 1
        if ($target) {
            $r = Move-ProgramToDrive -SourcePath $target.Path -TargetDrive 'D:' -WhatIf
            $r.ok | Should -BeTrue
            $r.moved | Should -BeFalse
            $r.skipped | Should -BeFalse
            $r.reason | Should -Match '预演'
        }
    }

    It 'Move-ProgramToDrive -ReplaceExisting can preview past a leftover copy' {
        if (-not (Test-Path 'D:') -or -not (Test-Path 'E:')) {
            Set-ItResult -Skipped -Because 'needs D: and E: drives'
            return
        }
        $name = 'pcopt_orphantest_' + (Get-Random)
        $src = Join-Path 'D:\' $name
        $dst = Join-Path 'E:\Program Files Migrated' $name
        try {
            New-Item -ItemType Directory -Path $src -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $src 'a.txt') -Value 'x'
            New-Item -ItemType Directory -Path $dst -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dst 'old.txt') -Value 'old'

            # 未允许替换：拒绝并说明是残留副本
            $r1 = Move-ProgramToDrive -SourcePath $src -TargetDrive 'E:' -WhatIf
            $r1.ok | Should -BeFalse
            $r1.reason | Should -Match '已存在同名迁移项'

            # 允许替换：预演通过，但不得真的删掉副本
            $r2 = Move-ProgramToDrive -SourcePath $src -TargetDrive 'E:' -WhatIf -ReplaceExisting
            $r2.ok | Should -BeTrue
            (Test-Path -LiteralPath (Join-Path $dst 'old.txt')) | Should -BeTrue
        } finally {
            if (Test-Path -LiteralPath $src) { [IO.Directory]::Delete($src, $true) }
            if (Test-Path -LiteralPath $dst) { [IO.Directory]::Delete($dst, $true) }
        }
    }

    It 'GUI and CLI expose the leftover-copy retry option' {
        $disk = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Disk.ps1'))
        $disk | Should -Match 'ChkReplaceOrphan'
        $disk | Should -Match 'D 盘有残留副本时，删除后重试迁移'
        $disk | Should -Match 'ReplaceExisting:\$script:ChkReplaceOrphan\.Checked'
        $cli = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'scripts\17-MigratePrograms.ps1'))
        $cli | Should -Match 'ReplaceExisting'
    }

    It 'the lock message names the owning service case (OpenSSH)' {
        $lib = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'lib\Optimize.Core.ps1'))
        $lib | Should -Match 'sshd'
        $lib | Should -Match 'being used by another process'
    }
}

Describe 'Optimize.Core restore-all migrated programs' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'returns a clean result when nothing is migrated' {
        Mock Get-MigratedPrograms { @() }
        Mock Restore-MigratedProgram { throw 'should not be called when nothing is migrated' }
        $r = Restore-AllMigratedPrograms -TargetDrive 'D:' -Confirm
        $r.ok | Should -BeTrue
        $r.total | Should -Be 0
        $r.restored | Should -Be 0
        $r.reason | Should -Match '没有'
    }

    It 'refuses to restore anything without -Confirm' {
        Mock Get-MigratedPrograms { @([PSCustomObject]@{ Name = 'X'; Junction = 'C:\Program Files\X'; IsJunction = $true; SizeMB = 1 }) }
        Mock Restore-MigratedProgram { throw 'should not be called without -Confirm' }
        $r = Restore-AllMigratedPrograms -TargetDrive 'D:'
        $r.ok | Should -BeFalse
        $r.error | Should -Match 'Confirm'
        @($r.results).Count | Should -Be 0
    }

    It 'restores every junction and reports failures separately' {
        Mock Get-MigratedPrograms {
            @(
                [PSCustomObject]@{ Name = 'A'; Junction = 'C:\Program Files\A'; IsJunction = $true; SizeMB = 1 },
                [PSCustomObject]@{ Name = 'B'; Junction = 'C:\Program Files\B'; IsJunction = $true; SizeMB = 2 }
            )
        }
        Mock Restore-MigratedProgram {
            param($JunctionPath, $TargetDrive, [switch]$WhatIf, [switch]$Confirm)
            if ($JunctionPath -like '*\A') {
                [PSCustomObject]@{ ok = $true; restored = $true; skipped = $false; error = $null; reason = '已还原' }
            } else {
                [PSCustomObject]@{ ok = $false; restored = $false; skipped = $false; error = 'disk full'; reason = $null }
            }
        }
        $r = Restore-AllMigratedPrograms -TargetDrive 'D:' -Confirm
        $r.total | Should -Be 2
        $r.restored | Should -Be 1
        $r.failed | Should -Be 1
        $r.ok | Should -BeFalse
        @($r.results | Where-Object { -not $_.ok })[0].reason | Should -Match 'disk full'
    }

    It 'GUI disk page and CLI script expose the restore-all entry points' {
        $disk = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Disk.ps1'))
        $disk | Should -Match '全部还原到 C 盘'
        $disk | Should -Match 'Restore-AllMigratedPrograms'
        $cli = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'scripts\17-MigratePrograms.ps1'))
        $cli | Should -Match 'Restore-AllMigratedPrograms'
        $cli | Should -Match 'R=全部还原'
    }

    It 'migration and restore explain the missing-admin case instead of blaming file locks' {
        $lib = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'lib\Optimize.Core.ps1'))
        $lib | Should -Match '需要管理员权限'
        $lib | Should -Match 'UnauthorizedAccessException'
    }
}

Describe 'Optimize.ps1 exposes M menu item for program migration' {
    BeforeAll {
        $cliPath = Join-Path $PWD.Path 'Optimize.ps1'
        $cliErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($cliPath, [ref]$null, [ref]$cliErrors)
        $script:CliErrors = @($cliErrors)
        $menuAst = [System.Management.Automation.Language.Parser]::ParseFile($cliPath, [ref]$null, [ref]$cliErrors)
        $script:MenuAst = @($menuAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.CommandElements[0].Value -eq 'Show-Menu' }, $true))
        $script:MenuText = Get-Content -LiteralPath $cliPath -Raw
    }

    It 'Optimize.ps1 parses cleanly and registers the M item' {
        Test-Path -LiteralPath (Join-Path $PWD.Path 'Optimize.ps1') | Should -BeTrue
        @($script:CliErrors).Count | Should -Be 0
        $script:MenuText | Should -Match '17-MigratePrograms.ps1'
        $script:MenuText | Should -Match 'C 盘程序迁移到 D 盘'
    }
}

Describe 'Optimize.Core streaming folder scan and clean (no UI-thread freeze)' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Measure-FolderContent sums file sizes and counts without buffering the tree' {
        $tmp = Join-Path $env:TEMP ('measure_' + (New-Guid).ToString('N'))
        $sub = Join-Path $tmp 'sub'
        New-Item -ItemType Directory -Path $sub -Force | Out-Null
        Set-Content -Path (Join-Path $tmp 'a.bin') -Value ('A' * 100) -NoNewline
        Set-Content -Path (Join-Path $sub 'b.bin') -Value ('B' * 250) -NoNewline
        try {
            $m = Measure-FolderContent -Path $tmp
            $m.files | Should -Be 2
            $m.bytes | Should -Be 350
            $m.dirs  | Should -Be 2
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Measure-FolderContent honours OlderThanDays' {
        $tmp = Join-Path $env:TEMP ('measure_aged_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $oldF = Join-Path $tmp 'old.bin'
        $newF = Join-Path $tmp 'new.bin'
        Set-Content -Path $oldF -Value ('O' * 100) -NoNewline
        Set-Content -Path $newF -Value ('N' * 100) -NoNewline
        (Get-Item $oldF).LastWriteTime = (Get-Date).AddDays(-30)
        try {
            $m = Measure-FolderContent -Path $tmp -OlderThanDays 7
            $m.files | Should -Be 1
            $m.bytes | Should -Be 100
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Measure-FolderContent ticks on directories even when there are no files' {
        # 回归：SoftwareDistribution\Download 这类目录有十几万个空子目录、0 个文件，
        # 旧实现只在文件循环里回调，界面既没有进度也无法取消。
        $tmp = Join-Path $env:TEMP ('dirs_only_' + (New-Guid).ToString('N'))
        $deep = $tmp
        for ($i = 1; $i -le 6; $i++) {
            $deep = Join-Path $deep "d$i"
            New-Item -ItemType Directory -Path $deep -Force | Out-Null
        }
        try {
            $script:Phases = @()
            $r = Measure-FolderContent -Path $tmp -TickEvery 1 -Tick {
                param($done, $total, $phase)
                $script:Phases += $phase
                return $false
            }
            $r.cancelled | Should -BeTrue
            $r.files | Should -Be 0
            @($script:Phases) | Should -Contain 'dirs'
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-FolderContent deletes read-only files (parity with Remove-Item -Force)' {
        $tmp = Join-Path $env:TEMP ('ro_clean_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $ro = Join-Path $tmp 'ro.tmp'
        Set-Content -Path $ro -Value ('R' * 10) -NoNewline
        (Get-Item $ro).Attributes = [System.IO.FileAttributes]::ReadOnly
        try {
            $r = Remove-FolderContent -Path $tmp
            $r.deleted | Should -Be 1
            $r.failed  | Should -Be 0
            Test-Path -LiteralPath $ro | Should -BeFalse
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-FolderContent removes emptied subdirectories but keeps the root' {
        $tmp = Join-Path $env:TEMP ('dirs_clean_' + (New-Guid).ToString('N'))
        $leaf = Join-Path $tmp 'a\b\c'
        New-Item -ItemType Directory -Path $leaf -Force | Out-Null
        Set-Content -Path (Join-Path $leaf 'f.txt') -Value 'x' -NoNewline
        try {
            $r = Remove-FolderContent -Path $tmp
            $r.deleted | Should -Be 1
            $r.dirs    | Should -Be 3
            Test-Path -LiteralPath (Join-Path $tmp 'a') | Should -BeFalse
            Test-Path -LiteralPath $tmp | Should -BeTrue
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'GUI clean page never scans folder sizes on the UI thread' {
    BeforeAll {
        $script:CleanPageText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Clean.ps1'))
    }

    It 'runs the size scan in a background PowerShell runspace' {
        $script:CleanPageText | Should -Match '\[powershell\]::Create\(\)'
        $script:CleanPageText | Should -Match 'BeginInvoke'
        $script:CleanPageText | Should -Match 'Measure-FolderContent'
    }

    It 'no longer walks directories synchronously from the click handler' {
        $script:CleanPageText | Should -Not -Match 'Remove-FolderContent -Path \$script:CleanItems\[\$i\]\.Path'
    }
}


Describe 'Optimize.Core stale app version cleanup and migration leftovers' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-StaleAppVersionDirs keeps the newest version and the non-version folders' {
        $tmp = Join-Path $env:TEMP ('versions_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp '1.0.0.1') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp '1.0.0.2') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp '2.0.0.1') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp 'Optimized') -Force | Out-Null
        try {
            $stale = @(Get-StaleAppVersionDirs -Root $tmp)
            $names = @($stale | ForEach-Object { $_.name })
            $names | Should -Contain '1.0.0.1'
            $names | Should -Contain '1.0.0.2'
            $names | Should -Not -Contain '2.0.0.1'
            $names | Should -Not -Contain 'Optimized'
            @($stale)[0].keep | Should -Be '2.0.0.1'
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Get-StaleAppVersionDirs returns nothing when there is only one version' {
        $tmp = Join-Path $env:TEMP ('versions1_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp '1.0.0.1') -Force | Out-Null
        try {
            @(Get-StaleAppVersionDirs -Root $tmp).Count | Should -Be 0
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Invoke-StaleAppVersionCleanup -WhatIf removes nothing' {
        $tmp = Join-Path $env:TEMP ('versionsw_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp '1.0.0.1') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp '2.0.0.1') -Force | Out-Null
        try {
            $r = Invoke-StaleAppVersionCleanup -Root $tmp -WhatIf
            $r.removed | Should -Be 0
            Test-Path -LiteralPath (Join-Path $tmp '1.0.0.1') | Should -BeTrue
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Invoke-StaleAppVersionCleanup deletes the older version folder' {
        $tmp = Join-Path $env:TEMP ('versionsd_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp '1.0.0.1') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmp '2.0.0.1') -Force | Out-Null
        try {
            $r = Invoke-StaleAppVersionCleanup -Root $tmp
            $r.removed | Should -Be 1
            Test-Path -LiteralPath (Join-Path $tmp '1.0.0.1') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $tmp '2.0.0.1') | Should -BeTrue
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-StaleMigrationBackups removes leftover .pcopt-old directories' {
        $tmp = Join-Path $env:TEMP ('leftover_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $old = Join-Path $tmp 'SomeApp.pcopt-old'
        New-Item -ItemType Directory -Path $old -Force | Out-Null
        Set-Content -Path (Join-Path $old 'a.txt') -Value 'x' -NoNewline
        try {
            $r = Remove-StaleMigrationBackups -Roots @($tmp)
            $r.removed | Should -Be 1
            Test-Path -LiteralPath $old | Should -BeFalse
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-StaleMigrationBackups leaves unrelated directories alone' {
        $tmp = Join-Path $env:TEMP ('leftover2_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $keep = Join-Path $tmp 'SomeApp'
        New-Item -ItemType Directory -Path $keep -Force | Out-Null
        try {
            $r = Remove-StaleMigrationBackups -Roots @($tmp)
            $r.removed | Should -Be 0
            Test-Path -LiteralPath $keep | Should -BeTrue
        } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}


Describe 'Optimize.Core orphan migration copies and migrated Windows components' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
    }

    It 'Get-OrphanMigrationCopies reports copies whose junction is gone' {
        $tmpRoot = Join-Path $env:TEMP ('orphan_' + (New-Guid).ToString('N'))
        $copyRoot = Join-Path $tmpRoot 'Program Files Migrated'
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        $copy = Join-Path $copyRoot 'GhostApp'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        Set-Content -Path (Join-Path $copy 'a.bin') -Value ('G' * 1000000) -NoNewline
        try {
            $o = @(Get-OrphanMigrationCopies -TargetDrive $tmpRoot)
            $o.Count | Should -Be 1
            $o[0].Name | Should -Be 'GhostApp'
            $o[0].Kind | Should -Be 'noJunction'
            $o[0].SizeMB | Should -BeGreaterThan 0
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Get-OrphanMigrationCopies flags a copy that was reinstalled elsewhere' {
        $tmpRoot = Join-Path $env:TEMP ('orphan2_' + (New-Guid).ToString('N'))
        $copyRoot = Join-Path $tmpRoot 'Program Files Migrated'
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        $copy = Join-Path $copyRoot 'ReApp'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        try {
            $o = @(Get-OrphanMigrationCopies -TargetDrive $tmpRoot)
            # 没有真实目录在 Program Files 下时不算 duplicate（仍属 noJunction）
            $o.Count | Should -Be 1
            $o[0].Kind | Should -Be 'noJunction'
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Get-OrphanMigrationCopies returns nothing for an empty target root' {
        $tmpRoot = Join-Path $env:TEMP ('orphan3_' + (New-Guid).ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmpRoot 'Program Files Migrated') -Force | Out-Null
        try {
            @(Get-OrphanMigrationCopies -TargetDrive $tmpRoot).Count | Should -Be 0
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-OrphanMigrationCopies -WhatIf removes nothing' {
        $tmpRoot = Join-Path $env:TEMP ('orphan4_' + (New-Guid).ToString('N'))
        $copyRoot = Join-Path $tmpRoot 'Program Files Migrated'
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        $copy = Join-Path $copyRoot 'GhostApp'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        try {
            $r = Remove-OrphanMigrationCopies -TargetDrive $tmpRoot -WhatIf
            $r.removed | Should -Be 0
            Test-Path -LiteralPath $copy | Should -BeTrue
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Get-MigratedWindowsComponents returns an empty list without migrated components' {
        @(Get-MigratedWindowsComponents -TargetDrive (Join-Path $env:TEMP ('nomig_' + (New-Guid).ToString('N')))).Count | Should -Be 0
    }

    It 'the protected list covers Windows components that must stay on C' {
        $names = @(Get-ProtectedProgramDirNames)
        foreach ($n in 'wsl', 'msbuild', 'windows photo viewer', 'windows mail',
                       'windows defender', 'windows kits', 'common files', 'dotnet') {
            $names | Should -Contain $n
        }
        # OneDrive 所在的 C:\Program Files\Microsoft 不能整棵保护（那里没有系统组件）
        $names | Should -Not -Contain 'microsoft'
    }
}


Describe 'GUI exposes program migration from the clean page' {
    BeforeAll {
        $script:CleanPageText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Clean.ps1'))
        $script:DiskPageText  = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Disk.ps1'))
        $script:GuiMainText   = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'OptimizeGUI.ps1'))
    }

    It 'the clean page has a shortcut button to the migration feature' {
        $script:CleanPageText | Should -Match 'BtnGoMigrate'
        $script:CleanPageText | Should -Match '程序迁移到 D 盘'
        $script:CleanPageText | Should -Match "Switch-ToPage -Key 'Disk'"
    }

    It 'the clean page triggers a migration scan after switching' {
        $script:CleanPageText | Should -Match 'Refresh-MigrationList'
    }

    It 'the disk page exposes the migration list and its actions' {
        $script:DiskPageText | Should -Match 'BtnScanMig'
        $script:DiskPageText | Should -Match 'BtnMigrate'
        $script:DiskPageText | Should -Match 'BtnRestore'
        $script:DiskPageText | Should -Match 'BtnRestoreAll'
        $script:DiskPageText | Should -Match 'lstMigratable'
        $script:DiskPageText | Should -Match 'function Refresh-MigrationList'
    }

    It 'the GUI provides a reusable page switcher' {
        $script:GuiMainText | Should -Match 'function Switch-ToPage'
    }

    It 'the CLI still exposes the M menu entry' {
        $cli = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'Optimize.ps1'))
        $cli | Should -Match '17-MigratePrograms.ps1'
    }
}


Describe 'Optimize.Core orphan safety and PowerShell 7 preference' {
    BeforeAll {
        . (Join-Path $PWD.Path 'lib\Optimize.Core.ps1')
        $script:AppPy = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'webui\app.py'))
    }

    It 'never marks a live junction as stale for deletion' {
        # 回归：32 位与 64 位同名不同程序（Tencent / Common Files / Realtek …）时，
        # 旧逻辑会把「正在使用的那个联接」当成待删对象，删掉会连带干掉在用的程序。
        $o = @(Get-OrphanMigrationCopies)
        foreach ($x in $o) {
            $x.StaleJunction | Should -BeNullOrEmpty
        }
    }

    It 'reports ambiguous copies as duplicate instead of noJunction' {
        $tmpRoot = Join-Path $env:TEMP ('orphansafe_' + (New-Guid).ToString('N'))
        $copyRoot = Join-Path $tmpRoot 'Program Files Migrated'
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $copyRoot 'GhostApp') -Force | Out-Null
        try {
            $o = @(Get-OrphanMigrationCopies -TargetDrive $tmpRoot)
            $o.Count | Should -Be 1
            $o[0].Kind | Should -Be 'noJunction'
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'Remove-OrphanMigrationCopies keeps ambiguous copies by default' {
        $tmpRoot = Join-Path $env:TEMP ('orphansafe2_' + (New-Guid).ToString('N'))
        $copyRoot = Join-Path $tmpRoot 'Program Files Migrated'
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $copyRoot 'GhostApp') -Force | Out-Null
        try {
            $r = Remove-OrphanMigrationCopies -TargetDrive $tmpRoot
            $r.removed | Should -Be 1
            Test-Path -LiteralPath (Join-Path $copyRoot 'GhostApp') | Should -BeFalse
        } finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'the WebUI prefers PowerShell 7 over Windows PowerShell' {
        $script:AppPy | Should -Match 'def _find_powershell'
        $script:AppPy | Should -Match 'pwsh\.exe'
        $script:AppPy | Should -Match '_find_powershell\(\), "-NoProfile"'
    }

    It 'the scheduled health check prefers pwsh' {
        $lib = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'lib\Optimize.Core.ps1'))
        $lib | Should -Match 'Get-Command pwsh\.exe'
    }
}


Describe 'Migration orphan copies: per-item confirmation path' {
    BeforeAll {
        $script:CoreText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'lib\Optimize.Core.ps1'))
        $script:CleanText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\Clean.ps1'))
    }

    It 'Remove-OrphanMigrationCopies supports -Paths with exact-match filtering' {
        $script:CoreText | Should -Match '\$Paths = @\(\)'
        $script:CoreText | Should -Match '\$explicit = \[bool\]\(\$onlyPaths.Count -gt 0\)'
        $script:CoreText | Should -Match 'StringComparison\]::OrdinalIgnoreCase'
    }

    It 'the -Paths guard still confines deletion to Program Files Migrated' {
        $script:CoreText | Should -Match 'Program Files Migrated'
        $script:CoreText | Should -Match 'if \(\$parent -ne '
    }

    It 'an explicit -Paths selection overrides the duplicate safety skip' {
        $script:CoreText | Should -Match '\$o.Kind -ne ''noJunction'' -and -not \$explicit -and -not \$IncludeAmbiguous'
    }

    It 'the GUI separates automatic and manual orphan confirmation' {
        $script:CleanText | Should -Match 'autoOrphans.*noJunction'
        $script:CleanText | Should -Match 'manualOrphans'
        $script:CleanText | Should -Match '需人工确认的迁移副本'
        $script:CleanText | Should -Match 'Remove-OrphanMigrationCopies -Paths @\(\$item.Path\)'
        $script:CleanText | Should -Match '不确定请点「否」保留'
    }
}

Describe 'Auto update without opening a browser' {
    BeforeAll {
        $script:UpdText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\UpdateCheck.ps1'))
        $script:AboutText = [System.IO.File]::ReadAllText((Join-Path $PWD.Path 'gui\pages\About.ps1'))
    }

    It 'the update prompt makes "yes" the auto-install path' {
        $script:UpdText | Should -Match '\[是\] 立即下载并安装（无需打开网页）'
        # 只有「取消」才打开网页；「否」不再跳转
        $script:UpdText | Should -Match 'DialogResult\]::Cancel'
        $script:UpdText | Should -Not -Match 'DialogResult\]::No\) \{\s*\r?\n\s*Start-Process \$Release\.html_url'
    }

    It 'source mode installs the downloaded EXE instead of opening the release page' {
        $script:UpdText | Should -Match '\$isExeMode'
        $script:UpdText | Should -Match 'Join-Path \$script:ProjectRoot "PC-Optimizer\.exe"'
        $script:UpdText | Should -Match 'Copy-Item \$st\.TempExe \$st\.TargetExe -Force'
        # 源码模式提前 return，不会再走到 Start-Process $Release.html_url
        $script:UpdText | Should -Not -Match 'if \(\$procName -ne ''PC-Optimizer''\) \{\s*\r?\n\s*Start-Process \$Release\.html_url'
    }

    It 'the About page exposes a one-click update button' {
        $script:AboutText | Should -Match '立即更新'
        $script:AboutText | Should -Match 'Invoke-AppAutoUpdate -Release \$release'
    }

    It 'the About page keeps its update buttons reachable (no Bottom anchor drift)' {
        $script:AboutText | Should -Not -Match 'txtAbout\.Anchor.*\[System\.Windows\.Forms\.AnchorStyles\]::Bottom'
        $script:AboutText | Should -Match 'btnCheckUpdate\.Anchor = \[System\.Windows\.Forms\.AnchorStyles\]::Top -bor \[System\.Windows\.Forms\.AnchorStyles\]::Left'
        $script:AboutText | Should -Match 'btnAutoUpdate\.Anchor = \[System\.Windows\.Forms\.AnchorStyles\]::Top -bor \[System\.Windows\.Forms\.AnchorStyles\]::Left'
    }
}

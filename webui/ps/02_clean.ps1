<#
.SYNOPSIS
    WebUI 垃圾清理 — 扫描/清理，返回 JSON
.DESCRIPTION
    -Action scan : 返回可清理项列表（含预估大小）
    -Action clean: 清理指定索引（或 all）的项，返回结果
#>
param(
    [ValidateSet("scan", "clean", "deepclean", "estimate")]$Action = "scan",
    [string]$Items = "all",  # 逗号分隔的 key（temp/usertemp/…）或序号，或 "all"
    [int]$OlderThanDays = 0,  # >0 时只清理指定天数之前的旧文件
    [switch]$ResetBase,       # 深度清理时连回滚副本一起删（旧更新将无法卸载）
    [switch]$WhatIf
)

# 统一 stdout 为 UTF-8（让 Python subprocess.run 按 utf-8 解码时不乱码；与 OptimizeGUI 同款）
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
function Out-Json {
    param($obj)
    $obj | ConvertTo-Json -Depth 4 -Compress
}

$ErrorActionPreference = "Stop"

# 复用共享核心库（Get-CleanTargets / Get-FolderSize / Remove-FolderContent）。
# 必须先 dot-source：下面第 26 行就要调用 lib 里的 Get-CleanTargets。
$libPath = Join-Path $PSScriptRoot "..\..\lib\Optimize.Core.ps1"
if (Test-Path $libPath) { . $libPath }
if (-not (Get-Command Get-CleanTargets -ErrorAction SilentlyContinue)) {
    Out-Json ([PSCustomObject]@{ ok = $false; error = "未找到共享核心库 lib\Optimize.Core.ps1" })
    exit
}

# 清理目标清单统一来自 config/optimization.json（经核心库 Get-CleanTargets 解析），
# 与 CLI(scripts/02-CleanTemp.ps1) 共用同一份数据源，避免两端重复维护。
$cleanDefs = Get-CleanTargets -Web

# MB 版本，基于共享库的 Get-FolderSize 换算
function Get-FolderSizeMB {
    param([string]$p)
    return [math]::Round((Get-FolderSize $p) / 1MB, 2)
}

try {
    if ($Action -eq "scan") {
        $list = @()
        $i = 0
        foreach ($d in $cleanDefs) {
            $i++
            # 只读统计走 Measure-FolderContent（流式遍历，不把整棵树读进内存）
            $sizeMB = [math]::Round((Measure-FolderContent -Path $d.Path -OlderThanDays $OlderThanDays).bytes / 1MB, 2)
            $list += [PSCustomObject]@{
                index = $i
                key   = $d.Key
                name  = $d.Name
                path  = $d.Path
                sizeMB= $sizeMB
            }
        }
        $recycle = 0
        try {
            $shell = New-Object -ComObject Shell.Application
            $rb = $shell.NameSpace(10)
            $rbPath = $rb.Self.Path
            if ([string]::IsNullOrWhiteSpace($rbPath)) { $recycle = 0 } else { $recycle = [math]::Round((Get-FolderSizeMB $rbPath) , 2) }
        } catch {}
        Out-Json ([PSCustomObject]@{
            ok = $true
            items = $list
            recycleMB = $recycle
        })
    }
    elseif ($Action -eq "clean") {
        $targets = @()
        if ($Items -eq "all") {
            $targets = $cleanDefs
        } else {
            $selectors = @($Items -split "," | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -ne "" })
            $i = 0
            foreach ($d in $cleanDefs) {
                $i++
                if (($selectors -contains [string]$i) -or ($selectors -contains ([string]$d.Key).ToLower())) { $targets += $d }
            }
        }
        $totalFreed = 0
        $files = 0
        $failedTotal = 0
        $details = @()
        foreach ($d in $targets) {
            $r = Remove-FolderContent -Path $d.Path -OlderThanDays $OlderThanDays
            $files += $r.deleted
            $failedTotal += $r.failed
            $freed = [double]$r.bytes
            $totalFreed += $freed
            $details += [PSCustomObject]@{ name = $d.Name; freedMB = [math]::Round($freed/1MB, 2); deleted = $r.deleted; failed = $r.failed; olderThanDays = $OlderThanDays }
        }
        Out-Json ([PSCustomObject]@{
            ok = $true
            freedMB = [math]::Round($totalFreed/1MB, 2)
            filesDeleted = $files
            failed = $failedTotal
            olderThanDays = $OlderThanDays
            details = $details
        })
    }
    elseif ($Action -eq "estimate") {
        # 组件存储可回收空间预估（需要管理员）
        $e = Get-ComponentStoreCleanupEstimate
        Out-Json ([PSCustomObject]@{
            ok = $e.ok
            reclaimableMB = $e.reclaimableMB
            recommended = $e.recommended
            error = $e.error
        })
    }
    elseif ($Action -eq "deepclean") {
        # 深度清理：Windows 组件存储（WinSxS）+ 旧版驱动包，走 DISM 官方流程
        $r = Invoke-ComponentStoreCleanup -ResetBase:$ResetBase -WhatIf:$WhatIf
        Out-Json ([PSCustomObject]@{
            ok = $r.ok
            message = $r.message
            exitCode = $r.exitCode
            freedMB = $r.freedMB
            error = $r.error
        })
    }
} catch {
    Out-Json ([PSCustomObject]@{ ok = $false; error = $_.Exception.Message })
}

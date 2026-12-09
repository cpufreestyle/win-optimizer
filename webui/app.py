"""
PC-Optimizer-7thGen WebUI 后端
本地运行，不联网。通过 subprocess 调用 webui/ps/ 下的 PowerShell 脚本（管理员权限）。
"""
import os
import sys
import json
import base64
import subprocess
import shutil
import webbrowser
from flask import Flask, render_template, jsonify, request, Response, stream_with_context

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
PS_DIR = os.path.join(BASE_DIR, "ps")


def _find_powershell():
    global _PS_EXE
    """定位 PowerShell 解释器：优先 PowerShell 7（pwsh），回退 Windows PowerShell 5.1。

    为什么优先 pwsh：7 启动更快（约 0.3s vs 1.2s）、对 UTF-8 原生支持好，
    WebUI 每个接口都会起一个 ps 进程，几十次调用下来差别明显。
    找不到 pwsh 时回退 5.1 —— 目标机器是 7 代 CPU 老电脑，很多没装 PS7。
    """
    if _PS_EXE:
        return _PS_EXE
    for name in ("pwsh.exe", "pwsh"):
        found = shutil.which(name)
        if found:
            _PS_EXE = found
            return _PS_EXE
    _PS_EXE = "powershell.exe"
    return _PS_EXE


_PS_EXE = None
TEMPLATES = os.path.join(BASE_DIR, "templates")
STATIC = os.path.join(BASE_DIR, "static")

app = Flask(__name__, template_folder=TEMPLATES, static_folder=STATIC)

# ---- 超时配置（秒）----
# 清理临时文件 / 磁盘优化 / CompactOS / Windows 功能等可能远超 5 分钟，
# 原先 run_ps 一律 hardcode 300s，长任务会被直接截断报「执行超时」。
DEFAULT_TIMEOUT = 300
LONG_TASK_TIMEOUT = 1800
LONG_TASK_SCRIPTS = {
    "02_clean.ps1", "07_disk.ps1",
    "13_windows_features.ps1", "10_block_win11_24h2.ps1",
    "15_health.ps1",
    # optimize_plan 会统计可清理体积，耗时与体检同级
    "optimize_plan.ps1",
    # 一键向导含体检 + 组合包执行，耗时与体检同级
    "17_guided.ps1",
}


# ============================================================
#  MCP (Model Context Protocol) 支持 — WebMCP
# ============================================================
# 将现有 webui/ps/*.ps1 暴露为 MCP 工具（SSE 端点 5001），
# 让 Claude Desktop / Cursor / Cline 等 AI 客户端能直接调用优化功能。
# 缺 mcp 库时静默跳过，WebUI 仍可正常使用。
MCP_AVAILABLE = False
mcp = None
try:
    from mcp.server.fastmcp import FastMCP  # type: ignore
    MCP_AVAILABLE = True
except Exception:
    MCP_AVAILABLE = False


def _register_mcp_tools(server):
    """把所有 run_ps 功能注册为 MCP tools（复用现有 PS 脚本）"""

    @server.tool()
    def overview() -> dict:
        """获取系统概览（CPU/内存/磁盘/系统/运行时间等）。"""
        return run_ps("01_system_info.ps1")

    @server.tool()
    def clean_scan() -> dict:
        """扫描可清理的垃圾文件并返回大小估算。"""
        return run_ps("02_clean.ps1", "-Action", "scan")

    @server.tool()
    def clean(items: str = "all") -> dict:
        """清理垃圾文件。items: 'all' 或逗号分隔的 key（temp/usertemp/prefetch/wsus/thumb/wer）或序号。"""
        return run_ps("02_clean.ps1", "-Action", "clean", "-Items", str(items))

    @server.tool()
    def clean_old(days: int = 7, items: str = "all", what_if: bool = False) -> dict:
        """只清理指定天数之前的旧临时文件（默认 7 天），跳过最近文件，适合老电脑保守提速。"""
        args = ["-Action", "clean", "-Items", str(items), "-OlderThanDays", str(int(days))]
        if what_if:
            args.append("-WhatIf")
        return run_ps("02_clean.ps1", *args)

    @server.tool()
    def clean_deep_estimate() -> dict:
        """预估「Windows 组件存储 + 旧版驱动」深度清理能腾出多少空间（需要管理员）。"""
        return run_ps("02_clean.ps1", "-Action", "estimate")

    @server.tool()
    def clean_deep(reset_base: bool = False, what_if: bool = False) -> dict:
        """深度清理 C 盘：Windows 组件存储（WinSxS）与旧版驱动包，走 DISM 官方流程。
        reset_base=True 会连回滚副本一起删，释放更多但已安装的旧更新将无法卸载。"""
        args = ["-Action", "deepclean"]
        if reset_base:
            args.append("-ResetBase")
        if what_if:
            args.append("-WhatIf")
        return run_ps("02_clean.ps1", *args)

    @server.tool()
    def services_list() -> dict:
        """列出可优化的服务项。"""
        return run_ps("03_services.ps1", "-Action", "list")

    @server.tool()
    def services_apply(mode: str = "safe") -> dict:
        """应用服务优化。mode: 'safe' 安全禁用 / 'all' 全部禁用。"""
        return run_ps("03_services.ps1", "-Action", "apply", "-Mode", str(mode))

    @server.tool()
    def services_restore() -> dict:
        """恢复服务到原始状态（从备份）。"""
        return run_ps("03_services.ps1", "-Action", "restore")

    @server.tool()
    def startup_list() -> dict:
        """列出开机启动项。"""
        return run_ps("04_startup.ps1", "-Action", "list")

    @server.tool()
    def startup_disable(items: str = "all") -> dict:
        """禁用启动项。items: 'all' 或逗号分隔 key。"""
        return run_ps("04_startup.ps1", "-Action", "disable", "-Items", str(items))

    @server.tool()
    def visual_list() -> dict:
        """列出视觉效果模式（最佳性能/平衡/自定义）及当前设置。"""
        return run_ps("05_visual.ps1", "-Action", "list")

    @server.tool()
    def visual_apply(value: int = 1) -> dict:
        """应用视觉效果模式。value: 1=最佳性能 / 2=平衡 / 3=自定义。"""
        return run_ps("05_visual.ps1", "-Action", "apply", "-Value", str(int(value)))

    @server.tool()
    def power_list() -> dict:
        """列出电源计划（高性能/卓越性能/平衡/节能）及当前计划。"""
        return run_ps("06_power.ps1", "-Action", "list")

    @server.tool()
    def power_apply(value: int = 1, usb: bool = True, pci: bool = True) -> dict:
        """应用电源计划。value: 1=高性能 / 2=卓越性能 / 3=平衡。"""
        return run_ps("06_power.ps1", "-Action", "apply", "-Value", str(int(value)),
                      "-Usb", str(usb).lower(), "-Pci", str(pci).lower())

    @server.tool()
    def disk_list() -> dict:
        """列出本机磁盘（类型/大小/文件系统）。"""
        return run_ps("07_disk.ps1", "-Action", "list")

    @server.tool()
    def disk_optimize(trim: bool = True, defrag: bool = True, winsxs: bool = True, compact: bool = False) -> dict:
        """执行磁盘优化。trim=TRIM(SSD), defrag=碎片整理(HDD), winsxs=WinSxS清理, compact=压缩OS。"""
        return run_ps("07_disk.ps1", "-Action", "optimize",
                      "-Trim", str(trim).lower(), "-Defrag", str(defrag).lower(),
                      "-WinSxS", str(winsxs).lower(), "-Compact", str(compact).lower())

    @server.tool()
    def network_list() -> dict:
        """列出网络适配器及当前 DNS。"""
        return run_ps("08_network.ps1", "-Action", "list")

    @server.tool()
    def network_apply(dns: int = 0, tcp: bool = True, rss: bool = True, rsc: bool = True, dnscache: bool = True) -> dict:
        """网络优化。dns: 0=保持不动 / 1=Cloudflare / 2=Google / 3=阿里 / 4=114。

        注意：编号含义以 webui/ps/08_network.ps1 实际实现为准（此前文档写成 1=阿里 等，与实际不符）。
        """
        return run_ps("08_network.ps1", "-Action", "apply",
                      "-Dns", str(int(dns)), "-Tcp", str(tcp).lower(), "-Rss", str(rss).lower(),
                      "-Rsc", str(rsc).lower(), "-DnsCache", str(dnscache).lower())

    @server.tool()
    def optimize_plan(profile: str = "", skip_clean_scan: bool = False) -> dict:
        """完整优化预览（只读 dry-run）：列出「一键全面优化」每一步将做什么、目标、预估影响与风险等级，
        不执行任何修改。profile: 可选组合包名（old_balanced/gaming/quiet_saver/minimal），会附上该组合包步骤预览。"""
        args = ["-Action", "plan"]
        if profile:
            args += ["-Profile", str(profile)]
        if skip_clean_scan:
            args += ["-SkipCleanScan"]
        return run_ps("optimize_plan.ps1", *args)

    @server.tool()
    def health_scan() -> dict:
        """系统体检（只读）：返回体检分、关键指标、问题清单，以及与上一次体检的对比。"""
        return run_ps("15_health.ps1", "-Action", "scan")

    @server.tool()
    def health_trend(days: int = 30) -> dict:
        """体检趋势（只读）：返回近 N 天每次体检的分数/内存可用%/可清理MB/启动项时间序列。"""
        return run_ps("15_health.ps1", "-Action", "trend", "-Days", str(int(days)))

    @server.tool()
    def health_export(fmt: str = "html", frm: str = "", to: str = "") -> dict:
        """导出前后体检对比报告（自包含 HTML / Markdown单文件）。
        fmt: html（默认）或 md；frm/to: 可选体检报告 JSON 路径，省略时自动取历史最新两份。"""
        args = ["-Action", "export", "-Format", str(fmt)]
        if frm:
            args += ["-From", str(frm)]
        if to:
            args += ["-To", str(to)]
        return run_ps("15_health.ps1", *args)

    @server.tool()
    def health_plan() -> dict:
        """体检修复预览（只读）：返回每个问题对应的具体动作、目标与预估影响，不执行任何修改。"""
        return run_ps("15_health.ps1", "-Action", "plan")

    @server.tool()
    def health_tips() -> dict:
        """智能降级建议（只读）：按体检结果指出最值得禁用的启动项、最值得清理的目录（含理由与体积占比）。"""
        return run_ps("15_health.ps1", "-Action", "tips")

    @server.tool()
    def health_aged_clean(days: int = 7) -> dict:
        """只读扫描超过 N 天的旧临时文件，给出保守清理收益（不修改任何文件）。"""
        return run_ps("15_health.ps1", "-Action", "tips", "-OlderThanDays", str(int(days)))

    @server.tool()
    def health_remediate(issue_code: str = "", max_severity: str = "Medium",
                        dns_option: int = 1, what_if: bool = False, force: bool = False,
                        create_restore_point: bool = False) -> dict:
        """按体检结果自动修复。issue_code: 只修指定 issue id（逗号分隔），留空为全部；
        max_severity: 允许自动执行的最高严重级别 High/Medium/Low（High 级需 force=true）；
        dns_option: 1=Cloudflare 2=Google 3=阿里 4=114 5=腾讯。每步执行前自动备份。"""
        args = ["-Action", "remediate", "-MaxSeverity", str(max_severity),
                "-DnsOption", str(int(dns_option))]
        if issue_code:
            args += ["-IssueCode"]
            for c in str(issue_code).split(","):
                c = c.strip()
                if c:
                    args.append(c)
        if what_if:
            args.append("-WhatIf")
        if force:
            args.append("-Force")
        args += ["-CreateRestorePoint", str(bool(create_restore_point)).lower()]
        return run_ps("15_health.ps1", *args)

    @server.tool()
    def health_apply_tips(top: int = 3, what_if: bool = False,
                          create_restore_point: bool = False, older_than_days: int = 0) -> dict:
        """一键应用智能降级建议（P3-1）：按体检结果禁用最值得处理的启动项，
        执行前自动备份；older_than_days>0 时同时清理旧临时文件。what_if=true 只预览不改系统。"""
        args = ["-Action", "apply-tips", "-Top", str(int(top))]
        if what_if:
            args.append("-WhatIf")
        if int(older_than_days) > 0:
            args += ["-OlderThanDays", str(int(older_than_days))]
        args += ["-CreateRestorePoint", str(bool(create_restore_point)).lower()]
        return run_ps("15_health.ps1", *args)

    @server.tool()
    def backup_list() -> dict:
        """列出已存在的备份文件。"""
        return run_ps("09_backup.ps1", "-Action", "list")

    @server.tool()
    def backup_timeline() -> dict:
        """优化时间线（只读）：按时间倒序聚合全部备份元数据（域/条目数/时间）。"""
        return run_ps("09_backup.ps1", "-Action", "timeline")

    @server.tool()
    def backup_create() -> dict:
        """创建新的系统设置备份（服务/启动项/视觉/电源/网络/遥测，均写 manifest）。"""
        return run_ps("09_backup.ps1", "-Action", "create")

    @server.tool()
    def backup_restore(file: str = "") -> dict:
        """恢复单个域的备份。file: 时间线中的备份文件名。还原前会先备份当前状态。"""
        if file:
            return run_ps("09_backup.ps1", "-Action", "restore", "-File", str(file))
        return run_ps("09_backup.ps1", "-Action", "restore")

    @server.tool()
    def backup_rollback(since: str = "", last: int = 0, domain: str = "",
                        dry_run: bool = False, skip_backup: bool = False) -> dict:
        """一键回滚：回到某个时间点之前，或回退最近 N 条备份。
        since: 时间点 yyyy-MM-dd HH:mm:ss；last: 回退几条（与 since 二选一）；
        domain: 限定域（服务/启动项/视觉/电源/网络/遥测，多个用逗号分隔）；
        dry_run: 只出计划不执行；skip_backup: 跳过回滚前的当前状态备份。"""
        args = ["-Action", "rollback"]
        if since:
            args += ["-Since", str(since)]
        if int(last) > 0:
            args += ["-Last", str(int(last))]
        if domain:
            args += ["-Domain"]
            for d in str(domain).split(","):
                d = d.strip()
                if d:
                    args.append(d)
        if dry_run:
            args.append("-DryRun")
        if skip_backup:
            args.append("-SkipBackup")
        return run_ps("09_backup.ps1", *args)

    @server.tool()
    def profile_list() -> dict:
        """列出预设优化组合包（Profiles）：名称/标题/步骤数/是否含高风险步骤。"""
        return run_ps("16_profiles.ps1", "-Action", "list")

    @server.tool()
    def profile_plan(name: str) -> dict:
        """查看某个优化组合包的只读预览：每一步做什么、风险级别、影响范围，不执行任何修改。"""
        return run_ps("16_profiles.ps1", "-Action", "plan", "-Name", str(name))

    @server.tool()
    def profile_apply(name: str, dry_run: bool = False, force: bool = False,
                      create_restore_point: bool = False) -> dict:
        """执行优化组合包（服务/启动项/视觉/电源/网络/遥测/磁盘）。
        dry_run: 只出计划不修改；force: 放行高风险步骤（如禁用全部启动项、CompactOS）。
        默认会跳过高风险/需人工确认的步骤。每个域执行前自动备份。"""
        args = ["-Action", "apply", "-Name", str(name)]
        if dry_run:
            args.append("-DryRun")
        if force:
            args.append("-Force")
        args += ["-CreateRestorePoint", str(bool(create_restore_point)).lower()]
        return run_ps("16_profiles.ps1", *args, timeout=1800)

    @server.tool()
    def update_block(action: str = "status") -> dict:
        """屏蔽 Windows 更新（如 24H2）。action: status / apply / restore。"""
        return run_ps("10_block_update.ps1", "-Action", str(action))

    @server.tool()
    def guided_plan(name: str = "", skip_clean_scan: bool = False) -> dict:
        """一键向导：体检后给出推荐组合包、只读步骤清单、需人工确认项与前后对比基线。"""
        args = ["-Action", "plan"]
        if name:
            args += ["-Profile", str(name)]
        if skip_clean_scan:
            args.append("-SkipCleanScan")
        return run_ps("17_guided.ps1", *args, timeout=1800)

    @server.tool()
    def guided_apply(name: str = "", dry_run: bool = False, force: bool = False,
                     skip_clean_scan: bool = False,
                     create_restore_point: bool = False) -> dict:
        """按推荐（或指定）组合包执行一键向导；默认跳过高风险/需人工确认步骤，每域执行前自动备份。"""
        args = ["-Action", "apply"]
        if name:
            args += ["-Profile", str(name)]
        if dry_run:
            args.append("-DryRun")
        if force:
            args.append("-Force")
        if skip_clean_scan:
            args.append("-SkipCleanScan")
        args += ["-CreateRestorePoint", str(bool(create_restore_point)).lower()]
        return run_ps("17_guided.ps1", *args, timeout=1800)

    @server.tool()
    def guided_rerun(before: str = "") -> dict:
        """向导执行后复检，并与 before（体检报告 JSON）做前后对比。"""
        args = ["-Action", "rerun"]
        if before:
            args += ["-FromB64", base64.b64encode(str(before).encode("utf-8")).decode("ascii")]
        return run_ps("17_guided.ps1", *args, timeout=1800)

    @server.tool()
    def guided_export(before: str = "", after: str = "", fmt: str = "html") -> dict:
        """把向导前后两份体检报告导出为可分享报告。fmt: html / markdown。"""
        args = ["-Action", "export"]
        if before:
            args += ["-BeforeB64", base64.b64encode(str(before).encode("utf-8")).decode("ascii")]
        if after:
            args += ["-AfterB64", base64.b64encode(str(after).encode("utf-8")).decode("ascii")]
        if fmt not in ("html", "markdown"):
            fmt = "html"
        args += ["-Format", fmt]
        return run_ps("17_guided.ps1", *args, timeout=600)

    @server.tool()
    def update_manual(action: str = "status") -> dict:
        """手动更新模式（不自动下载/安装/重启）。action: status / apply / restore。"""
        return run_ps("11_manual_mode.ps1", "-Action", str(action))

    @server.tool()
    def update_restore_auto() -> dict:
        """恢复 Windows 自动更新（撤销手动更新模式 / 更新屏蔽）。"""
        return run_ps("14_restore_autoupdate.ps1")

    @server.tool()
    def update_hide_list() -> dict:
        """列出可隐藏的更新。"""
        return run_ps("12_hide_updates.ps1", "-Action", "list")

    @server.tool()
    def update_hide(items: str = "all") -> dict:
        """隐藏指定更新。items: 'all' 或逗号分隔 key。"""
        return run_ps("12_hide_updates.ps1", "-Action", "hide", "-Items", str(items))

    @server.tool()
    def update_show(items: str = "all") -> dict:
        """恢复已隐藏的更新。items: 'all' 或逗号分隔 key。"""
        return run_ps("12_hide_updates.ps1", "-Action", "show", "-Items", str(items))

    @server.tool()
    def features_list() -> dict:
        """列出 Windows 可选功能。"""
        return run_ps("13_features.ps1", "-Action", "list")

    @server.tool()
    def features_enable(items: str = "all") -> dict:
        """启用 Windows 可选功能。items: 'all' 或逗号分隔 key。"""
        return run_ps("13_features.ps1", "-Action", "enable", "-Items", str(items))

    @server.tool()
    def launch_client(kind: str = "gui", admin: bool = True) -> dict:
        """启动 PC-Optimizer 客户端程序。

        kind:
          'gui' (默认) 启动桌面端 Windows Forms GUI (OptimizeGUI.ps1)
          'web'        启动 WebUI (浏览器访问 http://127.0.0.1:5000 并自动打开浏览器)
        admin: 是否以管理员身份启动 (GUI 的清理/服务等需管理员权限；默认 True，
               会触发 UAC 提权确认)。设为 False 则以当前权限直接启动。
        """
        import time
        try:
            root = os.path.dirname(BASE_DIR)  # 项目根目录
            if kind == "web":
                webui = BASE_DIR
                if not os.path.exists(os.path.join(webui, "app.py")):
                    return {"ok": False, "error": "找不到 webui/app.py"}
                subprocess.Popen(
                    [sys.executable, "app.py"],
                    cwd=webui,
                    creationflags=subprocess.CREATE_NEW_CONSOLE
                    | getattr(subprocess, "DETACHED_PROCESS", 0),
                )
                time.sleep(3)
                try:
                    webbrowser.open("http://127.0.0.1:5000")
                except Exception:
                    pass
                return {
                    "ok": True,
                    "launched": "web",
                    "url": "http://127.0.0.1:5000",
                    "mcp_sse": "http://127.0.0.1:5001/sse",
                }
            else:
                script = os.path.join(root, "OptimizeGUI.ps1")
                if not os.path.exists(script):
                    return {"ok": False, "error": f"找不到客户端: {script}"}
                if admin:
                    arg = '-NoProfile -ExecutionPolicy Bypass -File "{0}"'.format(script)
                    cmd = "Start-Process {0} -ArgumentList '{1}' -Verb RunAs".format(_find_powershell(), arg)
                    p = subprocess.Popen(
                        [_find_powershell(), "-NoProfile", "-Command", cmd],
                        creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
                    )
                else:
                    p = subprocess.Popen(
                        [_find_powershell(), "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script],
                        creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
                    )
                return {"ok": True, "launched": "gui", "admin": admin, "pid": p.pid}
        except Exception as e:
            return {"ok": False, "error": str(e)}


if MCP_AVAILABLE:
    mcp = FastMCP("PC-Optimizer-7thGen", host="127.0.0.1", port=5001)
    _register_mcp_tools(mcp)


def run_ps(script_name, *args, timeout=None):
    """调用 PowerShell 脚本，返回解析后的 JSON dict。

    timeout: 超时秒数。未指定时，已知长任务脚本用 LONG_TASK_TIMEOUT，其余用 DEFAULT_TIMEOUT。
    """
    script = os.path.join(PS_DIR, script_name)
    if not os.path.exists(script):
        return {"ok": False, "error": f"找不到脚本: {script_name}"}
    if timeout is None:
        timeout = LONG_TASK_TIMEOUT if script_name in LONG_TASK_SCRIPTS else DEFAULT_TIMEOUT
    cmd = [
        _find_powershell(), "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", script
    ]
    for a in args:
        cmd.append(a)
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
        out = proc.stdout.strip()
        # 提取最后一行 JSON（PowerShell 可能在前输出其他文本）
        lines = [l for l in out.splitlines() if l.strip().startswith("{")]
        if not lines:
            return {"ok": False, "error": "无 JSON 输出", "raw": out[-500:], "stderr": proc.stderr[-500:]}
        return json.loads(lines[-1])
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": f"执行超时（{timeout}s）", "script": script_name}
    except Exception as e:
        return {"ok": False, "error": str(e)}


@app.route("/api/stream/<path:script_name>", methods=["GET", "POST"])
def api_stream(script_name):
    """以 SSE 流式返回 PowerShell 脚本的实时输出，供长任务展示进度。

    用途：清理 / 磁盘优化等耗时操作，前端可逐行显示 PowerShell 输出，
    而不是在整个请求结束前完全没有反馈。参数通过 JSON body 传入，
    键名即 PowerShell 参数名（如 {"Action": "list"} → -Action list）。
    """
    script = os.path.join(PS_DIR, script_name)
    if not os.path.exists(script):
        return jsonify({"ok": False, "error": f"找不到脚本: {script_name}"}), 404

    args = []
    if request.method == "POST":
        data = request.get_json(silent=True) or {}
        for k, v in data.items():
            args.append(f"-{k}")
            args.append(str(v).lower() if isinstance(v, bool) else str(v))

    cmd = [_find_powershell(), "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script] + args

    def generate():
        try:
            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
            )
            for line in iter(proc.stdout.readline, ""):
                if line:
                    yield "data: " + json.dumps({"line": line.rstrip()}, ensure_ascii=False) + "\n\n"
            proc.stdout.close()
            code = proc.wait(timeout=LONG_TASK_TIMEOUT)
            yield "data: " + json.dumps({"done": True, "code": code}, ensure_ascii=False) + "\n\n"
        except Exception as e:
            yield "data: " + json.dumps({"done": True, "error": str(e)}, ensure_ascii=False) + "\n\n"

    return Response(stream_with_context(generate()), mimetype="text/event-stream")


# ---------------- 页面 ----------------
@app.route("/")
def index():
    return render_template("index.html")


# ---------------- 系统概览 ----------------
@app.route("/api/overview")
def api_overview():
    return jsonify(run_ps("01_system_info.ps1"))


# ---------------- 清理 ----------------
@app.route("/api/clean/scan")
def api_clean_scan():
    return jsonify(run_ps("02_clean.ps1", "-Action", "scan"))


@app.route("/api/clean", methods=["POST"])
def api_clean():
    data = request.get_json(silent=True) or {}
    items = data.get("items", "all")
    args = ["-Action", "clean", "-Items", str(items)]
    older = int(data.get("older_than_days", 0) or 0)
    if older > 0:
        args += ["-OlderThanDays", str(older)]
    return jsonify(run_ps("02_clean.ps1", *args))


@app.route("/api/clean/deep/estimate")
def api_clean_deep_estimate():
    return jsonify(run_ps("02_clean.ps1", "-Action", "estimate"))


@app.route("/api/clean/deep", methods=["POST"])
def api_clean_deep():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "deepclean"]
    if data.get("reset_base"):
        args.append("-ResetBase")
    if data.get("what_if"):
        args.append("-WhatIf")
    return jsonify(run_ps("02_clean.ps1", *args))


# ---------------- 服务 ----------------
@app.route("/api/services")
def api_services():
    return jsonify(run_ps("03_services.ps1", "-Action", "list"))


@app.route("/api/services/apply", methods=["POST"])
def api_services_apply():
    data = request.get_json(silent=True) or {}
    mode = data.get("mode", "safe")
    args = ["-Action", "apply", "-Mode", mode]
    if data.get("telemetry"):
        args.append("-Telemetry")
    return jsonify(run_ps("03_services.ps1", *args))


@app.route("/api/services/restore", methods=["POST"])
def api_services_restore():
    return jsonify(run_ps("03_services.ps1", "-Action", "restore"))


# ---------------- 启动项 ----------------
@app.route("/api/startup")
def api_startup():
    return jsonify(run_ps("04_startup.ps1", "-Action", "list"))


@app.route("/api/startup/disable", methods=["POST"])
def api_startup_disable():
    data = request.get_json(silent=True) or {}
    items = data.get("items", "all")
    return jsonify(run_ps("04_startup.ps1", "-Action", "disable", "-Items", str(items)))


# ---------------- 更新与功能 ----------------
@app.route("/api/update/block", methods=["POST"])
def api_update_block():
    data = request.get_json(silent=True) or {}
    action = data.get("action", "status")  # apply / restore / status
    return jsonify(run_ps("10_block_update.ps1", "-Action", action))


@app.route("/api/update/manual", methods=["POST"])
def api_update_manual():
    data = request.get_json(silent=True) or {}
    action = data.get("action", "status")
    return jsonify(run_ps("11_manual_mode.ps1", "-Action", action))


@app.route("/api/update/hide")
def api_update_hide_list():
    return jsonify(run_ps("12_hide_updates.ps1", "-Action", "list"))


@app.route("/api/update/hidden")
def api_update_hidden_list():
    return jsonify(run_ps("12_hide_updates.ps1", "-Action", "list-hidden"))


@app.route("/api/update/hide", methods=["POST"])
def api_update_hide():
    data = request.get_json(silent=True) or {}
    items = data.get("items", "all")
    return jsonify(run_ps("12_hide_updates.ps1", "-Action", "hide", "-Items", str(items)))


@app.route("/api/update/show", methods=["POST"])
def api_update_show():
    data = request.get_json(silent=True) or {}
    items = data.get("items", "all")
    return jsonify(run_ps("12_hide_updates.ps1", "-Action", "show", "-Items", str(items)))


@app.route("/api/features")
def api_features():
    return jsonify(run_ps("13_features.ps1", "-Action", "list"))


@app.route("/api/features/enabled")
def api_features_enabled():
    return jsonify(run_ps("13_features.ps1", "-Action", "enabled"))


@app.route("/api/features/enable", methods=["POST"])
def api_features_enable():
    data = request.get_json(silent=True) or {}
    items = data.get("items", "all")
    return jsonify(run_ps("13_features.ps1", "-Action", "enable", "-Items", str(items)))


@app.route("/api/update/restore-auto", methods=["POST"])
def api_update_restore_auto():
    """恢复 Windows 自动更新（撤销手动更新模式 / 更新屏蔽）。"""
    return jsonify(run_ps("14_restore_autoupdate.ps1"))


# ---------------- 视觉效果 ----------------
@app.route("/api/visual")
def api_visual():
    return jsonify(run_ps("05_visual.ps1", "-Action", "list"))


@app.route("/api/visual/apply", methods=["POST"])
def api_visual_apply():
    data = request.get_json(silent=True) or {}
    value = int(data.get("value", 1))
    return jsonify(run_ps("05_visual.ps1", "-Action", "apply", "-Value", str(value)))


# ---------------- 电源计划 ----------------
@app.route("/api/power")
def api_power():
    return jsonify(run_ps("06_power.ps1", "-Action", "list"))


@app.route("/api/power/apply", methods=["POST"])
def api_power_apply():
    data = request.get_json(silent=True) or {}
    value = int(data.get("value", 1))
    usb = str(data.get("usb", True)).lower()
    pci = str(data.get("pci", True)).lower()
    return jsonify(run_ps("06_power.ps1", "-Action", "apply", "-Value", str(value),
                          "-Usb", usb, "-Pci", pci))


# ---------------- 磁盘优化 ----------------
@app.route("/api/disk")
def api_disk():
    return jsonify(run_ps("07_disk.ps1", "-Action", "list"))


@app.route("/api/disk/optimize", methods=["POST"])
def api_disk_optimize():
    data = request.get_json(silent=True) or {}
    trim = str(data.get("trim", True)).lower()
    defrag = str(data.get("defrag", True)).lower()
    winsxs = str(data.get("winsxs", True)).lower()
    compact = str(data.get("compact", False)).lower()
    return jsonify(run_ps("07_disk.ps1", "-Action", "optimize",
                          "-Trim", trim, "-Defrag", defrag,
                          "-WinSxS", winsxs, "-Compact", compact))


# ---------------- 网络优化 ----------------
@app.route("/api/network")
def api_network():
    return jsonify(run_ps("08_network.ps1", "-Action", "list"))


@app.route("/api/health")
def api_health():
    return jsonify(run_ps("15_health.ps1", "-Action", "scan"))


@app.route("/api/health/plan")
def api_health_plan():
    return jsonify(run_ps("15_health.ps1", "-Action", "plan"))


@app.route("/api/health/export", methods=["POST"])
def api_health_export():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "export", "-Format", str(data.get("format", "html"))]
    frm = str(data.get("from", "") or "")
    to = str(data.get("to", "") or "")
    if frm:
        args += ["-From", frm]
    if to:
        args += ["-To", to]
    return jsonify(run_ps("15_health.ps1", *args))


@app.route("/api/health/tips")
def api_health_tips():
    return jsonify(run_ps("15_health.ps1", "-Action", "tips"))


@app.route("/api/health/trend")
def api_health_trend():
    days = int(request.args.get("days", 30))
    return jsonify(run_ps("15_health.ps1", "-Action", "trend", "-Days", str(days)))


@app.route("/api/health/apply-tips", methods=["POST"])
def api_health_apply_tips():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "apply-tips", "-Top", str(int(data.get("top", 3)))]
    if data.get("what_if"):
        args.append("-WhatIf")
    older = int(data.get("older_than_days", 0) or 0)
    if older > 0:
        args += ["-OlderThanDays", str(older)]
    args += ["-CreateRestorePoint", str(bool(data.get("create_restore_point", False))).lower()]
    return jsonify(run_ps("15_health.ps1", *args))


@app.route("/api/health/remediate", methods=["POST"])
def api_health_remediate():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "remediate",
            "-MaxSeverity", str(data.get("max_severity", "Medium")),
            "-DnsOption", str(int(data.get("dns_option", 1)))]
    codes = data.get("issue_code") or data.get("issue_codes") or []
    if isinstance(codes, str):
        codes = [c.strip() for c in codes.split(",") if c.strip()]
    for c in codes:
        args.append(str(c))
    if codes:
        args.insert(3, "-IssueCode")
    if data.get("what_if"):
        args.append("-WhatIf")
    if data.get("force"):
        args.append("-Force")
    args += ["-CreateRestorePoint", str(bool(data.get("create_restore_point", False))).lower()]
    return jsonify(run_ps("15_health.ps1", *args))


@app.route("/api/network/apply", methods=["POST"])
def api_network_apply():
    data = request.get_json(silent=True) or {}
    dns = int(data.get("dns", 0))
    tcp = str(data.get("tcp", True)).lower()
    rss = str(data.get("rss", True)).lower()
    rsc = str(data.get("rsc", True)).lower()
    dnscache = str(data.get("dnscache", True)).lower()
    return jsonify(run_ps("08_network.ps1", "-Action", "apply",
                          "-Dns", str(dns), "-Tcp", tcp, "-Rss", rss,
                          "-Rsc", rsc, "-DnsCache", dnscache))


# ---------------- 备份恢复 ----------------
@app.route("/api/backup/list")
def api_backup_list():
    return jsonify(run_ps("09_backup.ps1", "-Action", "list"))


@app.route("/api/backup/create", methods=["POST"])
def api_backup_create():
    return jsonify(run_ps("09_backup.ps1", "-Action", "create"))


@app.route("/api/backup/restore", methods=["POST"])
def api_backup_restore():
    data = request.get_json(silent=True) or {}
    f = data.get("file", "")
    if f:
        return jsonify(run_ps("09_backup.ps1", "-Action", "restore", "-File", f))
    return jsonify(run_ps("09_backup.ps1", "-Action", "restore"))


@app.route("/api/backup/timeline")
def api_backup_timeline():
    """优化时间线（只读）"""
    return jsonify(run_ps("09_backup.ps1", "-Action", "timeline"))


@app.route("/api/backup/rollback", methods=["POST"])
def api_backup_rollback():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "rollback"]
    if data.get("since"):
        args += ["-Since", str(data.get("since"))]
    if data.get("last"):
        args += ["-Last", str(int(data.get("last")))]
    domains = data.get("domain") or data.get("domains") or []
    if isinstance(domains, str):
        domains = [d.strip() for d in domains.split(",") if d.strip()]
    if domains:
        args.append("-Domain")
        args += [str(d) for d in domains]
    if data.get("file"):
        args += ["-File", str(data.get("file"))]
    if data.get("dry_run"):
        args.append("-DryRun")
    if data.get("skip_backup"):
        args.append("-SkipBackup")
    return jsonify(run_ps("09_backup.ps1", *args))


# ---------------- 优化组合包 Profiles ----------------
@app.route("/api/profile/list")
def api_profile_list():
    """列出预设优化组合包"""
    return jsonify(run_ps("16_profiles.ps1", "-Action", "list"))


@app.route("/api/profile/plan")
def api_profile_plan():
    """组合包只读预览"""
    name = request.args.get("name", "")
    return jsonify(run_ps("16_profiles.ps1", "-Action", "plan", "-Name", str(name)))


@app.route("/api/profile/apply", methods=["POST"])
def api_profile_apply():
    data = request.get_json(silent=True) or {}
    args = ["-Action", "apply", "-Name", str(data.get("name", ""))]
    if data.get("dry_run"):
        args.append("-DryRun")
    if data.get("force"):
        args.append("-Force")
    args += ["-CreateRestorePoint", str(bool(data.get("create_restore_point", False))).lower()]
    return jsonify(run_ps("16_profiles.ps1", *args, timeout=1800))


# ---------------- 一键向导 Guided ----------------
# 与 CLI `Optimize.ps1 -Guided` 同源：体检 -> 推荐 -> 预览 -> 执行 -> 复检。
# plan 纯只读（不改动系统），apply / rerun 单次耗时可能达数分钟，统一给长超时。
@app.route("/api/guided/plan")
def api_guided_plan():
    """一键向导只读计划（体检 + 推荐组合包 + 步骤预览），不改动系统。"""
    args = ["-Action", "plan"]
    name = str(request.args.get("name", "") or "")
    if name:
        args += ["-Profile", name]
    if str(request.args.get("skip_clean_scan", "")).lower() in ("1", "true", "yes"):
        args.append("-SkipCleanScan")
    return jsonify(run_ps("17_guided.ps1", *args, timeout=1800))


@app.route("/api/guided/apply", methods=["POST"])
def api_guided_apply():
    """按推荐的组合包执行优化；每步执行前自动备份，默认跳过高风险步骤。"""
    data = request.get_json(silent=True) or {}
    args = ["-Action", "apply"]
    name = str(data.get("name", "") or "")
    if name:
        args += ["-Profile", name]
    if data.get("force"):
        args.append("-Force")
    if data.get("dry_run"):
        args.append("-DryRun")
    if data.get("skip_clean_scan"):
        args.append("-SkipCleanScan")
    args += ["-CreateRestorePoint", str(bool(data.get("create_restore_point", False))).lower()]
    return jsonify(run_ps("17_guided.ps1", *args, timeout=1800))


@app.route("/api/guided/rerun", methods=["POST"])
def api_guided_rerun():
    """优化后复检，并与 plan 返回的 report 做前后对比。"""
    data = request.get_json(silent=True) or {}
    args = ["-Action", "rerun"]
    frm = data.get("from")
    if frm:
        if not isinstance(frm, str):
            frm = json.dumps(frm, ensure_ascii=False)
        # 报告 JSON 含大量引号，直接作为 -File 参数会被 PowerShell 拆分；改用 Base64 传递
        b64 = base64.b64encode(frm.encode("utf-8")).decode("ascii")
        args += ["-FromB64", b64]
    return jsonify(run_ps("17_guided.ps1", *args, timeout=1800))


@app.route("/api/guided/export", methods=["POST"])
def api_guided_export():
    """把向导的前后体检对比导出成 HTML / Markdown，落盘后返回文件路径。

    与 GUI 体检页的「导出对比报告」、CLI 的 Export-HealthReport 共用同一份 lib 实现。
    """
    data = request.get_json(silent=True) or {}
    args = ["-Action", "export"]
    before = data.get("before")
    after = data.get("after")
    if before:
        if not isinstance(before, str):
            before = json.dumps(before, ensure_ascii=False)
        args += ["-BeforeB64", base64.b64encode(before.encode("utf-8")).decode("ascii")]
    if after:
        if not isinstance(after, str):
            after = json.dumps(after, ensure_ascii=False)
        args += ["-AfterB64", base64.b64encode(after.encode("utf-8")).decode("ascii")]
    fmt = str(data.get("format", "html") or "html").lower()
    if fmt not in ("html", "markdown"):
        fmt = "html"
    args += ["-Format", fmt]
    return jsonify(run_ps("17_guided.ps1", *args, timeout=600))


@app.route("/api/guided/onboarding-dismiss", methods=["POST"])
def api_guided_onboarding_dismiss():
    """用户点掉首次说明后落状态，之后 plan 不再返回 onboarding 段。"""
    return jsonify(run_ps("17_guided.ps1", "-Action", "dismiss_onboarding", timeout=120))


def start_mcp_background(port: int = 5001):
    """在后台线程启动 MCP (WebMCP) SSE server，供 AI 客户端调用优化功能。

    与 Flask 主服务并存：Flask 跑 WSGI(5000)，MCP 跑 ASGI(5001)。
    缺少 mcp 库时静默跳过，不影响 WebUI。
    """
    if not (MCP_AVAILABLE and mcp is not None):
        print("[MCP] 未安装 mcp 库，跳过 WebMCP。安装方法: pip install 'mcp<2'")
        return False
    try:
        import threading

        import uvicorn

        sse_app = mcp.sse_app()

        def _run_mcp():
            try:
                uvicorn.run(sse_app, host="127.0.0.1", port=port,
                            log_level="warning", access_log=False)
            except Exception as e:  # noqa: BLE001
                print(f"[MCP] 启动失败: {e}")

        threading.Thread(target=_run_mcp, daemon=True, name="MCP-SSE").start()
        print(f"[MCP] WebMCP 已启动: SSE 端点 http://127.0.0.1:{port}/sse "
              f"(Claude Desktop / Cursor / Cline 可配置)")
        return True
    except Exception as e:  # noqa: BLE001
        print(f"[MCP] 初始化失败（非致命，WebUI 继续）: {e}")
        return False


if __name__ == "__main__":
    import ctypes

    # 提示当前是否管理员（用于前端提示）
    is_admin = ctypes.windll.shell32.IsUserAnAdmin() != 0 if os.name == "nt" else True
    print(f"[WebUI] 管理员权限: {'是' if is_admin else '否（部分功能可能失败）'}")
    print("[WebUI] 访问地址: http://127.0.0.1:5000")

    start_mcp_background(5001)

    app.run(host="127.0.0.1", port=5000, debug=False, threaded=True)

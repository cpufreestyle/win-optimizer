import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import app  # noqa: E402


def test_guided_wizard_tools_are_registered():
    """v3.11.0 的一键向导必须出现在 MCP 工具表里，否则 AI 客户端用不上旗舰功能。"""
    registered = {}

    class FakeServer:
        def tool(self):
            def deco(fn):
                registered[fn.__name__] = fn
                return fn

            return deco

    app._register_mcp_tools(FakeServer())
    guided = sorted(k for k in registered if k.startswith("guided"))
    assert guided == ["guided_apply", "guided_export", "guided_plan", "guided_rerun"], guided


def test_guided_plan_tool_returns_a_plan():
    registered = {}

    class FakeServer:
        def tool(self):
            def deco(fn):
                registered[fn.__name__] = fn
                return fn

            return deco

    app._register_mcp_tools(FakeServer())
    result = registered["guided_plan"](skip_clean_scan=True)
    assert result.get("ok") is True, result
    assert len(result.get("steps") or []) > 0, result
    assert result.get("profile"), result


def test_guided_apply_tool_dry_run_is_side_effect_free():
    registered = {}

    class FakeServer:
        def tool(self):
            def deco(fn):
                registered[fn.__name__] = fn
                return fn

            return deco

    app._register_mcp_tools(FakeServer())
    result = registered["guided_apply"](dry_run=True, skip_clean_scan=True)
    assert result.get("dryRun") is True, result
    assert len(result.get("results") or []) > 0, result


def test_conservative_clean_tools_are_registered():
    registered = {}

    class FakeServer:
        def tool(self):
            def deco(fn):
                registered[fn.__name__] = fn
                return fn

            return deco

    app._register_mcp_tools(FakeServer())
    assert "clean_old" in registered
    assert "health_aged_clean" in registered
    result = registered["clean_old"](days=7, items="usertemp", what_if=True)
    assert result.get("ok") is True, result
    assert result.get("olderThanDays") == 7, result



def test_find_powershell_prefers_pwsh_without_unbound_local():
    """回归：_find_powershell 内必须 global _PS_EXE，且 shutil 要被 import。"""
    import shutil
    assert shutil.which is not None
    found = app._find_powershell()
    assert found, found
    assert found.lower().endswith(("pwsh.exe", "pwsh", "powershell.exe")), found

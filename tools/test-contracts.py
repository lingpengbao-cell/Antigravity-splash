#!/usr/bin/env python3
"""Run the same MCP, config, state and manifest contract on either native build."""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = (ROOT / "VERSION").read_text().strip()
CONTRACT = json.loads((ROOT / "tools/mcp-contract.json").read_text())
FIXTURES = json.loads((ROOT / "tools/test-support/manifest-cases.json").read_text())
VALIDATOR_SPEC = importlib.util.spec_from_file_location("manifest_validator", ROOT / "tools/validate-animations.py")
VALIDATOR = importlib.util.module_from_spec(VALIDATOR_SPEC)
VALIDATOR_SPEC.loader.exec_module(VALIDATOR)

DEFAULT_PACK = ROOT / "assets/animations/pulse-dots"
VALIDATOR_CONFIG = json.loads((ROOT / "tools/animations-source.json").read_text())
UI_URI = "ui://antigravity-splash/manager.html"


def test_manifests(root: Path, call=None) -> None:
    root.mkdir(parents=True, exist_ok=True)
    expected = {}
    for fixture in FIXTURES:
        pack_id = fixture["id"]
        directory = root / pack_id
        shutil.copytree(DEFAULT_PACK, directory)
        manifest = json.loads((directory / "manifest.json").read_text(encoding="utf-8"))
        manifest["id"] = pack_id
        manifest.update(fixture.get("patch", {}))
        for key in fixture.get("remove", []):
            manifest.pop(key)
        (directory / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        if fixture.get("emptyEntry"):
            (directory / "animation.js").write_text("")
        record, errors, _ = VALIDATOR.validate_pack(directory, "test", VALIDATOR_CONFIG, VERSION, {"pulse-dots": "builtin"})
        want = fixture["accepted"]
        assert (record is not None) == want, (pack_id, errors)
        expected[pack_id] = want

    if call:
        result = call("splash_list_animations")
        native = {pack["id"]: pack for pack in result["structuredContent"]["animations"] if pack["source"] == "user"}
        assert set(native) == set(expected), native
        for pack_id, want in expected.items():
            assert native[pack_id]["valid"] == want, (pack_id, native[pack_id])
    label = "Python + native" if call else "Python"
    print(f"{len(expected)} manifest fixtures passed ({label})")


class Backend:
    def __init__(self, command: list[str], data_dir: Path):
        self.command = command
        self.env = dict(os.environ, AG_SPLASH_DATA_DIR=str(data_dir))

    def rpc(self, method: str, params: dict | None = None) -> dict:
        request = {"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}}
        response = subprocess.run(self.command, input=json.dumps(request) + "\n", encoding="utf-8",
                                  capture_output=True, env=self.env, check=True, timeout=20)
        try:
            return json.loads(response.stdout)
        except ValueError as error:
            raise AssertionError((response.stdout, response.stderr)) from error

    def call(self, name: str, arguments: dict | None = None) -> dict:
        return self.rpc("tools/call", {"name": name, "arguments": arguments or {}})["result"]


def error_code(result: dict, code: str) -> None:
    assert result.get("isError") and result["structuredContent"]["ok"] is False, result
    assert result["structuredContent"]["errors"][0]["code"] == code, result


def test_backend(backend: Backend, data: Path, worker: list[str] | None, skip_locks: bool) -> None:
    rpc, call = backend.rpc, backend.call
    assert rpc("initialize", {"protocolVersion": "2025-06-18"})["result"] == {
        "protocolVersion": "2025-06-18", "capabilities": {"tools": {}, "resources": {}},
        "serverInfo": {"name": "antigravity-splash-mcp", "version": VERSION},
    }
    assert rpc("tools/list")["result"]["tools"] == CONTRACT["tools"]
    assert rpc("resources/list")["result"]["resources"][0]["uri"] == UI_URI
    assert rpc("resources/read", {"uri": UI_URI})["result"]["contents"][0]["uri"] == UI_URI
    assert rpc("resources/read", {"uri": "file:///unknown"})["error"]["code"] == -32602
    error_code(call("unknown_tool"), "UNKNOWN_TOOL")
    error_code(call("splash_preview", {"rate": -1}), "INVALID_ARGUMENTS")
    error_code(call("splash_preview", {"window": "unknown"}), "INVALID_ARGUMENTS")
    error_code(call("splash_get_stats", {"limit": True}), "INVALID_ARGUMENTS")
    error_code(call("splash_update_config"), "INVALID_ARGUMENTS")
    error_code(call("splash_reset_config"), "INVALID_SECTION")
    error_code(call("splash_reset_config", {"section": "missing"}), "INVALID_SECTION")
    error_code(call("splash_uninstall", {"confirm": False}), "CONFIRMATION_REQUIRED")

    config = data / "splash-config.json"
    legacy = data / "splash-config.json.v2.bak"
    backup = data / "splash-config.json.bak"
    result = call("splash_update_config", {"patch": {"window": {"mode": "fullscreen"}}, "dryRun": True})
    assert result["structuredContent"]["ok"], result
    assert not config.exists() and not legacy.exists() and not backup.exists()

    v2 = b'{"configVersion":2,"playback":{"playbackRate":1.5},"timings":{"helloDrawMs":1100}}\n'
    config.write_bytes(v2)
    result = call("splash_update_config", {"patch": {"readiness": {"firstFrameTimeoutMs": 1000}}, "dryRun": True})
    assert result["structuredContent"]["ok"], result
    assert config.read_bytes() == v2 and not legacy.exists() and not backup.exists()
    result = call("splash_update_config", {"patch": {"readiness": {"firstFrameTimeoutMs": 499}}, "dryRun": True})
    error_code(result, "minimum")
    assert config.read_bytes() == v2 and not legacy.exists()

    result = call("splash_get_config")
    effective = result["structuredContent"]["effective"]
    assert effective["configVersion"] == 3 and effective["playback"]["playbackRate"] == 1.5
    assert effective["animation"]["overrides"]["gemini-hello"]["timings"]["helloDrawMs"] == 1100
    assert legacy.read_bytes() == v2 and backup.read_bytes() == v2

    if Path(backend.command[-1]).suffix.lower() == ".exe":
        upgraded = data.parent / "upgraded"
        old_config = upgraded / "app" / config.name
        old_config.parent.mkdir(parents=True)
        old_config.write_bytes(v2)
        upgraded_backend = Backend(backend.command, upgraded)
        result = upgraded_backend.call("splash_update_config", {
            "patch": {"window": {"mode": "fullscreen"}}, "dryRun": True,
        })
        assert result["structuredContent"]["ok"] and not (upgraded / config.name).exists()
        assert not (upgraded / legacy.name).exists() and not (upgraded / backup.name).exists()
        result = upgraded_backend.call("splash_get_config")["structuredContent"]["effective"]
        assert result["configVersion"] == 3 and result["playback"]["playbackRate"] == 1.5
        assert json.loads((upgraded / config.name).read_bytes())["configVersion"] == 3
        assert (upgraded / legacy.name).read_bytes() == old_config.read_bytes() == v2
        assert (upgraded / backup.name).read_bytes() == v2

    preserved = b'"theme"  : {"exitTheme":"dark","verbatim":"a} [\\\" , b","numeric":1.500}\r\n'
    before = b'{\r\n"configVersion":3, "play\\u0062ack": {"playMode":"minimal"}, ' + preserved + b'}\r\n'
    config.write_bytes(before)
    result = call("splash_reset_config", {"section": "playback"})
    assert result["structuredContent"]["ok"], result
    assert preserved in config.read_bytes() and backup.read_bytes() == before
    assert json.loads(config.read_bytes())["playback"]["playMode"] == "full"
    result = call("splash_reset_config", {"section": "window"})
    assert result["structuredContent"]["ok"] and preserved in config.read_bytes()

    config.write_text("{not valid", encoding="utf-8")
    error_code(call("splash_update_config", {"patch": {"enabled": False}}), "CONFIG_IO_ERROR")
    assert config.read_text() == "{not valid"
    assert call("splash_reset_config", {"section": "all"})["structuredContent"]["ok"]
    assert backup.read_text() == "{not valid"

    original = config.read_bytes()
    backup.unlink()
    backup.mkdir()
    error_code(call("splash_update_config", {"patch": {"enabled": False}}), "CONFIG_IO_ERROR")
    assert config.read_bytes() == original
    backup.rmdir()
    if os.name == "posix" and os.geteuid() != 0:
        data.chmod(0o500)
        try:
            error_code(call("splash_update_config", {"patch": {"enabled": False}}), "CONFIG_IO_ERROR")
            assert config.read_bytes() == original and not backup.exists()
        finally:
            data.chmod(0o700)
    print("MCP and config transactions passed")

    if worker and not skip_locks:
        with subprocess.Popen(worker + ["lock"], env=backend.env, stdout=subprocess.PIPE, text=True) as process:
            try:
                assert process.stdout.readline().strip() == "locked"
                error_code(call("splash_update_config", {"patch": {"enabled": False}}), "LOCK_TIMEOUT")
                assert config.read_bytes() == original
            finally:
                if process.poll() is None:
                    process.terminate()
        patches = [{"theme": {"exitTheme": "dark"}}, {"readiness": {"firstFrameTimeoutMs": 900}}]
        with ThreadPoolExecutor(max_workers=2) as pool:
            updates = pool.map(lambda patch: call("splash_update_config", {"patch": patch}), patches)
            assert all(result["structuredContent"]["ok"] for result in updates)
        updated = json.loads(config.read_bytes())
        assert updated["theme"]["exitTheme"] == "dark" and updated["readiness"]["firstFrameTimeoutMs"] == 900
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: subprocess.run(worker + ["increment"], env=backend.env,
                                                             check=True, timeout=20), range(2)))
        assert len(results) == 2
        state = json.loads((data / "state.json").read_text())
        assert state["playCount"] == 100 and state["animationCursor"] == 100
        assert state["playCountByAnimation"]["pulse-dots"] == 100
        print("Config lock timeout and concurrent state increments passed")

    test_manifests(data / "animations", call)
    logs = data / "logs"
    p = logs / "runs.jsonl"
    runs = []
    for i in range(10):
        runs.append({"animationId": "pulse-dots" if i < 8 else "valid-base",
                     "appReadyMs": 300 + i * 100, "durationMs": 2100, "avgFrameMs": 14,
                     "exitReason": "skipped" if i < 4 else ("app-timeout" if i < 6 else "completed"),
                     "mode": "full", "theme": "dark", "fallback": i == 7})
    p.write_text("\n".join(json.dumps(run) for run in runs) + '\n{"partial":', encoding="utf-8")
    stats = call("splash_get_stats", {"animationId": "pulse-dots", "limit": 20})["structuredContent"]
    assert stats["count"] == 8 and len(stats["runs"]) == 8
    summary = stats["summary"]
    assert summary["byAnimation"] == {"pulse-dots": 8} and summary["byMode"] == {"full": 8}
    assert summary["byTheme"] == {"dark": 8}
    assert summary["appReadyMs"] == {"avg": 650, "median": 650, "p95": 965, "max": 1000}
    assert [item["id"] for item in stats["recommendations"]] == [
        "timeout-high", "skip-high", "fast-app", "slow-frames", "fallback",
    ]
    assert stats["runs"][0]["firstFrameMs"] == -1
    state_path = data / "state.json"
    state_path.write_text(json.dumps({"quarantine": {"pulse-dots": {"version": "1.0.0", "digest": "fixture",
                       "consecutiveFailures": 2, "quarantined": True, "lastReason": "fixture", "updatedAt": ""}}}))
    assert call("splash_reset_quarantine", {"id": "pulse-dots"})["structuredContent"]["ok"]
    assert not json.loads(state_path.read_text())["quarantine"]
    (logs / "last-run.log").write_text("path=/Users/example/path\npath=C:\\Users\\example\\path\nLaunch args=--token example-token\n")
    first = call("splash_export_diagnostics")["structuredContent"]
    second = call("splash_export_diagnostics")["structuredContent"]
    assert first["ok"] and second["ok"] and first["path"] != second["path"], (first, second)
    with zipfile.ZipFile(first["path"]) as archive:
        assert set(archive.namelist()) == set(first["files"])
        assert b"example-token" not in archive.read("last-run.log")
        platform = json.loads(archive.read("diagnostics.json"))["platform"]
        assert (b"/Users/example/" if platform == "macos" else b"\\Users\\example\\") not in archive.read("last-run.log")
    print("Stats, quarantine reset and redacted diagnostic archives passed")


def test_missing_host(launcher: list[str], data: Path) -> None:
    data.mkdir()
    missing_host = data / "missing" / "Antigravity.exe"
    config = data / "splash-config.json"
    config.write_text(json.dumps({"configVersion": 3, "app": {"windowsExePath": str(missing_host)}}))
    original = config.read_bytes()
    result = subprocess.run(launcher, env=dict(os.environ, AG_SPLASH_DATA_DIR=str(data)),
                            capture_output=True, timeout=10)
    assert result.returncode == 1, result
    log = (data / "logs/last-run.log").read_text(encoding="utf-8-sig")
    assert "Could not start Antigravity at" in log and str(missing_host) in log, log
    assert config.read_bytes() == original
    assert not (data / "state.json").exists() and not (data / "logs/runs.jsonl").exists()
    assert not (data / "WebView2").exists()
    print("Missing host skipped WebView initialization and preserved user configuration")



def test_hung_zip(backend: Backend, data: Path) -> None:
    logs = data / "logs"
    logs.mkdir(parents=True)
    # Give the real zip process enough input to stop it before it exits.
    (logs / "last-run.log").write_text(os.urandom(16 * 1024 * 1024).hex(), encoding="ascii")
    requests = [
        {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
         "params": {"name": "splash_export_diagnostics", "arguments": {"redact": False}}},
        {"jsonrpc": "2.0", "id": 2, "method": "ping"},
    ]
    child = None
    with subprocess.Popen(backend.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          encoding="utf-8", env=backend.env) as process:
        try:
            process.stdin.write("".join(json.dumps(request) + "\n" for request in requests))
            process.stdin.flush()
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline and process.poll() is None:
                pids = subprocess.run(["pgrep", "-P", str(process.pid), "-x", "zip"], text=True,
                                      capture_output=True).stdout.split()
                if pids:
                    assert len(pids) == 1, pids
                    candidate = int(pids[0])
                    try:
                        os.kill(candidate, signal.SIGSTOP)
                    except ProcessLookupError:
                        continue
                    child = candidate
                    break
                time.sleep(0.01)
            assert child is not None, "Export never started the zip child"
            stdout, stderr = process.communicate(timeout=20)
            assert process.returncode == 0, stderr
            export, ping = map(json.loads, stdout.splitlines())
            error_code(export["result"], "PROCESS_TIMEOUT")
            assert ping == {"jsonrpc": "2.0", "id": 2, "result": {}}
            assert list((data / "diagnostics").iterdir()) == [], "Timed out export left temporary files"
            try:
                os.kill(child, 0)
            except ProcessLookupError:
                child = None
            else:
                raise AssertionError("Timed out zip was not reaped")
        finally:
            if child is not None:
                try:
                    os.kill(child, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            if process.poll() is None:
                process.kill()
    print("Hung zip was reaped, partial diagnostics were cleaned, and MCP answered the next request")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mcp", nargs="+")
    parser.add_argument("--launcher", nargs="+", help="Verify a Windows launcher rejects a missing host")
    parser.add_argument("--state-worker", nargs="+")
    parser.add_argument("--skip-locks", action="store_true", help="Use for Mono outside Windows")
    parser.add_argument("--check-repair-timeout", action="store_true")
    parser.add_argument("--check-zip-timeout", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="splash-contract-") as temp:
        data = Path(temp) / "data"
        if args.launcher:
            test_missing_host(args.launcher, Path(temp) / "missing-host-data")
        if args.mcp:
            backend = Backend(args.mcp, data)
            if args.check_repair_timeout:
                requests = [
                    {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "splash_repair_shortcuts"}},
                    {"jsonrpc": "2.0", "id": 2, "method": "ping"},
                ]
                result = subprocess.run(backend.command, input="".join(json.dumps(req) + "\n" for req in requests),
                                        encoding="utf-8", capture_output=True, check=True, env=backend.env, timeout=20)
                repair, ping = map(json.loads, result.stdout.splitlines())
                error_code(repair["result"], "PROCESS_TIMEOUT")
                assert ping == {"jsonrpc": "2.0", "id": 2, "result": {}}
                print("Hung repair process timed out and MCP remained responsive")
            elif args.check_zip_timeout:
                test_hung_zip(backend, data)
            else:
                test_backend(backend, data, args.state_worker, args.skip_locks)
        elif not args.launcher:
            test_manifests(data)


if __name__ == "__main__":
    main()

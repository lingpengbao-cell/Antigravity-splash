#!/usr/bin/env python3
"""Run the real WKWebView fault checks in a disposable macOS data directory."""

import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import statistics
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument("app", type=Path)
parser.add_argument("--previews", type=int, default=20)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
launcher = args.app.resolve() / "Contents/MacOS/AntigravitySplash"
with tempfile.TemporaryDirectory(prefix="splash-runtime-smoke-") as temp:
    sandbox = Path(temp)
    data = sandbox / "data"
    pack = data / "animations" / "fault-fixture"
    shutil.copytree(root / "assets/animations/pulse-dots", pack)
    manifest = json.loads((pack / "manifest.json").read_text())
    manifest.update(id="fault-fixture", modes=["full", "compact"], ui={"skipBehavior": "buttonOnly"})
    (pack / "manifest.json").write_text(json.dumps(manifest))
    script = pack / "animation.js"
    good_script = script.read_text().replace("pulse-dots", "fault-fixture")
    script.write_text('AGSplash.register({ id: "fault-fixture", render: function () { throw new Error("test render failure"); } });')
    config = {
        "configVersion": 3, "app": {"macBundleId": "local.splash.contract-fixture"},
        "readiness": {"waitForApp": False, "firstFrameTimeoutMs": 1500},
        "animation": {"active": "fault-fixture"}, "playback": {"playMode": "compact", "playbackRate": 4}
    }
    (data / "splash-config.json").write_text(json.dumps(config))
    env = dict(os.environ, AG_SPLASH_DATA_DIR=str(data))

    def run(executable=launcher):
        runs = data / "logs/runs.jsonl"
        previous_count = len(runs.read_text().splitlines()) if runs.exists() else 0
        subprocess.run([executable, "--from-agent", "--force-splash"], env=env, check=True, timeout=8, capture_output=True)
        records = runs.read_text().splitlines()
        assert len(records) == previous_count + 1, "Launcher should persist exactly one run record per exit"
        record = json.loads(records[-1])
        state = json.loads((data / "state.json").read_text())
        return record, state

    for total in (1, 2):
        record, state = run()
        failure = state["quarantine"]["fault-fixture"]
        assert record["animationId"] == "pulse-dots" and record["firstFrameMs"] >= 0, record
        assert record["fallback"] and record["exitReason"] == "completed", record
        assert failure["consecutiveFailures"] == total and failure["quarantined"] == (total == 2), failure
    record, state = run()
    assert record["fallbackReason"] == "quarantined" and record["animationId"] == "pulse-dots", record

    script.write_text(good_script)
    record, state = run()
    assert record["animationId"] == "fault-fixture" and not record["fallback"], record

    script.write_text('AGSplash.register({ id: "fault-fixture", preload: function () {return new Promise(function () {});}, render: function () {} });')
    manifest["preload"] = {"timeoutMs": 2000}
    (pack / "manifest.json").write_text(json.dumps(manifest))
    config["readiness"]["firstFrameTimeoutMs"] = 1000
    (data / "splash-config.json").write_text(json.dumps(config))
    record, state = run()
    assert record["animationId"] == "pulse-dots" and record["fallback"], record
    assert "first-frame" in state["quarantine"]["fault-fixture"]["lastReason"], state
    print("WKWebView: fallback, two failures, quarantined launch, digest recovery and first-frame timeout passed")

    outside = sandbox / "outside.txt"
    outside.write_text("splash sentinel outside the animation directory")
    escaped = data / "animations" / "escape-fixture"
    escaped.mkdir()
    (escaped / "link.txt").symlink_to(outside)
    script.write_text(
        "AGSplash.register({ id: 'fault-fixture', preload: async function () {"
        "const result = await fetch('agsplash://user/escape-fixture/link.txt');"
        "if (result.status !== 403) throw new Error('expected denied resource');"
        "}, render: function () {} });"
    )
    config["readiness"]["firstFrameTimeoutMs"] = 2000
    (data / "splash-config.json").write_text(json.dumps(config))
    record, _ = run()
    assert record["animationId"] == "fault-fixture" and not record["fallback"], record
    print("WKWebView: symlink escape refused with HTTP 403")

    script.write_text('''
AGSplash.register({
    id: 'fault-fixture',
    mount: function (ctx) {
        this.layers = [ctx.lib.createLayer({ scale: 1 }), ctx.lib.createLayer({ scale: 2 })];
    },
    render: function (frame, ctx) {
        const surfaces = [ctx.canvas, ...this.layers.map(layer => layer.canvas)];
        const pixels = surfaces.reduce((count, surface) => count + surface.width * surface.height, 0);
        if (pixels > 2560 * 1440 * 1.5) throw new Error('Canvas budget exceeded: ' + pixels);
    }
});
''')
    config["window"] = {"mode": "fullscreen"}
    (data / "splash-config.json").write_text(json.dumps(config))
    record, _ = run()
    assert record["exitReason"] == "completed" and not record["fallback"] and record["firstFrameMs"] >= 0, record
    print("WKWebView: fullscreen Retina rendering stayed within the shared Canvas budget")
    config.pop("window")

    config["readiness"].update(waitForApp=True, maxWaitForAppMs=1200)
    config["playback"]["playbackRate"] = 1
    (data / "splash-config.json").write_text(json.dumps(config))
    script.write_text(
        'AGSplash.register({ id: "fault-fixture", render: function () { throw new Error("pre-timeout failure"); } });'
    )
    for _ in range(5):
        record, state = run()
        assert record["exitReason"] == "app-timeout" and record["fallback"], record
        assert record["appReadyMs"] == -1 and record["firstFrameMs"] >= 0, record
        assert "fault-fixture" not in state["quarantine"], state
    print("WKWebView: five host timeouts after fallback left the animation eligible")

    broken_app = sandbox / "NavigationFailure.app"
    shutil.copytree(args.app.resolve(), broken_app, symlinks=True)
    (broken_app / "Contents/Resources/assets/runtime/host.html").unlink()
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", broken_app], check=True, capture_output=True)
    record, state = run(broken_app / "Contents/MacOS/AntigravitySplash")
    assert record["exitReason"] == "nav-failed" and record["firstFrameMs"] == -1, record
    assert 0 <= record["durationMs"] - record["clickThroughMs"] <= 300, record
    assert "fault-fixture" not in state["quarantine"], state
    print("WKWebView: failed main navigation released input and finished within 300ms")

    host_app = sandbox / "TestHost.app"
    host_bin = host_app / "Contents/MacOS/TestHost"
    host_bin.parent.mkdir(parents=True)
    host_id = "local.splash.runtime-test-host"
    (host_app / "Contents/Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": host_id, "CFBundleName": "Splash test host",
        "CFBundleExecutable": host_bin.name, "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1", "LSMinimumSystemVersion": "12.0",
    }))
    target = f"{platform.machine()}-apple-macos12.0"
    subprocess.run(["swiftc", "-target", target, "-parse-as-library",
                    root / "tools/test-support/macos-host.swift", "-o", host_bin],
                   check=True, timeout=30, capture_output=True)
    subprocess.run(["codesign", "--force", "--sign", "-", host_app], check=True, capture_output=True)
    handoff = sandbox / "handoff"
    handoff.mkdir()
    (handoff / ".splash.lock").mkdir()
    (handoff / "splash-config.json").write_text(json.dumps({
        "configVersion": 3, "app": {"macAppPath": str(host_app), "macBundleId": host_id},
    }))
    activation_marker = sandbox / "host-activation"
    subprocess.run([launcher, "--force-splash", activation_marker],
                   env=dict(env, AG_SPLASH_DATA_DIR=str(handoff)), check=True, timeout=8, capture_output=True)
    activation_deadline = time.monotonic() + 5
    while not activation_marker.exists() and time.monotonic() < activation_deadline:
        time.sleep(0.05)
    handoff_log = (handoff / "logs/last-run.log").read_text()
    assert activation_marker.exists(), handoff_log
    assert activation_marker.read_text().strip() == "focus received"
    assert "Could not open splash lock" in handoff_log
    assert not (handoff / "logs/runs.jsonl").exists()
    print("AppKit: splash lock open failure handed focus to the launched host without displaying the overlay")

    if args.previews:
        timings = []
        for _ in range(args.previews):
            subprocess.run(
                [launcher, "--preview", "--animation", "pulse-dots", "--mode", "compact", "--rate", "8",
                 "--simulate-ready-ms", "100"],
                env=env, check=True, timeout=8, capture_output=True,
            )
            log = (data / "logs/last-run.log").read_text()
            match = re.search(r"First frame: pulse-dots.*elapsed=(\d+)ms", log)
            assert match, log
            timings.append(int(match[1]))
        print(f"WKWebView: {len(timings)} previews exited. First frame P50={statistics.median(timings):g}ms, "
              f"P95={sorted(timings)[max(0, (95 * len(timings) + 99) // 100 - 1)]}ms.")

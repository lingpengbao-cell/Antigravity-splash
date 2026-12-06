#!/usr/bin/env python3
"""Run the real WKWebView fault checks in a disposable macOS data directory."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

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

    def run():
        subprocess.run([launcher, "--from-agent", "--force-splash"], env=env, check=True, timeout=8, capture_output=True)
        record = json.loads((data / "logs/runs.jsonl").read_text().splitlines()[-1])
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

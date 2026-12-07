#!/usr/bin/env python3
"""Verify macOS staged installation without touching the user's startup entries."""

import fcntl
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


def main():
    source = Path(__file__).resolve().parents[1]
    prebuilt_app = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="splash-install-qa-") as directory:
        scratch = Path(directory)
        profile = scratch / "profile 'qa' & tests"
        package = scratch / "package"
        scripts = package / "macos"
        scripts.mkdir(parents=True)
        shutil.copytree(prebuilt_app, package / "AntigravitySplash.app", symlinks=True)
        shutil.copytree(source / "plugin", package / "plugin")
        shutil.copyfile(source / "VERSION", package / "VERSION")
        installer = scripts / "install-macos.sh"
        # Redirect the profile paths and stub launchctl. The app and plugin swaps use the real binaries.
        script = (source / "macos/install-macos.sh").read_text()
        installer.write_text(script.replace("${HOME}", "${AG_SPLASH_FIXTURE_PROFILE}"))
        stubs = scratch / "stubs"
        stubs.mkdir()
        launchctl = stubs / "launchctl"
        launchctl.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$AG_SPLASH_FIXTURE_PROFILE/launchctl.log"\n')
        launchctl.chmod(0o755)
        app = profile / "Applications" / "AntigravitySplash.app"
        plugin = profile / ".gemini/config/plugins/antigravity-splash"
        launch_config = plugin / "mcp_config.json"
        data = profile / "Library/Application Support/AntigravitySplash"
        agent = profile / "Library/LaunchAgents/local.antigravity.splash-agent.plist"
        install_info = data / "install-info.json"
        config = data / "splash-config.json"
        env = dict(os.environ, AG_SPLASH_FIXTURE_PROFILE=str(profile), PATH=f"{stubs}:{os.environ['PATH']}")

        def install():
            return subprocess.run(["/bin/bash", installer, app, "--skip-dock-fix"], env=env,
                                  capture_output=True, text=True, timeout=30)

        result = install()
        assert result.returncode == 0, (result.stdout, result.stderr)
        assert json.loads(launch_config.read_bytes())["mcpServers"]["splash"]["command"] == str(
            app / "Contents/MacOS/AntigravitySplashMcp"
        )
        assert plistlib.loads(agent.read_bytes())["ProgramArguments"] == [str(app / "Contents/MacOS/AntigravitySplashAgent")]
        assert json.loads(install_info.read_bytes())["runtimeDir"] == str(app)
        prior_app, prior_plugin = app.stat().st_ino, plugin.stat().st_ino
        active_files = [launch_config, agent, install_info, profile / "launchctl.log"]
        snapshots = {path: path.read_bytes() for path in active_files}
        legacy = app / "Contents/Resources/splash-config.json"
        v2 = b'{"configVersion":2,"playback":{"playbackRate":1.5}}\n'
        legacy.write_bytes(v2)
        template = package / "plugin/mcp_config.template.json"
        good_template = template.read_bytes()
        template.write_bytes(b'{incomplete config')
        result = install()
        assert result.returncode != 0, result.stdout
        assert not config.exists() and legacy.read_bytes() == v2
        assert (app.stat().st_ino, plugin.stat().st_ino) == (prior_app, prior_plugin)
        assert all(path.read_bytes() == contents for path, contents in snapshots.items())
        template.write_bytes(good_template)

        lock_path = data.parent / ".AntigravitySplash.config.lock"
        with lock_path.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result = install()
        assert result.returncode != 0 and "Could not migrate bundled configuration" in result.stderr, result.stderr
        assert not config.exists() and legacy.read_bytes() == v2
        assert (app.stat().st_ino, plugin.stat().st_ino) == (prior_app, prior_plugin)
        assert all(path.read_bytes() == contents for path, contents in snapshots.items())

        result = install()
        assert result.returncode == 0, (result.stdout, result.stderr)
        assert app.stat().st_ino != prior_app and plugin.stat().st_ino != prior_plugin
        assert json.loads(launch_config.read_bytes()) == json.loads(snapshots[launch_config])
        assert not legacy.exists()
        assert json.loads(config.read_bytes())["playback"]["playbackRate"] == 1.5
        assert json.loads(config.read_bytes())["configVersion"] == 3
        for suffix in (".bak", ".v2.bak"):
            assert config.with_name(config.name + suffix).read_bytes() == v2
        migrated = config.read_bytes()
        legacy.write_bytes(v2.replace(b"1.5", b"2.0"))
        result = install()
        assert result.returncode == 0, (result.stdout, result.stderr)
        assert config.read_bytes() == migrated and not legacy.exists()
        assert not list(profile.rglob(".splash-*"))
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True, capture_output=True)
        print("macOS fresh install, failed staging, migration lock, atomic upgrade and config recovery passed")


if __name__ == "__main__":
    main()

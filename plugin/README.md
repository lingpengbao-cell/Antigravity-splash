# Antigravity Splash Plugin (v2)

Antigravity native plugin providing the `antigravity-splash` skill to manage the v2 native cold-start splash launcher on Windows and macOS:

- Preview splash animation with `--mode`, `--theme`, `--window`, `--simulate-ready-ms`, `--rate`, and `--debug`
- Check shortcut & AUMID status (`-Status`) and repair overwritten shortcuts (`-Repair`)
- Tune v2 configuration (`splash-config.json` in user data directory, safe for macOS code signing)
- Inspect recent cold-start readiness telemetry from `runs.jsonl`
- Uninstall cleanly and restore original shortcuts byte-for-byte

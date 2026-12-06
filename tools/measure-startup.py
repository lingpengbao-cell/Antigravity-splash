#!/usr/bin/env python3
"""Summarize paired no-overlay and overlay host interaction measurements."""

import argparse
import csv
import json
import math
from pathlib import Path
import statistics


def summarize(values):
    ordered = sorted(values)
    return {
        "samples": len(ordered),
        "p50Ms": statistics.median(ordered),
        "p95Ms": ordered[math.ceil(0.95 * len(ordered)) - 1],
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("measurements", type=Path, help="CSV with startup,overlay,interactiveMs columns")
    parser.add_argument("--warn-delta-ms", type=float, required=True, help="Fail if overlay adds this much to P95")
    args = parser.parse_args()
    if not math.isfinite(args.warn_delta_ms) or args.warn_delta_ms < 0:
        parser.error("--warn-delta-ms must be a finite non-negative number")
    groups = {(startup, overlay): [] for startup in ("cold", "warm") for overlay in ("off", "on")}
    with args.measurements.open(encoding="utf-8-sig", newline="") as stream:
        for number, row in enumerate(csv.DictReader(stream), 2):
            try:
                value = float(row["interactiveMs"])
                if not math.isfinite(value) or value < 0:
                    raise ValueError("expected a non-negative elapsed time")
                groups[(row["startup"], row["overlay"])].append(value)
            except (KeyError, ValueError, TypeError) as error:
                parser.error(f"{args.measurements}:{number}: {error}")
    report = {}
    for startup in ("cold", "warm"):
        if not groups[startup, "off"] or not groups[startup, "on"]:
            parser.error(f"missing {startup} trials for overlay on or off")
        off = summarize(groups[startup, "off"])
        on = summarize(groups[startup, "on"])
        delta = round(on["p95Ms"] - off["p95Ms"], 3)
        report[startup] = {"off": off, "on": on, "p95DeltaMs": delta, "regression": delta >= args.warn_delta_ms}
    print(json.dumps(report, indent=2))
    return int(any(result["regression"] for result in report.values()))


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Fail if Periphery reports a known routed handler as unused."""

from __future__ import annotations

import json
import sys
from pathlib import Path

REQUIRED_MARKERS = (
    ("SettingsHandler.swift", "handlePut"),
    ("SettingsHandler.swift", "handlePatch"),
)


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: periphery-retain-check.py <periphery.json>", file=sys.stderr)
        return 2
    report_path = Path(sys.argv[1])
    raw = report_path.read_text(encoding="utf-8")
    try:
        findings = json.loads(raw)
    except json.JSONDecodeError as exc:
        print(f"periphery report is not JSON: {exc}", file=sys.stderr)
        return 1
    if not isinstance(findings, list):
        print("periphery report must be a JSON array", file=sys.stderr)
        return 1

    unused = []
    for item in findings:
        location = str(item.get("location") or item.get("file") or "")
        name = str(item.get("name") or "")
        for file_marker, symbol in REQUIRED_MARKERS:
            if file_marker in location and symbol in name:
                unused.append(f"{file_marker}:{name}")

    if unused:
        print(
            "isolated Periphery scan reported routed handlers as unused: "
            + ", ".join(sorted(set(unused))),
            file=sys.stderr,
        )
        print(
            "The index is still untrustworthy; do not treat other unused "
            "findings as deletion candidates.",
            file=sys.stderr,
        )
        return 1

    print(
        f"retained SettingsHandler.handlePut/handlePatch across {len(findings)} unused reports"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

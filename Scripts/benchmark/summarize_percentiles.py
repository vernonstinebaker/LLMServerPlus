#!/usr/bin/env python3
"""Compute p50/p95/p99 TTFT and total latency percentiles from benchmark artifacts."""

from __future__ import annotations

import argparse
import json
import sys
from typing import Any, Dict, List, Optional


def percentile(sorted_samples: List[float], rank: float) -> Optional[float]:
    if not sorted_samples:
        return None
    if rank == 0.5:
        return sorted_samples[len(sorted_samples) // 2]
    return sorted_samples[int(len(sorted_samples) * rank)]


def summarize_turns(turns: List[Dict[str, Any]]) -> Dict[str, Optional[float]]:
    ttft_samples = sorted(
        float(turn["ttft_ms"])
        for turn in turns
        if turn.get("success") and turn.get("ttft_ms") is not None
    )
    total_samples = sorted(
        float(turn["total_ms"])
        for turn in turns
        if turn.get("success") and turn.get("total_ms") is not None
    )
    return {
        "p50_ttft_ms": percentile(ttft_samples, 0.5),
        "p95_ttft_ms": percentile(ttft_samples, 0.95),
        "p99_ttft_ms": percentile(ttft_samples, 0.99),
        "p50_total_ms": percentile(total_samples, 0.5),
        "p95_total_ms": percentile(total_samples, 0.95),
        "p99_total_ms": percentile(total_samples, 0.99),
        "ttft_sample_count": float(len(ttft_samples)),
        "total_sample_count": float(len(total_samples)),
    }


def load_artifact(path: str) -> Dict[str, Any]:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def summarize_artifact(path: str) -> Dict[str, Any]:
    payload = load_artifact(path)
    turns = payload.get("turns", [])
    summary = summarize_turns(turns)
    summary["artifact"] = path
    return summary


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Summarize TTFT and total latency percentiles from benchmark JSON artifacts"
    )
    parser.add_argument("artifact", help="Path to a *.results.json benchmark artifact")
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    summary = summarize_artifact(args.artifact)
    json.dump(summary, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

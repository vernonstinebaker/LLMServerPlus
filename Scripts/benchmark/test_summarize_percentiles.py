#!/usr/bin/env python3
import json
import tempfile
import unittest
from pathlib import Path

from summarize_percentiles import percentile, summarize_artifact, summarize_turns


class SummarizePercentilesTests(unittest.TestCase):
    def test_percentile_matches_benchmark_indexing(self) -> None:
        samples = [10.0, 20.0, 30.0, 40.0, 50.0]
        self.assertEqual(percentile(samples, 0.5), 30.0)
        self.assertEqual(percentile([10.0, 20.0], 0.5), 20.0)
        self.assertEqual(percentile(samples, 0.95), 50.0)

    def test_summarize_turns_fixture(self) -> None:
        turns = [
            {"success": True, "ttft_ms": 100.0, "total_ms": 1000.0},
            {"success": True, "ttft_ms": 200.0, "total_ms": 2000.0},
            {"success": True, "ttft_ms": 300.0, "total_ms": 3000.0},
            {"success": True, "ttft_ms": 400.0, "total_ms": 4000.0},
            {"success": True, "ttft_ms": 500.0, "total_ms": 5000.0},
        ]
        summary = summarize_turns(turns)
        self.assertEqual(summary["p50_ttft_ms"], 300.0)
        self.assertEqual(summary["p95_ttft_ms"], 500.0)
        self.assertEqual(summary["p99_ttft_ms"], 500.0)
        self.assertEqual(summary["p50_total_ms"], 3000.0)
        self.assertEqual(summary["p95_total_ms"], 5000.0)
        self.assertEqual(summary["ttft_sample_count"], 5.0)

    def test_summarize_artifact_round_trip(self) -> None:
        payload = {
            "metadata": {"timestamp": "2026-08-18"},
            "turns": [
                {"success": True, "ttft_ms": 10.0, "total_ms": 100.0},
                {"success": True, "ttft_ms": 20.0, "total_ms": 200.0},
                {"success": False, "ttft_ms": 999.0, "total_ms": 999.0},
            ],
        }
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "fixture.results.json"
            path.write_text(json.dumps(payload), encoding="utf-8")
            summary = summarize_artifact(str(path))
        self.assertEqual(summary["p50_ttft_ms"], 20.0)
        self.assertEqual(summary["p95_ttft_ms"], 20.0)
        self.assertEqual(summary["ttft_sample_count"], 2.0)


if __name__ == "__main__":
    unittest.main()

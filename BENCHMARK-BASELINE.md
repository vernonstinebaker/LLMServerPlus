# Benchmark Baseline

This file now serves as a pointer to the current benchmark workflow rather than preserving an outdated benchmark protocol.

The previous version of this document described an older single-turn / warmup-driven benchmark process that is not directly comparable to the current Osaurus-style multi-turn harness.

Current sources of truth:

- `NEW-BASELINE.md` for the benchmark workflow and artifact expectations
- `Scripts/benchmark/benchmark_models.py` for the executable harness
- `Scripts/benchmark/run_bench.sh` for the supported wrapper

Current benchmark protocol highlights:

- real HTTP endpoint
- 3-turn session-reuse benchmarking
- optional stateless 2-pass prefix-cache runs
- reasoning-aware SSE parsing
- JSON error-body detection
- structured metadata in benchmark artifacts

For stateless 2-pass prefix-cache runs, the harness keeps the user-side transcript deterministic between passes, does not feed prior assistant outputs back into later stateless requests, and limits the replay to two turns so the run fits the default `maxPrefixCachesPerModel=2` retention budget.

When a fresh baseline is collected, record the actual measured results in a dedicated benchmark note and point to the corresponding `results/*.json` and `results/*.csv` artifacts.

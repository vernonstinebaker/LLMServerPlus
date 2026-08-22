"""Pure decode-throughput helpers for the LLMServerPlus benchmark harness."""

from __future__ import annotations

from typing import Iterable, Optional, Sequence


def decode_tokens_per_second(
    completion_tokens: Optional[int],
    total_ms: Optional[float],
    ttft_ms: Optional[float],
) -> Optional[float]:
    """Decode tok/s after the first token, which belongs to TTFT.

    Returns None when completion_tokens is missing or <= 1, or when decode
    time (total - TTFT) is missing, zero, or negative.
    """
    if completion_tokens is None or total_ms is None or ttft_ms is None:
        return None
    if completion_tokens <= 1:
        return None
    decode_ms = total_ms - ttft_ms
    if decode_ms <= 0:
        return None
    return (completion_tokens - 1) / (decode_ms / 1000.0)


def median(values: Sequence[float]) -> Optional[float]:
    if not values:
        return None
    ordered = sorted(values)
    mid = len(ordered) // 2
    if len(ordered) % 2 == 1:
        return ordered[mid]
    return (ordered[mid - 1] + ordered[mid]) / 2.0


def median_decode_tokens_per_second(
    samples: Iterable[Optional[float]],
) -> Optional[float]:
    present = [value for value in samples if value is not None]
    return median(present)

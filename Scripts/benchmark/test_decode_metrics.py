#!/usr/bin/env python3
import unittest

from decode_metrics import decode_tokens_per_second, median, median_decode_tokens_per_second


class DecodeMetricsTests(unittest.TestCase):
    def test_first_token_belongs_to_ttft(self) -> None:
        # 101 completion tokens, 100 ms TTFT, 1100 ms total → 1000 ms decode
        # for the 100 tokens after the first.
        self.assertEqual(decode_tokens_per_second(101, 1100.0, 100.0), 100.0)

    def test_zero_decode_time_returns_none(self) -> None:
        self.assertIsNone(decode_tokens_per_second(50, 200.0, 200.0))

    def test_negative_decode_time_returns_none(self) -> None:
        self.assertIsNone(decode_tokens_per_second(50, 100.0, 200.0))

    def test_single_completion_token_returns_none(self) -> None:
        self.assertIsNone(decode_tokens_per_second(1, 500.0, 100.0))

    def test_missing_inputs_return_none(self) -> None:
        self.assertIsNone(decode_tokens_per_second(None, 1100.0, 100.0))
        self.assertIsNone(decode_tokens_per_second(101, None, 100.0))
        self.assertIsNone(decode_tokens_per_second(101, 1100.0, None))

    def test_median_odd_and_even(self) -> None:
        self.assertEqual(median([1.0, 3.0, 2.0]), 2.0)
        self.assertEqual(median([1.0, 2.0, 3.0, 4.0]), 2.5)
        self.assertIsNone(median([]))

    def test_median_skips_none(self) -> None:
        self.assertEqual(
            median_decode_tokens_per_second([None, 10.0, 30.0, 20.0]),
            20.0,
        )


if __name__ == "__main__":
    unittest.main()

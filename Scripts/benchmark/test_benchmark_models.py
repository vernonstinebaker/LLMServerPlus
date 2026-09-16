import asyncio
import importlib.util
import pathlib
import sys
import unittest


SCRIPT = pathlib.Path(__file__).with_name("benchmark_models.py")
sys.path.insert(0, str(SCRIPT.parent))
SPEC = importlib.util.spec_from_file_location("benchmark_models", SCRIPT)
benchmark_models = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
sys.modules[SPEC.name] = benchmark_models
SPEC.loader.exec_module(benchmark_models)


class BenchmarkModelsTests(unittest.TestCase):
    def test_llmchat_long_context_profile_is_selectable_and_substantial(self) -> None:
        profile_id, description, system_prompt, prompts = benchmark_models.load_prompt_profile(
            "llmchat-long-context", None, None
        )

        self.assertEqual(profile_id, "llmchat-long-context")
        self.assertIn("synthetic roughly 45k-token LLMChat-scale", description)
        self.assertIsNotNone(system_prompt)
        self.assertGreaterEqual(len(system_prompt), 180_000)
        self.assertEqual(prompts, benchmark_models.DEFAULT_PROMPTS)

    def test_total_timeout_is_enforced_when_sse_keepalives_continue(self) -> None:
        result, _ = asyncio.run(
            benchmark_models.run_turn(
                EndlessKeepaliveClient(),
                benchmark_models.ServerSpec(base_url="http://127.0.0.1:5802", model="test-model"),
                [{"role": "user", "content": "test"}],
                "timeout-regression",
                1,
                0,
                1,
                0.05,
            )
        )

        self.assertFalse(result.success)
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.error, "total request timeout after 0.1s")
        self.assertLess(result.total_ms, 500)

    def test_default_local_matrix_omits_oversized_unquantized_ornith(self) -> None:
        launcher = SCRIPT.with_name("run_bench.sh").read_text()

        local_models = next(line for line in launcher.splitlines() if line.startswith("LOCAL_MODELS="))
        self.assertNotIn("ornith-ai/Ornith-1.5-35B-A3B-MLX", local_models)


class EndlessKeepaliveClient:
    def stream(self, *args: object, **kwargs: object) -> "EndlessKeepaliveResponse":
        return EndlessKeepaliveResponse()


class EndlessKeepaliveResponse:
    status_code = 200
    headers = {"content-type": "text/event-stream"}

    async def __aenter__(self) -> "EndlessKeepaliveResponse":
        return self

    async def __aexit__(self, *args: object) -> None:
        return None

    async def aiter_lines(self):
        while True:
            await asyncio.sleep(0.01)
            yield ": keep-alive"

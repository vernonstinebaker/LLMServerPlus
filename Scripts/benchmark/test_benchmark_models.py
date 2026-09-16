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

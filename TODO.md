# LLMServerPlus Deferred Work

This document tracks gaps and future work that have been deferred to a
follow-up. Each entry records the symptom, the missing capability, and a
rough sketch of the fix. New entries should be added in chronological order
(newest at the bottom).

## Local MLX / GGUF context_length detection

**Symptom:** `/v1/models` (and the split `/models/local` + `/models/remote`
endpoints) only expose `context_length` for OpenRouter-sourced models. The
~266 local MLX models served from `--models-dir` come back with no
`context_length` field, so clients that consume this field fall back to
heuristics or a hardcoded 32K default. OpenRouter-routed models
(344/610) all return real values (e.g. Grok 4.3 → 1000000, Claude Sonnet
4.6 → 1000000, MiniMax-M3 → 1048576).

**Missing capability:** When the proxy enumerates a local model from
`--models-dir`, it has no way to read the model's actual context window
from disk and emit it as `context_length` in the listing response.

**Sketch of the fix:**

1. For GGUF models, parse the `llama.context_length` (or equivalent) field
   from the GGUF metadata. This is the authoritative value.
2. For MLX models (Hugging Face `config.json`), read
   `max_position_embeddings` or the equivalent from the model config
   directory alongside `weights.safetensors`.
3. Populate `ModelInfo.contextLength` in `LocalModelService.listModels()`
   from whichever source applies.
4. No new tests needed beyond the existing `models endpoint exposes
   context_length when ModelInfo has it` integration test — that already
   covers the output shape.

**Why deferred:** the upstream sources (OpenRouter) already cover all
routed models. Local MLX context windows are static (a `Phi-4-mini-MLX-4bit`
is always the same window regardless of request) and only need to be
discovered once. The PiChat client already falls back to a per-model
heuristic + 32K default when the field is absent, so the user impact is
limited to compaction triggering at the wrong point for local models.
That's a correctness nit, not a crash.

**When to revisit:** when local MLX models become a regular part of the
catalog and compaction behavior matters for them, or when a user reports
incorrect context windows for a local model.

#!/usr/bin/env python3
"""Phase 54.1 reference fixture generator for Ternary-Bonsai-2-27B-mlx-2bit.

Runs the pack's bundled Hadamard runtime (runtime/artifact.py) to produce
deterministic fixtures the Swift spike test compares against:

  fixtures mode (default)
    <out>/p{N}.meta.json    prompt, input ids, top-8 last-position logits,
                            greedy continuation token ids
    <out>/p{N}.logits.f32   raw fp32 last-position logits (vocab-major)
  vectors mode
    golden fwht vectors: <out>/v{N}.{in,signs,fwd,inv}.f32 + vectors.json

Usage:
  .prism-venv/bin/python Scripts/prism-reference/generate_reference.py \
      --pack /Volumes/EnvoyUltra/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit
"""

import argparse
import json
import sys
from pathlib import Path

import mlx.core as mx
import numpy as np

PROMPTS = [
    "What is the capital of Australia?",
    "Write the first ten numbers of the Fibonacci sequence.",
    "Explain ternary weights in one paragraph.",
]

# (shape, block, seed) — 54.3 golden fwht vectors
VECTOR_CASES = [
    ((3, 1024), 1024, 5411),
    ((2, 512), 512, 5412),
    ((1, 4096), 4096, 5413),
]


def save_f32(path: Path, array: np.ndarray) -> None:
    path.write_bytes(np.ascontiguousarray(array, dtype=np.float32).tobytes())


def generate_vectors(pack: Path, out: Path) -> None:
    from runtime import fwht

    cases = []
    for index, (shape, block, seed) in enumerate(VECTOR_CASES):
        rng = np.random.default_rng(seed)
        values = rng.standard_normal(shape).astype(np.float32)
        signs = (rng.integers(0, 2, size=shape[-1]) * 2 - 1).astype(np.float32)
        signs_mx = mx.array(signs)
        forward = np.asarray(fwht(mx.array(values), block, signs_mx))
        inverse = np.asarray(fwht(mx.array(values), block, signs_mx, inverse=True))
        save_f32(out / f"v{index}.in.f32", values)
        save_f32(out / f"v{index}.signs.f32", signs)
        save_f32(out / f"v{index}.fwd.f32", forward)
        save_f32(out / f"v{index}.inv.f32", inverse)
        cases.append({"shape": list(shape), "block": block})
        print(f"v{index}: shape={shape} block={block}")
    (out / "vectors.json").write_text(json.dumps(cases, indent=2))


def generate_vision(pack: Path, out: Path, greedy_tokens: int) -> None:
    from vision_artifact import load_vl_model
    from mlx_vlm.generate import stream_generate
    from transformers import AutoTokenizer
    from PIL import Image, ImageDraw

    image = Image.new("RGB", (336, 336), (200, 220, 240))
    draw = ImageDraw.Draw(image)
    for y in range(0, 336, 24):
        draw.rectangle((0, y, 335, y + 12), fill=(40 + (y * 2) % 200, 80, 160))
    draw.rectangle((48, 48, 288, 288), fill=(255, 255, 255))
    draw.rectangle((48, 48, 288, 48 + 12), fill=(0, 0, 0))
    imagePath = out / "vision.image.png"
    image.save(imagePath, format="PNG")

    model, processor, _ = load_vl_model(str(pack), load_processor=True)
    tokenizer = AutoTokenizer.from_pretrained(str(pack))
    prompt = (
        "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n"
        "<|im_start|>user\n<|image_pad|>Describe this image in one sentence.<|im_end|>\n"
        "<|im_start|>assistant\n"
    )

    tokens: [int] = []
    decoded: [str] = []
    for chunk in stream_generate(
        model, processor, prompt, image=[str(imagePath)],
        temperature=0.0, max_tokens=greedy_tokens
    ):
        if chunk.token is not None:
            tokens.append(chunk.token)
            decoded.append(chunk.text or "")

    final_text = decoded[-1] if decoded else ""
    meta = {
        "prompt": prompt,
        "first_token": tokens[0] if tokens else None,
        "greedy_tokens": tokens,
        "decoded": final_text,
    }
    (out / "vision.meta.json").write_text(json.dumps(meta, indent=2))
    print(
        f"vision: {len(tokens)} tokens, first={tokens[0] if tokens else None} "
        + f"head: {final_text[:80]!r}"
    )


def generate_fixtures(pack: Path, out: Path, greedy_tokens: int) -> None:
    # The published pack is schema v2: load it through vision_artifact, the
    # loader the README quickstart uses. The vision tower loads too (strict),
    # but the fixtures are text-only. Tensor keys carry the `language_model.`
    # namespace and manifest paths are relative to the language model.
    from vision_artifact import load_vl_model
    from transformers import AutoTokenizer

    model, _, _config = load_vl_model(str(pack), load_processor=False)
    lm = model.language_model
    tokenizer = AutoTokenizer.from_pretrained(str(pack))

    def step_logits(tokens, cache):
        hidden = lm.model(tokens, cache=cache)
        return lm.lm_head(hidden[:, -1:, :])

    def make_cache():
        return lm.make_cache()

    for index, prompt in enumerate(PROMPTS):
        ids = tokenizer(prompt)["input_ids"]
        tokens = mx.array([ids], dtype=mx.int32)
        cache = make_cache()
        logits = step_logits(tokens, cache)
        mx.eval(logits)
        last = np.asarray(logits[:, -1, :], dtype=np.float32)[0]

        greedy = [int(mx.argmax(logits[:, -1, :], axis=-1).item())]
        for _ in range(greedy_tokens - 1):
            step = step_logits(mx.array([[greedy[-1]]], dtype=mx.int32), cache)
            greedy.append(int(mx.argmax(step[:, -1, :], axis=-1).item()))

        top = np.argsort(last)[::-1][:8]
        meta = {
            "prompt": prompt,
            "input_ids": ids,
            "greedy_tokens": greedy,
            "top8": [[int(i), float(last[i])] for i in top],
        }
        save_f32(out / f"p{index}.logits.f32", last)
        (out / f"p{index}.meta.json").write_text(json.dumps(meta, indent=2))
        text = tokenizer.decode(greedy)
        print(f"p{index}: {len(ids)} prompt tokens, greedy head: {text!r}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pack", required=True)
    parser.add_argument("--out", default=None)
    parser.add_argument("--mode", choices=["fixtures", "vectors", "vision"], default="fixtures")
    parser.add_argument("--greedy-tokens", type=int, default=64)
    args = parser.parse_args()

    pack = Path(args.pack).resolve()
    out = Path(args.out).resolve() if args.out else pack / ".ref"
    out.mkdir(parents=True, exist_ok=True)

    # artifact.py imports `from runtime import Packed`; runtime.py imports
    # `from codec import transcode` — both pack root and runtime/ on sys.path.
    sys.path.insert(0, str(pack))
    sys.path.insert(0, str(pack / "runtime"))

    if args.mode == "vectors":
        generate_vectors(pack, out)
    elif args.mode == "vision":
        generate_vision(pack, out, args.greedy_tokens)
    else:
        generate_fixtures(pack, out, args.greedy_tokens)


if __name__ == "__main__":
    main()

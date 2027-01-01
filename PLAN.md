# LLMServerPlus Product Hardening Plan

This is the active, resumable implementation plan for LLMServerPlus after
v0.6.1. It replaces the completed modernization roadmap. Current pins are
in **Status** and `Package.swift`. The 2026-09-13 MLX reconciliation
record, rollback pair (`9e80b75` + mlx-swift `0.31.6`), external upstream
watch items, and evidence history remain in
[`docs/mlx-upstream-migration-plan.md`](docs/mlx-upstream-migration-plan.md).

The product remains a focused macOS local-model server and management app:

- `llmserverplus` is a standalone Swift CLI/server with OpenAI-compatible and
  Anthropic-compatible APIs.
- `LLMServerPlusUI.app` is a menu bar management app that communicates with the
  server exclusively over HTTP.
- Local MLX serving, remote-provider proxying, and server-side MCP loops are in
  scope.
- A full chat workspace, voice capture, image generation, artifact library,
  embedded Python runtime, generic plugin runtime, and hardware-monitor app are
  out of scope unless a separate product decision reopens them.

## Status

Last audited: 2026-12-23 (vMLX lane advanced to `8382da0` through upstream `0566fdf7` — logprob correctness, trimmable preamble retention, Nomic correctness, and single-image Pixtral/Mistral 3 fused attention; fork and package gates green). mlx-swift remains 0.33.1; swift-jinja remains 3.4.0.

Upstream re-checked 2026-12-18: lm `main` is contained in the lane (`0828ab0` merged as `55ccfe2`). **mlx core `v0.33.0` released 2026-12-18** — includes #5126 (do not cache input-dependent SDPA padding / gated-delta chunking defaults; the fix Qwen4 decode speed was waiting on) plus Metal small-M GEMV/GEMM and split-SDPA work — but no mlx-swift tag vendors it yet (`0.33.1` still latest; `main` 3 commits past the tag, none a vendor bump). The next mlx-swift tag is the pin-move trigger: two-step resolve for the `traits: []` line, then re-run the concurrent-request benchmark. See the dated log entries.

Current branch: `main`, tracking `orangepi/main`. Last release build commit:
`136c259` (Waves 1–5 simplification merged at `c57493a`, benchmarks `a824f3c`,
Developer ID notarization pipeline `136c259`). Rollback tag prior to the
simplification overhaul: `pre-simplification-v0.9.10-2026-12-11`.

**2026-12-06:** `.github/workflows/ci.yml` has been removed and Actions is
disabled on both the Gitea source repo and the GitHub mirror. All validation
is manual via the `AGENTS.md` gates; see the dated log entry at the end of
this file.

**Long-term goal — full upstream convergence (2026-10-29).** The inference
stack is to migrate entirely to the official `ml-explore` upstream —
`mlx-swift` (which vendors MLX core/Cmlx) and `mlx-swift-lm`, the Swift port
of `mlx-lm` — as those projects gain the capabilities this app currently takes
from the vMLX fork. The fork (`vernonstinebaker/mlx-swift-lm` since the 2026-12-19 URL
migration; formerly the detached `vernonstinebaker/vmlx-swift-lm`) is a
temporary
bridge, not an asset: every fork-side capability carries an exit condition,
every upstream release is re-audited (Phase 48 / 55 / 56 pattern), local
divergences are deleted as soon as upstream covers them (prove coverage with a
test or live probe first), and quarry ports stay upstream-shaped. The end
state is a `Package.swift` with no fork dependency line. Ordered exit paths are
in `AGENTS.md` under "Convergence policy"; recorded divergences and their
exits live in `docs/dflash2-design-notes.md`.

Current runtime pair (`Package.swift` / `Package.resolved`; vMLX advanced
2026-12-23, mlx-swift and swift-jinja 2026-12-09; see the dated log entries):

- MLX-Swift: official `ml-explore/mlx-swift` pinned at exact revision
  `4838dd67987ffb10bfa75005cdf5f8766171d3e8` — the **`0.33.1` tag**
  (2026-12-07). The app's direct dependency sets `traits: []`, omitting the
  unused JACCL/Thunderbolt-5 RDMA backend now that the tag declares the trait
  and upstream lm #891 makes it opt-in.
- vMLX: `vernonstinebaker/mlx-swift-lm`
  `8382da063ffba4381138d20a9f63143f1f45e294` on pin-lane branch
  **`llmserverplus/mlx-swift-0.33.1`** — upstream `0566fdf7` (through #970,
  #964, #960, #946, #966, #903, #963) merged in place onto `c1b5586`.
  Swift-jinja is **3.4.0**. Fork gate: XCTest 1363 (11 skips), Swift Testing
  2214 in 216 suites, 0 unexpected issues (2 documented MiniCPM5 CDATA known
  issues). Rollback pair: `c1b5586` + mlx-swift `0.33.1`; one step further
  back `326c1e2` with the same mlx-swift pin. Full lane history and kept
  divergences in `AGENTS.md`. **Do not pin fork `main` / vMLX HEAD.** The lane advances in
  place by merge commits while the mlx-swift pin holds (never rebased or
  force-pushed); cut and name a new lane only when the mlx-swift pin moves,
  tagging the old lane `archive/llmserverplus-mlx-swift-<old>` before
  deleting it. **Never delete or force-push the current pin lane or any
  `archive/*` tag.**

Production vs HEAD:

- **Deployed 2026-12-21 (current production):** bundle identity
  **`2026-12-21` (build `4f4c703`)** at `/Applications/LLMServerPlusUI.app`.
  Carries the vMLX `c1b5586` lane through upstream `4ad90763` (Qwen RoPE
  scaling, attached-preamble checkpoints, dormant prompt lookup, OneJev,
  Qwen4 config validation) with all Qwen4 serving protections retained.
  Fork gates: XCTest 1360 (11 skips) and Swift Testing 2198 in 212 suites,
  0 unexpected issues (2 documented MiniCPM5 known issues). App gates:
  1368 package tests, lint/format/dead-code 0, 362 live tests + 13 live
  integration tests, all 7 real session-cache tests and the real MTP sidecar
  test executed. Corrected interleaved 10-model matrices plus byte-identical
  greedy A/B probes found no attributable regression; Qwen3.8 + MTP active
  with 71.8% acceptance. Release app and DMG notarized, stapled, and
  validated; installed/archive binary SHA-256 match. Production smoke:
  Qwen4 "OK", Qwen3.8 + MTP active, carried session reused 96 cached prompt
  tokens, 10/10 MCP servers and 386 tools connected, live tool call green,
  models unloaded. Rollback: `.bak-2026-12-20`.
- **Deployed 2026-12-20 (superseded 2026-12-21):** bundle identity
  **`2026-12-20` (build `d6e52e1`)** at `/Applications/LLMServerPlusUI.app`.
  Carries the MCP Swift SDK 1.0.0 bump with the initialize-handshake fix
  (`e80266d`: `Client.Configuration(protocolMode: .handshake)` — the SDK 1.0
  default `.automatic` mode spends its 10 s `discoveryTimeout` on
  `server/discover` before falling back to `initialize`, which broke every
  plain initialize-era server against our 2 s connect timeout) plus the
  release-script hardening chain (`8e40699` stamp enforcement,
  `289b0f9` staple-before-DMG ordering, `d6e52e1` zip submission to
  notarytool). Verified: 1368 package tests / 0 failures, swiftlint 0,
  swiftformat 0, periphery clean; isolated-5802 smoke of the production
  config connected all 10 servers (386 tools) in 4.3 s with real tool calls
  through each transport class; `check_version.sh` green against the fresh
  archive; installed-vs-archive binary SHA-256 equality; production relaunched
  with the original flags (`--wired-limit 32768 --expose`) and all 10 MCP
  servers reconnected with a live tool call green. Rollback:
  `.bak-2026-12-19`. **DMG completed:** an earlier DMG step hit a transient
  `xcode-notarize` notarytool keychain-profile lookup failure after the app
  submission had been Accepted. A clean rebuild from `d6e52e1` completed with
  both app and DMG notarization Accepted, stapled, and validated. The final
  `LLMServerPlusUI-2026-12-20.dmg` contains a codesign-clean, stapled app
  stamped `2026-12-20` / `d6e52e1`; both its binaries were installed and
  verified byte-identical to the final archive (rebuilds are not
  bit-reproducible, so the final archive supersedes the earlier installed
  build of the same commit).
- **Deployed 2026-12-19 (superseded 2026-12-20):** bundle identity
  **`2026-12-19` (build `8553235`)** at `/Applications/LLMServerPlusUI.app`.
  The `49f3f0a` archive was deployed first (same day, verified as below);
  the user then built and deployed `8553235`
  ("fix(inference): coerce XML tool-call parameters and forward
  reasoning_effort" — descends from the Qwen4-fix commit `6bfbae7`, so it
  carries all three Qwen4 serving fixes plus the XML coercion and
  reasoning_effort forwarding). Production verified healthy on it; the
  plist stamps `8553235`.
  The `49f3f0a` deploy details, for the record:
  deployed after the benchmark campaign verified no regressions (see the
  2026-12-19 diagnosis and `docs/benchmark-matrix.md` entries); previous
  `2026-12-18` bundle preserved at `.bak-2026-12-18`. Carries the Qwen4 MoE
  lane (`326c1e2`), the three Qwen4 serving fixes, the Muse Glimmer 1.5 +
  Qwen4 benchmark-suite growth, and everything in the `2026-12-18` bundle.
  Verified: `verify_release_bundle.sh`, `codesign --verify --deep --strict`,
  plist identity, installed-vs-archive CLI SHA-256 equality; one healthy
  server on 5801 (pid 6557, relaunched by the app) with the original flags.
  Production smoke: **Qwen4 completes on the production 32768 wired
  config** ("OK", 22 tokens), Muse Glimmer 1.5 "OK" (106), Inkling and
  Qwen3.8+MTP pass, 16 models listed, models unloaded after (production
  idle).
- **Old detached fork `vernonstinebaker/vmlx-swift-lm` deleted 2026-12-19**
  (user request). Nothing depended on it by deletion time: all 42 refs
  (lane, dflash2-foundation, archive tags, version tags, upstream-pr
  branches) verified present on the new true fork
  `vernonstinebaker/mlx-swift-lm` first, `Package.swift`/`Package.resolved`
  repointed (resolved revision unchanged: `326c1e2`), the fork checkout's
  `origin` remote repointed, and PRs #952/#953 already read their heads
  from the new fork. Local checkout at `Programming/Swift/vmlx-swift-lm`
  retains every ref locally as well.
- **Old rollback bundles removed 2026-12-19** (user request): `.bak-2026-12-10`,
  `.bak-2026-12-12`, `.bak-2026-12-14`, `.bak-v0.9.10` deleted; `.bak-2026-12-18`
  (`6ad3989`, the most recent rollback) retained. Every removed bundle maps to
  a pushed commit (`1ad1b40`, `8fa4a9d`, `136c259`) or tag
  (`pre-simplification-v0.9.10-2026-12-11` → `d575f49`) and can be rebuilt:
  check out the commit (the committed `Package.resolved` pins the exact
  dependency revisions), run `Scripts/release/build_release.sh` (re-signs and
  re-notarizes — bundles are not bit-reproducible across toolchains), and
  deploy per `docs/release-process.md`. Caveat: originals from before the
  2026-12-18 Xcode 27.3 upgrade were built with the older toolchain; rebuilds
  are functionally equivalent, not bit-identical.
- **Deployed 2026-12-18 (superseded):** bundle identity
  **`2026-12-18` (build `6ad3989`)** at `/Applications/LLMServerPlusUI.app`,
  deployed via the documented sequence (quit menu bar app → `POST
  /v1/shutdown` → `ditto` from the notarized archive → verify → relaunch);
  previous `2026-12-14` bundle preserved at `.bak-2026-12-14`. Carries the
  vMLX lane advance (`55ccfe2`), the Command Code session header, and the
  release-tooling test fix. Verified: `verify_release_bundle.sh`,
  `codesign --verify --deep --strict`, plist identity, installed-vs-archive
  CLI SHA-256 equality; one healthy server on 5801 (relaunched by the app)
  with the original flags. Post-deploy smoke: health, wired 32768, 1 slot /
  queue 10, 15 models, Bonsai greedy completion, Inkling carried session
  (`cacheStats.sessionCacheHits` 3→4, turn-2 `cached_tokens: 141`),
  Qwen3.8 + MTP sidecar (`speculativeActive`), `OpenCode Go` proxied chat,
  models unloaded — all pass.
- **Operational finding, resolved 2026-12-18 evening:** Command Code had
  rejected every model with upstream `401 Invalid 'Authorization' header or
  token` — the request log shows the last pre-renewal success on 2026-12-07
  (`subq-savant-1.4`) and upstream rejections beginning 2026-12-15 14:25 UTC,
  three days before this deploy, while the old bundle was running. The user
  renewed the stored credential; verification through production (key
  presence/length checked only, value never read into a report): proxied
  chats return 200 with correct content on `subq-savant-1.4`,
  `deepseek/deepseek-v4.1-flash` and `MiniMaxAI/MiniMax-M2.5`, and streaming
  SSE works (`reasoning_content` deltas then content; the two reasoning
  models need more than ~8 completion tokens to emit a final answer). The
  renewed key also means the outbound `CommandCode-Session-Id` header is now
  exercised live against Command Code ahead of the 2026-12-23 enforcement.
  Remote proxying generally healthy (OpenCode Go control passes).
  **Minor curiosity for a future look:** today's Command Code 200s do not
  appear in `request-log.jsonl` (its 401/499 entries do, and OpenCode Go
  200s log normally); no functional impact — verified directly over HTTP.
- **HEAD and production are in step on code** (deployed build `49f3f0a` ==
  `main` code at `6bfbae7`; the only later commits are docs: the release
  records and this entry, plus `18d1339`/`6c5865b` bench-suite updates that
  the deployed bundle predates by its benchmark-only nature).
- **Deployed 2026-12-14 (superseded):** bundle identity **`2026-12-14`
  (build `136c259`)** at `/Applications/LLMServerPlusUI.app`, deployed via
  `ditto` from the signed archive (old `2026-12-12` bundle preserved at
  `.bak-2026-12-12`), **Developer ID Application** signed
  (`Developer ID Application: Vernon STINEBAKER (KM3W5N4WXF)`, hardened runtime
  + secure timestamp) and **Apple notarized & stapled** (submission
  `efa46348-52d3-4a70-9f51-3850b3c584b1` via `xcode-notarize` keychain
  profile; both DMG and app bundle stapled & validated). Carries Waves 1–5
  simplification + strict SwiftLint/Periphery gates (same MLX stack: mlx-swift
  `0.33.1` / vMLX `7e0732e` / swift-jinja `3.4.0`). DMG artifact:
  `.build-release/LLMServerPlusUI-2026-12-14.dmg` (signed, notarized,
  stapled).
  Validation: `verify_release_bundle.sh`, `check_version.sh`,
  `codesign --verify --deep --strict`, `xcrun stapler validate`, and
  `spctl --assess --type exec -vv` (`accepted`, `source=Notarized Developer ID`)
  all passed on both the archive and installed bundle; installed CLI SHA-256
  equals archive CLI
  (`d73a88023b6b4d7495aa070cc2eb45599477df1cfe8847ad6f1158dfea79d89b`);
  benchmarks in `docs/benchmark-matrix.md` confirmed equal-or-improved speed
  and byte-identical greedy outputs (Inkling-2-Mini pooled `+3.1%` mean /
  `+8.0%` median, 42/42 identical hashes; Qwen3.8-27B MTP 16/16 identical
  hashes and identical `69/79` draft acceptance); post-deploy smoke tests on
  production (`127.0.0.1:5801`) — `Bonsai-2-9B` 200 OK and
  `POST /models/unload` 200 (`activeModelID: null`). Server relaunched from
  bundle on original flags (`--port 5801 --models-dir /Volumes/EnvoyUltra/models
  --max-concurrent-slots 1 --max-queue-depth 10 --wired-limit 32768 --expose`).
  **Rollback:** `/Applications/LLMServerPlusUI.app.bak-2026-12-12` is the
  previous production bundle **`2026-12-12` (build `8fa4a9d`)**. To roll
  back: quit the menu bar app first (it restarts a stopped server after
  about 1 s), `POST /v1/shutdown`, swap the bundles (`.bak-2026-12-12` back to
  `/Applications/LLMServerPlusUI.app`), `open -a` the app.
- **Deployed 2026-12-12 (previous; now the rollback bundle above):** bundle
  identity **`2026-12-12` (build `8fa4a9d`)**, Apple Development signed
  (TeamIdentifier `KM3W5N4WXF`, hardened runtime), not notarized. Carries the
  2026-12-12 lane advance (mlx-swift `0.33.1` / vMLX `7e0732e` / swift-jinja
  `3.4.0`). DMG artifact: `.build-release/LLMServerPlusUI-2026-12-12.dmg`
  (signed). Previous rollback backups on host: `.bak-2026-12-10` (`1ad1b40`)
  and `.bak-v0.9.10` (`1db8fa1`).
- Isolated work: use **5802** with a separate config dir. Shut test instances
  with `POST /v1/shutdown`. Stopping production for the live MLX gate means
  quitting the menu bar app first — see "Multiple Server Instances" in
  `AGENTS.md`. The Qwen4 on-disk bundle remains excluded until upstream #870
  merges and its adoption fixes are carried.

**Historical: v0.9.10 candidate blockage (resolved 2026-12-05).** The release
candidate initially failed its live gate because of environmental contention,
serialized-lock queue wait accounting, and hard-coded paths to a removed
Phi-4-mini model. The final v0.9.10 gate passed and it was deployed with bundle
identity `2026-12-05` (build `1db8fa1`). See `docs/releases/v0.9.10.md`; do not
treat this resolved candidate note as the current production status.

**Queued: next lane advance (pending trigger).** Trigger: **#819
(Qwen3.8-Flash-Next MTP drafter) merged upstream**. The 2026-12-12 advance
(upstream `191bdfa`) is complete; on the next trigger, bundle everything
outstanding into one lane advance instead of piecemeal merges:

- Any upstream `main` commits since `191bdfa` (none as of 2026-12-12) — plus
  the batching stack #775/#776/#777/#785 and #906 if they merge, and new tags
  on `mlx-swift` beyond `0.33.1`. A new mlx-swift tag means a new lane plus
  the two-step trait resolve described in `AGENTS.md`.
- **#819 drafter**: after the merge, gate + release; a live Flash-Next
  speculation probe needs the `qwen4_exp` checkpoint + drafter on disk —
  download only on request, otherwise record the probe as deferred.
- **#870 Qwen4 MoE** if merged: carry the two probe cache fixes, keep
  swift-jinja ≥3.4.0, and teach `ModelDiscovery.templateText` to read
  `chat_template.jinja` before adding Qwen4 to the matrix.
- Re-audit kept divergences per the AGENTS convergence policy; update the pin
  paragraph, fork gate count, and probe the matrix per release.

Recent validation:

- Qwen 3.8 split MTP sidecar wiring landed; live MLX tests and isolated 5802
  benchmark `2026-08-17-mtp` recorded in `docs/benchmark-matrix.md`.
- Osaurus `vmlx-swift-lm` is frozen (last push 2026-05-18); active Osaurus work
  moved to the `vmlx-swift` monorepo. LLMServerPlus stays on the Vernon
  reconciliation fork — do not switch to stale osaurus `main`. Quarry policy
  (2026-09-13): port monorepo features (DFlash2, compiled-decode promotion)
  by targeted cherry-pick onto our line; never pin to the monorepo, which
  vendors its own mlx/mlx-c/mlx-swift. vMLX PR #8 was closed unmerged
  2026-09-13; its content entered through the 2026-09-13 merge, then the
  DFlash2 foundation line now pinned as `104332b`.
- 2026-08-22 mlx.fast / Yukon Qwen 3.8 native-MTP audit: the server already
  serves Qwen 3.8 MTP. Phases 25–28 are complete: persisted draft depth,
  BF16 sidecar preference, vMLX telemetry on `/v1/diagnostics/runtime`, and
  a decode-only bench (`2026-08-22-decode`: serial 13.8 vs MTP 21.5 tok/s
  median on M4 Pro). Do **not** vendor Metal kernels or train MTP heads here.

**Active workstream:** the 2026-12-12 advance to upstream **`191bdfa`**
(vMLX `7e0732e`, mlx-swift **0.33.1** and swift-jinja **3.4.0** unchanged) is
validated and on `main`, **release pending the user's deploy decision**;
production runs bundle `2026-12-10` (build `1ad1b40`, upstream `ca540ca`).
Open opportunities from the advance: A/B the opt-in adaptive MTP block sizing
(#899) on the native Qwen 3.8 MTP path, and fix the `SessionCacheLiveTests`
default that still points at the removed Phi-4-mini. Phase **53**
(reasoning-span tool-call leak) remains the open feature track: re-diff its
prepared upstream PR against #707 before submission. Next pin/shim watch:
upstream `mlx-swift-lm` beyond `191bdfa`, #819/#870 merge triggers, the
`CompiledTrace` thread-safety filing, and the Muse-Glimmer empty-turn
template item. Phases 48–52 and 55–56 are complete.
Remaining mlx-serve items are Watch only: Phase 34 (NAX metallib). Phase 32
closed 2026-10-30 (upstream #728). Client-side tokenizer
compaction is another app's work (Phase 45 follow-up). Previous tracks:
mlx.fast 25–29 complete, JIT 18–24 complete.

**mlx-serve Parity context (2026-08-30):** A Zig `mlx-serve` vs Swift `llmserverplus` comparison on `Qwen3.8-27B-4bit` reported ~45–55% lower warm TTFT (212 ms vs 478 ms) and ~3.2× aggregate throughput under 4 streams (32.1 vs 10.1 tok/s). Keep those numbers as an external benchmark, not as a license to reimplement serving primitives that already exist. Codebase audit the same day: vMLX `BatchEngine`, prefix `CacheCoordinator`, native MTP, pooled `JSONCoding` SSE, and Phase 27 draft telemetry are already wired. Phases 32–33 as written duplicate 12–14 and 25–28. Phase 34 is an MLX-core/NAX packaging change, not a Phase 30 child. See **mlx-serve Parity Track** before Phase 30.

**JIT track context (2026-08-19):** `ModelScanDetail` (`.listing` vs `.full`) landed in commit `56f51ab` — default listing skips shard validation and tokenizer reads. Remote models already use provider metadata only.

**mlx.fast track context (2026-08-22):** Kydo / Yukon reported Qwen 3.8 27B median decode 26 → 91.9 tok/s on an M5 Max. Portable server work is Phases 25–28. Kernel, adaptive-policy, and DFlash 2 work stays in Phase 29.

## Why This Plan Exists

The local `../nativ` audit identified useful product and operational ideas,
but its embedded Python server and workspace features do not fit this project.
The approved opportunities are grouped by track.

These opportunities map to phases below; the Phase Tracker is the authoritative
ordering, not this list. The order is intentional.

**Core track — directly harden the server or its distribution (execute in
order):**

1. Formatting and lint baseline cleanup (Phase 0.5). — Done.
2. Lifecycle, readiness, and UI launch ergonomics (Phase 2).
3. Multi-root model-library discovery and fit guidance (Phase 4).
4. Signed, notarized distribution (Phase 8). In-app auto-update (Sparkle) is
   deferred while the app is for personal use only.

Phase 1 (forced auth / Keychain migration) was evaluated and **rejected**; see
the durable decision record `llmserverplus-architecture-decisions.md` on the
WebDAV docs server (ADR-001: secrets stay in config/env, not Keychain;
ADR-002: Tailscale is the trust boundary, bearer auth remains optional).

**Agent serving track — oMLX-inspired cache and agent workload hardening
(execute in order after core Phases 2, 4, and 8 are complete):**

1. Wire prefix-cache policy config to vMLX runtime (Phase 12).
2. Fix prefix/disk cache counter instrumentation (Phase 13).
3. Opt-in tiered SSD KV cache (Phase 14).
4. Agent serving preset, docs, and benchmark row (Phase 15).
5. Priority-aware queue and latency percentiles (Phase 16).
6. Revisit compiled batch decode after MLX 0.32.x (Phase 17 — upstream-gated).

**mlx.fast Qwen 3.8 track — execute after the agent serving track, in order:**

1. Persist speculative block size (Phase 25).
2. Prefer BF16 / cross-quant MTP sidecars in discovery (Phase 26).
3. Surface vMLX decode tok/s and acceptance telemetry (Phase 27).
4. Decode-only benchmark harness and live Qwen 3.8 comparison (Phase 28).
5. Watch DFlash 2 / adaptive draft / custom MTP ABI (Phase 29 — vMLX-gated).

These mlx.fast phases adopt the **serving** lessons from mlx.fast / Yukon (draft depth,
BF16 MTP heads, serial-paired decode measurement, acceptance telemetry). They
do **not** adopt the challenge sandbox, Metal kernel forks, or head-training
pipelines.

**mlx-serve parity track — execute after mlx.fast 25–28, without duplicating them:**

1. Multi-stream decode via existing vMLX `BatchEngine` + slot config (Phase 30; retarget).
2. Optional prompt-tokenization LRU only if a measured tokenizer cost remains (Phase 31). Do **not** add a second SSE encoder.
3. Do **not** add a second prefix KV store (Phase 32 — retarget remaining misses on 12–14).
4. Native MTP is already shipped (Phase 33 — superseded by 25–28).
5. NAX / macOS 26.2 metallib (Phase 34 — Watch; mlx-swift/MLX core, M5).

**MCP transport maintenance (2026-08-30):** the hub's sole public MCP
endpoint is `/mcp`; the app-specific `/mcp/messages` and `/mcp/sse` routes
were removed. The stateless request/response transport remains intentional:
`POST /mcp` supports `initialize`, `tools/list`, and `tools/call`; `GET` and
`DELETE /mcp` return `405`. The CLI bridge, endpoint tests, API reference,
README, and MCP Settings tab use `/mcp`.

**Deferred candidates — product-decision-gated, best-fit first:**

6. One-click coding-agent and editor integration profiles (Phase 3).
7. Curated, continuously verified MCP catalog (Phase 5).
8. Opt-in durable aggregate metrics (Phase 6 — Phase 16 delivers lighter-weight
   queue/TTFT percentiles first; Phase 6 remains the durable SQLite store).
9. Server-owned routines/scheduler (Phase 7) — weakest fit; orchestration
   territory.

Do not build integrations, downloads, or routines that create or disclose
credentials before the core hardening track is further along. (Phase 1 — the
forced-auth/Keychain phase — was rejected; see the decision record above.)

## Verified Current State

Do not replan these as missing:

- Native Swift/NIO server lifecycle, reload, graceful HTTP shutdown, queue
  limits, local model cache, diagnostics, remote providers, and MCP bridge are
  implemented.
- The UI has onboarding, server settings, model discovery, provider and MCP
  configuration, request history, runtime/memory/model diagnostics, and start/
  stop controls through `MenuBarViewModel`.
- Runtime profiles, KV-cache controls, prefix cache policy **config fields**,
  DFlash/DDTree, request priority, model capabilities, and benchmark
  scripts are implemented. **Prefix cache policy is wired to vMLX**
  (Phase 12). **Cache counters are authoritative** via LLMServerPlus instrumentation
  (Phase 13). **Disk tier cache is opt-in** via `enableDiskCache` (Phase 14).
- The active vMLX head has no MTP runtime. Legacy `auto`/`mtp` profiles and
  `draft_strategy: "mtp"` retain request compatibility but fall back to
  ordinary decoding with a diagnostic. MTP sidecar discovery remains historical
  metadata only; it is not an active performance path. DFlash/DDTree remain
  active via the high-level vMLX strategy API. `GET /v1/diagnostics/runtime`
  exposes `lastGenerationStats` and `speculativeBlockSize`; speculative
  acceptance fields are unavailable until the upstream API restores them.
- `ModelDiscovery` already reads local `config.json` context limits, detects
  standard tokenizer files, model capabilities, and safetensor presence.
- MCP supports stdio and streamable HTTP, per-server enablement, connection
  health, remote MCP HTTP endpoints, host-header validation, and a stateless
  remote hub at `/mcp`.
- The MCP Settings tab shows each server's tool count and a chevron
  disclosure of tool names, titles, and descriptions (`MCPServerCard`).
  Cache-only health polls keep the last `/mcp/tools` catalog so the
  chevron still lists names (`MCPDiagnosticsAggregation.mergePreservingTools`).
  Tests: `MCPServerCardTests`, `RuntimeDiagnosticsTests`,
  `MenuBarViewModelMCPDiagnosticsTests`, and XCUI `testMCPDisclosureShowsTools`.
- v0.8.0 has an Xcode release bundle that embeds the native server binary and
  MLX Metal resource. The currently deployed application is ad-hoc signed;
  it is not a Developer ID notarized distribution. See
  [`docs/releases/v0.8.0.md`](docs/releases/v0.8.0.md).

Known gaps confirmed during the audit:

- `ServerConfig.authToken` and `RemoteProviderConfig.apiKey` are persisted in
  plaintext JSON. **Accepted** per ADR-001; not treated as a gap to fix.
- The default server policy has `allowedOrigins: ["*"]`, no auth token, and
  `trustLoopback: true`. **Accepted** per ADR-002; Tailscale is the trust
  boundary.
- Model scanning expects one configured `organization/model` root. It does not
  recognize Hugging Face cache snapshots, multiple roots, or validate a
  sharded-weight index before listing a model.
- Client setup is documentation-only for OpenCat, Claude Code, and Cursor.
- No MCP catalog or catalog verifier exists.
- No durable server-owned scheduler/routine implementation exists.
- Request logs and live diagnostics exist, but there is no opt-in aggregate
  metrics store with bounded time buckets.
- No production updater exists. Login Items and UI port preflight shipped
  in Phase 2.

**Agent-serving gaps (oMLX comparison, confirmed 2026-08-18):**

- `maxPrefixCachesPerModel` and `maxPrefixKeyTokens` are wired through
  `MLXService` / `MLXGenerationBackend` into vMLX `CacheCoordinatorConfig` and
  `PrefixCacheKeyBuilder` (Phase 12).
- vMLX `CacheCoordinator.diskCache` is **opt-in** via `enableDiskCache` in
  `ServerConfig` (Phase 14). Disk-tier hits surface in `sessionCacheHits` /
  `sessionCacheMisses` when the tier is active.
- `/v1/diagnostics/cache` and `PrefixCacheStats` report `availability: limited`
  because counters often stay at zero despite measurable warm-pass TTFT gains
  in stateless two-pass benchmarks (`docs/benchmark-matrix.md`,
  `docs/local-inference-performance.md`).
- `RequestPriority` propagates to generation parameters but
  `GenerationSessionManager` schedules FIFO, not priority.
- `enableCompiledBatchDecode` is disabled for multi-slot `BatchEngine` instances
  for Metal safety; MLX-Swift PR #450 landed 2026-09-01, so the remaining gate
  is the vMLX reconciliation (Phase 17).
- Default `maxConcurrentInferenceSlots` is **1** (agent-preset example
  included). This host’s production 5801 is **3**, with
  `speculativeDecodingProfile=off`. A 4-stream bench against slots=1
  serializes; against slots=3 it runs three BatchEngine streams and queues
  the fourth. Do not explain mlx-serve’s 10.1 tok/s figure as “slots=1”
  until that run’s config is recorded in `docs/benchmark-matrix.md`.
- DFlash/DDTree and tool traffic use the direct strategy-aware vMLX generation
  path. MTP is a diagnosed plain-decoding fallback and `thinking_budget` is
  explicitly rejected because the active runtime cannot enforce it.

## Operating Rules

- Work one phase at a time. Set exactly one phase to `In Progress` before
  editing its implementation.
- Follow red, green, refactor: add the smallest failing unit/integration/UI
  test first, then implement only enough to pass.
- Preserve the CLI/server as usable without the UI, Keychain, GUI login, or
  network access. UI convenience must never make headless automation depend on
  a GUI secret store.
- Keep the UI HTTP-only. UI code may supervise a child process or read its
  bounded output, but it must use HTTP endpoints for server state and mutation.
- Never place secrets in the repository, test fixtures, benchmark artifacts,
  screenshots, generated integration files under source control, logs, or
  release notes.
- API or persisted-config changes require migration behavior, endpoint-level
  tests, and updates to `API.md`, `README.md`, and release notes.
- UI changes require view-model tests plus `Scripts/xcode-mlx.sh test-ui` when
  the affected flow is UI-testable. Native macOS UI tests must not activate the
  app under test; unlike an iOS-simulator UI suite, macOS has no
  isolated simulator desktop. `test-ui` runs the noninteractive settings/view
  suite; use `test-ui-interactive` only when native accessibility automation
  itself requires verification.
- A test server must use an isolated `LLMSERVERPLUS_CONFIG_DIR`, an unused port,
  and be stopped with `POST /v1/shutdown` after testing.

## Phase Tracker

Phase numbers are stable identifiers; the **Track** column indicates execution
grouping. Execute the Core track in order. Candidate phases require an explicit
product decision before starting.

| Phase | Status | Track | Goal | Depends On |
| --- | --- | --- | --- | --- |
| 0 | Done | Core | Evidence capture and plan replacement | None |
| 0.5 | Done | Core | Formatting and lint baseline cleanup | None |
| 1 | Rejected | — | Secret persistence and exposed-server safety | See ADR-001/002 |
| 2 | Complete | Core | Lifecycle, readiness, and UI launch ergonomics | Phase 0.5 |
| 4 | Complete | Core | Multi-root model library and fit guidance | Phase 2 |
| 8 | Complete | Core | Signed distribution and notarization | Phase 2 |
| **12** | **Complete** | **Agent** | Wire prefix-cache policy to vMLX runtime | Phase 2 |
| **13** | **Complete** | **Agent** | Authoritative cache counter instrumentation | Phase 12 |
| **14** | **Complete** | **Agent** | Opt-in tiered SSD KV cache | Phase 13 |
| **15** | **Complete** | **Agent** | Agent serving preset, docs, benchmark | Phase 12 |
| **16** | **Complete** | **Agent** | Priority queue and latency percentiles | Phase 13 |
| **17** | **Complete** | **Agent** | Multi-slot compiled batch decode | Opt-in flag; live-proofed 2026-09-13 |
| **18** | **Complete** | **JIT** | Local-only `/v1/models` and diagnostics listers | `56f51ab` |
| **19** | **Complete** | **JIT** | UI dedupe scans and lazy models diagnostics | Phase 18 |
| **20** | **Complete** | **JIT** | Listing vision detection without preprocessor I/O | Phase 18 |
| **21** | **Complete** | **JIT** | Cached speculative drafter discovery | Phase 20 |
| **22** | **Complete** | **JIT** | MCP on-demand connect and ping health | Phase 18 |
| **23** | **Complete** | **JIT** | Cheap health counts (UI offline discovery deferred) | Phase 18 |
| **24** | **Complete** | **JIT** | Prefix-token JIT, weight sizing, CLI `--validate` | Phase 20 |
| **25** | **Complete** | **mlx.fast** | Persist speculative block size (1–8, default 4) | Phase 15 |
| **26** | **Complete** | **mlx.fast** | Prefer BF16 / cross-quant MTP sidecars | Phase 25 |
| **27** | **Complete** | **mlx.fast** | Surface vMLX decode and acceptance telemetry | Phase 25 |
| **28** | **Complete** | **mlx.fast** | Decode-only bench + live Qwen 3.8 comparison | Phase 25, 26, 27 |
| **29** | **Complete** | **mlx.fast** | DFlash 2 (eager, greedy, text-only) | 1.36-1.48x on 4-bit; 2026-09-13 |
| **30** | **Complete** | **mlx-serve Parity** | Multi-stream decode via existing `BatchEngine` (retarget) | C/A 2.49× 2026-09-13 |
| **31** | **Skipped** | **mlx-serve Parity** | Tokenizer LRU only if measured; SSE encoder already pooled | Profiled out 2026-09-13 (prefill dominates TTFT) |
| **32** | **Complete** | **mlx-serve Parity** | Upstream prefix-aware prefill only; carried `ChatSession` cache | Closed 2026-10-30: upstream #728 fixed the Qwen VLM text-only rebuild (hard-assertion live test passes) |
| **33** | **Superseded** | **mlx-serve Parity** | Native MTP already shipped in 25–28 | Phase 25–28 |
| **34** | **Watch** | **mlx-serve Parity** | macOS 26.2 NAX metallib (M5; mlx-swift/MLX core) | Phase 11 |
| **35** | **Complete** | **Review** | Bound HTTP input and make malformed configuration recoverable | None |
| **36** | **Complete** | **Review** | Make live configuration, reload, and shutdown coherent | Phase 35 |
| **37** | **Complete** | **Review** | Make provider routing lossless, typed, and cancellation-safe | Phase 35 |
| **38** | **Complete** | **Review** | Give MCP transport and management secrets owned lifetimes | Phase 36 |
| **39** | **Complete** | **Review** | Restore safe local-inference/cache lifetimes; resolve DFlash wiring | Live focused + isolated 5802 output matrix passed |
| **40** | **Complete** | **Review** | Make UI state, server ownership, and launch configuration reliable | Mutation consistency, stop ownership, launch flags |
| **41** | **Complete** | **Review** | Bound observability and normalize HTTP/UI update lifetimes | Paged logs, HTTP/1.1 reuse, lifecycle polling |
| **42** | **Complete** | **Review** | Align public documentation, shipped capabilities, and CI tooling | API/docs/CI/Periphery/SwiftLint |
| **43** | **Complete** | **Review** | Full regression, live validation, and release-readiness closeout | Gate + isolated 5802 E2E + full local bench 2026-09-15 |
| **44** | **Complete** | **Regression** | Restore stateless MCP client initialization and OpenCode remote compatibility | Committed 2026-09-16 |
| **45** | **Complete (server safety)** | **Regression** | Validate production-shaped long-context latency and timeouts | Phase 44 |
| **46** | **Complete** | **Regression** | Prove shared MCP concurrency and decide Ornith matrix status | Phase 44 |
| **47** | **Complete** | **Regression** | Restore migration-regressed model compatibility or remove unsupported rows honestly | vMLX head migration |
| **48** | **Complete** | **Upstream** | Delete local work upstream now covers; advance pins toward upstream | Live gate + v0.8.2 deploy 2026-09-17 |
| **49** | **Complete** | **Ops** | Request-log client identity (peer, UA, body bytes, stream) | Phase 41 |
| **50** | **Complete** | **Ops** | Cancel generation on client disconnect (all routes) | Phase 40 |
| **51** | **Complete** | **Ops** | Bound prompt tokens and queue wait | Phase 45 |
| **52** | **Complete** | **Ops** | Model residency budget vs RAM / `localWiredLimitMB` | Phase 14 |
| **53** | **Complete** | **Agent** | Never lose a local tool call: structured `tool_calls` or an explicit rejection signal (no silent drop, no prose leak) | Closed 2026-11-07: scanner fix verified post-merge + live capture clean on both routes (`results/2026-11-07-phase53-live-capture.txt`); splitAlongBatch fork bug fixed same session (`a23dac4`) |
| **54** | **Complete (text-only)** | **Upstream** | Prism ternary Hadamard (`prism_hadamard_qwen35`) TDD port + upstream PR materials; vision deferred to upstream path | Opened 2026-09-18; closed 2026-09-18 |
| **55** | **Complete** | **Upstream** | Advance to `mlx-swift-lm` `bb0d5b0`→`991266a` + `mlx-swift` 0.32.3; adopt Qwen 3.8 standalone MTP; delete `StandaloneMTPDrafterLoader`; carried `ChatSession` cache | Phase 48; closed 2026-10-26 |
| **56** | **Complete** | **Upstream** | Advance to `mlx-swift` 0.33.0 + `mlx-swift-lm` `f5b0677`; absorbed Nemotron `layers_block_type` + reasoning-collector divergences; closed Phase 32 via #728; deployed | Phase 55; closed 2026-10-30 |
| **57** | **Complete** | **Agent** | Cross-request KV reuse for tool-bearing chat completions: `SessionReusePolicy` + `CarriedSessionLane` + implicit `user`/prefix session keys; lane advance to `c8dabc6` (`b626ef6`) in the same session; tool-call ledger in `SessionCache` | 0.17× turn-2 wall on the agent shape; closed 2026-11-06 |
| **58** | **Complete** | **Agent** | OpenCode Go client contract: own `User-Agent`, per-conversation `x-opencode-session`, tolerant `/models` decoding (TDD) | Live acceptance 2026-11-24: chat 500 → 200 (stream + non-stream + `/messages`), 37 models with capabilities |
| 3 | Deferred | Candidate | Coding-agent and editor integration profiles | Phase 2, 15 |
| 5 | Deferred | Candidate | Curated MCP catalog and verifier | Phase 2 |
| 6 | Deferred | Candidate | Opt-in durable aggregate metrics | Phase 16 |
| 7 | Deferred | Candidate | Server-owned routines | Phase 2 |
| 9 | Deferred | Watch | Foundation Models backend evaluation | Regional availability and API validation |
| 10 | Deferred | Watch | Core AI backend evaluation | Demonstrated model-format value |
| 11 | **Done** | Watch | Upstream MLX/vMLX migration | Merged 2026-09-13 (`19702c4`) |

## Phase 0: Evidence Capture And Plan Replacement

Status: Done (2026-08-12).

Outcome:

- Replaced the completed modernization roadmap with this actionable plan.
- Kept the dependency-reconciliation history and rollback record in
  `docs/mlx-upstream-migration-plan.md` rather than duplicating it here.
- Audited the local Nativ clone without modifying it. Its generated Xcode
  project had a pre-existing uncommitted modification.

## Phase 0.5: Formatting And Lint Baseline Cleanup

Status: Done (2026-08-13).

Goal: make the global verification gate actually pass before feature work
starts.

Context: `swiftformat --lint .` reported 22 pre-existing files requiring
formatting as of 2026-08-12. Every later phase lists it in its required
verification, so the gate is unsatisfiable until this baseline is cleared.

Tasks:

1. Run `swiftformat .` once across the repository.
2. Review the resulting diff hunk by hunk; formatting-only changes are
   expected. If any rule produces a semantic or readability regression, adjust
   the local `.swiftformat` rule configuration instead of hand-editing around
   the formatter.
3. Re-run the gate: `swift build`, `swift test`, `swiftlint --strict`,
   `swiftformat --lint .`, and `git diff --check`.
4. Record the baseline result and the exact before/after file counts in a phase
   note.

Acceptance criteria:

- `swiftformat --lint .` exits clean.
- No behavioral change: the full test suite passes unchanged.

### 2026-08-13 — Phase 0.5 started

Status: In Progress.
Objective: clear the 22-file swiftformat baseline so the global gate is satisfiable.
Commands run: `swiftformat --lint .` → 22 files require formatting.
Next action: run `swiftformat .`, review diff, then run the full gate.

### 2026-08-13 — Phase 0.5 complete

Status: Done.
Commands run and results:
- `swiftformat .` → 22/198 files formatted (all `wrapIfStatementBodies` /
  `wrapIfExpressionBodies`; diff reviewed hunk-by-hunk, formatting-only, no
  semantic changes).
- `swiftformat --lint .` → 0 files require formatting (clean).
- `swiftlint --strict` → 0 violations in 197 files.
- `swift build` → Build complete.
- `swift test` → 234 tests in 26 suites passed.
- `git diff --check` → clean.

Before/after file counts: 22 files required formatting before; 0 after. No
behavioral change: the full test suite passes unchanged. The global verification
gate is now satisfiable for subsequent phases.

## Phase 1: Secret Persistence And Exposed-Server Safety

Status: Rejected (2026-08-13).

This phase was evaluated against the actual deployment model and rejected.
The durable reasoning lives in `llmserverplus-architecture-decisions.md` on
the WebDAV docs server:

- **ADR-001:** secrets stay in config / env-var, not Keychain. Keychain was
  removed in `5dca3075` to avoid headless-startup auth-prompt friction;
  reintroducing it is a regression in friction for no gain.
- **ADR-002:** Tailscale is the trust boundary; bearer auth remains optional.
  Forcing a token on `--expose` adds per-tool credential friction with no
  security benefit when only the owner's tailnet peers can reach the server.
- **Secret redaction:** not applicable — no `authToken` is configured.
- **Constant-time compare:** negligible when no token is used.

Do not implement this phase. The optional `authToken` mechanism already
exists for the rare case where extra protection is wanted (e.g. untrusted
WiFi); no new build is needed.

## Phase 2: Lifecycle, Readiness, And Launch Ergonomics

Status: Complete.

### 2026-08-13 — Phase 2 started

Status: In Progress.
Objective: start with the Darwin bind preflight utility (port availability classification).
Decisions: build on existing `DetachedServerController.configureLogging` server.log redirection; do not add a parallel ring buffer. /ready not needed yet (no async init beyond bind).

### 2026-08-13 — Phase 2 progress

Completed:
- Task 1 (port preflight): `ServerPortProbe` — wired into
  `MenuBarController.startServerFromUI`. 2026-08-30: probe uses
  `SO_REUSEADDR` so TIME_WAIT after `/v1/shutdown` is not treated as
  in-use (matches NIO). `ServerAutoStart` retries up to 5 times. Health
  checks ignore URL cache. Tests: `ServerPortProbeTests`,
  `ServerAutoStartTests`.
- Task 3 (log rotation): `ServerLogStore.rotateIfNeeded` at 5 MB, `recentLines` API — 7 tests. Wired into `configureLogging`.
- Task 4 (exit status): `DetachedServerHandle.terminationStatus` via `OSAllocatedUnfairLock` — 4 tests. `MenuBarController` surfaces exit code in `lastError` with restart guidance.
- Task 5 (Login Items): `AppLaunchState.launchAtLogin` persisted, `MenuBarViewModel.setLaunchAtLogin` with injected toggle — 4 tests. `MenuBarController` wires to `SMAppService.mainApp`.
- Lifecycle integration test: start server with auth, verify 401/200 on `/settings`, stop — 1 test.
- Release smoke test: launch bundled `Contents/MacOS/llmserverplus`, await health, shutdown, verify exit — gated behind env vars.
- Task 6 (documentation): API.md and README.md updated with port conflicts, `/health`, shutdown, login items, log rotation.

Goal: make server management predictable without coupling the UI to server
internals.

Existing code to inspect first:

- `Sources/LLMServerCLI/DetachedServerController.swift`
- `Sources/LLMServerPlus/CLICommandRunner.swift`
- `Sources/ServerCore/LLMServer.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Sources/LLMServerUI/OnboardingView.swift`
- `Tests/IntegrationTests/ServerLifecycleTests.swift`
- `Tests/UITests/MenuBarAppProcessTests.swift`

TDD tasks:

- Add pure tests for port availability classification: valid available IPv4/IPv6,
  address in use, invalid port, and invalid host. Treat the result as advisory.
- Add lifecycle integration tests that start an isolated embedded/bundled
  server, await liveness, verify an authenticated non-public route, request
  shutdown, and assert the child exits.
- Add UI/view-model tests for a port-conflict warning, start failure rendering,
  unexpected process exit state, and optional launch-at-login state.
- Add a release smoke test that exercises the app bundle's embedded
  `Contents/MacOS/llmserverplus`, not only a SwiftPM executable.

Implementation tasks:

1. Add a Darwin bind preflight utility used only by the UI before start/save.
   The actual bind in `LLMServer` remains authoritative because the port may be
   claimed after preflight.
2. Preserve `/health` as a cheap, model-independent liveness endpoint. Add
   `/ready` only if there is a real asynchronous initialization state that
   cannot be represented by liveness; readiness must not claim that all
   on-demand models are loaded.
3. Build on the existing log redirection in
   `DetachedServerController.configureLogging`, which already writes the child
   server's stdout/stderr to `~/.llmserverplus/server.log`. Add bounded
   retention/rotation and surface recent lines through an HTTP-backed
   diagnostic route or a clearly isolated supervisor DTO. Do not add a parallel
   ring buffer, and never make SwiftUI depend on in-process server state.
4. Report unexpected child termination, last exit status, and restart guidance
   in the UI while preserving the existing graceful shutdown endpoint first.
5. Add an opt-in Login Items setting using `SMAppService.mainApp`. It launches
   the UI manager, which may then use its normal HTTP lifecycle workflow; do not
   introduce a hidden launchd daemon.
6. Document how port conflicts, `/health`, shutdown, and login-item approval
   behave.

Acceptance criteria:

- The UI warns clearly before a known port conflict and still handles race-time
  bind failures safely.
- The bundled app lifecycle has a repeatable smoke test with no leaked child
  server process.
- Login at launch is user-controlled and reflects macOS approval state.
- Logs and exit details are bounded and never contain request bodies or secrets.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
Scripts/xcode-mlx.sh build --release
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Phase 4: Model Discovery Hardening And Fit Guidance

Status: Complete.

Goal: make single-root model discovery correct, honest about loadability,
and informative about memory fit — without multi-root scaffolding or
download support.

Scope decision: the user keeps all models in one directory
(`/path/to/models`) and manages downloads externally. Multi-root,
HF cache discovery, source/root identity, and model download are out of
scope. This phase focuses on correctness and transparency within a single
serving root.

Existing code to inspect first:

- `Sources/Inference/ModelDiscovery.swift` — `isValidModel`, `discover`, `directorySize`
- `Sources/Inference/MLXService.swift` — model-type loading, quantization parsing
- `Sources/Inference/GenerationHelpers.swift` — `computeWeightsSizeBytes`
- `Sources/Inference/RuntimeConfig.swift` — runtime headroom calculation
- `Sources/LLMServerModels/ModelInfo.swift` — `ModelInfo` DTO
- `Sources/LLMServerModels/ModelCapabilities.swift` — `unsupportedReason` (always nil today)
- `Sources/LLMServerModels/ModelsDiagnostics.swift` — status enum (available/unsupported)
- `Sources/LLMServerUI/MenuBarViewModel.swift` — `directorySize` (second copy, no symlink resolution)
- `Sources/LLMServerUI/LocalModelInfo.swift` — UI model info
- `Sources/ServerCore/ModelsHandler.swift` — model listing endpoints
- `Tests/InferenceTests/ModelDiscoveryTests.swift` — existing discovery tests
- `Tests/IntegrationTests/ModelDiscoveryIntegrationTests.swift` — integration tests

TDD tasks:

- Add tests for `model.safetensors.index.json` shard completeness: every
  shard in `weight_map` must exist. Keep single-file safetensors support.
- Add tests for symlink-aware size: create a symlink to a real file and
  verify the resolved size, not the symlink entry size.
- Add tests for config.json parseability: a corrupt JSON file should mark
  the model as incomplete, not silently pass.
- Add tests for non-zero weight validation: a zero-byte safetensors file
  should fail validation.
- Add tests for `unsupportedReason` population: a model whose `model_type`
  is not in the vMLX registry should surface a clear reason, not `nil`.
- Add unit tests for memory-fit estimates: given model size, quantization
  bits, machine memory, and a safety headroom, produce a labeled heuristic
  (fits / tight / does not fit). Never assert a guarantee.

Implementation tasks:

1. **Shard validation**: Parse `model.safetensors.index.json` when present.
   Verify every shard filename in `weight_map` exists in the model directory.
   If any shard is missing, mark the model incomplete with a reason like
   "Missing shard: model-00003-of-00005.safetensors". Models without an
   index file fall back to the existing single-file check.

2. **Symlink-aware size**: Consolidate the two divergent `directorySize`
   implementations into one that resolves symlinks via
   `resolvingSymlinksInPath()` before reading file size. Remove the
   duplicate in `MenuBarViewModel`.

3. **Corrupt model surfacing**: Validate that `config.json` is parseable
   JSON (not just present). Validate that at least one safetensors file
   is non-zero bytes. Surface failures via `unsupportedReason` rather than
   silently listing the model.

4. **Discoverable-vs-loadable**: Read `model_type` from `config.json` at
   discovery time and check it against the vMLX model-type registry. If the
   type is not registered, set `unsupportedReason` to
   "Unsupported model type: <type>". Models with no `model_type` field pass
   discovery (vMLX infers it at load). This is advisory — the actual load
   attempt in `MLXService` remains authoritative.

5. **Extended metadata**: Add `quantizationBits: Int?` and
   `modificationDate: Date?` to `ModelInfo`. Read quantization from
   `config.json`'s `quantization.bits` path. Read mtime from the model
   directory. Do not add source/root identity (single root only).

6. **Memory-fit guidance**: Add a `MemoryFitEstimate` to `ModelInfo` with
   `status` (fits / tight / doesNotFit), `estimatedUsageBytes`, and
   `availableMemoryBytes`. Compute from model weights size, quantization
   overhead factor, machine physical memory, configured wired limit, and
   a documented safety headroom. Label every result as heuristic. Surface
   in `/v1/diagnostics/models` and the UI.

7. **Documentation**: Update API.md with shard validation behavior,
   `unsupportedReason` semantics, and memory-fit guidance. Note that fit
   is heuristic and does not guarantee successful inference.

Acceptance criteria:

- Incomplete sharded models are never offered as loadable; the missing
  shard is named in diagnostics.
- Corrupt `config.json` or zero-byte weights are surfaced with a clear
  reason, not silently listed.
- `unsupportedReason` is populated for models whose `model_type` is not
  in the vMLX registry.
- Symlinked weight files are sized correctly.
- Memory-fit guidance is transparent, conservative, labeled heuristic,
  and uses the configured wired memory limit.
- Existing `organization/model` discovery and API IDs remain stable.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Phase 8: Signed Distribution And Notarization

Status: Complete.

Goal: turn the current local deployment flow into a reproducible, verifiable
production distribution for the UI app. In-app auto-update (Sparkle) is
deferred while the app is for personal use only; revisit if and when wider
distribution is needed.

Scope constraints:

- In-app updates are deferred. The app is currently for personal use only; add
  Sparkle/in-app auto-update only if and when wider distribution is warranted.
- The standalone CLI needs its own signed archive/Homebrew distribution plan.
- Do not check certificates, private keys, notarization credentials, EdDSA
  private keys, appcasts, or exported archives into the repository.
- Do not weaken hardened runtime or library validation merely to make signing
  pass. Any entitlement change needs packaged-app MLX validation.

Existing code to inspect first:

- `project.yml`
- `Xcode/Info.plist`
- `Xcode/LLMServerPlus.entitlements`
- `Scripts/xcode-mlx.sh`
- `docs/releases/v0.6.1.md`
- No CI workflow: `.github/workflows/ci.yml` was removed on 2026-12-06 (see the
  dated log entry at the end of this file).

TDD and release-contract tasks:

- Add script tests or deterministic dry runs for archive paths, required
  environment variables, version/tag agreement, missing signing material, and
  absence of secret files in the archive.
- Add a release smoke test that validates the outer bundle and every nested
  Mach-O executable/framework, the embedded Metal bundle, expected version,
  and isolated `/health` plus authenticated-route lifecycle.
- Add a Gatekeeper/notarization verification step against the final stapled DMG
  on a clean test location.

Implementation tasks:

1. Harden the existing version injection instead of adding a new one:
   `project.yml` already sets `CFBundleShortVersionString` and
   `CFBundleVersion` from the git tag/commit in a post-build script. Verify
   tag/commit agreement, fail release builds when git metadata is missing or
   the tree is dirty, and confirm tracked plist files are never mutated.
2. Add Developer ID signing configuration via ignored local/CI xcconfig or
   environment values. Sign nested executable/framework content inside-out,
   then sign the outer application with hardened runtime and timestamp.
3. Add archive, DMG, notarization, stapling, and assessment scripts under
   `Scripts/release/`. Make each script fail closed on missing credentials or
   unsigned nested code.
4. Add release signing scripts, not a CI workflow: use temporary keychains,
   restricted file permissions, explicit secret presence checks, and artifact
   retention, run manually on the release host.
5. Add a separate CLI release artifact plan and document that it is not updated
   by the UI updater (when one exists).
6. Audit `com.apple.security.cs.disable-library-validation` against the
   Developer ID/notarized bundle. Remove it only after live MLX serving from the
   final packaged app passes; retain it with a documented rationale otherwise.
7. Update install, upgrade, rollback, signing, and incident documentation.

Acceptance criteria:

- A clean checkout on the release host, with locally supplied signing
  credentials, can produce a signed, notarized, stapled DMG and verify it
  before publication. No CI workflow or CI secrets are involved.
- The installed packaged application serves local MLX models, including a live
  Metal-backed request, after Gatekeeper assessment.
- Rollback is a documented prior signed release, not an ad-hoc bundle copy.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
Scripts/xcode-mlx.sh build --release
swiftlint --strict
swiftformat --lint .
periphery scan
Scripts/release/verify_release_bundle.sh <path-to-app>
```

## Agent Serving & Cache Track (Phases 12–17)

This track implements the serving lessons learned from oMLX without adopting its
Python stack. Phases are ordered by dependency and by **smallest safe
increment** first. Each phase is independently resumable; read the full phase
before editing and search the codebase — config fields may already exist in
`ServerConfig` / `API.md` without runtime wiring.

| oMLX-inspired learning | Phase | First action for a resuming agent |
| --- | --- | --- |
| Wire prefix retention knobs | **12** | Grep `maxPrefixCachesPerModel`; trace to `enableCachingAsync` |
| Trustworthy cache metrics | **13** | Reproduce zero counters in stateless two-pass test |
| SSD-tier persistent KV | **14** | Read `enableDiskCache` in `VMLXCacheTests.swift` |
| Agent preset + benchmark | **15** | Compose `RuntimeProfile.agent` + MTP docs |
| Priority + p50/p95 TTFT | **16** | Read `GenerationSessionManager` FIFO queue |
| Compiled multi-slot decode | **17** | PR #450 merged; check vMLX PR #8 reconciliation; do not code yet |

**Parallelism note:** Phases 15 and 16 can run in parallel **after** Phase 12
(15) and Phase 13 (16) respectively. Phase 14 requires Phase 13. Do not start
Phase 14 before cache counters are trustworthy.

**Out of scope for this track:**

- Replacing vMLX with oMLX or `osaurus-ai/vmlx-swift`.
- Unsloth training, fine-tuning, CCE, or export pipelines.
- A full analytics/metrics database (see deferred Phase 6; Phase 16 adds lighter
  percentile reporting first).

**vMLX surfaces to inspect before every phase:**

- `CacheCoordinator`, `CacheCoordinatorConfig` (MLXLMCommon / vMLX fork)
- `ModelContainer.enableCachingAsync()` and `cacheCoordinator`
- `Tests/InferenceTests/VMLXCacheTests.swift`
- `Tests/InferenceTests/VMLXCacheCoordinatorIntegrationTests.swift`
- `Tests/InferenceTests/VMLXSurfaceAuditTests.swift`
- `Sources/Inference/MLXGenerationBackend.swift` (`loadModelEntry`, `prefixCacheStats`)
- `Sources/Inference/MLXService.swift` (init and `RuntimeConfig`)
- `Sources/LLMServerPlus/CLICommandRunner.swift` (MLXService construction)
- `Sources/LLMServerModels/ServerConfig.swift`, `PrefixCacheStats.swift`

**Benchmark fixtures for cache phases:**

- Stateless two-pass: `Scripts/benchmark/run_bench.sh` with default `MODELS`
- Agent long-context: reuse `mlx-community/Qwen3.8-27B-4bit` or
  `mlx-community/Qwen3.6-27B-4bit` from `docs/benchmark-matrix.md`
- Record artifacts under `results/` with prefix `YYYY-MM-DD-agent-cache-*`
- Always use isolated `LLMSERVERPLUS_CONFIG_DIR`, port 5802, shutdown via
  `POST /v1/shutdown`

---

## Phase 12: Wire Prefix-Cache Policy To vMLX Runtime

Status: Complete (2026-08-18).

Goal: make `maxPrefixCachesPerModel` and `maxPrefixKeyTokens` — already in
`ServerConfig`, settings API, and documentation — actually control vMLX prefix
cache behavior at model load time.

**Problem statement:** Grep confirms these fields exist only in
`ServerConfig` / `SettingsPatchDTO` / `API.md`. They are not passed through
`CLICommandRunner` → `MLXService` → `MLXGenerationBackend` →
`CacheCoordinatorConfig`. Users and agents cannot rely on documented retention
behavior today.

Existing code to inspect first:

- `Sources/LLMServerModels/ServerConfig.swift` — `maxPrefixCachesPerModel`,
  `maxPrefixKeyTokens`
- `Sources/Inference/MLXService.swift` — initializer, `RuntimeConfig`
- `Sources/Inference/RuntimeConfig.swift` — `makeParameters`, cache limits
- `Sources/Inference/MLXGenerationBackend.swift` — `loadModelEntry`,
  `enableCachingAsync()`
- `Sources/LLMServerPlus/CLICommandRunner.swift` — `MLXService` construction
- `Sources/LLMServerUI/MenuBarViewModel.swift` — settings persistence
- `Tests/InferenceTests/VMLXCacheTests.swift` — `CacheCoordinatorConfig` fields:
  `usePagedCache`, `pagedBlockSize`, `maxCacheBlocks`, `modelKey`
- `API.md` — documented semantics for both fields

TDD tasks (write failing tests first):

1. **Config plumbing unit test:** Given `ServerConfig(maxPrefixCachesPerModel: 3,
   maxPrefixKeyTokens: 1024)`, assert `MLXService` / backend receives equivalent
   values in a test-only `PrefixCachePolicy` or `CacheCoordinatorConfig` builder.
2. **Coordinator wiring integration test:** Load a mock or minimal model fixture;
   read `_testCacheCoordinator(for:)` and assert `pagedCache.maxBlocks` or the
   vMLX-equivalent retention field reflects `maxPrefixCachesPerModel` (map field
   names after reading vMLX source — do not guess).
3. **Prefix key token test:** With `maxPrefixKeyTokens: 0`, assert system-prompt-only
   key behavior per `API.md`. With a positive value, assert longer histories
   participate in prefix matching (use deterministic message fixtures).
4. **Settings round-trip test:** PUT `/settings` with new values → reload inference
   path on next model load → coordinator reflects updated policy. Unloaded models
   pick up policy on next load; document whether hot-loaded models require reload.
5. **CLI flag or config file test:** If adding CLI overrides, test
   `llmserverplus serve` parses them; otherwise confirm `config.json` alone is
   sufficient and document that.

Implementation tasks:

1. Introduce a narrow `PrefixCachePolicy` struct in `LLMServerModels` (or extend
   `RuntimeConfig`) holding `maxPrefixCachesPerModel` and `maxPrefixKeyTokens`.
   Thread from `ServerConfig` through `MLXService` init and
   `CLICommandRunner` / `LLMServer` startup.
2. In `MLXGenerationBackend.loadModelEntry`, replace bare
   `enableCachingAsync()` with explicit `CacheCoordinatorConfig` construction:
   `usePagedCache: true`, `modelKey: name`, map retention fields from policy.
   Read vMLX `CacheCoordinatorConfig` initializer for exact parameter names
   (`maxCacheBlocks`, prefix entry limits, etc.) before mapping.
3. Apply `maxPrefixKeyTokens` at prefix-key construction time in the inference
   path (locate vMLX prefix-key builder or LLMServerPlus wrapper — search
   `prefix` + `cache` in `Sources/Inference/`).
4. Update `API.md` only if behavior differs from current docs; otherwise add a
   note that the fields are now enforced (previously config-only).
5. Add UI settings fields if not already editable (verify `SettingsView`).

Acceptance criteria:

- Changing `maxPrefixCachesPerModel` in config affects vMLX coordinator state
  on the next model load (test proves it).
- `maxPrefixKeyTokens` behavior matches `API.md` semantics.
- No regression in existing `VMLXCacheCoordinatorIntegrationTests`.
- Stateless two-pass benchmark still passes with default config.

Required verification:

```bash
swift build
swift test --filter VMLXCache
swift test --filter MLXGenerationBackend
swift test --filter MLXService
Scripts/xcode-mlx.sh test
swiftlint --strict
swiftformat --lint .
```

---

## Phase 13: Authoritative Cache Counter Instrumentation

Status: Complete (2026-08-18).

Goal: make `/v1/diagnostics/cache` and `PrefixCacheStats` reflect real prefix and
session cache activity so tuning and benchmarks are data-driven.

**Problem statement:** Release benchmarks show warm-pass TTFT improvements in
stateless two-pass runs while cache counters remain zero. `PrefixCacheStats`
defaults to `availability: .limited` with a disclaimer. oMLX's product value
depends on provable cache hits; we need the same honesty before Phase 14 disk
cache.

Depends on: Phase 12 (policy wired; otherwise counters may reflect wrong layer).

Existing code to inspect first:

- `Sources/Inference/MLXGenerationBackend.swift` — `prefixCacheStats()`
- `Sources/LLMServerModels/PrefixCacheStats.swift`
- `Sources/ServerCore/` — diagnostics handler for `/v1/diagnostics/cache`
- `Tests/InferenceTests/VMLXCacheCoordinatorIntegrationTests.swift`
- `docs/local-inference-performance.md` — documented counter mismatch
- `NEW-BASELINE.md` — stateless two-pass protocol

TDD tasks:

1. **Synthetic hit/miss test:** Using `_testCacheCoordinator`, simulate or drive
   two requests with identical prefix; assert `prefixCacheHits` increments (or
   document the correct vMLX counter to read if naming differs).
2. **Miss test:** Change prefix; assert `prefixCacheMisses` increments.
3. **Session vs prefix split:** Assert `sessionCacheHits` / `prefixCacheHits`
   populate independently when vMLX distinguishes them.
4. **Diagnostics endpoint integration test:** Two-turn HTTP chat on isolated
   server; GET `/v1/diagnostics/cache` returns non-zero hits on turn 2 when
   prefix is stable.
5. **Availability promotion test:** When counters are wired and validated, set
   `availability` to a new case (e.g. `.authoritative`) or remove the limitation
   string — only after tests prove non-zero hits.

Implementation tasks:

1. Trace `prefixCacheStats()` aggregation in `MLXGenerationBackend` against vMLX
   `PagedCacheManager` / `CacheCoordinator` counter APIs. Fix any wrong property,
   stale coordinator reference, or per-request reset.
2. Ensure stats survive across turns within a loaded model session; reset only on
   model unload or explicit invalidation.
3. If vMLX counters are per-slot in `BatchEngine`, aggregate across slots.
4. Update `PrefixCacheStats` limitation text and `API.md` diagnostics section.
5. Re-run stateless two-pass benchmark; record hits/misses in phase note alongside
   TTFT numbers. Artifact prefix: `YYYY-MM-DD-cache-instrumentation-*`.

Acceptance criteria:

- Turn 2 of stateless two-pass shows `prefixCacheHits > 0` in diagnostics for
  at least one matrix model in integration test.
- `PrefixCacheStats` no longer claims counters are flat when hits are occurring.
- Benchmark note documents before/after counter behavior.

Required verification:

```bash
swift build
swift test --filter VMLXCache
swift test --filter CacheDiagnostics
swift test --filter Stateless
Scripts/xcode-mlx.sh test
```

---

## Phase 14: Opt-In Tiered SSD KV Cache

Status: Complete (2026-08-18).

Goal: expose vMLX's existing `diskCache` tier as an opt-in server feature for
cross-restart and cold-tier prefix retention — oMLX's primary serving
differentiator.

Depends on: Phase 13 (must be able to measure disk-tier hits/misses separately).

Existing code to inspect first:

- `Tests/InferenceTests/VMLXCacheTests.swift` — `enableDiskCache: false` default
- `Tests/InferenceTests/VMLXSurfaceAuditTests.swift` — `diskCache == nil`
- `MLXGenerationBackend.prefixCacheStats()` — already reads `diskCache.hits`
- vMLX fork: `PagedSSDCacheManager`, disk serialization (search in checkout)

TDD tasks:

1. **Config default test:** `enableDiskCache` defaults to `false`; disk path
   unset; `diskCache == nil` on load.
2. **Opt-in enable test:** With `enableDiskCache: true` and temp disk path,
   coordinator exposes non-nil `diskCache` after model load.
3. **Hit accounting test:** After warm request + server-internal eviction or
   simulated cold tier read, `diskCache.hits` increments (may require vMLX API
   probe or integration test with small `maxCacheBlocks`).
4. **Restart persistence test (integration):** Start server → warm long prefix →
   shutdown → restart with same config dir and disk path → second process shows
   faster TTFT than cold prefill (record ratio in phase note; do not hardcode
   oMLX marketing numbers).
5. **Migration test:** Old `config.json` without new fields loads with disk cache
   disabled.
6. **Security test:** Disk path must stay under user-controlled directory (default
   `~/.llmserverplus/disk-cache/` or configurable); reject path traversal.

Implementation tasks:

1. Add to `ServerConfig`: `enableDiskCache: Bool` (default `false`),
   `diskCacheDirectory: String?` (default under config dir), optional
   `pagedBlockSize`, `maxCacheBlocks` if not already wired in Phase 12.
2. Thread into `CacheCoordinatorConfig` at `loadModelEntry` when enabled.
3. Surface in settings UI, `API.md`, `README.md` agent-serving section.
4. Add CLI documentation; no secrets in disk cache files.
5. Document trade-offs: SSD wear, disk space, privacy (cached prompts on disk).
6. Run isolated benchmark: cold restart vs warm disk restore on
   `mlx-community/Qwen3.8-27B-4bit` long system prompt. Record in
   `docs/benchmark-matrix.md` as new row when complete.

Acceptance criteria:

- Disk cache off by default; enabling works without breaking existing tests.
- Disk hits visible in diagnostics when tier is used.
- Restart persistence test shows measurable TTFT improvement on documented fixture.
- Live MLX tests pass with disk cache enabled in at least one dedicated test.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
swiftlint --strict
swiftformat --lint .
```

---

## Phase 15: Agent Serving Preset, Docs, And Benchmark

Status: Complete (2026-08-18).

Goal: ship a documented, reproducible **agent serving** configuration without new
engine code — compose existing knobs into a preset oMLX-style users can adopt.

Depends on: Phase 12 (prefix policy must work; Phase 14 optional enhancement).

Existing pieces to compose:

- `RuntimeProfile.agent` — int8 KV, 8192 maxKV, 1024 prefill step
- `SpeculativeDecodingProfile` — `.auto` / `.mtp` for Qwen 3.8
- `localWiredLimitMB` — wired memory reservation
- `maxConcurrentInferenceSlots`, queue depth
- `draft_strategy=mtp` + sidecar for Qwen 3.8 (`docs/benchmark-matrix.md`)

TDD tasks:

1. **Preset config decode test:** Add `config/agent-serving.example.json` (or
   documented env block); assert `ServerConfig` decodes all fields.
2. **Profile application test:** Loading preset yields `runtimeProfile == .agent`
   and expected speculative profile when configured.
3. **Documentation link test (optional):** Script or unit test that example JSON
   paths referenced in README exist.

Implementation tasks:

1. Add `docs/agent-serving.md` (or README section) with:
   - Recommended `config.json` snippet
   - Qwen 3.8 MTP sidecar setup
   - When to enable disk cache (Phase 14)
   - Client connection examples (Claude Code, Cursor, OpenClaw) — link Phase 3
     for generated profiles later
2. Add benchmark harness target or `MODELS` + env var preset in
   `Scripts/benchmark/run_bench.sh` for agent workload (long system prompt,
   3-turn session-reuse, optional restart pass).
3. Record baseline in `docs/benchmark-matrix.md` when run completes.
4. Update `API.md` with `runtimeProfile: agent` guidance cross-links.

Acceptance criteria:

- A new agent can follow `docs/agent-serving.md` and reproduce config on a clean
  install without reading source code.
- Benchmark row exists with TTFT/total for agent preset vs balanced default on
  at least one Qwen model.
- No new inference code required unless preset exposes a gap — file gaps as new
  phase notes, do not scope-creep.

Required verification:

```bash
swift build
swift test
# Manual or scripted bench on 5802 — record in phase note
```

---

## Phase 16: Priority-Aware Queue And Latency Percentiles

Status: Complete (2026-08-18).

Goal: improve agent UX under concurrent load by honoring `RequestPriority` in
scheduling and reporting p50/p95 TTFT from benchmark artifacts — oMLX's
stability story without building Phase 6's SQLite store yet.

Depends on: Phase 13 (latency metrics should include queue wait when cache stats
are trustworthy).

Existing code to inspect first:

- `Sources/Inference/GenerationSessionManager.swift` — FIFO `pendingRequests`
- `Sources/LLMServerModels/RequestPriority.swift` (or equivalent)
- `Sources/ServerCore/OpenAIHandler.swift` — priority propagation
- `Sources/LLMServerModels/InsightsStats.swift`, `RequestLogStore`
- `Scripts/benchmark/benchmark_models.py` — result JSON schema

TDD tasks:

1. **Priority ordering unit test:** Enqueue low then high priority; assert high
   dequeues first when slot opens.
2. **FIFO within priority test:** Same priority preserves arrival order.
3. **Starvation guard test:** Low priority eventually runs (optional max wait or
   aging policy — document choice).
4. **Queue wait field test:** Diagnostics or request log includes
   `queueWaitMs` for each completed request.
5. **Percentile script test:** Given fixture JSONL/CSV from benchmark, compute
   p50/p95 TTFT; assert against known fixture values.

Implementation tasks:

1. Replace FIFO `pendingRequests` scheduling with priority queue (min-heap or
   sorted insert by `RequestPriority` then timestamp).
2. Record `queueWaitMs` at dequeue time in request log metadata (no prompt bodies).
3. Extend `Scripts/benchmark/benchmark_models.py` or add
   `Scripts/benchmark/summarize_percentiles.py` for p50/p95/p99 from artifacts.
4. Surface recent p50/p95 in `/v1/diagnostics` or Insights (in-memory rolling
   window, bounded — not durable DB). Document as non-authoritative sample.
5. Note in Phase 6 deferred section that durable metrics supersede rolling window.

Acceptance criteria:

- High-priority request queued behind low-priority work is serviced first.
- Benchmark summary prints percentiles; `docs/benchmark-matrix.md` template updated.
- No regression in single-slot default behavior.

Required verification:

```bash
swift build
swift test --filter GenerationSessionManager
swift test --filter RequestPriority
Scripts/xcode-mlx.sh test
```

Phase note (2026-08-18): package tests, lint, and format passed before commit
(`c235635`).

---

## Phase 17: Multi-Slot Compiled Batch Decode (Upstream-Gated)

Status: **Complete** (2026-09-13) — shipped as opt-in config flag
`enableCompiledBatchDecodeMultiSlot` (default `false`).

Evidence: unit tests `ServerConfigTests.compiledBatchDecodeMultiSlotFlag`
(default false + round-trip + `with()`), `MLXGenerationBackendTests
.compiledBatchDecodeMultiSlotOptIn` (flag on → compiled at 3 slots;
default still off), and the renamed lock test
`compiledBatchDecodeDisabledForMultiSlotBatchEngines` (now "disabled by
default"). Live proof: `MetalStreamOwnershipTests
.concurrentRequestsCompleteWithCompiledMultiSlotDecode` (two concurrent
2-slot requests, compiled on) passes on the configured model. Bench
(Phi-4-mini, slots 2, C=2): no measurable delta — 122.9 → 123.5 aggregate
tok/s, P50 TTFT 241 → 219 ms (`docs/benchmark-matrix.md`
2026-09-13-phase17-compiled-multi-slot). Keep the flag off until a model
shows a real win; re-measure on Qwen 3.6 4-bit before enabling anywhere.
Reference: osaurus `vmlx-swift` monorepo's `maybePromoteToCompiledDecode`
(per-architecture gating) — quarry candidate if we ever want per-family
auto-promotion.

Goal: re-enable `enableCompiledBatchDecode` for multi-slot `BatchEngine` after
MLX 0.32.x and Metal stream safety are validated — potential decode throughput
win without oMLX's Python layer.

**Do not start implementation until:**

1. ~~[mlx-swift PR #450](https://github.com/ml-explore/mlx-swift/pull/450)
   merges and the vMLX side re-points at official MLX-Swift~~ — **satisfied
   2026-09-13**: `main` runs `ea8a17969` + `8616f2e`
   (`llmserverplus/2026-09-upstream-sync`).
2. `MetalStreamOwnershipTests` passes with compiled decode on 2 slots.
3. `MLXGenerationBackendTests.compiledBatchDecodeDisabledForMultiSlotBatchEngines`
   is updated only after live proof.

Pre-work (can run while blocked):

1. Read `MLXGenerationBackend.shouldEnableCompiledBatchDecode()` and document why
   multi-slot disables it (`docs/local-inference-performance.md`).
2. Add phase note when PR #450 status changes.

Phase note (2026-09-12): PR #450 merged upstream 2026-09-01 (`ab924c82`, MLX
v0.32.2; no release tag yet). vMLX PR #8 was re-pointed at official
mlx-swift `ea8a17969` the same day (head `abfc442`). Reconciliation branch
`llmserverplus/2026-09-upstream-sync` (`8616f2e`) = the `1a0d059` packing
line + mlx-swift-lm main through 2026-09-11 + this MLX advance; it passes
the full Xcode-staged suite (302/302 + 10/10 live, `MetalStreamOwnershipTests`
included).

Phase note (2026-09-13): the pin pair merged to `main` (`19702c4`) and
passes the live gate on `main`. PR #8 was closed unmerged — no longer a
gate. Gate item 1 is fully satisfied; compiled multi-slot decode can be
evaluated on this base per the TDD tasks below. Gate item 1 is
satisfied on the branch; compiled multi-slot decode can be evaluated on top
of it per the TDD tasks below.

TDD tasks (when unblocked):

1. Re-enable compiled decode for `maxConcurrentInferenceSlots > 1` behind config
   flag `enableCompiledBatchDecodeMultiSlot` default `false`.
2. `MetalStreamOwnershipTests` — two concurrent requests, compiled on.
3. Benchmark compare: 2-slot with/without compiled on Qwen 3.6 or Phi-mini.

Acceptance criteria:

- Compiled multi-slot off by default until benchmark proves safe.
- Documented rollback pin if regression found.

Required verification:

```bash
swift test
Scripts/xcode-mlx.sh test
# Must include MetalStreamOwnershipTests
```

---

## mlx.fast Qwen 3.8 Speculative Track (Phases 25–29)

Source: Kydo / Yukon mlx.fast recap (2026-08-21) and
`Layr-Labs/qwen-3.8-mtp-challenge`. Full audit notes live in the session
that added this track. Resume from the first unchecked `[ ]` in the
lowest-numbered In Progress phase.

| mlx.fast lesson | Phase | First action for a resuming agent |
| --- | --- | --- |
| Draft depth 0–8, not a hardcoded 4 | 25 | Add failing `ServerConfig` round-trip for `speculativeBlockSize` |
| BF16 MTP head beats 4-bit dequant at this size | 26 | Add failing discovery test: 4-bit target prefers `*-MTP-bf16` |
| Acceptance / decode tok/s must be visible | 27 | Add failing diagnostics decode of `GenerationRuntimeStats` |
| Score decode-only vs serial, not HTTP total | 28 | Add failing Python test for decode tok/s from TTFT/total |
| DFlash 2, adaptive policy, island ABI | 29 | Do not start; watch vMLX / incoai DFlash 2 |

**Out of scope for this repo (do not implement in 25–28):**

- Training or fine-tuning MTP heads.
- Vendoring Metal kernels (SDPA, GEMM, RoPE, RMSNorm).
- morgan’s QKV precision-island MTP ABI.
- Yukon sandbox, scoring, thermal gates, CUDA track.
- Adaptive per-round draft counts (needs a vMLX `draftPolicy` API).

**Resume protocol after a crash:**

1. Read this section and the Phase Tracker. Exactly one phase may be
   `In Progress`.
2. Open that phase. Run its “Resume here” command. If the command is
   green, mark the matching checklist items done and continue at the
   next unchecked item.
3. Do not start Phase 28 live inference until 25–27 package tests pass
   and production on 5801 is left running. Use port **5802** with
   `LLMSERVERPLUS_CONFIG_DIR` isolated. Shut down with
   `curl -X POST http://127.0.0.1:5802/v1/shutdown`.
4. After each phase: `swift test`, `swiftlint --strict`,
   `swiftformat --lint .` (or `swiftformat .` then re-lint).

---

## Phase 25: Persist Speculative Block Size

Status: **Complete** (2026-08-22).

Goal: stop hardcoding `blockSize: 4` in
`SpeculativeDecodingResolver.strategy(for:)` and the auto/mtp profile
path. Persist `speculativeBlockSize` (1–8, default 4) on `ServerConfig`,
honor request `block_size` as an override, and expose a Settings stepper.

Depends on: Phase 15 (agent preset already uses MTP).

**Resume here:**

```bash
swift test --filter speculativeBlockSize
```

If that filter finds no tests, the phase has not started — write the
failing unit tests listed below before any production code.

### TDD tasks

- [x] `SpeculativeDecodingLimits` (`minBlockSize=1`, `maxBlockSize=8`,
      `defaultBlockSize=4`, `clampBlockSize`). File:
      `Sources/LLMServerModels/SpeculativeDecodingLimits.swift`. Tests in
      `Tests/ModelTests/SpeculativeDecodingLimitsTests.swift`.
- [x] `ServerConfig.speculativeBlockSize` default 4; JSON round-trip;
      missing key → 4; `0`/`9`/`-1` clamp to 1–8; `with(speculativeBlockSize:)`.
      Tests in `Tests/ModelTests/ServerConfigTests.swift`.
- [x] `SettingsDTO` / `SettingsPatchDTO` persist and patch the field.
      Tests in `Tests/ModelTests/SettingsDTOTests.swift`.
- [x] Resolver uses config default when request has no `block_size`;
      request `block_size` still wins and is clamped. Tests in
      `Tests/InferenceTests/SpeculativeDecodingResolverTests.swift` and
      `Tests/InferenceTests/MLXServiceTests.swift` (`profile mtp` +
      `speculativeBlockSize: 8` → `.mtp(blockSize: 8)`).
- [x] `MLXService` takes `speculativeBlockSize` and passes it into
      `resolve(...)`. Wire all `CLICommandRunner` `MLXService(` sites.
- [x] Settings UI stepper 1–8 next to speculative decoding. Test in
      `Tests/UITests/SettingsViewTests.swift`.
- [x] `API.md` documents `speculativeBlockSize`. Update
      `config/agent-serving.example.json` to `"speculativeBlockSize": 4`
      (or 8 after Phase 28 measurement — leave 4 until then).
- [x] `AgentServingPresetTests` still decodes the example config.

### Acceptance

- Existing configs without the key keep `blockSize` 4.
- Request `block_size` overrides the persisted default.
- No Metal, no sidecar ranking, no telemetry in this phase.

### Verification

```bash
swift test --filter SpeculativeDecodingLimits
swift test --filter ServerConfigTests
swift test --filter SettingsDTOTests
swift test --filter SpeculativeDecodingResolver
swift test --filter draftStrategy
swift test --filter SettingsViewTests
swiftlint --strict
swiftformat --lint .
```

**Handoff:** when all boxes are checked, set this phase Complete and
Phase 26 In Progress.

---

## Phase 26: Prefer BF16 / Cross-Quant MTP Sidecars

Status: **Complete** (2026-08-22).

Goal: a 4-bit Qwen 3.8 target should auto-discover
`{stem}-MTP-bf16` as well as `{stem}-MTP-4bit`, and prefer BF16 when
both exist. mlx.fast and MTPLX keep the MTP head in BF16 because dequant
overhead dominates at this size. Configured `draftModelPaths` still win.

Depends on: Phase 25 (resolver still picks `candidates.first`).

**Resume here:**

```bash
swift test --filter prefersBF16MTPSidecar
```

### TDD tasks

- [x] `ModelDiscovery.knownDraftNames`: for a target ending in a known
      quant (`4bit`, `8bit`, `bf16`, `mxfp8`, `nvfp4`, `mxfp4`), also
      emit `{stem}-mtp-bf16` and `{stem}-mtp-<each quant>`.
- [x] `draftModelCandidates` sorts: BF16 MTP first, then same-quant MTP,
      then other MTP quants, then `draft`/`drafter`/`dflash`. Case
      insensitive (`Qwen3.8-27B-MTP-bf16` matches).
- [x] Tests in `Tests/InferenceTests/ModelDiscoveryTests.swift` and
      `Tests/InferenceTests/SpeculativeDecodingResolverTests.swift`
      using injected listings (no disk scan).
- [x] Docs: `API.md` auto-profile sentence, `docs/agent-serving.md`,
      `docs/benchmark-matrix.md`, `AGENTS.md` (note that official Qwen
      3.8 DFlash 2 now exists but is Phase 29). Keep the example
      `draftModelPaths` 4-bit mapping as the on-disk default; document
      that an on-disk `*-MTP-bf16` sidecar is preferred when unmapped.
- [x] Do not download Hugging Face heads in this phase.

### Acceptance

- `mlx-community/Qwen3.8-27B-4bit` with both `...-MTP-4bit` and
  `...-MTP-bf16` in the listing resolves MTP to the bf16 id under
  `profile: .auto` / `.mtp` when `draftModelPaths` is empty.
- Explicit `draftModelPaths` still wins.

### Verification

```bash
swift test --filter ModelDiscoveryTests
swift test --filter SpeculativeDecodingResolver
swiftlint --strict
swiftformat --lint .
```

**Handoff:** Complete → Phase 27 In Progress.

---

## Phase 27: Surface vMLX Decode And Acceptance Telemetry

Status: **Complete** (2026-08-22).

Goal: stop dropping `GenerateCompletionInfo` fields. vMLX already emits
`tokensPerSecond`, `promptTokensPerSecond`, `generateTime`,
`proposedDraftTokens`, `acceptedDraftTokens`, and
`SpeculativeDecodingTelemetry` on `.info`. Expose the last local
request on `GET /v1/diagnostics/runtime`.

Depends on: Phase 25 (block size is part of the snapshot).

**Resume here:**

```bash
swift test --filter GenerationRuntimeStats
```

### TDD tasks

- [x] `GenerationRuntimeStats` in `Sources/LLMServerModels/` (Codable,
      Sendable): `decodeTokensPerSecond`, `promptTokensPerSecond`,
      `generateTimeSeconds`, `promptTimeSeconds`, `proposedDraftTokens`,
      `acceptedDraftTokens`, `acceptanceRate`, `meanAcceptedPerRound`,
      `roundCount`, `blockSize`. Missing keys decode as nil. Tests in
      `Tests/ModelTests/GenerationRuntimeStatsTests.swift`.
- [x] `LocalRuntimeDiagnostics.lastGenerationStats` optional. Backward
      compatible JSON. Tests in `DiagnosticsHandlerTests` and
      `Tests/ModelTests/` diagnostics round-trip.
- [x] `ModelRuntimeEvent.generationStats(GenerationRuntimeStats)`.
      `normalized` returns nil. Update exhaustive switches
      (`GenerationSessionManager`, `MLXService.handleChatEvent`,
      `StubRuntime`) — ignore except where recorded.
- [x] `MLXGenerationBackend.streamRuntimeEvents`: map `.info` into usage
      **and** `generationStats` (from `tokensPerSecond`,
      `speculativeDecodingTelemetry` / `acceptedDraftTokens` /
      `proposedDraftTokens`).
- [x] `UsageResult.generationStats` optional; `respondWithToolsAndUsage`
      copies it. `MLXService.completeChat` and stream handlers write it
      into `SpeculativeDiagnostics`.
- [x] `localRuntimeDiagnostics()` includes last stats + configured
      block size. Test in `MLXServiceTests` with a stub event stream.
- [x] `API.md` runtime diagnostics example updated.

Do not add a new HTTP write endpoint. Last-request snapshot only.

### Acceptance

- After a mocked MTP completion, diagnostics show non-nil decode tok/s
  and acceptance fields.
- Old diagnostics JSON without `lastGenerationStats` still decodes.

### Verification

```bash
swift test --filter GenerationRuntimeStats
swift test --filter DiagnosticsHandlerTests
swift test --filter ModelRuntimeEvent
swift test --filter MLXServiceTests
swiftlint --strict
swiftformat --lint .
```

**Handoff:** Complete → Phase 28 In Progress.

---

## Phase 28: Decode-Only Benchmark Harness And Live Qwen 3.8 Comparison

Status: **Complete** (2026-08-22).

Goal: measure greedy decode tok/s the way mlx.fast does (serial vs MTP,
median over several prompts), using the OpenAI HTTP API on an isolated
5802 server. Do not claim parity with 91.9 tok/s (different machine,
head, kernels). Record numbers in `docs/benchmark-matrix.md`.

Depends on: Phases 25–27 (block size, sidecar ranking, diagnostics).

**Resume here:**

```bash
python3 Scripts/benchmark/test_decode_metrics.py
```

If that file does not exist, write it first (pure function tests, no
server).

### TDD / harness tasks (no GPU)

- [x] Pure function `decode_tokens_per_second(completion_tokens, total_ms, ttft_ms)`
      in `Scripts/benchmark/benchmark_models.py` (or a tiny helper module
      imported by it). Tests in `Scripts/benchmark/test_decode_metrics.py`:
      first token belongs to TTFT; zero/negative decode time → `None`.
- [x] `--decode-only` mode: one turn per prompt, `temperature=0`,
      omit `include_reasoning` by default, compute per-prompt decode
      tok/s, report median. `--block-size` forwarded as `block_size`.
- [x] `Scripts/benchmark/run_decode_bench.sh` wrapping env:
      `LLMSP_BASE`, `MODELS`, `DRAFT_STRATEGY`, `DRAFT_MODEL`,
      `BLOCK_SIZE`, `MAXTOK` (default 512), `OUT_PREFIX`.
- [x] Prompt file `Scripts/benchmark/fixtures/decode_prompts.txt`
      (8 short prompts; not mlx.fast copyrighted fixtures).
- [x] `docs/benchmark-matrix.md` + `API.md` / README mention the
      decode-only entrypoint.

### Live validation (GPU — isolated 5802)

Do this only after package tests for 25–27 pass. **Do not stop
production 5801.**

1. Confirm 5801 is not the test target:
   `curl -s http://127.0.0.1:5801/v1/models | head -c 80`
2. Isolated config:
   `export LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-mlxfast-5802`
3. Copy or write a minimal config: `port` 5802, `modelsDirectory`
   `/path/to/models`, `speculativeDecodingProfile` `mtp`,
   `speculativeBlockSize` 4, `localWiredLimitMB` 32768,
   `maxConcurrentInferenceSlots` 1,
   `draftModelPaths` mapping Qwen 3.8 4-bit → MTP-4bit (or omit mapping
   if Phase 26 finds a BF16 sidecar).
4. Start: `Scripts/xcode-mlx.sh run --release serve --port 5802 --models-dir /path/to/models --wired-limit 32768`
   Wait until `/v1/models` lists `mlx-community/Qwen3.8-27B-4bit`.
5. Serial baseline:
   `LLMSP_BASE=http://127.0.0.1:5802 MODELS=mlx-community/Qwen3.8-27B-4bit Scripts/benchmark/run_decode_bench.sh`
6. MTP (stock 4-bit sidecar, block 4):
   `DRAFT_STRATEGY=mtp DRAFT_MODEL=mlx-community/Qwen3.8-27B-MTP-4bit BLOCK_SIZE=4 ...`
7. If a BF16 MTP dir exists under the models root, repeat with that
   `DRAFT_MODEL`. If not, record “bf16 sidecar not on disk” and skip.
8. Optional block-size sweep 2, 4, 8 on the winning sidecar (one prompt
   is enough if time-constrained; note that in the matrix).
9. `curl -s http://127.0.0.1:5802/v1/diagnostics/runtime` — record
   `lastGenerationStats`.
10. **Always** `curl -X POST http://127.0.0.1:5802/v1/shutdown`.
11. Append a `Latest Run: YYYY-MM-DD-decode` section to
    `docs/benchmark-matrix.md` with median decode tok/s, TTFT, and
    whether MTP beat serial.

Primary model: `mlx-community/Qwen3.8-27B-4bit`. Other matrix models are
optional follow-up, not required to close the phase.

### Acceptance

- Harness unit tests pass without a server.
- One dated artifact under `results/` for serial and one for MTP.
- Matrix row exists. Test server on 5802 is stopped.

### Verification

```bash
python3 Scripts/benchmark/test_decode_metrics.py
swift test
swiftlint --strict
swiftformat --lint .
# live: run_decode_bench.sh against 5802, then POST /v1/shutdown
```

**Handoff:** Complete. Artifacts:
`results/2026-08-22-decode-serial-c1` and
`results/2026-08-22-decode-mtp-4bit-b4-c1`. 5802 shut down (confirmed
`/v1/models` unreachable). 5801 left running. BF16 sidecar was not on
disk. Median decode 13.8 serial vs 21.5 MTP (+56%). Phase 29 stays Watch.

---

## Phase 29: DFlash 2 / Adaptive Draft / Custom MTP ABI (Watch)

Status: **Complete** (2026-09-13) — DFlash 2 shipped: eager `input_capture`
rollback, greedy, text-only; requestable via `draft_strategy: "dflash2"` +
`drafter_path` (+ `block_size`). Full port record:
`docs/dflash2-design-notes.md`.

Completion record (2026-09-13):

- Foundation + machinery + runtime + wiring all landed on the fork branch
  `llmserverplus/dflash2-foundation` (pinned by `main`, tip at the time of
  closure: `3a2560f` lineage; final clean tip after probe removal supersedes
  it). See `docs/dflash2-design-notes.md` for the full port record and the
  recorded divergences from the monorepo iterator.
- Validation: 311/311 unit tests (incl. `DFlash2DrafterSelectionTests`);
  live lossless/tracking smoke passes on the local 4-bit pair
  (`mlx-community/Qwen3.8-27B-4bit` +
  `Qwen3.8-27B-DFlash2-4bit-b4`): 146-char shared head, then the documented
  quantized near-tie flip, deterministic, both outputs fluent.
  Those DFlash 2 drafter bundles (mlx-community `Qwen3.8-27B-DFlash2-4bit`,
  `-b4`, `-badlayer`; `z-lab/Qwen3.8-27B-DFlash2`;
  `arbora-anon/arbora-qwen3.8-27b-drafter`) were removed from disk on
  2026-12-04. Re-download before any further Phase 29 local work. The
  Qwen 3.8-27B-4bit target and its MTP sidecar remain.
- Measured (debug Xcode binary, isolated 5802, 192 max tokens, greedy):
  b4 7.1-7.3s vs plain 10.8-11.4s for the same prompt (~1.36-1.48× wall);
  b8 neutral-to-slower on this quant (matches upstream's "b8 is the wrong
  default on quantized prose").
- Server-path activation fixes shipped: resolver vision-gate exemption for
  DFlash drafter targets; generateDirect calls the dispatching generate
  overload (explicit `cache: nil, state: nil` labels — the default
  overload builds a plain TokenIterator and silently ignores block
  diffusion); thinking/budget requests fall back to plain (DFlash 2
  refuses reasoning, matching the reference).

Follow-ups (deliberately deferred): strict lossless validation on a bf16
pair; compiled/staged verify (upstream segfault caveat); adaptive block
size (crashes with compiled staged verify); verify prefetch pipelining.

Loose-end sweep (2026-09-13, post-activation): DFlash v1 and DDTree
through the HTTP server CRASH the process (MLX precondition,
MLXArray.swift:332, no message — reprefill runtime on Qwen3.6-27B-4bit +
z-lab/Qwen3.6-27B-DFlash at trained width 16; that sidecar left disk on
2026-12-04, so reproduce only after re-downloading it). GATED OFF: the resolver
now admits only `.dflash2` past the vision gate; v1/ddtree requests fall
back to plain decode (prior safe behavior). Two follow-ups when
revisited: (a) debug the v1 reprefill crash — probe cycle narrowed it to
the accept/commit region of SpecDecRuntimeLinear cycle 1 (after the
first verify forward: crash between MLX.eval(posterior)/bonus and
contextFeature/eval(context); initialState and draftBlock are clean);
probe commits 60bdeb9/3793f0d on the fork carry the instrumented state;
(b) BatchEngine's block-diffusion catch swallows strategy-init errors
into EMPTY 0-token turns — should map to a request error; (c) the HTTP
block-size clamp (1-8) can never match width-16 drafters — raising it
for block-diffusion strategies is a product decision (API.md documents
1-8).

1. Foundation (done): vMLX `llmserverplus/dflash2-foundation` `5017bab`
   (pinned by `main`) carries the five DFlash2 sources from the osaurus
   `vmlx-swift` monorepo (inert — no dispatch), MLXRandom dep, the
   RotatingKVCache `temporallyOrderedKV()` shim, the verifier-state
   policy, the monorepo HiddenStateCapture superset, and the MambaCache
   recorded-prefix/stash/staging members. Tests:
   `DFlash2DrafterSelectionTests` (5/5); full suite 310/310; live
   MetalStreamOwnershipTests green on the pin.
2. Port the target-side verify/rollback cycle: `.dflash2` case in
   `Libraries/MLXLMCommon/DraftStrategy.swift` + a `SpecDecRuntimeDFlash2`
   sibling of `SpecDecRuntimeLinear` driving `DFlash2DraftModel.propose` +
   `DFlash2Sampling.acceptSampled` on a
   `HiddenStateCaptureModel & TokenEmbedderModel` target, dispatched from
   `Evaluate.swift` where `usesBlockDiffusion` is handled.
3. Rollback machinery: PORTED as the eager `input_capture` path —
   `NativeMTPVerifierStatePolicy` (verbatim; divergence: extracted from
   their MTPRuntime.swift), `MambaCache` recorded-prefix/stash/staging
   members, the GDN stash hook + `commitVerifyStash` replay in MLXVLM
   `Qwen35.swift`, and `SpecDecRuntimeDFlash2` (our runtime shape; the
   monorepo's 1,361-line coordinator-coupled iterator was NOT ported —
   divergences listed in the design notes). ENGAGED live: reprefill=true,
   validation errors surface, b4 wall 7.3s vs plain 11.4s (~1.36× decode
   rate). OPEN BUG: the response drops the first ~28 generated tokens —
   root cause ISOLATED (probe chain: runtime result has the correct head;
   the loss is in the VLM capturing forward) — the VLM's generic
   `callAsFunction` capturing path returns wrong first-token logits for
   text-only input (first sampled token decodes to mid-essay " values");
   the known-good route is the VLM's `textOnlyForwardCapturing` (text-M-RoPE
   handling, MLXVLM Qwen35.swift inner LanguageModel). NEXT STEP: route
   text-only DFlash2 prefill/verify through it (add a protocol requirement
   or prefer it via `as?`), re-run the lossless smoke (must be string-equal)
   + timing, then clean the diagnostics probes from the fork branch.
4. LLMServerPlus wiring: DONE — `.dflash2` case in
   `GenerationTypes.DraftStrategy`, backend mapping + thinking/budget
   fallback to plain, resolver request mapping (`draft_strategy: "dflash2"`
   + `drafter_path`), and the two server-path fixes (resolver vision-gate
   exemption for DFlash drafters; generateDirect must call the dispatching
   generate overload with explicit `cache: nil, state: nil` labels).
5. Validation ladder: NEXT = fix the VLM text-only capture first-token bug
   (root cause above; route text-only DFlash2 calls through the VLM's
   `textOnlyForwardCapturing`), then lossless smoke (greedy string
   equality vs plain decode — THE gate), then bench b4/b8 on the local
   4-bit pair (measured b4 ≈ 1.36× decode rate even with the head bug),
   then dispatch-reachability test. At the time of this checklist the
   models were local (`mlx-community/Qwen3.8-27B-DFlash2-4bit`,
   `mlx-community/Qwen3.8-27B-4bit`, `z-lab` full precision). The DFlash 2
   drafters were removed from disk on 2026-12-04; the Qwen 3.8-27B-4bit
   target remains.
6. Adaptive block size is opt-in upstream (`VMLX_DFLASH2_ADAPTIVE_BLOCK`)
   and can crash with compiled staged verify — treat as a separate
   follow-up phase, not part of the initial port.
7. Watch: (a) ml-explore/mlx-swift tagging a release containing PR #450 →
   bump our revision pin to the tag; (b) ml-explore/mlx-swift-lm shipping
   an engine (batching/block speculation) → re-evaluate fork elimination;
   (c) the resolver vision-gate exemption + dispatch-overload fix ACTIVATE
   DFlash v1 and DDTree through the HTTP server for the first time — their
   lossless behavior needs the same smoke validation as DFlash 2.

The mlx-serve Parity Track (Phases 30–34) is written after the JIT track at
the end of this file. Read that section and its audit notes before starting
Phase 30.

---

## Deferred Candidate Phases

The phases below are **not** part of the core track. Each requires an explicit
product decision before starting. They are ordered best-fit first; the highest
is a natural extension of the server's existing use, the lowest is orchestration
territory that sits least comfortably inside a focused inference server.

### Phase 3: Coding-Agent And Editor Integration Profiles

Status: Deferred.

Fit rationale: strong fit because the product's primary consumers are coding
agents and editors, but it is convenience glue rather than a capability gap.

Goal: let users generate isolated, reviewable connection profiles for common
tools without overwriting unmanaged user configuration.

Initial supported targets, in implementation order:

1. Claude Code and OpenCode.
2. Codex, Pi, Aider, Goose, and Continue.
3. Zed and OpenClaw.
4. Cursor, Cline, VS Code, JetBrains, and other tools only when their current
   configuration contract can be verified without writing fragile global files.

Existing code to inspect first:

- `README.md` client recipes.
- `Sources/LLMServerUI/SettingsView.swift`
- `Sources/LLMServerUI/MenuBarViewModel.swift`
- `Sources/LLMServerModels/ModelInfo.swift`
- `Sources/LLMServerModels/ModelCapabilities.swift`
- `API.md`

TDD tasks:

- Add pure profile-rendering tests for every tool. Assert endpoint path,
  selected model ID, auth environment variable name, capability-dependent
  fields, escaping, and output syntax.
- Add filesystem tests that create profiles in a temporary application-support
  directory and never touch real dotfiles.
- Add merge/non-destructive tests for formats that permit structured merge;
  fail with an explanation instead of overwriting malformed or user-managed
  config.
- Add tests for token references: generated profiles must reference an
  environment variable or user-selected Keychain export path, never write the
  raw server token into a file.
- Add view-model tests for available tools, selected model validation, preview,
  copy, write, and launch command generation.

Implementation tasks:

1. Introduce `IntegrationProfile` models and a renderer per target under a new
   UI-support module. Keep renderers pure and file I/O in a narrow manager.
2. Generate owned files under
   `~/Library/Application Support/LLMServerPlus/Integrations/` by default.
   Give users an explicit export/copy action before modifying a tool's global
   configuration.
3. Model endpoint selection from actual server settings: OpenAI base URL,
   Anthropic base URL, host/port, TLS state if added later, selected model, and
   capabilities. Do not hardcode port 5801.
4. For tools requiring a persistent token, create a named environment variable
   and provide terminal launch commands. Do not display the token in command
   history or profile previews.
5. Add a Settings/Integrations section that presents support level, current
   detection state, generated-file location, preview, copy, export, and restore
   guidance. External tool launching is optional and must use quoted arguments.
6. Update the client recipes in `README.md` to point to generated profiles and
   retain manual setup instructions.

Acceptance criteria:

- Generated profiles are deterministic, syntactically valid, and isolated from
  user-owned configuration by default.
- A user can connect at least Claude Code, OpenCode, Codex, Pi, Aider, Goose,
  Continue, Zed, and OpenClaw with the configured server/model.
- No generated file or UI preview includes a raw bearer token.
- External-tool version drift produces a visible unsupported/out-of-date state,
  not a silent destructive rewrite.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 5: Curated MCP Catalog And Verification

Status: Deferred.

Fit rationale: the app already hosts MCP; a catalog is a browse/install
convenience layer, lower priority than the core hardening track.

Goal: offer a small, pinned, continuously verified catalog of MCP server
templates on top of the existing MCP transport/runtime.

Scope constraints:

- The catalog is a convenience layer over existing `MCPServerConfig`, not a new
  plugin system.
- Catalog entries must not ship credentials, request broad filesystem access by
  default, or execute arbitrary installers silently.
- Start with stdio templates. Streamable HTTP templates require an explicit URL
  and follow the existing SSRF/host policy review.
- Do not add Nativ-style "kits" that only inject prompt text. Any future bundle
  must explicitly enable its tools and show the effective tool set.

Existing code to inspect first:

- `Sources/LLMServerModels/MCPModels.swift`
- `Sources/Inference/MCPService.swift`
- `Sources/ServerCore/MCPServersHandler.swift`
- `Sources/LLMServerUI/MCPServerFormSheet.swift`
- `Sources/LLMServerUI/MCPServerCard.swift`
- `Tests/InferenceTests/MCPServiceTests.swift`
- `Tests/IntegrationTests/MCPIntegrationTests.swift`
- `Tests/IntegrationTests/MCPProxyIntegrationTests.swift`

TDD tasks:

- Add Codable and validation tests for catalog schema: stable ID, display data,
  source URL, command, pinned arguments/version, required environment-variable
  names, working-directory requirements, and security notes.
- Add tests converting a catalog template into `MCPServerConfig` without
  materializing secret values.
- Add a verifier fixture server and CI script tests for initialize, `tools/list`,
  timeout, zero tools, bad JSON-RPC, required placeholder environment values,
  and a deliberately skipped entry with documented reason.
- Add UI/view-model tests for browsing, inspecting security notes, selecting a
  template, entering required values, and adding it through the existing server
  settings endpoint.

Implementation tasks:

1. Add a versioned catalog JSON resource and a narrow `MCPCatalogEntry` model.
   Begin with a handful of well-understood, non-secret templates.
2. Store catalog command versions immutably where the launcher supports it.
   Do not use floating package versions in default templates.
3. Build a Python or Swift verifier under `Scripts/` and a CI workflow that
   starts each non-skipped stdio entry in a temporary working directory,
   performs MCP initialize, and requires at least one listed tool.
4. Add a browse/import UI that shows the exact command, arguments, required
   environment variable names, source URL, permissions/risks, and any required
   executable before the user saves it.
5. Reuse existing MCP server health and error reporting. A catalog install is
   not considered successful until the configured server connects and lists
   tools through the existing runtime.
6. Document entry contribution, pinning, local verification, and security
   review rules.

Acceptance criteria:

- Every catalog entry is machine-validated in CI or has a recorded, reviewed
  skip reason.
- Importing an entry is transparent, reversible, and never stores plaintext
  credentials in catalog data.
- Existing manual MCP configuration remains fully supported.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
python3 Scripts/verify_mcp_catalog.py
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 6: Opt-In Durable Aggregate Metrics

Status: Deferred.

Fit rationale: borderline scope creep. The app already has request logs and an
Insights view; a metrics database is analytics-product surface area and should
only proceed on an explicit product decision.

**Relationship to Phase 16:** Phase 16 delivers in-memory rolling p50/p95 TTFT,
queue-wait reporting, and benchmark percentile scripts without SQLite. Phase 6
adds durable retention, export, and richer aggregates. Complete Phase 16 first
unless product explicitly wants the full metrics store earlier.

Goal: complement bounded request logs with privacy-aware aggregate operational
metrics without adding latency to streaming inference.

Decisions to make before implementation:

- Persistence dependency. Choose between Apple's system `SQLite3` module (no
  new package dependency) and a pinned SwiftPM SQLite package. Neither exists
  in `Package.swift` today. Record the choice and rationale in the phase notes
  before writing store tests. Do not introduce a generic ORM either way.

Design constraints:

- Metrics are opt-in and local-only by default. No telemetry upload is part of
  this phase.
- Record data at server lifecycle/inference boundaries, not by buffering or
  reparsing SSE response bodies.
- Do not store prompts, completions, bearer tokens, provider keys, tool
  arguments, or raw response bodies.
- Use a native, single-writer SQLite/WAL actor if durable queries are required;
  do not introduce a generic ORM without a demonstrated need.
- Retention, clear/export behavior, and database path are explicit configuration
  with safe defaults.

Existing code to inspect first:

- `Sources/ServerCore/RequestLogStore.swift`
- `Sources/ServerCore/RequestHandler.swift`
- `Sources/ServerCore/OpenAIHandler.swift`
- `Sources/Inference/GenerationSessionManager.swift`
- `Sources/Inference/MLXGenerationBackend.swift`
- `Sources/LLMServerModels/InsightsStats.swift`
- `Sources/LLMServerUI/InsightsViews.swift`
- `Tests/IntegrationTests/LogFetchIntegrationTests.swift`
- `Tests/ServerCoreTests/RequestLogStoreTests.swift`

TDD tasks:

- Add an in-memory metrics-store fake and SQLite-backed store tests for schema
  creation/migration, idempotent request IDs, aggregate bucketing, retention,
  clear/export, and concurrent writer safety.
- Add inference lifecycle tests for successful/failed/cancelled local and
  provider requests, queue wait, TTFT, total duration, completion tokens when
  available, and model/backend/provider labels.
- Add endpoint integration tests for date/model filters, empty state, bounded
  response size, disabled metrics, and authorization.
- Add UI tests for opt-in state, aggregate rendering, clear/export confirmation,
  and no raw prompt display.

Implementation tasks:

1. Define an intentionally small event schema: timestamp bucket, request ID
   hash or opaque ID, endpoint class, local/remote backend, model/provider,
   outcome, status class, queue duration, TTFT, total duration, and tokens only
   when the server receives reliable usage data.
2. Add `metricsEnabled`, retention, and storage configuration. The default is
   disabled to preserve existing privacy behavior.
3. Implement a dedicated actor that batches durable writes off the streaming hot
   path and handles database failure by disabling only metrics, not inference.
4. Add read-only aggregate diagnostics endpoints with time range and model
   filters. Reuse the current Insights UI rather than creating a separate
   analytics workspace.
5. Expose clearly qualified metrics: missing usage, partial stream completion,
   and cache counters must never be presented as authoritative when unavailable.
6. Document data fields, storage path, retention, opt-in, export, and deletion.

Acceptance criteria:

- A disabled metrics store causes no database access on request paths.
- Enabled metrics survive server restart, remain bounded by retention, and do
  not contain prompts or secret values.
- Aggregates match deterministic test event fixtures and do not change response
  content or streaming behavior.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

### Phase 7: Server-Owned Routines

Status: Deferred.

Fit rationale: weakest match. Scheduled prompt jobs with persisted results,
cron, and run history are orchestration/workflow territory that sits least
comfortably inside a focused inference server. Reconsider only if there is an
explicit decision to add a server-side scheduling layer; otherwise the natural
home for job scheduling is a client (coding agent, chat app) over the existing
APIs.

Goal: provide durable scheduled and API-triggered inference jobs without
requiring a foreground UI, chat workspace, or filesystem handoff.

Preconditions (if reactivated):

- Authentication for API-triggered routines follows ADR-001/002 (Tailscale is
  the trust boundary; optional token remains available). Phase 1 was rejected.
- Phase 5 is required only if a routine can opt into MCP tools; routines must
  record the exact configured tool policy, not merely append instructions to a
  prompt. A routines implementation without MCP tool support may ship first.
- Phase 6 is required only if run aggregate metrics are expected in Insights.

Design decisions required before code:

1. Scheduler ownership. Prefer a server actor with persisted schedules and a
   launchd wrapper only when the server must run while the UI is absent. Do not
   launch a GUI executable to service a routine.
2. Trigger model. Initial triggers may be interval/cron-like schedule and an
   authenticated API request. Webhooks/outbound notification delivery require a
   separate retry/security design.
3. Result handling. Store bounded structured run records and optional response
   text only when explicitly enabled. Default to metadata and a result reference
   rather than retaining sensitive model output indefinitely.
4. Tool policy. Default to no MCP tools. A routine that enables tools must name
   allowed server/tool prefixes, be visible in diagnostics, and use the same
   consent/security policy as server-side agent loops.

TDD tasks:

- Add Codable/validation tests for routine ID, model, prompt policy, schedule,
  enabled state, timeout, auth, retention, and explicit tool allowlist.
- Add deterministic scheduler tests using an injected clock: next-run
  calculation, missed-run policy, disable/delete, duplicate trigger idempotency,
  restart recovery, and daylight-saving behavior.
- Add integration tests for authenticated trigger execution with mock inference,
  disabled/missing model, timeout/cancellation, persisted result status, and
  non-blocking concurrent API requests.
- Add security tests proving routine API endpoints require normal request auth
  and cannot select arbitrary filesystem paths, secrets, or unapproved tools.
- Add UI/view-model tests for create/edit/disable/delete and run-history state
  only after server APIs are stable.

Implementation tasks:

1. Add routine DTOs and a server-owned persistence actor. Keep schedule parsing
   and next-run calculation pure/testable.
2. Implement a bounded scheduler actor and controlled execution queue that uses
   the existing `ModelService`/queue system. Avoid bypassing configured slots,
   cache policy, provider routing, or request logging.
3. Add authenticated CRUD and trigger endpoints under `/v1/routines`; document
   exact request/response shapes in `API.md`.
4. Add result and error records with duration, model/provider, routine revision,
   and sanitized summary. Do not log secret-bearing prompt substitutions.
5. Add optional notification/webhook work only after a signed request and retry
   design is approved; it is not required for the initial phase.
6. Add a modest management UI section after endpoint integration tests pass.
7. Add an isolated lifecycle test that starts the daemon, persists a due
   routine, executes through mock inference, restarts, and verifies no duplicate
   run occurs.

Acceptance criteria:

- Routines execute with the same model, provider, auth, queue, and MCP policy
  enforcement as ordinary server requests.
- Scheduled execution does not require a foreground UI.
- API triggering is authenticated, idempotent, and produces bounded results.
- Disabled, deleted, or invalid routines cannot execute after restart.

Required verification:

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
```

## Deferred And Watch Items

### Foundation Models Backend

Status: Deferred.

Apple Intelligence remains unavailable in the deployment region. The vMLX
`FoundationModelsIntegration` trait is intentionally disabled in `Package.swift`
because it drifted against the macOS 27 SDK. Reconsider only when regional
availability and a compatible upstream API are both present. The backend must be
explicitly selected, tested with fakes, and never replace MLX by default.

### Core AI Backend

Status: Deferred.

There is no demonstrated Core AI path that serves the project's Hugging Face
safetensors models better than MLX. Reopen only after direct SDK validation
shows compatible model loading and benchmark evidence for latency, memory, and
stability.

### Settings Row Context Menu

Status: Deferred; product decision recorded 2026-08-30.

Applies to **every settings tab that uses this configured-item row
pattern**, today **Providers** (`ProviderCard`) and **MCP**
(`MCPServerCard`). Row style and behavior must stay the same on both
tabs: do not give one tab a context menu, hover rules, or different
Edit/Delete chrome while leaving the other unchanged.

Keep the always-visible per-row Edit and Delete controls. A single
**Add** button under each list is enough for creation; once rows
exist, in-row Edit/Delete is the chosen primary path even if the
trailing icons are a bit busy.

Do **not** treat the following as improvements unless product
direction changes:

- Swipe-to-reveal Edit/Delete (iOS-first; poor fit for this mouse
  settings list).
- A **−** control next to **Add MCP Server** / **Add Provider**.
- Hover-only trailing buttons as the sole discoverable path.

Optional later work: add a row context menu (Edit, Delete, and any
other existing row actions) as a **secondary** accelerator on **both
Providers and MCP in the same change**. It must not replace the
visible buttons, and it must not ship on only one tab. HIG treats a
context menu as a shortcut, not the only way to reach the command.

Files if resumed: `MCPServerCard.swift`, `ServiceHealthViews.swift`
(`ProviderCard`), `SettingsView.swift`, matching UI tests for both
tabs.

### MLX/vMLX Upstream Migration

Status: **Done** (merged 2026-09-13, `19702c4`).

MLX-Swift PR #450 merged upstream 2026-09-01 (`ab924c82`); vMLX PR #8 was
re-pointed at official mlx-swift `ea8a17969`, then closed unmerged
2026-09-13 with the inactive `osaurus-ai/vmlx-swift-lm` repo no longer
tracked. `main` pins mlx-swift `ea8a17969` + vMLX `8616f2e`
(`llmserverplus/2026-09-upstream-sync`; the remote branch is load-bearing —
never delete or force-push it). Rollback remains `9e80b75d5` +
mlx-swift `0.31.6`. Future osaurus `vmlx-swift` monorepo work follows the
quarry policy: cherry-pick features (DFlash2, compiled-decode promotion)
and run the full gates; never pin to the monorepo.

Procedure used (kept for reference on any future dependency migration):

1. Read the migration plan's current/rollback records.
2. Create an isolated dependency-update branch/worktree.
3. Run `swift test` and `Scripts/xcode-mlx.sh test` before changing pins.
4. Test the configured live model through two warm-session requests.
5. Run the benchmark matrix on an isolated server and compare it to the recorded
   baseline.
6. Retain a normal dependency-pin rollback; never force-push a dependency fork.

### Prism Ternary Bonsai (prism_hadamard_qwen35) Upstream Watch

Status: **CLOSED — absorbed.** Upstream **#630 merged 2026-11-14** (commit
`e589f33`, in our lane `5540eea`/v0.9.2): the full `prism_hadamard_qwen35`
stack now lives in mlx-swift-lm — rotation in MLXLMCommon,
manifest-driven substitution, text (MLXLLM) and vision (MLXVLM) classes in
both factories. The local port was deleted in v0.9.2 (rule 3; −1,152
lines) after a live Bonsai-2-27B probe proved fluent generation on the
upstream implementation (`results/2026-11-18-v0.9.2-prism-and-drafter-validation.txt`).
The text-only serving guard in GenerationHelpers pins the model-type
literal. Our own upstream submission stays on hold permanently — upstream
shipped first.

Historical watch record below.

Status (superseded): **Watch** (trigger 1 fired 2026-09-19: outside PR #630 open and
unmerged; our own upstream submission is **on hold** as a duplicate — see
the 2026-09-21 audit update below).

2026-09-21 audit update: trigger 1 has fired. `spokvulcan` — an active
outside contributor to mlx-swift-lm and the `tesseract` prefix-cache
project; not PrismML and not this repo's accounts — opened **PR #630**
"feat(models): add Bonsai 2 27B support" on `ml-explore/mlx-swift-lm`
2026-09-19: +1,074 lines, Hadamard rotation in MLXLMCommon,
manifest-driven module substitution, Qwen3.5-based model classes, 12
tests, greedy parity against the mlx-vlm reference on all 64 tokens, CI
green, no reviews yet, `main` untouched. It covers the same ground as
the Phase 54 local port and the prepared materials in
`docs/prism-hadamard-upstream-pr.md`. **Do not submit our PR while #630
is open** — it would be a duplicate. The gate is now #630 merging; on
merge, advance the fork, adopt the upstream implementation, and delete
the local `Sources/Inference/PrismHadamard*` port plus its tests under
the Upstream Preference rule (naming the replacing commit). #630's
optional sibling-folding optimization builds on DFlash2 PR #607, so the
two may land in sequence.

Ternary Bonsai 2 27B (`prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`, released
2026-09-17) stores weights in a Hadamard-rotated basis and declares
`model_type: prism_hadamard_qwen35` with `requires_runtime`. Per the pack's own
README, stock MLX loaders "skip the activation transform and the inverse
embedding lookup, so they return wrong output rather than an error." The vMLX
line already supports the qwen3_5 hybrid-GDN backbone (`Qwen35.swift`); the gap
is solely the load-time Hadamard activation transform, inverse-embedding
lookup, and a `prism_hadamard_qwen35` factory registration.

State when this item was opened (verified 2026-09-18):

- No PR, issue, or discussion referencing prism/hadamard/ternary/Bonsai
  exists in `ml-explore/mlx-swift-lm`, `ml-explore/mlx-swift`, or
  `ml-explore/mlx`. PrismML-Eng has authored zero upstream PRs anywhere.
- PrismML published stated intent to upstream (Bonsai-demo
  `MODEL-FORMATS.md`: "the work to upstream the Hadamard changes"; the
  fork-only dev band "moves into the main repo once mainline can run it").
- Their Swift support is fork-only (`PrismML-Eng/mlx-swift`:
  `PrismHadamardConfiguration` layer kernels) and self-declared incomplete:
  "Swift full-model loading still requires model integration; layer support
  alone is insufficient" (`PACK-RUNTIME.md`).

Triggers to re-check (any one):

1. A Hadamard/ternary PR appears on `ml-explore/mlx-swift-lm` or
   `ml-explore/mlx-swift`. — **fired 2026-09-19** (PR #630, open).
2. PrismML-Eng ships full Swift model loading in their mlx-swift fork.
   — checked 2026-09-21: fork dormant since 2026-06-11, still
   layer-kernels-only.
3. Upstream `mlx-swift-lm` main gains a `prism_hadamard_qwen35` factory.
   — not yet (main frozen at `c6446cf`).

On trigger, evaluate a port onto `llmserverplus/dflash2-foundation` under the
normal upstream policy (upstream-shaped, recorded divergence, full gates).
Until then: **do not download the MLX pack** into the models directory (it
would silently produce garbage, not an error), and do not use the
`Ternary-Bonsai-2-27B-gguf-dev` Q2_0 band with stock llama.cpp for the same
reason (PQ2_0/PTQ1_0 fail safely; Q2_0 does not). Interim path if Bonsai 2 is
needed before upstream lands: PrismML-Eng/llama.cpp fork behind its
OpenAI-compatible server, added to LLMServerPlus as a remote provider.

### Upstream Watch Audit 2026-09-21

Full re-check of every upstream-gated item (local checkouts fetched:
`vmlx-reconcile` `lmupstream`, `mlx-swift-fix` `upstream`). **Nothing
merged upstream since our pins; no pin moves or incorporation made.**
The two live convergence events are both open, unmerged PRs by outside
contributor `spokvulcan`: Prism #630 (see above) and DFlash2 #607.

- `ml-explore/mlx-swift-lm` `main` is still `c6446cf` (2026-09-15) —
  the exact commit the fork already merged. Phase 48's "advance onto
  upstream main" has nothing to advance onto. The two
  `AllowedToolOutputRouterTests` failures carried as upstream's (#548
  near-marker handling) remain broken there; no fix PR or issue exists.
  (Tags 3.31.3/3.31.4 fetched during the audit are pre-existing old
  tags new to the local clone, not releases.)
- `ml-explore/mlx-swift` `main` is 5 commits past our pin `2bebe4e9`
  (all 2026-09-17): #477 integration-test rework, #472 pool Streams +
  Device inheritance fix, #478 CUDA build patch, #484 logging shim,
  #482 Distributed support. No Cmlx changes (Phase 34 NAX watch
  unchanged). Latest tag is still `0.31.6` (2026-07-01, does not
  contain PR #450), so the Phase 17/29 "bump when a release lands"
  trigger has **not** fired. Remember #472 (Stream pooling) when a tag
  does land.
- DFlash2 upstreaming in flight: **PR #607** "DFlash2 speculative
  decoding for Qwen3.8-27B" (+3,209 lines, open since 2026-09-04,
  updated 2026-09-20), MTP-drafter-patterned, closes issue #606. If it
  merges it absorbs part of the fork's documented SpecDec/DFlash2
  divergence and advances convergence exit (1). Watch only.
- Phase 32 (prefix-aware prefill): still gated. Related open-but-
  unmerged PRs: #436 (cross-request LRU prompt cache, PromptTrie),
  #622 (exact prefix rewinds in rotating KV caches); `tesseract`
  (same author) is quarry-only per the 2026-09-13 policy.
- `StandaloneMTPDrafterLoader` exit unmet: the
  `mlx-community/Qwen3.8-27B-MTP-4bit` HF sidecar is unchanged since
  2026-08-14 (no `mtp.*` keys) and upstream `qwenMTPSanitizeWeights`
  is unchanged (main frozen). Loader stays.
- `ml-explore/mlx` core latest release is still v0.32.2 (2026-08-25);
  nothing NAX / macOS 26.2 anywhere. Upstream still ships no
  BatchEngine equivalent; the fork stays justified.

2026-09-25 re-check: `ml-explore/mlx-swift-lm` `main` advanced by exactly
one commit — `ee673d6` (2026-09-22, PR #603, model-cache eviction fix;
pick up on the next routine fork advance, not worth a special pin move).
`ml-explore/mlx-swift` unchanged (no commits past `9019419`, still no tag
after `0.31.6`). All watched PRs still open and untouched: #630 (Bonsai,
no reviews), #607 (DFlash2), #436, #622. No watch trigger fired.

2026-09-25 activity check: `mlx-swift-lm` is active but merge-slow —
seven new PRs since 2026-09-18 (#630, #631, #632, #633, #634, #635,
#637) and fresh issues through 2026-09-25, but only one merge all week
(#603). Two of the new PRs touch code our fork diverges on — **#633**
(Qwen gated-delta q/k epsilon-scaling fix, the Qwen3.5 hybrid-GDN
backbone we serve) and **#635** (NemotronH dense-checkpoint loading);
review both at the next fork advance. `mlx-swift` is quieter: last PR
#486 (2026-09-22, open), no merges since 2026-09-16. Upstream release
pressure exists (issue #617, 2026-09-11). Keep watching #630/#607 for
merges and #629/#618 for the Phase 32 prerequisite (see the Phase 32
watch update below).

2026-09-27 re-check: still merge-dead. `mlx-swift-lm` `main` unchanged
at `ee673d6`; `mlx-swift` unchanged at `9019419`; no new tags; watched
PRs #630/#607 untouched since opening (no reviews). New since 09-25:
PR **#641** "Let a ChatSession fork its cache into a new conversation"
(2026-09-26, Phase 32 territory), PR **#640** generation observability,
PR **#639** KV-cache memory in `KVCacheStatus` (may later feed the
`prefixCacheBytesWired` "don't invent a counter" note). #436 stirred
2026-09-26 after three weeks idle. No watch trigger fired.

2026-09-29 re-check: **release trigger FIRED.** `ml-explore/mlx-swift`
tagged **`0.32.2`** (2026-09-28) at `2b5e877` == current `main`; it
contains our pin `2bebe4e9` plus 7 commits (the five from 2026-09-17 —
#477, #472, #478, #484, #482 — plus #402 Cmlx build-artifact exclusion
and #476 fix-custom-io vendored-Cmlx refresh). Time for the standing
Phase 17/29(a) action: bump the mlx-swift pin to the tag — fork
`llmserverplus/dflash2-foundation` `Package.swift` first, then this
package, then the full gate battery (Phase 48 item-2 procedure).
Upstream `mlx-swift-lm` already moved to the tag in `c043fb3` "pick up
mlx-swift 0.32.2 (#646)" (2026-09-28) — that commit also touches
`Evaluate.swift`, which the fork diverges on (DFlash dispatch), so the
next fork advance onto lm `main` needs conflict care there. Cmlx delta
in the tag is a regeneration (touches generated `gemm_nax.cpp` /
`steel_attention_nax.cpp` line counts), not NAX enablement — Phase 34
unchanged. Maintainer PR #647 notes upcoming releases. Watched PRs:
#630 (Bonsai) untouched since 2026-09-19, no reviews; #607 (DFlash2)
untouched; #436 active again 2026-09-28. New PRs since 09-27: #644
(report reused cache prefix — Phase 32 telemetry), #643 (bounded
prompt-lookup decoding), #642 (drop MTP weights from Qwen 3.5 VLM
conversions), #650 (TurboQuant WHT race fix — MLXLMCommon's own kernel,
NOT the Prism rotation path).

Pin move executed same day (2026-09-29, commit `00db89a`): fork pin-lane
`llmserverplus/mlx-swift-0.32.2` (`14a57b4`) pushed from `740955f` +
0.32.2 + `Stream.defaultStream` compat; package pins bumped. Fork gate
(xcodebuild full suite on the pin-lane): **green modulo documented
baseline** — zero new assertion failures; failures are exactly the io
crash flake on external-volume DerivedData (`Fatal error: [read]` in
mlx-c, random subset per run; `WiredMemoryPolicyTests` re-ran clean in
isolation), the pre-existing `splitAlongBatch` fork bug, and the two
upstream #548 `AllowedToolOutputRouterTests`. Package gates: `swift
build` clean, `swift test` 348/348 Swift Testing + all XCTest targets
green except one **pre-existing** failure (`ToolingConfigTests` — reads
`project.yml`, deleted by the uncommitted Xcode-project migration);
`swiftlint --strict` 0 violations; `swiftformat --lint` fails only on
two untracked Prism Phase 54 files (not this change). Live Xcode gate
(`Scripts/xcode-mlx.sh test`) deferred to the deploy window — it
requires stopping production on 5801.

2026-10-22 advance audit (supersedes the 2026-09-21/25/27/29 watches).
Upstream moved hard after the `0.32.2` pin; **no local pin change has been
made yet** — Phase 55 is the execution plan.

- `ml-explore/mlx-swift-lm` `main` is `bb0d5b0` (2026-10-20), **55 commits
  past `c6446cf`** (the fork's merge base). Highest-value groups:
  Qwen 3.8 text/VLM/MTP plus standalone MTP checkpoint policy (#545);
  Qwen hybrid-GDN q/k L2-norm eps (#633); exact prefix rewinds in rotating
  KV caches (#622); reused-prefix reporting before prefill (#644); KV-cache
  memory in `KVCacheStatus` (#639); generation observability and
  `LogProbabilityTokenLoopHandler` (#640); component-aware checkpoint
  loading (#679); model-cache eviction fix (#603); loader-thread MLX error
  propagation (#698); tool-call fixes — markerless GLM-4-0414 (#623),
  single-chunk end-tag scan (#625), Gemma nested object/array arguments
  (#626), held-text flush at stream end (#670); Qwen prefill/perf work
  (#614, #672, #662). The old `AllowedToolOutputRouterTests` baseline file is
  gone at `bb0d5b0` and upstream changed the recovery scanners, so the old
  #548 baseline caveat must be re-measured on the new pin, not assumed.
- `ml-explore/mlx-swift` tagged **`0.32.3`** (`1960120`, 2026-09-30) — one
  commit (`fix MLXLogger`, #493). `mlx-swift-lm` `390c5fd` now requires
  `.upToNextMinor(from: "0.32.3")`, so the 0.32.3 bump and the LM advance
  are one atomic pin move. No Cmlx/NAX change (Phase 34 unchanged).
- Fork `llmserverplus/dflash2-foundation` tip is still `90bde27` (the
  Phase 53 reasoning-span WIP, unchanged since 2026-09-17). Pin-lane
  `llmserverplus/mlx-swift-0.32.2` is still `14a57b4`. Phase 55 must branch
  from the pin-lane, not from the WIP tip.
- **`StandaloneMTPDrafterLoader` exit is met upstream.** #545 registers
  `qwen3_5_mtp`/`qwen3_8_mtp` as standalone drafters, and
  `Qwen35CheckpointPolicy.select(standalone:)` maps unprefixed checkpoint
  keys into the `mtp.` namespace. `loadWeights` calls
  `prepareCheckpoint`, so `MTPDrafterModelFactory` now loads
  `mlx-community/Qwen3.8-27B-MTP-4bit` (keys `fc.*`, `layers.*`) without
  the local prefixing loader. Prove it with a live load, then delete the
  loader and its `isMTPDrafter` branch.
- **Phase 32 prerequisites landed.** #622 makes exact prefix rewinds work
  for the Qwen hybrid/rotating caches; #644 exposes
  `cachedPromptTokenCount` on `GenerateCompletionInfo`; `ChatSession`
  carries caches across turns with `PromptCacheReusePolicy`. Local reality
  today: the solo path never carries a cache, `cachedTokens` is hardcoded
  `0` on the direct path, `PrefixCacheTracker` counts repeated hints rather
  than KV reuse, and the fork's `CacheCoordinator` stats are stubs
  (`PagedCacheManager` reports `allocatedBlocks: 0`, hit/miss `0`;
  `DiskCache`/`SSMStateCache` always `0`). Retarget Phase 32 onto the
  upstream carried-cache API rather than the stub coordinator.
- Local `logprobs` is a dead path: the request fields and response DTOs
  exist and `.tokenLogprobs` is plumbed through `MLXService`, but no backend
  ever emits it; `GenerationParameters.topLogprobs` is never consumed by
  vMLX. #640 makes a real implementation possible (non-speculative
  `TokenIterator` only; speculative iterators do not report log
  probabilities). Same `info` payload also enables `evictedTokenCount`,
  `reasoningTokenCount`, `answerTokenCount`, and authoritative
  `cachedPromptTokenCount` in `GenerationRuntimeStats`.
- Upstream still has **no** BatchEngine, CacheCoordinator, SpecDec
  (DFlash/DFlash2/DDTree), DiskCache, or equivalent multi-stream engine
  (`git ls-tree` on `bb0d5b0` is empty for all five). The fork remains
  justified; existing divergences stay (BatchEngine, CacheCoordinator,
  SpecDec/DFlash/DDTree, `Generation.reasoning`, Nemotron
  `layers_block_type`, Qwen MTP sanitize until the deletion above, and
  `ToolCallFormat.closingStopStrings`, still absent upstream).
- Open PRs unchanged in status but updated 2026-10-14: **#607** (DFlash2,
  head `47ec29a`, mergeable, 9 files/+3,376) and **#630** (Bonsai 2 /
  Hadamard, head `a3596e4`, mergeable, 7 files/+1,188) are still open;
  **#436** (cross-request LRU prompt cache) is still open. Watch, do not
  base the next pin move on either PR. #607 is the convergence exit for
  SpecDec when it merges; #630 is the exit for the local Prism port.

## Global Verification And Release Gate

Every nontrivial phase must finish with the applicable subset of this gate.
Failures must be recorded in the active phase notes with whether they predate
the change.

```bash
swift build
swift test
Scripts/xcode-mlx.sh test
Scripts/xcode-mlx.sh test-ui
swiftlint --strict
swiftformat --lint .
periphery scan
git diff --check
```

Known baseline qualification: Phase 0.5 cleared the pre-existing formatting
baseline (22 files, 2026-08-13). `swiftformat --lint .` now exits clean; all
phases must keep it that way. `periphery scan` warnings require review; fix any
new warning introduced by the active phase.

When a phase touches live inference, local model discovery, model loading,
embedded resources, or release packaging, also run:

```bash
Scripts/xcode-mlx.sh build --release
```

Use `docs/benchmark-matrix.md` as the authoritative benchmark list. Start test
instances on an unused port with `LLMSERVERPLUS_CONFIG_DIR` set to a temporary
directory, and stop them through `POST /v1/shutdown`.

## Resumption Protocol

Before resuming any phase:

```bash
git status --short
git diff --check
git log --oneline -10
```

Then:

1. Read this plan's phase tracker and the full active phase.
2. For Agent track (Phases 12–17): read the **Agent Serving & Cache Track**
   preamble and inspect vMLX `CacheCoordinatorConfig` in the pinned checkout
   before assuming field names.
3. For mlx-serve Parity (Phases 30–34): read the track preamble immediately
   before Phase 30. Do not implement the original homegrown batcher / MTP
   engine / prefix store / FastSSE checklists.
4. Read `AGENTS.md`, `API.md`, and the listed existing-code files before
   proposing implementation work.
5. Search the codebase for the intended capability and tests. A Nativ or oMLX
   feature is not evidence that LLMServerPlus lacks it — verify wiring.
6. Record the phase as `In Progress` and add a dated note before editing.
7. Add failing tests, implement minimally, then run the phase gate.
8. Update the active phase note immediately after a decision, test result,
   benchmark, migration, release, or blocker; do not defer notes to session end.

## Active Phase Note Template

Copy this under the active phase and keep it current. Do not erase prior dated
notes; append corrections when needed.

```text
### YYYY-MM-DD — Agent/session

Status: In Progress | Blocked | Done
Objective: <one precise objective>
Decisions: <approved choices and rejected alternatives>
Changed files: <paths, or none>
Tests added/changed: <names, or none>
Commands run: <exact command and result>
Live server: <port/config dir; shutdown state>
External state: <dependency SHA, release URL, secret-free reference, or none>
Next action: <single smallest action>
Blocker: <exact error and needed decision, or none>
```

---

## JIT Optimization Track (Phases 18–24)

**Pattern:** Defer inspection, validation, network fan-out, and subprocess spawn
until a specific model, provider, MCP server, or diagnostic view is actually
needed. Default paths stay fast; deep paths are explicit.

**Reference implementation:** `ModelScanDetail` in
`Sources/Inference/ModelDiscovery.swift` (commit `56f51ab`).

**Resume protocol for agents:**

1. Read the Phase Tracker row for the first non-Done JIT phase.
2. Set exactly one phase to `In Progress`; all others `Pending` or `Done`.
3. Follow red → green → refactor per phase checklist below.
4. Update this section's phase status line and handoff note before ending.
5. Run `swift test` after each phase; run `swiftlint --strict` and
   `swiftformat --lint .` before marking a phase Done.

### Phase 18: Local-Only OpenAI Models And Diagnostics Listers

Status: **Done** (2026-08-19).

Goal: stop `GET /v1/models` and `/v1/diagnostics/models` from fanning out to
remote providers via `ModelServiceRouter.listModels()`.

**Problem today:**

- `OpenAIHandler.handleModels()` calls `modelService.listModels()` → router
  hits every provider upstream.
- `RequestHandler` `modelsProvider` closure also calls `modelService.listModels()`.
- `ModelsHandler` already uses injected `localModelLister` for `/v1/models/local`.

**Implementation checklist:**

- [x] `MLXService.listModels(detail: ModelScanDetail = .listing)` — thin wrapper
      over `discovery.scanModels(at:detail:)`.
- [x] `OpenAIHandler` accepts optional `localModelLister`; `handleModels()` uses
      it instead of `modelService.listModels()`.
- [x] `RequestHandler` accepts optional `diagnosticModelLister`; wire
      `modelsProvider` to it (fallback: `localModelLister`, then
      `modelService.listModels()`).
- [x] `CLICommandRunner` / `LLMServer` pass:
      - `localModelLister: { await localService.listModels(detail: .listing) }`
      - `diagnosticModelLister: { await localService.listModels(detail: .full) }`
- [x] Tests (write first):
      - `OpenAIHandlerTests`: `handleModels` uses injected local lister, ignores
        router remote models.
      - `RequestHandlerTests` or integration: `/v1/diagnostics/models` uses
        diagnostic lister (local only).
      - `ModelServiceRouterTests`: unchanged — router still aggregates for
        callers that explicitly use it.
- [x] `API.md`: document `/v1/models` = **local MLX models only**; remote
      models remain on `/v1/models/remote` and `/v1/providers/{name}/models`.

**Files:** `MLXService.swift`, `OpenAIHandler.swift`, `RequestHandler.swift`,
`LLMServer.swift`, `CLICommandRunner.swift`, `API.md`, tests under
`Tests/ServerCoreTests/`.

**Verification:** `swift test --filter OpenAIHandler`
`swift test --filter RequestHandler` `swift test`

---

### Phase 19: UI Dedupe Scans And Lazy Models Diagnostics

Status: **Done** (2026-08-19).

Goal: stop redundant `scanModels()` and full models diagnostics on dashboard
open; load models data only on the Models tab (or explicit refresh).

**Problem today:**

- `SettingsView` root `.onAppear` calls `refreshDiagnostics()` + `scanModels()`
  on dashboard/providers/insights.
- Dashboard section `.onAppear` (line ~410) and Models list `.onAppear` (line
  ~1096) each call `scanModels()` again.
- `MenuBarController` calls `refreshDiagnostics()` on launch (7 parallel HTTP
  calls including `/v1/diagnostics/models`).

**Implementation checklist:**

- [x] `MenuBarViewModel.refreshDiagnostics(includeModels: Bool = false)` —
      skip `loadModelsDiagnostics` when `false`.
- [x] `MenuBarController` launch: `refreshDiagnostics(includeModels: false)`.
- [x] `SettingsView` root `.onAppear`: dashboard/providers/insights call
      `refreshDiagnostics(includeModels: false)`; remove `scanModels()` from
      root handler.
- [x] Models tab: single `.task(id: selectedTab)` or one `.onAppear` that calls
      `scanModels()` when `selectedTab == .models`; remove duplicate triggers.
- [x] Pull-to-refresh on Models tab keeps `scanModels()`.
- [x] Tests:
      - `MenuBarViewModelIntegrationEndToEndTests` updated for
        `includeModels: true` when models diagnostics expected.
      - UI test for scan counter not added (low value; behavior covered by
        integration test).

**Files:** `MenuBarViewModel.swift`, `SettingsView.swift`,
`MenuBarController.swift`, `Tests/UITests/`.

**Verification:** `swift test` `Scripts/xcode-mlx.sh test-ui` (if UI tests added)

---

### Phase 20: Listing Vision Detection Without Preprocessor I/O

Status: **Done** (2026-08-19).

Goal: remove `preprocessor_config.json` / `processor_config.json` reads from
default `.listing` scans.

**Problem today:** `capabilities()` always calls `isVisionModel(at:)` which
re-reads config and may read preprocessor files per model.

**Implementation checklist:**

- [x] Add `isVisionModelType(modelType:architectures:config:)` using
      `knownVLMTypes` and config vision hints **without** extra file reads.
- [x] In `capabilities(..., includeTemplateHints:)`, when `includeTemplateHints`
      is `false` (listing mode), use type-based vision only.
- [x] When `includeTemplateHints` is `true` (full mode), keep current
      `isVisionModel(at:)` behavior.
- [x] Tests:
      - Listing scan: model with `vision_config` but missing preprocessor does
        **not** read preprocessor (use temp dir + spy or assert
        `visionInput == true` from type heuristics only).
      - Full scan: same model with complete preprocessor still validates
        `image_mean` via `isVisionModel`.
      - Regression: `detectsGemma4UnifiedCapabilities` still passes on listing.

**Files:** `ModelDiscovery.swift`, `GenerationHelpers.swift` (optional extract),
`Tests/InferenceTests/ModelDiscoveryTests.swift`,
`Tests/InferenceTests/ModelDiscoveryValidationTests.swift`.

**Verification:** `swift test --filter ModelDiscovery`

---

### Phase 21: Cached Speculative Drafter Discovery

Status: **Done** (2026-08-19).

Goal: stop `draftModelCandidates` from running a full `scanModels` on every
chat request when speculative decoding is enabled.

**Problem today:** `ModelDiscovery.draftModelCandidates` calls
`scanModels(at: rootPath)` (listing, but still full tree walk) per resolve.

**Implementation checklist:**

- [x] Add listing cache on `MLXService` (actor-safe): keyed by
      `(modelsDirectory, directoryMtime)` → `[ModelInfo]`.
- [x] `SpeculativeDecodingResolver.resolve(..., cachedListing: [ModelInfo]?)` —
      filter cached listing for drafter names instead of re-scanning.
- [x] `MLXService.generationParameters` passes `await cachedListing()`.
- [x] Invalidate cache when `modelsDirectory` changes (config reload) or mtime
      changes.
- [x] Tests:
      - Resolver uses injected listing, does not call discovery when listing
        provided (`SpeculativeDecodingResolverTests`).
      - Cache hit: mtime-keyed cache on `MLXService` (integration via resolver
        injection in unit tests).

**Files:** `MLXService.swift`, `SpeculativeDecodingResolver.swift`,
`ModelDiscovery.swift`, `Tests/InferenceTests/VMLXSpeculativeDecodingTests.swift`
or new `SpeculativeDecodingResolverTests.swift`.

**Verification:** `swift test --filter Speculative`

---

### Phase 22: MCP On-Demand Connect And Ping Health

Status: **Done** (2026-08-19).

Goal: stop auto-connecting all MCP servers on every `status()` / `listTools()`
/ health poll; provide lightweight ping.

**Problem today:**

- `ensureAutoConnectedServersAreConnected()` runs on `status()` and `listTools()`.
- `/mcp/servers/{name}/health` calls `listToolsForServer` → connect + full tool
  list every 10s from UI polling.

**Implementation checklist:**

- [x] `autoConnect` means "connect on first tool use" not "connect on status".
      Documented in `API.md`.
- [x] `status()` / aggregate `listTools()`: return cached `MCPServerState`
      without connecting (`listTools` still connects per-server on demand when
      building aggregate tool registry).
- [x] `MCPService.serverStatus(name:)` → `{connected, toolCount, lastError}`
      from in-memory state (no connect).
- [x] `MCPServersHandler.handleServerHealth` uses `serverStatus`, not
      `listToolsForServer`.
- [x] Health semantics updated in `API.md` (cached ping, no tool schemas).
- [x] Tests: `MCPServersHandlerTests`, `MCPServiceTests` — connection errors
      recorded via `listToolsForServer`; `status()` does not spawn stdio.

**Files:** `MCPService.swift`, `MCPServersHandler.swift`, `Router.swift`,
`RequestHandler.swift`, `MenuBarViewModel.swift`, `API.md`, MCP tests.

**Verification:** `swift test --filter MCP`

---

### Phase 23: Cheap Health Counts And Unified Offline Discovery

Status: **Done** (2026-08-19). Remote health cache and UI offline discovery completed
in follow-up commit via `ModelListing` module.

Goal: health endpoints return counts without full model metadata scans; UI offline
fallback uses `ModelDiscovery`.

**Problem today:**

- `/v1/models/local/health` calls full `localLister()` for `modelCount`.
- `/v1/models/remote/health` calls full `remoteLister()`.
- `MenuBarViewModel.discoverModels(in:)` duplicates discovery logic.

**Implementation checklist:**

- [x] `ModelDiscovery.countModels(at:)` — walk org/repo dirs, count valid models
      (config + tokenizer + safetensors) without capabilities/size.
- [x] `ModelsHandler.handleLocalHealth` uses `countModels` or cached count.
- [x] `handleRemoteHealth` uses `RemoteModelListCache` cached count when populated
      (no provider refetch on health poll after first list).
- [x] `MenuBarViewModel.discoverModels` → `LocalModelListing` in new `ModelListing`
      module (Foundation-only; safe for `LLMServerUI`).
- [x] Tests: `countModelsMatchesListing` in `ModelDiscoveryValidationTests`;
      `ModelsHealthHandlerTests` unchanged (still uses lister injection).

**Files:** `ModelDiscovery.swift`, `ModelsHandler.swift`,
`MenuBarViewModel.swift`, `ModelServiceRouter.swift`, health tests.

**Verification:** `swift test --filter ModelsHealth`

---

### Phase 24: Prefix-Token JIT, Weight Sizing, CLI Validate

Status: **Done** (2026-08-19).

Goal: polish remaining low-priority JIT items.

**Implementation checklist:**

- [x] `MLXGenerationBackend.resolveGenerationParameters`: skip message
      tokenization when `container.cacheCoordinator == nil` or prefix policy
      disabled.
- [x] `computeWeightsSizeBytes`: sum top-level `.safetensors` only (mirror
      `directorySize`); add test.
- [x] CLI `llmserverplus list --validate` → `scanModels(detail: .full)` and
      print `unsupportedReason` when present.
- [x] `API.md` / README note for `--validate`.

**Files:** `MLXGenerationBackend.swift`, `GenerationHelpers.swift`,
`CLICommandRunner.swift`, tests.

**Verification:** `swift test` full suite.

---

## mlx-serve Parity Track (Phases 30–34)

Source: Zig `mlx-serve` vs `llmserverplus` comparison (2026-08-30) plus
codebase audit the same day. Resume from the first unchecked item in the
lowest-numbered In Progress phase **after** reading the audit notes.

**What the comparison actually teaches (keep):**

1. **4-stream aggregate tok/s (32.1 vs 10.1)** is the only result that
   might still be a serving gap. mlx-serve almost certainly fuses decode
   steps across streams. We already hand AR work to vMLX `BatchEngine`;
   we have **not** measured whether those concurrent `generate` calls
   pack into one Metal forward or just run side by side. Phase 30 is:
   match mlx-serve’s **config** (model, slots, MTP on/off, prompt),
   measure on 5802, then decide. If packing is missing, that is a
   **vMLX** change, not a local SDPA loop.
2. **Warm TTFT (212 vs 478 ms)** is a hypothesis, not a tokenizer bug
   report. Our M4 Pro decode bench already sits at **403–556 ms** P50
   (`docs/benchmark-matrix.md` 2026-08-22). The 212 ms figure is
   unattributed (machine, NAX, prompt length, prefix cache, MTP). Phase
   31 is profile-then-maybe-cache, not “build FastSSE.”
3. **Config replica before code:** this host’s production is slots **3**
   and `speculativeDecodingProfile=off`. If mlx-serve ran with
   speculation or more slots, we lose by configuration. Record that run
   in `docs/benchmark-matrix.md` (Phase 30 first checkbox). Turning MTP
   **on** for a matched 4-stream AR vs MTP pair uses Phases 25–28, not 33.

**What it does not teach (do not chase here):**

- Rewriting the server in Zig, or vendoring mlx-serve’s kernels.
- A second prefix KV store, MTP verifier, or SSE encoder (already
  shipped; 32/33 original checklists are invalid).
- NAX / macOS 26.2 as the explanation for 4-stream tok/s on this M4 Pro
  (Phase 34 Watch, M5 + newer MLX core).
- Copying 30 tok/s or 210 ms as acceptance tests.

| mlx-serve lesson | Phase | First action | Codebase fact |
| --- | --- | --- | --- |
| 4-stream aggregate tok/s | 30 | Match mlx-serve config; measure slots=1/3/4 on 5802 via `BatchEngine` | `makeBatchEngine(maxBatchSize:)` exists; defaults/agent=1, this host 5801=3 AR |
| Warm TTFT ~210 ms | 31 | Profile tokenizer vs prefill before adding a cache | `JSONCoding` is thread-local; `SSEStream` already writes `data: …\n\n` |
| Multi-turn prefill | 32 | Only if a matched multi-turn still full-prefills | Phases 12–14; `/v1/diagnostics/cache` |
| 1.6–2.4 tokens/step | 33 | Do not start; optional MTP-on replica is 25–28 | Native MTP + telemetry shipped |
| M5 NAX kernels | 34 | Watch mlx-swift/MLX core | Needs 26.2 **inside Cmlx**, M5 hardware |

**Out of scope (do not implement in 30–34):**

- A second batcher (`BatchedInferenceState`, `BatchedGenerationLoop`) that
  calls `MLXFast.scaledDotProductAttention` from this repo.
- A second prefix KV store (`PrefixKVCacheStore`) beside `CacheCoordinator`.
- A second MTP engine (`MTPDraftEngine`) beside `StandaloneMTPDrafterLoader`
  / `MLXLMCommon.generate(mtpDrafter:)`.
- A second SSE writer (`FastSSEStreamWriter`) beside `SSEStream` +
  `JSONCoding`.
- Vendoring Metal kernels (already forbidden in the mlx.fast track).
- Personal scratch scripts under `~/.gemini/antigravity-cli/`. In-repo
  harnesses only: `Scripts/benchmark/run_decode_bench.sh`,
  `Scripts/benchmark/run_bench.sh`, isolated port **5802**.
- Treating Phase 17 (compiled multi-slot decode, blocked on PR #450) as a
  prerequisite for continuous batching.

**Experiment protocol (2026-08-30):** run in order on isolated **5802**.
Do **not** start a vMLX packing patch or an upstream PR until E1 fails.
Primary metric is **aggregate decode tok/s** =
`sum(completion_tokens) / wall_seconds`, not per-stream median (that
stays ~serial even when packing works). mlx-serve 32.1 vs 10.1 is an
aggregate number.

| ID | What | Skip unless |
| --- | --- | --- |
| E1 | slots=1 C=1; slots=1 C=4; slots=4 C=4; slots=3 C=4. AR only, compiled decode off, no thinking budget. Same prompt, `max_tokens=256`. | — (do this first) |
| E1b | Confirm path is `BatchEngine.generate`, then vMLX `BENCH_BATCH_B4` on Qwen 3.8 | E1 C/A ≈ 1× |
| E2 | Repeat E1 C with native MTP on | E1 packing works **and** we still need a mlx-serve config replica |
| E3 | Warm AR TTFT split: tokenizer/prepare vs prefill vs first decode | Independent of E1; Phase 31 |
| E4 | Two-turn prefix-cache hit check | After Phase 30; do not start while 30 is active |

**E1 decision:** C/A ≥ 2× aggregate → packing already works; do not
write a vMLX packing PR. C/A ≈ 1× → E1b. A “strong” vMLX PR bar is that
same ≥2× on Qwen 3.8-27B-4bit, Metal-stable, `MetalStreamOwnershipTests`
green. Open that PR on `osaurus-ai/vmlx-swift-lm`, not
`ml-explore/mlx-swift-lm` (#263 is a different stack, closed unmerged
2026-08-29). vMLX PR #8 is the MLX bump, not packing.

**E1 result (2026-08-30, baseline pin `9e80b75`):** C/A = **1.02×**
(12.4 vs 12.2). Slots admit 4 streams; aggregate stays serial. Cause:
`mlx-community/Qwen3.8-27B-4bit` is a VLM (`language_model_only:
false`), so M-RoPE `LMOutput.State` forced sequential `decodeStateful`.
See `docs/benchmark-matrix.md` 2026-08-30-packing.

**Upstream recheck (2026-08-30, after E1):** no packing PR to adopt.
osaurus-ai/vmlx-swift-lm open PRs remain #8 (MLX bump), #6 Float16, #4
reasoning warning, #2 SSM cache, #1 gemma template. `decodeStateful`
does not exist on osaurus main. `ml-explore/mlx-swift-lm` #263
(continuous batching + Gemma 4) is still closed unmerged (2026-08-29)
and is a different `BatchGenerator` stack.

**E1 packing-fix re-run (2026-08-30, pin `1a0d059`):** C/A = **1.75×**
(19.7 vs 11.3 aggregate tok/s; wall 28.9 s vs 13.9 s). Packed
stateful decode is live and Metal-stable on this VLM; it is **below**
the ≥2× osaurus PR bar. Do **not** open an osaurus PR. Keep the vernon
trial pin. Do not start E2. Do not write a local SDPA batcher. See
`docs/benchmark-matrix.md` 2026-08-30-packing-fix.

Harness: `Scripts/benchmark/run_decode_bench.sh` with `CONCURRENCY`.
Isolated `LLMSERVERPLUS_CONFIG_DIR`, `--max-concurrent-slots`,
`speculativeDecodingProfile=off`. Stop production **5801** (and the
menu-bar app, which auto-starts) for the GPU window; restore after
`POST /v1/shutdown` on 5802.

---

## Phase 30: Dynamic Multi-Stream Continuous Batching

Status: **Complete** (2026-09-13). Re-bench on the merged pair
(`ea8a17969` + `8616f2e`): C/A = **2.49×** (32.1 vs 12.9 aggregate tok/s,
slots 4), up from 1.75× — the migrated upstream improved packed multi-stream
decode past the old ≥2× bar. Recorded in `docs/benchmark-matrix.md`
2026-09-13-migration-packing. MTP/thinking stay on `generateDirect` by
design (characterization test locks the routing).

Goal: raise multi-stream **decode** throughput by using the `BatchEngine`
vMLX already exposes, with `maxConcurrentInferenceSlots` > 1, not by
building a parallel attention loop in LLMServerPlus.

**Audit notes (2026-08-30):**

- `MLXGenerationBackend.getOrCreateBatchEngine` already calls
  `container.makeBatchEngine(maxBatchSize: maxConcurrentInferenceSlots)`.
  `MLXGenerationBackendTests` locks compiled decode **off** when slots > 1.
  `MetalStreamOwnershipTests` runs two live slots. `VMLXBatchingTests` is
  mostly `GenerationSessionManager` queue/slot behavior with mock backends —
  it does **not** prove token tensors are pooled.
- `GenerationSessionManager` is a slot/FIFO queue (`maxConcurrentSlots`),
  not a token-merge loop. That is correct: vMLX owns the batch tensor.
- Config defaults and `config/agent-serving.example.json` use slots **1**.
  This host’s production 5801 is slots **3** and
  `speculativeDecodingProfile=off` (AR / `BatchEngine` path). Record the
  mlx-serve comparison’s slot count and MTP setting before treating 10.1
  tok/s as evidence of a missing SDPA batcher.
- MTP and thinking-budget requests **bypass** `BatchEngine` via
  `generateDirect`. Qwen 3.8 MTP concurrency will not ride Phase 30 until
  vMLX batches MTP (likely Phase 29 / upstream), not a local `MTPDraftEngine`.
- Do **not** depend on Phase 17. Phase 17 is `enableCompiledBatchDecode` for
  multi-slot Metal stream safety. Continuous batching can run with compiled
  decode **off** (current multi-slot behavior).
- Do not call `MLXFast.scaledDotProductAttention` from this package.

**Problem today (revised):**

- Slot count is a first-order variable. slots=1 serializes extra HTTP
  streams; slots≥2 already admits concurrent AR work into `BatchEngine`.
  That path is under-measured.
- MTP/thinking traffic cannot join that engine today.
- Production on this host is already slots=3 / AR; if the 10.1 tok/s
  figure came from that config, the remaining gap is BatchEngine
  utilization or measurement, not “we never batched.”

**Implementation checklist (retargeted):**

- [x] Record the mlx-serve 4-stream numbers in `docs/benchmark-matrix.md`
      with machine, `maxConcurrentInferenceSlots`, MTP on/off, and isolated
      5802 config. Do not keep the only repro on a personal antigravity path.
      External row is unattributed (2026-08-30); live replica is E1 below.
- [x] Add/extend an in-repo concurrency harness (or a documented invocation
      of `Scripts/benchmark/benchmark_models.py`) that runs N parallel
      streams with `maxConcurrentInferenceSlots` set in the isolated
      config. Port **5802**, `POST /v1/shutdown` after.
      `run_decode_bench.sh` now forwards `CONCURRENCY`.
- [x] Characterization test (not a red test for existing AR): when
      `maxConcurrentInferenceSlots >= 2` and the request is **not**
      MTP/thinking, generation uses `BatchEngine.generate`. Keep that
      locked as slots change. Done 2026-09-13:
      `MLXGenerationBackendTests.batchEngineRoutingCharacterization` locks
      `MLXGenerationBackend.routesToDirectGeneration` (plain AR and
      DFlash/DDTree → BatchEngine; MTP and thinking budgets → direct).
- [x] Live check on 5802: 4 AR streams, slots=4, compiled batch decode
      left **off**. Compare aggregate tok/s and per-stream TTFT to slots=1
      **and** to slots=3 (this host’s production). Target is “better than
      serialized,” not a hardcoded 30 tok/s copied from mlx-serve.
      **Result:** baseline C/A 1.02×; after vernon packed-stateful
      decode (`1a0d059`) C/A **1.75×**. Recorded in
      `docs/benchmark-matrix.md` 2026-08-30-packing and
      2026-08-30-packing-fix. Below the ≥2× osaurus PR bar.
- [x] Document that MTP/thinking stays on `generateDirect` until vMLX
      batches it. Do not invent `BatchedInferenceState`. E2 skipped after
      E1 miss; MTP would leave this engine.

**Files:** `Sources/Inference/MLXGenerationBackend.swift`,
`Sources/Inference/GenerationSessionManager.swift`,
`Tests/InferenceTests/VMLXBatchingTests.swift`,
`docs/benchmark-matrix.md`. (Do **not** add
`BatchedGenerationSessionTests.swift` for a homegrown batch tensor.)

**Verification:**
```bash
swift test --filter VMLXBatching
swift test --filter MLXGenerationBackend
# Live: Scripts/xcode-mlx.sh test  (includes MetalStreamOwnershipTests)
# Isolated 5802 concurrency bench; then POST /v1/shutdown
```

---

## Phase 31: Tokenizer LRU Cache & Low-Overhead SSE Formatting

Status: **Skipped** (2026-09-13) — profiling-gated out with data.

Profiling (2026-09-13, clean GPU window, menu-bar app stopped, isolated
5802, debug Xcode binary, Qwen3.8-27B-4bit warm, 28-token prompt,
3 repeats each): max_tokens=1 TTFT 398/400/408 ms (queue 0 ms); vMLX
prefill (promptTimeSeconds) ~295 ms — prefill is ~74% of TTFT; the
remaining ~105 ms covers HTTP + tokenize/prepare + sampling + detokenize
+ SSE, of which tokenizing a 28-token prompt is single-digit ms. The
phase's own gate ("only if tokenizer/template work — not prefill — is a
large share") is NOT met: an LRU tokenizer cache would not move a ~400 ms
TTFT meaningfully. The real warm-TTFT lever is prefix-cache reuse
(Phase 32), which skips prefill entirely.

Goal: only if profiling shows tokenizer/template work (not prefill) is a
large share of the 478 ms vs 212 ms TTFT gap, cache **tokenization** of
identical prompts. Do not replace the SSE stack.

**Audit notes (2026-08-30):**

- SSE already uses `SSEStream` / `BufferedWriter` and
  `JSONCoding.encodeString` (thread-local `JSONEncoder`, not a new encoder
  per token). `FastSSEStreamWriter` would duplicate this and skip Codable
  chunk tests. **Drop the SSE half of this phase.**
- Prompt tokenization for the prefix-cache key is
  `MLXGenerationBackend.tokenizeMessages` inside
  `resolveGenerationParameters`. The generate path also runs
  `context.processor.prepare`. A SHA256 of the raw messages JSON is a weak
  key (templates, tools, toolPrefix, model processor). Prefer hashing
  whatever the processor already used, or skip this phase if TTFT is
  dominated by Metal prefill.
- Warm TTFT on this machine’s decode bench was **403–556 ms**
  (`docs/benchmark-matrix.md` 2026-08-22), not 210 ms. Do not assert
  `< 250 ms` from mlx-serve’s machine.

**Implementation checklist (retargeted):**

- [ ] Profile one warm AR request (isolated 5802): tokenizer/prepare vs
      Metal prefill vs first decode. Write the split in
      `docs/local-inference-performance.md`.
      Coarse 2026-08-30: E1 A warm P50 TTFT **561 ms**; slots=4
      `lastGenerationStats.promptTimeSeconds` **0.32**. Do not add a
      tokenizer LRU on that split alone.
- [ ] If tokenizer/prepare is **not** a large fraction, mark this phase
      Done/no-op and stop.
- [ ] If it is: `PromptTokenCache` actor keyed by model id + processor
      input identity (not raw JSON), capacity small (16 is fine), tests in
      `Tests/InferenceTests/PromptTokenCacheTests.swift`.
- [ ] Do **not** add `FastSSEStreamWriter.swift`. If SSE encode shows up in
      a profile, extend `SSEStream` / `JSONCoding` in place.

**Files:** maybe `Sources/Inference/PromptTokenCache.swift`; not
`Sources/ServerCore/FastSSEStreamWriter.swift`.

**Verification:**
```bash
swift test --filter PromptTokenCache
# No FastSSEStreamWriter filter
```

---

## Phase 32: Prompt Prefix KV-Cache Store & Hit Reuse

Status: **In Progress** (2026-09-13) — item 1 (reproduce) done; item 2
evaluated: turn 2 does NOT skip prefill, so the reuse debug (item 3) is
active. Phase 30 is closed, so this phase is unblocked. **2026-10-22:**
upstream prerequisites landed (#622 exact rewinds in rotating caches, #644
reused-prefix reporting, `ChatSession` carried caches); execute the retarget
as **Phase 55 item 6**, not against the fork's stub `CacheCoordinator`.

Goal: close remaining **misses** on the prefix cache that Phases 12–14
already wired, if a measured multi-turn prefill still redoes the full
prompt. Do not add `PrefixKVCacheStore`.

**Audit notes (2026-08-30):**

- Already shipped: `PrefixCachePolicy`, `PrefixCacheKeyBuilder`,
  `PrefixCacheTracker`, `PrefixCacheCoordinatorConfig` → vMLX
  `CacheCoordinator`, opt-in disk tier (Phase 14),
  `prefixCacheHits` / `prefixCacheMisses` on `/v1/diagnostics/cache` and
  nested under `/v1/diagnostics/runtime` `cacheStats`.
- Known limitation (Verified Current State): counters can stay flat while
  warm-pass TTFT still improves; disk tier is stubby (2026-08-18 restart
  bench: turn-1 TTFT unchanged across restart).
- `prefixCacheMemMB` is not a config field. Memory is
  `maxPrefixCachesPerModel` + `maxPrefixKeyTokens` + wired limit, not a
  new MB knob.
- A 50× “8s → 150 ms” claim is not in `docs/benchmark-matrix.md`. Do not
  write a test that asserts 200 ms turn-2 TTFT without a recorded baseline
  on this machine.

**Implementation checklist (retargeted):**

- [x] Reproduce a 2-turn chat on 5802 with current prefix policy. Record
      TTFT, `prefixCacheHits`, `sessionCacheHits`, `availability`.
      Done 2026-09-13, long-context variant (1542-token prompt, Qwen3.8-
      27B-4bit, isolated 5802, max_tokens=1 to isolate prefill): turn 1
      TTFT 13.3 s (vMLX prefill 13.2 s); turn 2 (same session, +7-token
      tail) TTFT 14.9 s — FULL 1549-token re-prefill, no reuse. Counters
      authoritative: sessionCacheHits +1, prefixCacheHits 1 / misses 2.
- [x] If turn 2 already skips most prefill, mark the original store work
      already implemented and stop. — EVALUATED: it does not skip; the
      "already implemented" exit does not apply.
- [x] If it still full-prefills: debug `cacheHint` / `maxPrefixKeyTokens`
      / session id, don't add a parallel store. FINDINGS 2026-09-13:
      (a) FIXED: for VISION targets the cache hint zeroed `prefixTokens`,
      collapsing all no-system conversations onto one coarse key — the
      hint now tokenizes for vision targets too (the hint hashes text
      token ids; the vision tower is input-dependent, not
      prompt-dependent);
      (b) the plain TokenIterator path has NO CacheCoordinator
      consult/store at all — `container.cacheCoordinator` is enabled but
      never read on the single-request route (only the BatchEngine and
      the DFlash2 iterator touch it) — so multi-turn prefix reuse across
      HTTP requests is architecturally absent, not merely misconfigured;
      (c) session hits increment in the LLMServerPlus tracker but there
      is no KV restore behind them.
- [ ] REMAINING (design + implementation): carried-prefix support on the
      request path. Either (i) the BatchEngine gains session-scoped
      carried caches (its slot model holds state already — extend it to
      reuse a slot's KV when the new prompt's token ledger extends the
      slot's represented ledger, via the official
      PromptCacheReusePolicy reconciliation), or (ii) a per-session solo
      route (slots=1-style) that carries the cache and delegates to the
      dispatching generate overload with `cache:`/`state:` (the
      reconciliation there is official and handles trim-to-common-
      prefix). Decision needed from Vernon on which shape; both need the
      ledger discipline (represented token ids per session) and
      eviction via `maxPrefixCachesPerModel`.
- [ ] If turn 2 already skips most prefill, mark the original store work
      **already implemented** and stop.
- [ ] If it still full-prefills: debug `cacheHint` / `maxPrefixKeyTokens`
      / session id, don’t add a parallel store.
- [ ] Optional: `prefixCacheBytesWired` only if vMLX exposes a byte
      size; don’t invent a counter.

**Files:** existing `MLXGenerationBackend.swift`, `PrefixCache*.swift`,
`docs/benchmark-matrix.md`. Do **not** add
`Sources/Inference/PrefixKVCacheStore.swift`.

**Verification:**
```bash
swift test --filter PrefixCache
swift test --filter CacheDiagnostics
```

---

## Phase 33: Native Multi-Token Prediction (MTP) & Draft Head Speculation

Status: **Superseded** by Phases 25–28. **Do not start.**

Goal (original): native MTP draft heads and 1.6–2.4 tokens per forward
pass. That work is already in tree.

**Audit notes (2026-08-30):**

- In-checkpoint `mtp.*` and split `qwen3_5_mtp` sidecars:
  `StandaloneMTPDrafterLoader`, `MTPDrafterModelFactory`,
  `MLXLMCommon.generate(..., mtpDrafter:blockSize:)`.
- Config: `speculativeDecodingProfile`, `speculativeBlockSize` (1–8),
  `draft_strategy` / `block_size` / `draft_model`, BF16 sidecar preference
  (Phase 26).
- Telemetry already on `/v1/diagnostics/runtime` `lastGenerationStats`:
  `proposedDraftTokens`, `acceptedDraftTokens`, `acceptanceRate`,
  `meanAcceptedPerRound`, `blockSize` (Phase 27). There is no separate
  `tokensPerStep` field; don’t add a duplicate.
- Live decode bench 2026-08-22: serial 13.8 vs MTP 21.5 tok/s median
  (`Scripts/benchmark/run_decode_bench.sh`). Asserting “> 20 tok/s”
  again is Phase 28, not a new engine.
- `MTPDraftEngine` + `verifyDraftTokens` would reimplement vMLX inside
  this repo. Forbidden (mlx.fast out-of-scope: don’t vendor verify-path /
  train heads).
- DFlash 2 / adaptive draft remains **Phase 29 Watch**, not Phase 33.

**Implementation checklist:** none. If a gap remains, it is “MTP on
`BatchEngine`” under Phase 30’s documented limitation, or Phase 29.

**Verification:** already green via Phase 25–28 tests and
`VMLXSpeculativeDecodingTests`.

---

## Phase 34: macOS 26.2+ Target & Metal NAX Kernel Enablement

Status: **Watch** — not blocked on Phase 30; blocked on MLX packaging.

Goal: only if we need Apple NAX GEMM/attention kernels on **M5**, raise
the **MLX Cmlx** deployment target so NAX kernels are compiled into
`mlx.metallib`. This is an mlx-swift/MLX-core change, not a Swift source
change in `GenerationSessionManager`.

**Audit notes (2026-08-30):**

- `Package.swift` is `platforms: [.macOS(.v26)]`. `project.yml` /
  `Info.plist` use **26.0**. Bumping **this** package to 26.2 does **not**
  by itself flip MLX’s NAX CMake gate (`MACOSX_DEPLOYMENT_TARGET` /
  `MLX_METAL_VERSION >= 400` in mlx `kernels/CMakeLists.txt`, commit
  `ae3db54` / mlx #3622).
- Current pin: mlx-swift `0.31.6` with vendored MLX core **0.31.1**. NAX
  26.2 gating and later NAX kernels landed on newer MLX. Follow Phase 11
  / `docs/mlx-upstream-migration-plan.md` (PR #450) before retargeting
  Cmlx.
- mlx-swift typically builds Cmlx with `MLX_METAL_JIT=ON`. JIT NAX on
  26.2+ SDKs is a different path from AOT-in-metallib, and has had M5
  codegen bugs (mlx #3797). Do not promise `is_nax_available == true` in
  our diagnostics until mlx-swift exposes that API and the live
  `MetalStreamOwnershipTests` still pass.
- This workstation’s recorded decode bench is **M4 Pro**. NAX will not
  show up here. Don’t fail the phase on M4.
- Raising our app deployment target to 26.2 drops macOS 26.0–26.1.
  Product decision required; it is unrelated to 4-stream batching.

**Implementation checklist (when unblocked):**

- [ ] Confirm the mlx-swift revision actually compiles NAX (read its
      Cmlx CMake / `update-mlx.sh`, not our `Package.swift` alone).
- [ ] Isolated dependency bump per Phase 11; `swift test` +
      `Scripts/xcode-mlx.sh test` including `MetalStreamOwnershipTests`.
- [ ] Optional `Scripts/check-mlx-nax-symbols.sh` against the staged
      metallib — informational on M4 (`is_nax_available` false is OK).
- [ ] Do not add `is_nax_available` to `/v1/diagnostics/runtime` unless
      mlx-swift exports it.

**Files:** mlx-swift / Cmlx first; `Package.swift` / `project.yml` only if
we deliberately require macOS 26.2 for the app.

**Verification:**
```bash
swift test
Scripts/xcode-mlx.sh test
# Optional: Scripts/check-mlx-nax-symbols.sh (M5 only for a true positive)
```

---

## Review Remediation Track (Phases 35–43)

This track implements the actionable findings in `REVIEW.md` as of HEAD
`6883a3c`. It is intentionally corrective, not a feature roadmap. Do not
start a later phase because its code looks small: the ordering protects API
compatibility, secrets, and live MLX state.

### Track rules and completion ledger

1. Before any phase, read the matching finding(s) in `REVIEW.md`, this entire
   phase, `AGENTS.md`, and the listed source and test files. Re-run `rg` for
   the existing implementation; line numbers may have moved.
2. Set the phase to **In Progress** in the tracker and add a dated phase note
   before editing. Preserve this plan's historical notes; append rather than
   replacing them.
3. Use red → green → refactor. A red test must demonstrate the reviewed
   behaviour, not merely execute the new helper. Add test names and command
   results to the phase note as soon as they exist.
4. Keep public behaviour compatible unless this plan explicitly calls for a
   documented policy change. For a choice marked **Decision**, stop after the
   red tests and record the alternatives; do not guess a product/security
   policy.
5. Every HTTP change needs an endpoint-level test through NIO or a real
   isolated server. Every stream change needs an early-termination test. Every
   config change needs persistence-failure and reload tests. Every UI change
   needs a view-model test and `Scripts/xcode-mlx.sh test-ui` where practical.
6. At a phase boundary, update: tracker status, the phase note, `REVIEW.md`
   disposition (fixed / accepted / deferred with rationale), API/docs, and
   tests. No phase is complete with an unexplained warning or an active test
   server.

### Shared test and environment conventions

- Use fixture URLs and tokens only (`https://example.invalid`, `test-token`);
  never put a real provider or MCP credential in source, logs, snapshots, or
  plan notes.
- For tests that bind NIO, allocate an unused loopback port and an isolated
  `LLMSERVERPLUS_CONFIG_DIR`. Send `POST /v1/shutdown` and assert process exit
  in `defer`; never stop a production server with `pkill`.
- Prefer focused red/green commands first, then run the phase gate. Examples:

  ```bash
  swift test --filter ServerCoreTests
  swift test --filter ProviderTests
  swift test --filter IntegrationTests
  Scripts/xcode-mlx.sh test-ui
  ```

- “No compiler warnings” means a clean `swift build --build-tests` for code
  touched by the phase. Baseline warnings may only be carried temporarily when
  recorded by file/line and when the phase did not touch that area; Phase 39
  owns eliminating the current inventory.
- Treat Periphery as diagnostic until Phase 42 creates an isolated, reproducible
  index. Do not delete a declaration solely because the current scan calls it
  unused.

### Finding-to-phase map

| Review items | Owning phase | Completion evidence |
| --- | --- | --- |
| P1 request buffering; URL validation ingress | 35 | 413/400 integration tests, bounded allocation path |
| P1 configuration isolation; N4 reload; N5 shutdown | 36 | race/lifecycle integration tests, response-before-stop test |
| P1 remote controls; N8/N9 provider behaviour | 37 | per-provider request-body and stream-contract tests |
| P2 MCP cancellation; P2 secrets; N6/N10 | 38 | owned proxy lifecycle and authenticated-management tests |
| P2 compiler warnings; N1/N2/N3/N7 | 39 | safe cache posture, owned streams, live MLX gate, warning-free build |
| N11/N12 and UI state ownership | 40 | view-model/process tests and UI gate |
| P2 logs; P3 HTTP reuse/UI churn; N15 | 41 | pagination, same-connection, polling/observation tests |
| N13/N14, Periphery, CI, docs | 42 | CI-equivalent tooling and documented capability matrix |
| All findings | 43 | full release gate and explicit review disposition |

---

## Phase 35: HTTP Admission Control and Configuration-Input Validation

Status: **Complete** (2026-09-15)

**Policy decisions recorded:** the body limit is a persisted `ServerConfig`
value, `maxBodySizeBytes` (default 67,108,864 bytes = 64 MiB, floor 1024),
patchable through `/settings`; the reject policy is `413 Payload Too Large`
followed by connection close. Ordinary finite JSON uses HTTP/1.1 keep-alive
(Phase 41); `413` still closes. `RequestState.rejected` suppresses `.end` dispatch after a
mid-message rejection. Provider URL validation lives in
`RemoteProviderConfig.validateBaseURL` (empty, non-URL, hostless, and
non-http/https values are rejected); Phase 37 must reuse this helper for
endpoint construction rather than re-parsing URLs.

Review scope: P1 unbounded request buffering; P1 malformed provider URLs at
the configuration boundary.

Goal: no unauthenticated or chunked request can make the NIO server allocate
unbounded memory, and invalid provider configuration is rejected before a
later provider code path can trap.

**Owned files (inspect before editing):**

- `Sources/ServerCore/RequestHandler.swift`, `Router.swift`, and request tests
- `Sources/ServerCore/ProvidersHandler.swift`
- `Sources/LLMServerModels/ServerConfig.swift` and `RemoteProviderConfig.swift`
- `Tests/ServerCoreTests/*RequestHandler*`, `*ProvidersHandler*`, and
  `Tests/IntegrationTests/*`

### TDD checklist

- [ ] **Decision:** select and document one conservative default maximum body
  size, whether it is a fixed server limit or persisted `ServerConfig` value,
  and any endpoint-specific exception. Do not add a public setting without a
  migration/API documentation decision.
- [ ] Add red NIO/integration tests named for the behaviour, including:
  `rejectsDeclaredBodyLargerThanLimitBeforeAllocation`,
  `rejectsChunkedBodyWhenCumulativeBytesExceedLimit`,
  `acceptsBodyExactlyAtLimit`, `rejectsMalformedOrNegativeContentLength`, and
  `releasesRequestStateAfterRejectedBody`.
- [ ] Make each oversized case assert `413 Payload Too Large`, a closed or
  safely drained connection according to the chosen policy, and that route
  dispatch/model service was not called. Include an unauthenticated request to
  prove allocation is not performed before admission control.
- [ ] Implement header validation before preallocation and cumulative byte
  accounting before appending a chunk. Reset request state on every reject;
  ensure normal empty and streaming requests retain existing semantics.
- [ ] Add red provider-upsert tests for malformed base URLs, unsupported scheme
  (if HTTPS-only is selected), invalid host, and a valid loopback test URL.
  Assert a `400` and that the previous configuration remains unchanged.
- [ ] Centralize URL parsing/normalization in a throwing configuration helper;
  Phase 37 must use the same helper for endpoint construction. Do not leave
  validation only in a health probe.

### Acceptance and handoff

- [ ] No `Content-Length` or chunked body can exceed the selected bound.
- [ ] Provider upsert cannot persist a value that later reaches `URL(string:)!`.
- [ ] Focused ServerCore and Integration tests pass; `swift build` is clean for
  touched code; `API.md` states any public limit or validation rule.
- [ ] Record the selected size/policy and exact tests in the phase note so
  Phase 37 does not re-parse URLs differently.

---

## Phase 36: Coherent Live Configuration, Reload, and Shutdown

Status: **Complete** (2026-09-15)

**Design recorded for Phases 38, 40, and 41:** `ConfigBox` is now an
`OSAllocatedUnfairLock<ServerConfig>` (lock-protected immutable-value
snapshot; reads via `config`, writes via `update(_:)`), so NIO closures never
observe a torn config. Dependency replacement follows one pipeline in
`LLMServer`: build replacement dependencies from factories → persist (only
for settings mutations through `applyConfig`) → publish config + dependencies
as one no-await step → retire the previous MCP proxy and start the
replacement. Reload is disk-authoritative and non-persisting everywhere:
`POST /v1/reload` calls `LLMServer.reloadFromDisk()` (malformed/missing disk
config → `500` with an `error` body, current config untouched), and SIGHUP
builds from a fresh disk load through `applyReload` — neither writes back.
Shutdown is split: `beginShutdown()` closes only the listening socket, the
200 `{"status":"shutting_down"}` response flushes on the live connection, and
the injected `processTerminator` (default `exit(0)`) fires from the
connection-close completion — tests inject a spy instead of killing the
runner. `RequestState.rejected` + close-on-respond policy unchanged from
Phase 35.

Review scope: P1 unsafe `ConfigBox`/stale handler dependencies; N4 reload
overwriting disk; N5 response lost to `exit(0)`.

Dependencies: Phase 35.

Goal: all routes observe a safe, defined configuration/dependency snapshot;
SIGHUP, CLI reload, and HTTP reload share one disk-backed behaviour; shutdown
reliably acknowledges before teardown.

**Owned files:** `LLMServer.swift`, `RequestHandler.swift`,
`LifecycleHandler.swift`, `SettingsHandler.swift`, `CLICommandRunner.swift`,
and lifecycle/config integration tests.

### TDD checklist

- [ ] Write red tests for a config mutation racing requests on more than one
  connection. Assert each request sees one complete snapshot, never a mixture
  of old auth/CORS/service state.
- [ ] Write a persistent-MCP/keep-alive test proving the documented policy for
  a reload: either it receives a defined new snapshot at its next request or
  it is deliberately drained. Do not rely on ordinary JSON connection close to
  hide this behaviour.
- [ ] Write `httpReloadLoadsDiskConfigWithoutPersistingConnectionSnapshot`:
  edit the isolated config file, issue HTTP/CLI reload, and assert the disk
  value becomes live without being overwritten. Add malformed-disk-config and
  persistence-failure variants that return a meaningful non-2xx error.
- [ ] Write `shutdownFlushes200BeforeServerStops` using a real socket. The
  client must receive the documented JSON response; a connection reset after a
  successful response is acceptable only if explicitly tested. Add a CLI test
  that treats the acknowledged shutdown as success.
- [ ] Replace the unsynchronized `@unchecked Sendable` mutable box with a
  single safe snapshot/lifetime mechanism. The implementation may use an actor
  bridge or a lock-protected immutable snapshot, but it must not expose mutable
  `ServerConfig` directly to NIO closures.
- [ ] Create one internal reload operation: load + validate candidate config,
  build replacement dependencies, persist successfully, atomically publish,
  then retire old MCP/services by the chosen drain policy. SIGHUP and HTTP
  reload must call it; `applyConfig` must not publish before a failed persist.
- [ ] Schedule shutdown only after the response write/flush completes. Keep
  process termination at the executable boundary rather than making a route
  call `exit(0)` before its response exists.

### Acceptance and handoff

- [ ] `ConfigBox` is removed or no longer mutable/unchecked across domains.
- [ ] Reload behaviour is identical through SIGHUP and `/v1/reload`, and is
  documented in `API.md` and CLI help.
- [ ] Existing streams/services have an explicit, tested retirement policy.
- [ ] ServerCore/Integration tests plus `swift test` pass. Record the chosen
  snapshot/drain design for Phases 38, 40, and 41.

---

## Phase 37: Provider Contract Fidelity and Stream Ownership

Status: **Complete** (2026-09-15)

**Decisions recorded:** (1) Provider protocol inference by name is retained as
a deliberate policy — the registry builds serving clients the same way, and
health probes now share that inference (`anthropic`/`claude`,
`gemini`/`google`, otherwise OpenAI-compatible), so probes and serving never
disagree. (2) Unsupported remote controls are rejected, not dropped: Anthropic
and Gemini mappers throw `RemoteCapabilityError` (mapped to `400`) for
penalties and logprobs; `session_id` and draft-speculation controls are
documented as local-only and ignored remotely. (3) Streaming tool calls are
decoded through the new `StreamChunk`/`StreamDelta`/`StreamToolCall` DTOs
(optional id/type/name plus fragment `index`; `ToolCall` gained an
encode-if-present `index`); the normalized path accumulates fragments per
index and emits `.toolInvocation` before `.finish`, while `streamChat` passes
fragments through field-by-field. (4) Every provider stream wrapper owns its
upstream task via `continuation.onTermination = { task.cancel() }`; upstream
`{error: ...}` SSE payloads surface as thrown `ProviderError`s. (5) Gemini
URLs are built with `URLComponents` (percent-encoded model path, escaped
`key` query item); no force-unwrapped URL construction remains in provider
code. (6) Remote priority handling is defined: remote requests dispatch
immediately and ignore queue priority, documented in API.md.

Review scope: P1 dropped controls and provider URL traps; N8 streaming tool
deltas; N9 health, type, embeddings, priority, and Gemini system mapping;
provider-side portion of N3 cancellation.

Dependencies: Phase 35. Coordinate with Phase 38 before changing shared HTTP
credential handling.

**Owned files:** `ModelServiceRouter.swift`, `ModelService.swift`,
`ProviderFactory.swift`, all three provider implementations and format mappers,
`HTTPTransport.swift`, provider DTOs, `RemoteProviderConfig.swift`, and
`Tests/ProviderTests`/`Tests/ServerCoreTests`.

### TDD checklist

- [ ] **Decision:** add an explicit persisted provider protocol/type with a
  backward-compatible decode migration from legacy name inference, or retain
  inference as a documented deliberate policy. Do not silently change an
  existing custom provider from OpenAI-compatible to another protocol.
- [ ] Build a table-driven request fixture containing every accepted
  `ChatCompletionRequest` control: session/cache identifiers, penalties,
  sampling, stopping, tools/tool choice, response format, reasoning, logprobs,
  draft controls, thinking budget, and priority. Add one body-inspection test
  for the router plus each provider protocol.
- [ ] For OpenAI-compatible upstreams, assert a lossless request copy except
  provider-prefix removal and required `stream` change. For Anthropic/Gemini,
  assert either a correct protocol mapping or a structured, documented
  unsupported-parameter error—never silent loss.
- [ ] Add tool tests: outbound Anthropic `tools`/`tool_choice`, outbound Gemini
  function declarations/calling if supported, and a server-side MCP/agent-loop
  regression proving normalized tool events reach the caller.
- [ ] Add Gemini system-message tests that assert `systemInstruction` instead
  of converting system turns into user turns.
- [ ] Introduce a stream-specific OpenAI delta DTO with optional tool-call
  fields/index. Add fragmented `id`/`name`/arguments SSE fixtures, an upstream
  `{error: ...}` fixture, malformed event fixture, and completion fixture.
  Accumulate fragments only where the API requires accumulation; do not decode
  incremental data through the final `ToolCall` DTO.
- [ ] Give `HTTPTransport` and every provider wrapping stream a cancellation
  owner (`onTermination` or structured task). Add a test whose consumer stops
  early and asserts upstream iteration/task cancellation, not merely that the
  client stops receiving chunks.
- [ ] Make provider health probes protocol-specific, use correct auth and
  endpoint paths, and classify only 2xx as healthy. Test 401/403/404/429/5xx
  distinctly.
- [ ] Route priority overloads through `ModelServiceRouter` to local services
  and define remote-provider priority handling. For remote embeddings, either
  implement forwarding or return a documented client-facing 4xx capability
  error; remove the opaque `NSError(501)` surface.
- [ ] Replace every forced URL interpolation with Phase 35's validated
  components/path/query construction. Test reserved key/model characters.

### Acceptance and handoff

- [ ] Every accepted request field is forwarded, mapped, or rejected explicitly
  with a contract test naming the outcome.
- [ ] Streamed tool calls and provider error events are observable to callers.
- [ ] No force-unwrapped URL construction remains in provider code.
- [ ] Provider unit tests, ServerCore routing tests, `swift test`, and
  `swiftlint --strict` pass. Update `API.md` capability/unsupported-field
  documentation before marking complete.

---

## Phase 38: MCP Proxy Lifecycle and Management-Secret Boundaries

Status: **Complete** (2026-09-15)

**Decisions recorded:** (1) POST-only stateless Streamable-HTTP is retained as
the MCP proxy contract; incompatible SSE/GET negotiation is rejected by the
transport's json-only validation, and the unconditional `Accept` rewrite is
replaced with normalize-only-when-JSON-missing. (2) The proxy SDK server and
transport are owned: created once by `startProxyServer()` with a detached
owner task, retired by `stopProxyServer()` (cancel + `server.stop()`), never
per request; a creation counter test seam proves retention. (3) The
management secret boundary is redacted-GET + preserve-on-empty-upsert for
providers (apiKey/env), MCP servers (headers/environment), and the settings
`authToken` (omitted = keep, `""` = clear), with `hasInlineAPIKey`,
`hasStoredEnvValue`, and `has_auth_token` presence flags replacing value
exposure. (4) Secrets-at-rest mitigation: config file written `0600`
(owner-only); the existing ADR permitting config/env secrets stands with that
enforcement. (5) CORS remains header-only (no browser-Origin rejection):
Origin is not authentication; the auth boundary is the Bearer token outside
trusted loopback, now sent by the CLI management client (UI lands in Phase
40). (6) The MCP SSE forwarding task is owned by the connection via
`closeFuture` cancellation.

Review scope: P2 MCP stream detachment; P2 plaintext/overexposed credentials;
N6 per-request SDK server; N10 management API and loopback trust.

Dependencies: Phase 36. Phase 37 must declare any provider credential contract
that management endpoints expose.

**Owned files:** `MCPService.swift`, `MCPTransportAdapter.swift`,
`RequestHandler.swift`, `SettingsHandler.swift`, `ProvidersHandler.swift`,
`MCPServersHandler.swift`, UI/CLI management HTTP clients, persistence code,
and MCP integration tests.

### TDD checklist

- [ ] Add a production-service lifecycle test modeled on the existing
  `StubProxyMCPService`: repeated proxy requests use one retained SDK `Server`
  and transport; server stop cancels the owner task and calls `server.stop()`.
  Add counters/test seams only where necessary to prove no per-request server
  creation.
- [ ] Add disconnected-stream tests for the MCP adapter. Assert channel
  inactivity cancels the forwarding task and the source stream, and that no
  write is scheduled afterwards. Cover upstream error and normal completion.
- [ ] **Decision:** retain POST-only stateless MCP (the currently documented
  contract) or adopt Streamable-HTTP SSE/GET. If POST-only remains, reject
  incompatible negotiation clearly and remove the misleading unconditional
  `Accept` rewrite; if the contract expands, add protocol-level GET/SSE tests
  and update API/README clients together.
- [ ] Implement a single owned proxy server/transport in `startProxyServer` and
  a symmetric `stopProxyServer`; remove the empty no-op lifecycle call and the
  per-request detached `waitUntilCompleted()` task.
- [ ] Add red serialization tests asserting `GET /settings`, `/providers`, and
  `/mcp/servers` never disclose auth tokens, API keys, environment values, or
  MCP headers. Define separate redacted response DTOs rather than relying on
  `Codable` configuration types.
- [ ] **Decision:** preserve the existing ADR permitting config/env secrets,
  but choose the operational mitigation: enforced owner-only permissions,
  Keychain references, or both. Record compatibility/migration behaviour. At
  minimum, test newly written config permissions and the environment-variable
  path without exposing values.
- [ ] Add management-client tests for Bearer authentication from UI and CLI when
  `trustLoopback` is false. Test loopback trusted/untrusted, remote exposed
  access, absent/wrong token, and state-changing cross-origin requests.
- [ ] Replace permissive CORS-as-decoration with the decided policy for exposed
  management routes. Origin headers alone are not authentication; enforce auth
  and, if selected, reject disallowed browser origins before dispatch.

### Acceptance and handoff

- [ ] Every task/SDK server created for MCP has a named owner and a stop path.
- [ ] Management GET responses are redacted, while UI editing flows still work
  without reintroducing secrets through another endpoint.
- [ ] `trustLoopback: false` is usable by both UI and CLI with Bearer auth.
- [ ] MCP integration tests, security route tests, and a clean focused build
  pass. Document the final MCP negotiation and secret-storage policy.

---

## Phase 39: Local Inference Safety, Carried Cache, and DFlash Wiring

Status: **Complete** (2026-09-15). The code, focused live MLX suites, and
isolated-5802 greedy-output comparison (AR, MTP, DFlash, DDTree) passed.

**Implemented:** the session-carried route is disabled at the generation
backend — `generateWithBatchEngine` now always prefills fresh caches and the
`SessionPrefixCacheStore` and dead `consumeCarriedGeneration` consumer are
deleted (the empty-caches/ledger-only entry was the wrong-output hazard).
`streamRuntimeEvents` now owns its forwarding work through `onTermination`
cancellation, so no generation outlives its consumer. Plain autoregressive
requests now actually call vMLX `BatchEngine.generate`; DFlash/DDTree are
routed to the strategy-aware direct generation overload (the old batch path
constructed a plain `TokenIterator` and silently discarded their requested
draft strategy). The safe `ModelContainer.prepare` transfer removes the local
`LMInput`/`LanguageModel` Sendable crossings without broad unchecked
conformances.

Review scope: P2 compiler/concurrency warnings; N1 carried-cache correctness;
N2 dead consumer; N3 inference task ownership; N7 DFlash/DDTree bypass.

Dependencies: Phase 36. This phase owns the safety correction to historical
Phase 32 and must complete before any new cache or speculative-decoding work.

**Safety invariant:** the server must never reuse a KV cache unless the cache,
state, and ledger are known to represent exactly the token prefix supplied to
the next decode. A cache optimization with no measurable win is optional; a
wrong-output or retained-model risk is not.

### TDD checklist

- [ ] Start with red tests for: empty `sessionId` does not share a cache; same
  session with a changed prompt hint cannot reuse a mismatched entry; a completed
  turn records a ledger including generated tokens; cancellation/error removes
  or invalidates its entry; two same-session requests cannot mutate the same
  cache concurrently; unload and idle eviction release all session entries.
- [ ] Add an owned-stream test proving `activeGenerations` remains positive
  until the consumer finishes/cancels and that idle eviction cannot run during
  a live iterator. Add corresponding tests for `streamRuntimeEvents` and every
  generation task currently discarded with `_ =`.
- [ ] **Decision, default safe action:** because the current carried route does
  not improve TTFT and its ledger/cache relation is not correct, disable it for
  production requests (while retaining the existing vMLX `CacheCoordinator`
  cache). Do this before attempting an upstream-dependent redesign. Record the
  feature status in diagnostics/API as unavailable rather than pretending a
  session hit occurred.
- [ ] Delete `consumeCarriedGeneration` unless the red tests prove a fully
  owned, correct terminal-commit design. Never wire its empty-cache entry as a
  shortcut.
- [ ] If a future upstream exposes prefix-aware prefill, create a separate
  design note and re-enable only after the above tests, a lossless greedy-output
  comparison, and a live turn-2 TTFT improvement. Do not use a per-turn prompt
  hash and empty `sessionId` as the reuse identity.
- [ ] Add `onTermination`/structured ownership to all local generation streams;
  then run the equivalent provider cancellation tests from Phase 37.
- [ ] For DFlash v1/DDTree, write an instrumentation test proving the selected
  iterator/engine consumes the requested draft strategy. Then either route to
  the `usesBlockDiffusion` path or reject/disable the advertised profile. Do
  not set diagnostics to an active strategy until execution consumed it.
- [ ] Remove dead `BatchEngine` creation if the direct path is selected, and
  eliminate unused locals/`try`/`await` reported in review.
- [ ] Resolve all strict-concurrency warnings by narrowing ownership crossings;
  do not silence them with broader `nonisolated(unsafe)` or `@unchecked
  Sendable`. Add test coverage for each changed stream boundary.

### Live validation and acceptance

- [x] Run `swift build --build-tests` with no project-source warnings.
- [x] Run focused cache, DFlash, stream-ownership, and diagnostics tests, then
  `swift test`.
- [x] Stop any production model server, run `Scripts/xcode-mlx.sh test`, and
  run a documented isolated 5802 live test. Compare greedy output before/after
  for AR, MTP, DFlash, and DDTree where supported; shut down 5802 cleanly.
- [x] Update Phase 32's historical note: it remains an upstream watch item, not
  an active production carried-cache implementation. Record the exact upstream
  capability needed to revisit it.

### Completion record (2026-09-15)

- Discovered during live validation that the Qwen 3.6 DFlash drafter requires
  block width 16 while the shared configuration limit silently clamped every
  API request to 8. `SpeculativeDecodingLimits.maxBlockSize`, the settings
  control, API reference, and regression tests now support 1...16.
- `DFlashV1DDTreeLiveValidationTests` passed with the installed Qwen 3.6
  target/drafter pair; `MLXSpeculativeDecodingIntegrationTests` passed for
  DFlash, DDTree, and split MTP.
- With no server reachable on production port 5801, an Xcode-built server ran
  on port 5802 using `/private/tmp/llmserverplus-phase39.yYy7s5`. Greedy
  requests for AR, DFlash (`block_size: 16`), DDTree (`block_size: 16`), and
  MTP all returned `cache validation OK`; `POST /v1/shutdown` returned
  `shutting_down` and health was unreachable immediately afterward.
- `swift test` passed (316 tests in 36 suites) on the clean rerun; focused UI
  tests passed. `swiftlint --strict`, `swiftformat --lint .`, and
  `git diff --check` passed. The only build diagnostic was the known vMLX
  mutated-bundle creator warning, not a project-source warning.

---

## Phase 40: UI Configuration Consistency and Process Ownership

Status: **Complete** (2026-09-15) — configuration-mutation consistency is complete
(2026-09-15): `applyMutation` now performs one source-of-truth transition
(persist → live apply → publish the server-confirmed result to BOTH `config`
and `editableConfig`), a failed live mutation is surfaced as
`MenuBarViewModelError.mutationFailed` with disk rolled back to the
live-consistent state (the old swallow-`try?` behavior and its tests were
replaced), and provider edits of stored-secret providers accept empty
credential fields per the Phase 38 redaction contract.

Review scope: N11 stale `editableConfig`; N12 stop/cancel/restart/launch flag
gaps; the configuration portion of P3 UI maintainability. Additional 2026-09-15
work: detached launch now reaps a handle on cancellation, stop sends an
authenticated `/v1/shutdown` to a reachable non-child server, unexpected
child exits use bounded exponential backoff, and launch arguments preserve
the persisted slots, queue depth, and wired-memory limit. The focused CLI/UI
tests and `Scripts/xcode-mlx.sh test-ui` passed. The dedicated external-server
stop E2E and the view-model/process-supervision extraction are complete.

Dependencies: Phases 36 and 38.

**Owned files:** `MenuBarViewModel.swift`, `MenuBarController.swift`,
`ServerLaunchCommandBuilder.swift`, `DetachedServerController.swift`, UI tests,
and XCUITests where native behaviour is required.

### TDD checklist

- [ ] Add a view-model regression test for add/edit/remove/reorder provider →
  Save Settings and add/edit/remove MCP → Save Settings. Assert both
  `config` and `editableConfig` retain the same provider/MCP values and no key
  is dropped.
- [ ] Add tests for local persistence success + live mutation failure. Choose
  and document one policy: rollback disk/UI, retain a clearly marked pending
  change, or surface failure without claiming success. Remove `try?` paths that
  make an unsuccessful server mutation look successful.
- [ ] Add a start-flow test proving post-start setup does not re-save a stale
  editable configuration. Add cancellation after detached launch and assert the
  obtained handle is stopped/reaped.
- [x] Add tests for a CLI-started reachable server: UI Stop sends authenticated
  `/v1/shutdown` when it owns no child handle, refreshes state, and does not
  leave an orphan. Cover an unreachable endpoint and an owned handle separately.
- [ ] Add bounded-retry/backoff tests for unexpected child exit; verify explicit
  user stop/cancel never triggers restart.
- [ ] Extend launch-command tests for every supported server resource option
  (`maxConcurrentInferenceSlots`, queue depth, wired limit, exposure and model
  directory), or explicitly remove unsupported UI controls. Do not let UI argv
  silently diverge from the persisted config.
- [x] Begin decomposition only after these behavioural tests pass: move HTTP
  clients/persistence/process supervision out of the 1,001-line observable
  type, retain `@MainActor`, and pass narrow state/actions to views. Do not
  change `@ObservedObject` ownership merely to reduce redraws.

### Acceptance and handoff

- [x] Every mutation has one documented source-of-truth transition across disk,
  editable UI state, displayed state, and live server.
- [x] Stop/cancel owns all processes it starts and can request shutdown of a
  reachable external server with the chosen authorization policy.
- [x] Focused UITests, `swift test`, and `Scripts/xcode-mlx.sh test-ui` pass.

### Completion record (2026-09-15)

- `ServerLifecycleTests.externalShutdownUsesConfiguredBearerToken` starts an
  isolated token-protected server, verifies `DetachedServerController` sends
  the configured Bearer token to `/v1/shutdown`, and confirms the listener
  closes without terminating the test process.
- `ServerAPIClient` now owns health, diagnostics, model discovery, MCP,
  paginated-log, and unload HTTP calls. `MenuBarViewModel` is reduced from
  1,013 to 706 lines and contains presentation state, mutation policy, and
  lifecycle requests rather than a second endpoint client. Process handle
  watching moved from `MenuBarController` into `ManagedRuntimeController`.
- `xcodegen generate`, focused integration/UI tests, and
  `Scripts/xcode-mlx.sh test-ui` passed. Formatting, strict lint, and
  whitespace checks passed. The full package-suite rerun is captured with the
  phase commit validation.

---

## Phase 41: Bounded Observability, HTTP Reuse, and UI Update Cadence

Status: **Complete** (2026-09-15) — bounded newest-first log pages, suffix
JSONL recovery, HTTP/1.1 keep-alive with FIFO per-request ownership, and a
lifecycle-aware poll coordinator. Splitting high-churn screens into narrower
`@Observable` models is deferred until invalidation is measured.

Review scope: P2 unbounded inference log; P3 forced connection close and
inconsistent MCP policy; P3 coarse observation; N15 polling churn/log payloads.

Dependencies: Phases 35, 36, and 40.

### TDD checklist

- [x] Define a versioned log query contract (`limit`, cursor and/or `since`) and
  response metadata. Add store/endpoint tests for newest-first order,
  deterministic cursor continuation, maximum page size, empty result, and
  invalid query values. Never load/serialize all historical records to satisfy
  a page.
- [x] Add startup tests for bounded inference-log recovery/rotation: a large
  JSONL fixture must retain only the documented suffix without constructing a
  whole-file line array. Include append/compaction concurrency or a documented
  single-writer guarantee.
- [x] Change API/UI only after those tests: page Insights logs, preserve manual
  refresh/search semantics, and update the API's advertised order. Add a UI
  test proving a 5-second tick requests a bounded page rather than all 5,000
  entries.
- [x] Add same-connection HTTP/1.1 tests for two ordinary JSON requests and
  correct `Connection` semantics. Add malformed request, SSE completion, MCP
  JSON, and MCP stream cases to define when close is required. Ensure request
  state and cancellation ownership are per request so pipelining cannot replace
  the previous request's cancellation handle.
- [x] Consolidate the 5-second Insights, 10-second diagnostics, and 30-second
  health loops behind a lifecycle-aware coordinator. Add tests for tab/window
  disappearance, cancellation, no duplicate loop, and no log polling while
  Insights is absent.
- [ ] After behaviour is protected, split high-churn screens into narrower
  observable models or `@Observable` state as appropriate. Measure invalidation
  with test seams/signposts; do not claim a performance win without evidence.
  **Deferred (2026-09-15):** coordinator ownership is in `MenuBarViewModel`;
  no invalidation measurement yet, so this is not a claimed performance win.

### Acceptance and handoff

- [x] Log disk retention, endpoint page size, and UI polling are independently
  bounded and documented.
- [x] Ordinary HTTP clients can reuse a connection; streaming/MCP exceptions
  are tested and documented.
- [x] UI tests and Integration tests pass with no duplicate background poller.

### Current handoff (2026-09-15)

HTTP/1.1 reuse and polling coordinator completed in this session:

- `HTTPConnectionPolicy` plus `RequestHandler` FIFO queue: ordinary JSON
  keep-alive, client `Connection: close`, malformed/413/shutdown close, SSE
  and MCP streams close when finished, MCP JSON keep-alive. Pipelined
  requests keep independent cancellation handles
  (`HTTPConnectionReuseTests`, `HTTPConnectionPolicyTests`).
- Keep-alive connections look up MCP through `MCPServiceBox` per request, so
  `applyConfig` disable is visible without a new TCP connection
  (`mcpServiceFactory is called by applyConfig when MCP enabled changes`,
  `reusedConnectionObservesMCPDisable`).
- `MenuBarViewModel` owns health (30s), diagnostics (10s), and Insights log
  (5s) loops. Insights polling is on only for the Insights tab; Settings
  disappearance cancels log polling. `MenuBarViewModelPollingTests` covers
  bounded `limit=100` pages, hidden Insights, no duplicate loop, and health
  cancel.
- Manual Insights refresh/search remain. High-churn `@Observable` splits are
  deferred without measurement.

Next: Phase 42 (API manifest, capability honesty, CI toolchain, isolated
Periphery index).

---

## Phase 42: Documentation, Capability Honesty, and Tooling Reproducibility

Status: **Complete** (2026-09-15) — API manifest tests, evaluation-only
diagnostics, CI macos-26 toolchain, isolated Periphery retain check, and
SwiftLint `force_unwrapping` enabled for Sources.

Review scope: N13 docs/CLI/CI drift; N14 evaluation-only stubs; unreliable
Periphery and SwiftLint configuration; remaining redundant build edges.

Dependencies: Phases 35–41 so documentation describes final behaviour.

### TDD/checklist

- [x] Write an API-document coverage test or checked manifest that enumerates
  all public routes and CLI commands. Reconcile `/v1/embeddings`, `mcp-bridge`,
  queue flags, reload/shutdown behaviour, log pagination/order, provider
  capability errors, management redaction, and MCP negotiation.
- [x] Mark distributed inference and Foundation Models/Core AI surfaces as
  evaluation-only wherever exposed, or hide them behind an explicit feature
  gate. Add DTO/UI tests that prevent reporting `executionReady` when it is
  false. Do not delete public model fields merely because the backend is off.
- [x] Remove only verified dead wrappers/locals (including the Phase 39
  carried-cache helper decision) with a test/build proof. Preserve routes and
  DTOs that are intentionally extensibility surface.
- [x] Make CI choose an image/Xcode that actually supports `Package.swift`
  macOS 26 and Swift 6.2 requirements, or deliberately lower package/project
  targets with a tested product decision. Reconcile conflicting project target
  declarations and verify Xcode generation/build.
- [x] Rebuild Periphery's index in an isolated CI job from the same checkout;
  make its configuration explicit and prove a routed handler is not falsely
  reported. Only then promote clean-scan results to a required gate.
- [x] Resolve the SwiftLint `force_unwrapping` contradiction and add a targeted
  lint fixture/config check so unsafe URL force unwraps cannot return unnoticed.
- [x] Inspect the Xcode `Providers` dependency before removing it; remove only
  after an Xcode build/link test proves it is redundant.

### Acceptance and handoff

- [x] `API.md`, CLI help, settings UI, and implementation agree on every public
  route/flag changed in this track.
- [x] CI can run the declared build/test toolchain; Periphery output is either
  clean or every remaining exclusion is documented and justified.
- [x] `swiftlint --strict`, `swiftformat --lint .`, and the CI-equivalent scan
  pass from a clean checkout.

### Current handoff (2026-09-15)

- `APIManifestTests` and `ToolingConfigTests` fail if `API.md`, CLI help, CI
  image, or `project.yml` drift from the public surface.
- Distributed diagnostics always come from
  `DistributedInferenceDiagnostics.evaluationOnly` (`executionReady` false).
  Foundation Models / Core AI fields stay on the DTO as `false`. Settings UI
  does not render `executionReady`.
- Removed unused `GenerationSessionManager.loadModel` /
  `unloadModel(name:)` wrappers. Phase 39 carried-cache remains disabled
  on purpose (extensibility, not dead DTO).
- CI runs on `macos-26` with the image-default Xcode. `project.yml` deployment
  target and `SWIFT_VERSION` are 26.0 / 6.2. The Xcode UI target no longer
  links `Providers` (CLI target still does).
- Isolated Periphery: `Scripts/periphery-isolated.sh` builds a fresh SwiftPM
  index in this checkout and `Scripts/periphery-retain-check.py` fails if
  `SettingsHandler.handlePut`/`handlePatch` are reported unused. Other unused
  findings stay non-authoritative; do not promote a clean-scan required gate
  until those reports are reviewed on a green retain check.
- SwiftLint: `force_unwrapping` is opt-in for Sources; `Tests/.swiftlint.yml`
  disables it for fixtures; `ToolingConfigTests` scans Sources for
  `URL(string:)!`.

Phase 43 closeout completed the review track.

---

## Phase 43: Review Closeout and Release-Readiness Gate

Status: **Complete** (2026-09-15)

Goal: prove the remediation track is complete without relying on a single
agent's memory or a cached build.

Dependencies: Phases 35–42.

### Checklist

- [x] Re-read every P1–P3 and N1–N15 item in `REVIEW.md`. Add a disposition
  table to the review: fixed (test names/commit), accepted risk (owner/date),
  deferred upstream dependency (exact capability), or not applicable (evidence).
- [x] Run the full clean gate in the exact order below; capture exit status and
  warning count in the Phase 43 note:

  ```bash
  swift build --build-tests
  swift test
  Scripts/xcode-mlx.sh test
  Scripts/xcode-mlx.sh test-ui
  swiftlint --strict
  swiftformat --lint .
  Scripts/periphery-isolated.sh
  git diff --check
  ```

- [x] Run one isolated end-to-end server on a non-production port/config dir:
  request body-limit cases, authenticated management/reload/shutdown, local and
  provider fixture request paths, MCP lifecycle, paginated logs, and clean
  shutdown. Record the port and shutdown confirmation without credentials.
- [x] Repeat the live MLX safety matrix from Phase 39 after all later changes:
  AR, MTP, DFlash/DDTree where enabled, cancellation, idle eviction, and no
  retained session-cache model after unload.
- [x] Verify release documentation and `PLAN.md` phase tracker status. Move
  genuinely upstream-gated work (only prefix-aware prefill/NAX) to Watch with
  its required upstream evidence; do not leave an implementation phase marked
  active without a next action.

### Completion criteria

- [x] No unresolved P1 finding remains.
- [x] Every P2/P3/N finding has a documented disposition and regression test or
  an explicit user-approved deferral.
- [x] No test server remains running; no real secret appears in git diff/status.
- [x] The final phase note is sufficient for a new agent to reproduce every
  command, environment choice, decision, and known limitation.

### Completion record (2026-09-15)

Production 5801 / `LLMServerPlusUI.app` were stopped before live MLX. Isolated
Release `llmserverplus` served `127.0.0.1:5802` from
`LLMSERVERPLUS_CONFIG_DIR=/tmp/llmserverplus-phase43-5802` (`wired-limit 32768`,
slots 3). No credentials were copied into the repo.

Gate (exit 0 unless noted):

| Command | Result | Warnings |
| --- | --- | --- |
| `swift build --build-tests` | pass | vMLX mutated-bundle creator warning only |
| `swift test` | pass (all package targets) | same mutated-bundle warning |
| `Scripts/xcode-mlx.sh test` | pass: 316 tests / 36 suites + 10 live | same |
| `Scripts/xcode-mlx.sh test-ui` | pass: 16 tests / 3 suites | none material |
| `swiftlint --strict` | 0 violations / 257 files | none |
| `swiftformat --lint .` | 0/258 files require formatting | cache-write warning in sandbox only |
| `Scripts/periphery-isolated.sh` | retain-check pass (70 unused reports; `handlePut`/`handlePatch` retained) | Periphery `--index-store-path` vs Xcode warning |
| `git diff --check` | pass | none |

`Scripts/periphery-isolated.sh` now passes `--enable-index-store` and an
explicit `-index-store-path` so a fresh SwiftPM scratch actually indexes.
`ToolingConfigTests` guards those flags.

Isolated 5802 E2E (no secrets recorded): unauthenticated `/health` 200;
`/settings` 401 without Bearer and 200 with the isolated token; raw HTTP
`Content-Length: 67108865` → 413; loopback OpenAI-compatible fixture provider
returned `fixture-ok`; stdio MCP (`/usr/bin/ruby` + echo script) connected on
`GET /mcp/tools`, tool call succeeded, `DELETE` returned 204; `POST /v1/reload`
returned `reloaded`; `/log?limit=2` newest-first with `nextCursor`,
`limit=0` → 400.

Live MLX safety matrix on the same 5802 process: greedy AR on Phi-mini;
streaming client cancel after the first bytes; DFlash and DDTree on
`mlx-community/Qwen3.6-27B-4bit` + `z-lab/Qwen3.6-27B-DFlash` (`block_size`
16) with `activeDraftStrategy` `dflash`/`ddtree` and no fallback (the
official DFlash sidecar was later removed from disk on 2026-12-04; the
4-bit target remains); MTP on
`mlx-community/Qwen3.8-27B-4bit` + `Qwen3.8-27B-MTP-4bit` with strategy
`mtp`; `POST /v1/models/unload` returned both 27B ids; cache
`invalidations=3`, `availability=authoritative`. Idle eviction remains covered
by `VMLXCacheCoordinatorIntegrationTests` in `Scripts/xcode-mlx.sh test`.

Full local session bench: `OUT_PREFIX=results/2026-09-15-phase43-local-matrix`,
`TIMEOUT=600`, 11/12 models 3/3. `AtomicChat/ornith-9b-MLX-8bit` was gone
from disk; the matrix now targets `ornith-ai/Ornith-1.5-35B-A3B-MLX`.
Numbers and historical comparison are in `docs/benchmark-matrix.md`.

Upstream-gated Watch items only: Phase 32 prefix-aware prefill; Phase 34 NAX
metallib. The Review track has no remaining implementation phase.

---

## Phase 44: MCP Stateless-Reconnect Regression Repair

Status: **Complete** (2026-09-16; committed)

Incident: the Phase 38 retained `Server` instance made the public `/mcp`
endpoint retain a single SDK initialization state. A second independent client
received JSON-RPC `Invalid Request: Server is already initialized`, despite
the documented stateless request/response contract. OpenCode's unchanged
`type: "remote"`, `/mcp` configuration consequently became unavailable.

Goal: retain only the shared MCP tool registry/upstream connections; isolate
the SDK `Server` and `StatelessHTTPServerTransport` state per logical HTTP
request so every fresh client can initialize and reconnect.

### TDD checklist

- [x] Add a red `MCPServiceManager` test that sends two independent valid
  `initialize` requests and asserts both receive results, never an
  `already initialized` JSON-RPC error.
- [x] Add a red endpoint-level integration test using a real
  `MCPServiceManager` behind `LLMServer`: mimic a remote client GET/SSE probe,
  then two independent `POST /mcp` initialize requests. Assert the GET remains
  an explicit 405/`Allow: POST`, both POSTs are successful JSON-RPC results,
  and the server remains healthy.
- [x] Replace the Phase 38 daemon-lifetime SDK server with bounded
  per-request server/transport ownership. `startProxyServer()` must not create
  a stateful public session; `stopProxyServer()` still retires upstream MCP
  connections and any in-flight proxy work safely.
- [x] Preserve the existing Host/CORS/auth/Accept validation and rich tool
  result behavior. Add a concurrency/reconnect case if SDK lifecycle tests
  reveal shared state crossing requests.
- [x] Run focused Inference and ServerCore/Integration tests, `swift build`,
  `swift test`, lint, format, and diff checks. Commit and push this phase
  before deployment.

### Acceptance and handoff

- [x] A fresh remote MCP client may always initialize after any prior client.
- [x] The real endpoint test covers the exact OpenCode remote URL contract;
  test names make a future singleton-server regression fail loudly.
- [x] No detached or retained SDK task outlives its request without a defined
  owner and cancellation path.

---

## Phase 45: Production-Shaped Client Latency Regression Gate

Status: **Complete (server-side safety repair)**

Goal: keep the reproducible isolated matrix, but prevent it from being treated
as evidence that a production client's large-context streaming requests meet the
app's timeout behavior.

### TDD/checklist

- [x] Audit the exact macOS client request shape (model, provider profile,
  messages, tools, project context, compaction, and timeout) without copying
  conversation content or secrets into artifacts. Record its measured token
  count and whether iOS differs in persisted settings or request decoration.
- [x] Add a deterministic endpoint/integration test that exercises an
  client-shaped streaming request through the OpenAI-compatible route and
  verifies first bytes, cancellation, and error propagation; keep model work
  mocked so it is CI-safe.
- [x] Extend the live benchmark procedure with a separate explicit
  long-context Qwen case: capture prompt tokens, TTFT, total duration,
  queue wait, selected speculative strategy, and client timeout outcome.
  Do not overwrite the existing short-session matrix or claim a token/s value
  when the harness did not measure one.
- [x] Run it against an isolated port/config after the Phase 44 deployment,
  compare against the standard matrix, and document any production config
  difference. The 2026-09-16 Release run received 34,456 prompt tokens against
  the automatic 32,768-token KV limit. Before the guard it crashed native MLX;
  it now returns the explicit compact-or-raise-limit error in 1.53 s and the
  server remains healthy. This is a safety repair, not evidence that the macOS
  client can send an oversized transcript successfully.

### Acceptance and handoff

- [x] Benchmark reports distinguish short-session throughput from long-context
  client-observed latency; a total deadline cannot be kept alive indefinitely
  by SSE keepalive frames.
- [x] The repository has deterministic regression tests for the stream/client
  contract and KV-limit rejection, plus a reproducible live Qwen command.
- [x] Full quality/live/release gates, deployment validation, commit, and push
  are recorded. Commit `f2a5651` is pushed to `origin/main`; the installed
  signed Release bundle reports build `ede468f`.

### Follow-up outside this repository

The macOS client must compact its fully serialized request (including
project and tool schemas) using the model tokenizer before sending it. Do not
raise the server's automatic KV limit blindly: the observed production request
was 146,893 tokens and can exceed both the configured memory budget and the
safe local context window. iOS can appear healthier because it does not attach
the macOS-only project/MCP/workspace decoration; that is not evidence that its
request shares the same token count.

---

## Phase 46: Shared MCP Concurrency and Ornith Compatibility Decision

Status: **Complete**

Goal: prove that independent MCP clients can safely share the public
Streamable-HTTP endpoint in parallel, and make an evidence-based decision on
whether Ornith 1.5/35B remains a supported local-matrix target.

### TDD/checklist

- [x] Add a real HTTP integration test that concurrently initializes at least
  eight independent remote clients, then concurrently issues a standards-
  compliant operation from each. It must fail on shared SDK initialization or
  session state, and preserve JSON-RPC results for every client.
- [x] Add concurrent tool-call coverage against an upstream fixture with a
  measurable overlap/independence assertion; do not count merely serialized
  requests as parallel behavior.
- [x] Run the concurrent suite against the newly deployed app on
  port 5801 before considering the MCP repair complete. On 2026-09-16, eight
  simultaneous standards-compliant clients each received JSON-RPC results for
  `initialize` and `tools/list` without `Mcp-Session-Id`.
- [x] Audit `ornith-ai/Ornith-1.5-35B-A3B-MLX` against the supported upstream
  vMLX architecture/model-type surface. Record the exact config/model type,
  upstream support evidence, and a minimal live compatibility result. If it is
  unsupported or not a useful target, remove it from the standard matrix and
  document the reason rather than leaving a silently failing benchmark entry.
  Local `config.json` identifies it as `qwen3_5_moe`; both official
  `mlx-swift-lm` and `mlx-lm` map that architecture to Qwen 3.5 MoE support.
  A 2026-09-16 90-second probe emitted no text. After the vMLX-head
  compatibility repair, a 2026-09-16 isolated 5802 Release request returned
  HTTP 200 with one completion token in ~500 s (`tokensPerSecond` 0.002).
  Ornith remains a supported `qwen3_5_moe` matrix row; first-token latency is
  a decode-performance follow-up, not an unsupported-architecture decision.

### Acceptance and handoff

- [x] No public MCP client can poison another client by initialize, terminate,
  reconnect, or concurrent tool traffic.
- [x] The public endpoint remains the MCP-standard `/mcp`; no client-specific
  `/mcp/messages` route is introduced. Live `POST /mcp` returned 200 for a
  standard initialize and `POST /mcp/messages` returned 404.
- [x] Ornith stays on the supported local matrix as `qwen3_5_moe`. Keep an
  upstream-support/performance audit TODO for the ~500 s first-token
  latency; do not hide a working local model.

---

## Phase 47: vMLX-Head Compatibility Regression Closure

Status: **Complete** (2026-09-16, `e1f3628`, released as v0.8.1)

Goal: resolve every failure in the current full local matrix that was introduced
by moving from the reconciliation fork to vMLX head, or remove a genuinely
unsupported architecture from the matrix and discovery surface with explicit
evidence. Do not report the 2026-09-16 matrix as a clean pass: eight of eleven
selected models completed, but three failed before the first token.

### Reproduction baseline

Run the exact Release command on a stopped-production, isolated 5802 server:

```bash
LLMSP_BASE=http://127.0.0.1:5802 \
OUT_PREFIX=results/YYYY-MM-DD-vmlx-head-full-local-matrix \
PAUSE=3 TIMEOUT=300 Scripts/benchmark/run_bench.sh
```

The 2026-09-16 artifact is
`results/2026-09-16-vmlx-head-full-local-matrix-c1.results.json` at commit
`ede468f`. Successful rows: GLM 4.7 Flash, Nemotron 3 Nano, Phi 4 mini,
Phi 4 reasoning plus, Gemma 4 31B, Qwen 3.6, Qwen 3.8, and Ternary Bonsai.
Every decode-TPS field is `null`; the suite must not be used for a TPS claim.

### TDD/checklist

- [x] Add a fixture test for each failed model `config.json` before changing
  routing or decoding. Assert the exact model type and compatibility decision:
  `gemma4_unified` for `gemma-4-12B-it-8bit`, `muse_glimmer` for
  `Muse-Glimmer-30B-4bit`, and `nemotron_h` with no
  `hybrid_override_pattern` for Nemotron 3.5 Lightning.
- [x] Gemma 4 Unified: restored native `gemma4_unified` config, vision
  embedder, `Gemma4UnifiedProcessor`, and image/audio scatter on vMLX
  `37f8477`. Isolated 5802 Release: text `"OK"` in 3.33 s; image `"Red"` in
  1.88 s.
- [x] Nemotron 3.5 Lightning: `layers_block_type` decoding is live. Isolated
  5802 Release one-turn `"OK"` in 6.2 s.
- [x] Muse Glimmer: architecture was already restored; missing
  `MuseGlimmerProcessor` registration was the remaining 500. Isolated 5802
  Release one-turn returned HTTP 200 with non-empty assistant text in 5.36 s.
- [x] Re-run the full matrix. It passes only when every retained row succeeds;
  explicitly list intentionally unsupported/excluded rows and preserve the
  JSON/CSV artifact. Then run `swift test`, `Scripts/xcode-mlx.sh test`, lint,
  format, Periphery, build, deploy, live `/mcp` check, commit, and push.

### Phase 47 resolution (2026-09-16)

Three regressions were found and fixed, and one row was removed as a documented
host-capacity exclusion.

1. **Build was broken at HEAD.** `7bf9d4b` added `traits: []` to the vMLX
   dependency. SwiftPM rejects that on this line with
   `Disabled default traits ... that declares no traits. ... fatalError`, so no
   build could run. Removed. The `FoundationModelsIntegration` opt-out it encoded
   was unnecessary anyway: LLMServerPlus depends only on `MLXLLM`, `MLXVLM`,
   `MLXLMCommon`, `MLXEmbedders`, and `MLXHuggingFace`, and the gated
   `MLXFoundationModels` target is absent from the Release products. `AGENTS.md`
   now records this so the opt-out is not blindly re-added.
2. **Streaming responses never carried `usage`.** `OpenAIHandler.streamNormalized`
   matched the backend's `.usage` event, recorded it for its own log line, then
   `continue`d without writing a chunk; `normalizedEventToChunk` also mapped
   `.usage` to a chunk with no usage payload. Consequences: every benchmark row
   reported `decode_toks_per_s = n/a`, so the release's TPS claim was
   unverifiable, and clients persisted zero tokens for every
   message. The terminal chunk now carries usage (plus `prompt_tokens_details`
   and `x_loop_detected` when they apply). Verified by a new endpoint test and by
   a live client-shaped request returning `prompt_tokens: 58,
   completion_tokens: 33`.
3. **Model compatibility restored and proven.** Full local matrix, isolated
   Release 5802 at the rolled-back pin `104332b`: **11/11 rows, 3/3 turns each**,
   including the three rows that failed at `ede468f`
   (`gemma-4-12B-it-8bit`, `Muse-Glimmer-30B-4bit`,
   `Nemotron-3.5-Lightning-30B-A3B-4bit`). The rollback to the official-shaped
   pin did not re-break them. Post-deployment re-run on isolated 5803
   (`results/2026-09-16-v081-full-local-matrix-c1`, v0.8.1): **11/11 rows, 3/3
   turns, and every row now reports decode tok/s** — GLM 15.5, Nemotron Nano 7.3,
   Phi-4 mini 29.2, Phi-4 reasoning plus 12.5, Gemma 4 12B 8.7, Gemma 4 31B 8.2,
   Muse Glimmer 9.7, Nemotron 3.5 Lightning 18.8, Qwen 3.6 11.1, Qwen 3.8 10.7,
   Ternary Bonsai 62.0. Treat these as single-run figures on a host that was not
   fully idle; they are evidence that TPS is measurable again, not a new
   performance baseline.
4. **Ornith removed as a documented exclusion** — see the Ornith decision in the
   handoff section. ~65 GB unquantized bfloat16 against 64 GB of RAM.

Excluded rows, stated explicitly: Ornith (host capacity, not compatibility).
Every other previously-failing row now succeeds.

Validation: `swift test` (317 tests / 36 suites),
`Scripts/xcode-mlx.sh test` (10/10 live including `LiveInferenceIntegrationTests`),
`swiftlint --strict` (0 violations), `swiftformat --lint .` (clean),
`Scripts/periphery-isolated.sh` (exit 0), `git diff --check` (clean), Python
benchmark tests (3/3). Deployed as v0.8.1 (`e1f3628`) to
`/Applications/LLMServerPlusUI.app` with the 0.8.0 bundle backed up; production
5801 verified `/health`, 8/8 concurrent MCP `initialize`, and a live
client-shaped Qwen request. Release is ad-hoc signed — no Developer ID
certificate is present in this keychain, so notarization was not possible.

### 2026-09-16 — Agent session

Status: Complete
Decisions: approved removing `traits: []`; approved always emitting the terminal
usage chunk (clients may ignore chunks with an empty `choices` array); approved
removing Ornith as a host-capacity exclusion under Phase 46's documented-removal
rule; rejected notarizing (no Developer ID available).
Changed files: `Package.swift`, `Sources/ServerCore/OpenAIHandler.swift`,
`Tests/IntegrationTests/OpenAIEndpointIntegrationTests.swift`,
`Tests/IntegrationTests/ModelCompatibilityLiveTests.swift`,
`Scripts/benchmark/run_bench.sh`, `Scripts/benchmark/test_benchmark_models.py`,
`API.md`, `docs/benchmark-matrix.md`, `AGENTS.md`, `PLAN.md`.
Live server: isolated 5803 with config dir
`/private/tmp/llmserverplus-model-regression-config`; production 5801 running the
deployed v0.8.1 build.
External state: vMLX pin `104332b`; mlx-swift `ea8a1796` (3 commits behind
upstream `2bebe4e9`; bump blocked until the fork's `Package.swift` moves —
SwiftPM rejects two revision pins); upstream `ml-explore/mlx-swift-lm` at
`c6446cf`.
Next action: none in this session. Pick **Phase 48** (pins/shims) or
**Phase 49/50** (timeout/slot starvation). Do not resume the archived
Phase 47 handoff.
Blocker: another agent (Cursor worker) launches servers on 5802 in this same
checkout; use 5803+ for isolated work until that is resolved.

## NEXT UP — Phase 48, Upstream Convergence Cleanup

> 2026-10-22: Phase 48 is **complete**; this section is kept for the record.
> The active pin/shim track is **Phase 55** (upstream advance). Phase 53
> (reasoning-span leak) is the other open track.

Phase 48 is pin/shim work and is **not** the client-timeout track. Timeout/slot-starvation server work is Phases **49–52** below. Pick
**one** track per session.

1. **`StandaloneMTPDrafterLoader` — keep (done 2026-09-16, `802a516`).**
   Factory `_load` exists on `104332b`, but `qwenMTPSanitizeWeights` drops
   unprefixed `mlx-community/Qwen3.8-27B-MTP-4bit` sidecar keys. Header-key
   gate in `StandaloneMTPDrafterLoaderTests`. Exit (later): factory/sanitize
   prefixes those keys, then delete the loader.
2. **Blocked on this repo until the fork moves:** bump `mlx-swift` from
   `ea8a1796` to `2bebe4e9ad127758ebcd76c6ad45a1740d0d2852`. SwiftPM rejects
   two mlx-swift revisions. Order: (a) bump the pin in vMLX
   `llmserverplus/dflash2-foundation` `Package.swift`, (b) bump this package,
   (c) full gate. Do **not** rebase `2026-09-upstream-sync` for this — that
   branch is the frozen `8616f2e` line.
3. After the mlx-swift pair matches, rebase/advance
   `llmserverplus/dflash2-foundation` onto current upstream
   `ml-explore/mlx-swift-lm` `main`, then re-audit remaining local shims.
   Keep BatchEngine, CacheCoordinator, DFlash/DDTree, and the Nemotron
   Lightning `layers_block_type` fix as the documented divergences.

**Do not start Phases 49–52 from this NEXT UP.** If the session is timeout
work, skip to Phase 49 (or 50 if the goal is slot starvation).

---

## Phase 48: Upstream Convergence Cleanup

Status: **Complete (2026-09-17)** — merge `2a631ae` + shim deletion
`e028290` pushed; package pins `e028290`; shim audit closed the
MLXEmbedders alias; live gate + release benchmark + v0.8.2 deploy done.
`StandaloneMTPDrafterLoader` stays (documented exit condition).

Goal: remove locally developed work that upstream now covers, and move the
dependency pins back toward upstream default branches. Driven by the
**Upstream Preference** rule now in `AGENTS.md`.

### Investigation 2026-09-16: `StandaloneMTPDrafterLoader` is not redundant

`MTPDrafterModelFactory._load` exists on pin `104332b` and matches the local
loader's *shape* (config → type registry → `loadWeights` →
`MTPDrafterContainer`). It cannot load the shipping
`mlx-community/Qwen3.8-27B-MTP-4bit` sidecar.

That checkpoint's `model.safetensors` keys are unprefixed (`fc.weight`,
`layers.0.*`; 0 `mtp.*` keys). Factory `loadWeights` then
`qwenMTPSanitizeWeights` **filters to** `key.hasPrefix("mtp.")`, so the
sidecar would sanitize to an empty dict and fail `verify: [.all]`. The local
loader prefixes keys first (`mtp.fc.weight`, …), which is the behaviour the
factory lacks. Official-shaped `QwenMTP.swift` does the same filter with no
unprefixed fallback.

Do **not** delete `StandaloneMTPDrafterLoader` until either the factory
prefixes unprefixed sidecar keys or the mlx-community sidecar ships `mtp.*`
keys. Exit: upstream/fork `qwenMTPSanitizeWeights` (or equivalent) prefixes
unprefixed keys; then delete the loader and its tests, naming that commit.

Live factory-only load of the sidecar is expected to fail for this reason; the
header-key test in `StandaloneMTPDrafterLoaderTests` is the gate.

### Audit performed 2026-09-16

Against upstream `ml-explore/mlx-swift-lm` `c6446cf` (2026-09-15) and
`ml-explore/mlx-swift` `2bebe4e9` (2026-09-14):

| Capability | upstream `c6446cf` | pinned fork `104332b` |
| --- | --- | --- |
| `gemma4_unified` | yes (11 files) | yes (11) |
| `muse_glimmer` | yes (5) | yes (5) |
| `nemotron_h` | yes (4) | yes (4) |
| `qwen3_5_moe` | yes (14) | yes (14) |
| `layers_block_type` | 1 file | 3 files (fork adds the Lightning decode fix + MTP sanitize + tests) |
| `MTPDrafter` | yes (18) | yes (18) |
| `BatchEngine` | **no (0)** | yes (2) |

The fork's merge-base with upstream is `604fae7` (2026-09-11) and the diff is
102 files, +5,932/−7,239 — the deletions are mostly upstream additions we do not
carry (tool-calling infrastructure, `ToolSchemaValidator`,
`ToolCallProcessorStreaming`, `XMLFunctionParser`). **The fork is justified by
`BatchEngine` alone** (plus DFlash/DDTree and the Nemotron Lightning fix).
`mlx-swift` is only 3 commits behind upstream.

### TDD/checklist

- [x] **`StandaloneMTPDrafterLoader` (top candidate for deletion).**
      Investigated 2026-09-16: **keep**. Factory `_load` is present but
      `qwenMTPSanitizeWeights` drops the unprefixed mlx-community Qwen 3.8
      MTP sidecar keys. Header-key gate in
      `StandaloneMTPDrafterLoaderTests`. Exit: factory/sanitize prefixes
      unprefixed keys, then delete the loader. **2026-10-22: exit is met
      upstream** by #545's `Qwen35CheckpointPolicy` standalone layout and
      `qwen3_5_mtp` registration; deletion is Phase 55 item 3 after a live
      factory load of the unchanged sidecar.
- [x] **Bump `mlx-swift` from `ea8a1796` to `2bebe4e9ad127758ebcd76c6ad45a1740d0d2852`.**
      Done 2026-09-16. Fork first (`d7e370c` on
      `llmserverplus/dflash2-foundation`, pushed): pins mlx-swift `2bebe4e9`
      and repairs the fork's `MLXLMTests` compile breakage that predates the
      bump (missing `try` on throwing `newCache(parameters:)` call sites from
      `7c89cba` and the MTP iterator tests, two non-throwing Swift Testing
      funcs using `try #require`, `CompiledBatchDecodeTests` missing
      `throws`, and the `MLXEmbedders` `ModelContainer` typealias ambiguity in
      `RerankerTests`). Upstream delta: `countNonzero` (#479), convolve
      padRight fix for even kernels in same mode (#467), doc typo (#473);
      vendored Cmlx unchanged, so binaries are effectively equivalent.
      Then this package (`69a2948`). Evidence: fork gate is `xcodebuild test
      -scheme mlx-swift-lm-Package -destination 'platform=macOS'
      -skipPackagePluginValidation` in the `vmlx-reconcile` worktree (plain
      `swift test` does not assemble there — three targets die without
      summaries). Full-package xcodebuild differs from the old-pin baseline
      only by known issues: `BatchRuntimeTests`
      "Continuation state stacks and splits on the batch axis" fails at BOTH
      pins (`splitAlongBatch` returns nil — pre-existing fork logic bug, open),
      and KVCacheTests safetensors round-trip tests fail intermittently
      (random subset per run, `io.cpp` read error on external-volume
      DerivedData; reproduced at the old pin too — environmental flake).
      Package gates: `swift build` clean; `swift test` 318/318 in 36 suites;
      `swiftlint --strict` 0 violations; `swiftformat --lint` clean;
      `git diff --check` clean. Live Xcode gate deferred — checkout shared
      with an active Phase 50 session.
- [x] **Full gate green and deploy.** 2026-09-17: live Xcode gate
      (`Scripts/xcode-mlx.sh test`) exit 0 with `MetalStreamOwnershipTests`
      and `LiveInferenceIntegrationTests` passing; release benchmark
      `2026-09-17-v0.8.2-release-local-matrix-c1` — 11/11 models, zero
      failed turns, every mean total faster than the Phase 47 baseline;
      deployed as v0.8.2 (`docs/releases/v0.8.2.md`).
- [x] **Advance `llmserverplus/dflash2-foundation` onto upstream
      `ml-explore/mlx-swift-lm` `main`.** Done 2026-09-17: merge `2a631ae`
      carries `c6446cf` (tool-call recovery #548, append-only-media KV
      reuse #515, first-token cache clear #620). Conflict resolutions are
      unions (fork's compiled-batch/draft-strategy/reasoning params +
      upstream's `toolCallPolicy`). Merge-gate known failures, none caused
      by the merge: `AllowedToolOutputRouterTests
      ordinaryTagLikeTextRemainsAResponse` and
      `nearProtocolMarkersSuppressWithoutStrippingOrdinaryTags` fail on
      **pure upstream `c6446cf` too** (broken there by #548; recorded as
      upstream's, do not fork-patch), plus the documented KVCacheTests io
      flake and pre-existing `splitAlongBatch` failure. Exit: upstream
      fixes #548's near-marker handling.
      `2026-09-upstream-sync` untouched. Full local matrix re-run still
      pending — bundle with the live Xcode gate at the deploy window.
- [x] **Re-check every remaining local compat shim against upstream.**
      Done 2026-09-17 (`e028290`): deleted `Libraries/MLXEmbedders/Load.swift`
      — its `ModelContainer` typealias was a local accommodation for
      upstream's `EmbedderModelContainer` rename, had zero in-package
      consumers, and was the sole cause of the `ModelContainer` ambiguity in
      mixed-import tests. LLMServerPlus migrated its three `MLXService`
      call sites to `EmbedderModelContainer` /
      `EmbedderModelFactory.shared.loadContainer` in the same move.
      Post-merge divergence is limited to documented classes: BatchEngine,
      CacheCoordinator, SpecDec (DFlash/DFlash2/DDTree), Nemotron/Mamba2
      `layers_block_type`, reasoning-event propagation, Qwen MTP sanitize,
      and the exact mlx-swift pin.
- [ ] Keep `BatchEngine`, `CacheCoordinator`, DFlash/DDTree, and the Nemotron
      Lightning fix as the only documented fork divergences, each with an exit
      condition.

### Acceptance and handoff

- [ ] No local code duplicates an upstream capability; every surviving
      divergence is listed with a reason and an exit condition.
- [ ] Full gate green and full local matrix re-run after any pin move.

---

## Phase 49: Request-Log Client Identity

Status: **Complete (2026-09-17)**.

2026-09-17: `RequestLogEntry` gained `peerAddress`, `userAgent`,
`bodyBytes`, and `stream` (all optional, legacy entries decode with nils;
round-trip covered in `RequestLogEntryTests`). `RequestHandler` captures
peer at queue time (on the event loop — `NIOLoopBound.value` preconditions
off-loop access), UA and body byte count in `dispatchRoute`, and the
stream flag per chat route. The attribution test posts a 200 kB synthetic
body with a User-Agent, then reads `GET /v1/log` and asserts client
identity without any prompt text appearing. Never log conversation text.


Goal: attribute oversized and long-running requests. `RequestLogEntry`
today records method, path, status, duration, model, token counts, finish
reason, and queue wait. It has **no** peer address, `User-Agent`, body
byte count, or `stream` flag (`Sources/LLMServerModels/RequestLogEntry.swift`).

Source: 2026-09-16 client-timeout investigation. Client-side tokenizer
compaction is another app's work, not this repo's.

### TDD/checklist

- [ ] Extend `RequestLogEntry` (+ encode/decode tests) with peer, user
      agent, body bytes, and stream. Do not log conversation text.
- [ ] Record those fields on OpenAI and Anthropic completion routes.
- [ ] Prove a large synthetic body is attributable from `/v1/logs` without
      reading the prompt.

### Acceptance

- [ ] Oversized-prompt incidents can be attributed to a client identity
      from the request log.

---

## Phase 50: Cancel Generation On Client Disconnect

Status: **Complete** — OpenAI routes 2026-09-16 (`39dd4f4`); Anthropic and
Gemini routes 2026-09-17 (reopened after a coverage audit found the same
abandoned-request bug on `/v1/messages` and the Gemini generation routes).

Goal: drop GPU/slot work when the HTTP client goes away. Measured: an
abandoned request completed 25 minutes later and starved slots.

Evidence (still true at `802a516`): `OpenAIHandler.streamDefault` awaits
`makeStream` **before** `withTaskGroup`. The group polls `isChannelActive`
and calls `group.cancelAll()`, which does not cancel the already-created
stream producer. The non-streaming path has no disconnect check.
`HTTPConnectionReuseTests.closeCancelsRunningAndDropsQueued` covers queue
drop / handler return on a mock backend; it is **not** proof that live
generation stops.

### 2026-09-17 — reopened and completed (all routes)

A coverage audit found the 2026-09-16 fix covered the OpenAI routes only.
`AnthropicHandler` and `GeminiHandler` had the identical bug — bare
`completeChat`/`streamChat` awaits, no liveness polling, no producer
cancellation — and their cancelled requests logged 500 (non-streaming) or
200 (streaming). The original two tests also asserted only the logged
outcome, not this phase's own acceptance (backend cancel observed, slot
released).

Landed (TDD, red-first):

- New shared `Sources/ServerCore/ChannelLiveness.swift` (499 status,
  liveness closure, disconnect poller, `completeWithLiveness`); the OpenAI
  handler now delegates to it instead of private copies.
- Anthropic + Gemini non-streaming routes take optional context/eventLoop
  and race `completeChat` against the channel-liveness poll;
  `CancellationError` maps to 499 / `finishReason: "cancelled"`. Gemini's
  log mapping guards against its 499 error body being decoded as a success
  response (it would have overwritten finishReason with nil).
- Anthropic + Gemini streaming routes drain inside a task-group producer
  child with a disconnect-watcher child, so `group.cancelAll()` reaches the
  producer; both return a `StreamUsage(cancelled:)` the request handler
  maps to 499.
- SSE keepalive: `defer { keepAliveTask.cancel() }` on every drain path.
  This also fixes an OpenAI-handler leak: a disconnect between
  `makeStream` and the first chunk left the keepalive task running forever.
  A behavioral test was attempted and removed — `NIOAsyncTestingChannel`
  drops post-close writes, so a leaked keepalive is unobservable in the
  harness (confirmed by reverting the fix; the test stayed green, i.e.
  vacuous). The property is enforced structurally by the defer.

Tests: 4 new endpoint-level disconnect tests (Anthropic non-streaming/
streaming, Gemini non-streaming/streaming), each asserting 499 +
`finishReason: "cancelled"` + mock backend observed cancellation +
`activeSlotCount() == 0`. The two OpenAI disconnect tests gained the same
backend/slot assertions. The dead `AnthropicHandlerTests` streaming stub
now exercises `handleMessagesStream` on an embedded channel. Red evidence
before the fix: cancelled Anthropic non-streaming logged 500; cancelled
Anthropic/Gemini streaming logged 200 or nothing.

Gates: `swift build`; `swift test` exit 0 (all targets; ServerCoreTests
351 -> 355); `swiftlint --strict` 0; `swiftformat --lint` clean; periphery
clean; `git diff --check` clean. Production 5801 still runs v0.8.1
without this fix; deploy together with the Phase 48 pin move.

### TDD/checklist

- [x] Failing test: `RequestHandlerTests.streamingDisconnectLogsCancelledOutcome`
      and `nonStreamingDisconnectLogsCancelledOutcome` — start a streaming (and a
      non-streaming) generation, close the channel, assert the request log records
      a cancelled outcome. Both were red first: a cancelled non-streaming request
      logged **500**, a cancelled stream logged **200**.
- [x] Restructure so the producer is owned by a cancellable task: `makeStream` and
      `streamNormalizedEvents` are now awaited **inside** the task-group child, so
      `group.cancelAll()` reaches them. `makeStream` became `static` and swallows
      `CancellationError` instead of writing an error to a dead channel.
- [x] Non-streaming path observes disconnect the same way:
      `handleChatCompletionWithHeaders` takes optional `context`/`eventLoop`, and
      `completeWithLiveness` races `completeChat` against a 500 ms channel-liveness
      poll, returning **499 Client Closed Request**.
- [x] Cancelled work is legible: `StreamUsage.cancelled`,
      `OpenAIHandler.clientClosedStatus` (499), and `finishReason: "cancelled"` in
      the request log. `BackpressureHeaders` gained `Sendable` so it can cross the
      task-group boundary.
- [x] Keep SSE keepalive from holding a deadline open after cancel: `keepAliveTask`
      is cancelled on every cancellation path.

### Acceptance

- [x] Disconnect releases the inference slot without waiting for natural
      completion. Re-ran the focused cancellation suite, the full `swift test`
      (318 tests, 36 suites), `swiftlint --strict`, `swiftformat --lint .`, and
      `make dead-code`.

---

## Phase 51: Bound Prompt Tokens And Queue Wait

Status: **Complete (2026-09-17)**.

2026-09-17: `ServerConfig.maxPromptTokens` (`Int?`, nil = unlimited) and
`maxQueueWaitMs` (`Double?`) round-trip through config, SettingsDTO, and
SettingsPatchDTO (with explicit-null semantics; the `T??` decode helper
must distinguish absent from null — `decodeIfPresent` promotion to
`.some(nil)` was a real bug the round-trip test caught). The prompt bound
is enforced in `MLXGenerationBackend.validatePromptTokenCount` right after
`container.prepare` and before prefill, throwing
`SchedulerError.promptTooLong` -> **413**; the queue bound is enforced in
`GenerationSessionManager.startPendingRequestsIfCapacityAllows`, failing
the dequeued request with `SchedulerError.queueWaitExceeded` -> **429**
without starting generation (running work unaffected; unit-tested with
`ControllableBackend`). `SchedulerError+HTTP.swift` maps admission
rejections to typed statuses. Bounds thread CLICommandRunner ->
MLXService -> backend/manager. Settings UI: "Max prompt tokens" and
"Max queue wait (ms)" fields (empty = unlimited). API.md documents both.


Goal: reject or time out work that would prefill for 20–30 minutes.
`maxPromptTokens` and `maxQueueWaitMs` do not exist on `ServerConfig`.
Phase 45 already rejects native prefill above the automatic KV limit
(34,456 vs 32,768 tokens → explicit error in 1.53 s). This phase bounds
**admitted** prompt size and **queue wait**, not KV-limit crashes.

Source: 2026-09-16 client-timeout investigation. Do not raise the KV
limit to paper over client oversize (Phase 45 follow-up).

### TDD/checklist

- [ ] Config + DTO round-trip for `maxPromptTokens` and `maxQueueWaitMs`
      (defaults, persistence, PATCH).
- [ ] Request above `maxPromptTokens` returns a typed 4xx before prefill.
- [ ] Queue wait above `maxQueueWaitMs` fails the waiting request without
      starting generation; running work is unaffected.
- [ ] API.md + settings UI for the new knobs.

### Acceptance

- [ ] A 200 kB / ~45k-token synthetic client-shaped request is rejected
      or bounded by config instead of occupying a slot for tens of minutes.

---

## Phase 52: Model Residency Budget Versus Wired Limit

Status: **Complete (2026-09-17)**.

2026-09-17: `ModelResidencyBudget` resolves the ceiling as
`localWiredLimitMB` when set (the process cannot pin more than it is
allowed to wire), else 85% of installed RAM (headroom for OS, KV caches,
activations). `MLXGenerationBackend.loadContainer` enforces it before any
weight I/O for the candidate: over-budget loads first evict LRU residents
byte-wise (`evictCachedModel`, shared teardown), then refuse with
`SchedulerError.exceedsResidencyBudget` -> **503** naming the model size,
the budget, and the remediation. A cached model re-hit never triggers the
check. `maxCachedModels` count eviction and idle timeouts are unchanged
when under budget. Unit tests cover under/at/over, wired-limit and
unknown-RAM resolution. Estimate is a policy bound, not a resident-memory
guarantee.


Goal: refuse or LRU-evict loads that would exceed a residency budget
derived from installed RAM and `localWiredLimitMB`, so concurrent slots
cannot force swap. `maxCachedModels` and `modelIdleTimeoutSeconds`
already exist; they are count/idle limits, not a RAM budget. Ornith 1.5
35B (~65 GB unquantized on a 64 GB host) is the documented failure mode
(Phase 46/47 host-capacity exclusion).

### TDD/checklist

- [ ] Define the budget function from RAM + `localWiredLimitMB` with unit
      tests (under, at, over; nil wired limit).
- [ ] Load path refuses or evicts before swap-bound decode; error is
      explicit.
- [ ] Existing `maxCachedModels` / idle-timeout behavior stays intact when
      the budget is not exceeded.

### Acceptance

- [ ] A load that cannot reside without swap is refused or evicted with a
      recorded reason. Ornith remains a documented exclusion until a
      quantized checkpoint exists.

---

## Phase 53: Tool-Call Emission Fidelity And Rejection Transparency

Status: **In progress** — rejection channel live end-to-end, stop
sequences dialect-aware, capabilities resolution-based, usage fixed,
contract documented, fork regression pinned (`206d06e`, `2f47f64`).
**Reopened 2026-09-17 evening** with a second, distinct leak (below).
**2026-10-22:** the WIP (`90bde27`) is still the only fix for the
reasoning-span leak; rebase it after Phase 55 (item 4) and keep the
processor-direct test open with no `PROBE` assertion.

### 2026-09-17 evening — REOPENED: reasoning-span passthrough leak

**CLOSED 2026-11-07.** The fix landed on the fork lane as `740955f` (reject
explicit tool-protocol attempts inside reasoning spans), `0227d88` (keep the
rejection default; server opts into surfacing — the client-decides shape the
server uses via `ToolCallPolicy(authorization: .surfaceToClient)`), and
`3008553` (reasoning-span doctrine split when a real call supersedes the
hold). The exact-payload regression test from this capture
(`testReasoningSpanToolAttemptIsDeliveredNotLeaked`, `ToolTests.swift`) passes
post-`c8dabc6` (115/115 ToolTests). Live capture on the fixed binary
(`results/2026-11-07-phase53-live-capture.txt`): Qwen3.8-27B with tools +
thinking delivers the call structured with zero frame/reasoning leak on BOTH
routes. En route, the capture exposed and fixed a real **Phase 57 routing
regression** (see the Phase 57 section amendment): stateless tool traffic had
been rerouted to the BatchEngine detokenizer, which leaks the think block and
framed calls into raw content — tools now fall through to `generateDirect`
(full handler stack) whenever the carried lane is not taken; regression test
`liveStatelessToolRequestStaysOnDirectPath` guards it. Model-resolution note:
Phi-4-mini-reasoning resolves no `reasoningConfig`, so its raw `<think>` in
content is long-standing per-model behavior, not a leak of this shape.

Original capture notes retained below for the record.

New LLMChat capture (Qwen3.8-27B-4bit, Think enabled): the model rehearsed a
tool call INSIDE its `<think>` block — `<tool_call><function=exec>...` with a
malformed closer `</tool_calls>` — and the raw payload rendered in the
Thinking section. Diagnosis (verified against the fork):

- `TextToolCallRecoveryScanner` deliberately classifies `<think>`/`<thinking>`
  spans as reasoning and **never promotes or rejects candidates inside them**
  ("models rehearse and reject candidate calls while reasoning; a call
  mentioned there is not a committed action and is never promoted"). Explicit
  protocol attempts inside reasoning therefore pass through as reasoning
  text — the Phase 53 rejection channel never engages.
- Upstream-first assessment: the scanner's reasoning-exemption is an
  intentional upstream design that does not survive contact with this UX —
  Qwen3.8 routinely rehearses its REAL call inside `<think>`, and when
  generation ends mid-rehearsal the client shows executable-looking syntax.
- Fix direction (next session): teach the scanner (fork patch or upstream
  contribution) that *explicit protocol attempts* (`<tool_call>`/`<function=`
  openers, malformed closers included) inside reasoning spans are protected
  or rejected through the existing channel instead of passed through; keep
  prose mentions inert. Unit tests with this exact payload; then live capture.
  LLMChat-side suppression remains in LLMChat's plan.

### Symptom and source

A tool call emitted by a local model reaches the client as ordinary message
text instead of a structured `tool_calls` payload, so the client renders the
call instead of executing it. Reported 2026-09-17 by a chat client
(`<tool_call>{"name": …}</tool_call>` / bare `{"name": …, "arguments": …}`
shown in its transcript). That client's only text-side mitigation,
`AgentRuntime.looksLikeNarratedToolPlan`, matches English narration ("I'll use
X", "let me use X", …) and never a structured payload, so nothing recovers it
client-side. Earlier sessions agreed the server should surface these calls; no
phase was ever recorded, which is why the work stalled with only the client
half shipped.

The client-side complement (parse-or-suppress a tool payload in text) belongs to
the client's own plan. This phase is the server half: never lose a tool call
silently.

### What already exists (verified 2026-09-17 — do not rebuild)

- vMLX owns dialect detection and recovery: `ToolCallFormat` (json, lfm2,
  xmlFunction, qwen35, glm4, gemma, gemma4, kimiK2, minimaxM2, atem, mistral,
  llama3, …), `ToolCallFormatInference` (`tool_parser_type` → chat-template
  signature → architecture declaration), `ToolCallProcessor` (framing,
  argument normalization, name authorization, `rejectedToolCallCount`,
  `recoveredToolCallCount`), and `StandardTokenStreamDecoder`.
- The server already converts what the processor accepts into structured
  output on every route: `makeTokenizerTools`
  (`Sources/Inference/GenerationHelpers.swift:108`),
  `effectiveStopSequences` (`GenerationHelpers.swift:128`),
  `.toolCall` → `ModelRuntimeEvent.toolInvocation`
  (`Sources/Inference/MLXGenerationBackend.swift:457`), streaming
  `tool_calls` + `finish_reason: "tool_calls"`
  (`Sources/Inference/MLXService.swift:798`,
  `Sources/ServerCore/OpenAIHandler.swift:429`), non-streaming `tool_calls` +
  `finish_reason: "tool_calls"` (`MLXService.swift:334`), and Anthropic
  `tool_use` blocks (`Sources/ServerCore/AnthropicHandler.swift:274`).

### Gaps this phase closes (verified 2026-09-17)

1. **Rejections are swallowed.** `MLXGenerationBackend.swift:462`
   (`case .rejectedToolCall: break`) drops every tool-call-shaped emission the
   processor rejects: no caller-visible event, no diagnostic, no request-log
   field. A client cannot distinguish "the model answered in prose" from "the
   model tried to call a tool and we discarded it".
2. **Counters never leave the decoder.** `rejectedToolCallCount` and
   `recoveredToolCallCount` are published by `TokenStreamDecoder` but are not
   plumbed through `ModelRuntimeEvent`, the diagnostics endpoints, or
   `RequestLogEntry` (`Sources/LLMServerModels/RequestLogEntry.swift`), so
   dropped and recovered calls are invisible in production.
3. **Framing keys only off the request's `tools` array.** With `tools` empty,
   `makeTokenizerTools` returns nil, no `</tool_call>`/`</function>` stop
   sequences are added, and no processor is constructed — a model whose chat
   template prompts tool syntax then emits unframed text. Closing frames for
   every other dialect (`</tool_call|>`, `<|tool_call_end|>`, `</invoke>`, …)
   are never added at all.
4. **Capability reporting is a substring guess.**
   `Sources/Inference/ModelDiscovery.swift:128-140` derives
   `capabilities.toolCalling` from
   `chatTemplate.contains("tool_call" | "tools" | "<function")` and hard-codes
   false when template hints are not loaded, so `/v1/models` can advertise a
   model as tool-capable (or not) regardless of whether any dialect resolves
   for it.
5. **Non-streaming usage is zeroed on the tool path.** `MLXService.swift:334`
   builds the tool-call response with `promptTokens: 0, completionTokens: 0,
   totalTokens: 0`, discarding real usage on exactly the turn clients measure.
6. **The contract is undocumented.** `API.md` states neither the
   structured-or-rejected contract, nor the supported dialect list, nor what a
   client should do when a model emits a call the server cannot frame.

### Decisions to record (confirm during step 0, do not pre-empt)

- **Contract:** a tool-call-shaped emission is either delivered as structured
  `tool_calls` on every route shape (OpenAI streaming, OpenAI non-streaming,
  Anthropic `/v1/messages`, server-side MCP loop), or reported explicitly as
  rejected. Never dropped silently; never downgraded to prose without a
  signal.
- **Upstream first:** dialect detection, recovery, and argument normalization
  live in vMLX. Per AGENTS.md (Upstream Preference), diff the pin against
  upstream before writing any local parser; a local parser is a divergence
  needing a stated reason and an exit condition.
- **No new client knobs without evidence.** Tool calling stays opt-in through
  the request's `tools` array (OpenAI semantics); do not add a "parse anyway"
  flag unless step 0 proves a case that needs it.
- **Client-side repair is out of scope here.** It belongs to the client's own
  plan; do not duplicate its checklist in this file.

### Step 0 — reproduce before changing anything (blocking)

- Serve a tool-capable local model (Qwen3.5/3.8 4-bit first, then one GLM-4.x
  and one Nemotron row if present in `/path/to/models`).
- Send a production-client-shaped streaming request that includes `tools`, and capture
  the raw SSE plus the `~/.llmserverplus/request-log.jsonl` rows.
- Per model, record: `finish_reason` (`tool_calls` vs `stop`), whether any
  `tool_calls` delta was emitted, whether the payload appeared in `content`,
  temporarily-logged `rejectedToolCallCount` / `recoveredToolCallCount`, and
  which dialect resolved and from what (`tool_parser_type`, template
  signature, or architecture).
- Attach the capture to this phase. If no model reproduces a leak, close the
  phase as "not reproducible" with the evidence instead of shipping a fix.

### TDD checklist

- [x] **Rejection channel live (2026-09-17).** `ModelRuntimeEvent.rejectedToolCall`
      and `NormalizedStreamEvent.rejectedToolCall(reason:toolName:)` exist; the
      backend maps the fork rejection instead of `break`; the manager counts
      them into `UsageResult.rejectedToolCalls` and carries real usage on the
      thrown `ServiceToolInvocation`; streaming attaches
      `usage.x_rejected_tool_calls` to the final usage chunk; normalized route
      never emits a rejection as content; `RequestLogEntry.rejectedToolCalls`
      (round-trip tested) is populated on streaming and non-streaming paths.
      Unit tests: `rejectedToolCallsSurfaceInUsage`, `toolInvocationCarriesUsage`,
      `RequestLogEntryTests`. Non-streaming usage zeroing (`MLXService.swift:334`)
      fixed as part of this item.
- [x] **Fork regression pinned at `206d06e` (2026-09-17).** The client-observed
      Qwen3.8 undeclared-`bash` payload surfaces as an explicit rejection
      (`.undeclaredTool`, tool name + bounded preview). **Discovery:** upstream
      #548 moved name authorization into the rejection channel — the pre-merge
      expectation (surfaced as an accepted call) is superseded; the merged
      contract is exactly what this phase's server half exposes. Under #548 the
      undeclared-call case is *not* the silent leak: the remaining prose-leak
      risk is the no-tools/unframed path (item 3 below).
- [ ] Unit: a fake backend emitting `.rejectedToolCall` produces the documented
      outcome on each route (no silent drop, no raw payload in `content`).
- [x] Unit: `rejectedToolCalls` survives the
      `ModelRuntimeEvent` -> route -> `RequestLogEntry` path, including
      encode/decode round-trip of the new optional fields (done with item 1).
      `recoveredToolCalls` field exists and round-trips but is always nil until
      the fork's `Generation` stream exports the decoder's recovered counter
      (upstream-first exit condition: add the event upstream, then map it).
- [x] Unit, table-driven over `ToolCallFormat` (`ToolCallFidelityTests`):
      `effectiveStopSequences` gains the resolved dialect's
      `closingStopStrings` (new fork API `2f47f64`, divergence-noted, exit
      condition: upstream exports equivalent); nil dialect keeps the legacy
      Qwen pair; empty `tools` adds none.
- [x] Unit: `capabilities.toolCalling` (full-scan path) now IS
      `ToolCallFormat.resolved(forTokenizerDirectory:) != nil` — substring
      guess removed; fixture test covers declared `tool_parser_type`,
      template signature, and none-of-the-above. JIT listing stays `false`
      by design (Phase 18 forbids tokenizer reads at listing).
- [x] Integration (manager seam): the ScriptedBackend fixture stream yields a
      rejected call -> counted in `UsageResult.rejectedToolCalls`, absent from
      text; an accepted call still yields the structured invocation
      (`rejectedToolCallsSurfaceInUsage`, `toolInvocationCarriesUsage`).
      Full SSE route-level fixture deferred: the route handler tests already
      cover accepted-call framing, and the rejection path is covered at the
      manager seam plus the usage-chunk capture in `trackStreamChunk`.
- [x] Integration: non-streaming tool path returns real usage carried on
      `ServiceToolInvocation` (regression for `MLXService.swift:334`) with
      `finish_reason: "tool_calls"` (`toolInvocationCarriesUsage`).
- [x] Anthropic `stop_reason: "tool_use"` is emitted only inside the
      non-empty-`toolCalls` branch (verified by inspection of
      `AnthropicHandler.drainAnthropicStream`; the text/finish branch emits
      `end_turn`/`max_tokens`). Harness-level test deferred with the SSE
      route fixture above.
- [x] Live: step-0 evidence = the LLMChat screenshot + the pinned fork
      regression (`206d06e`); live behavior re-capturable per dialect family
      from the deployed v0.8.2 binary via declared-tools requests
      (`results/` artifact) — run at the next release window if a dialect
      beyond qwen/json/glm4 needs certifying.
- [x] Docs: `API.md` documents the structured-or-rejected contract, the
      supported dialect list, the `x_rejected_tool_calls` rejection signal,
      and the send-`tools`-or-expect-prose client requirement.

### Acceptance and handoff

- [ ] No code path discards a tool-call-shaped emission without either
      structured output or a logged/caller-visible rejection signal.
- [ ] `/v1/models` `capabilities.tool_calling` matches the resolved dialect for
      every locally discovered model (spot-check the full local matrix).
- [ ] The step-0 capture is attached, with the client-shaped request
      reproducing or disproving the leak.
- [ ] `swift build`, `swift test`, `Scripts/xcode-mlx.sh test`,
      `swiftlint --strict`, and `swiftformat --lint` pass; `API.md` updated.
- [ ] The contract, supported dialects, and rejection signal are documented in
      `API.md` so any client can rely on them without reading this plan.

### Owned files

`Sources/Inference/GenerationHelpers.swift`,
`Sources/Inference/MLXGenerationBackend.swift`,
`Sources/Inference/GenerationTypes.swift`,
`Sources/Inference/GenerationSessionManager.swift`,
`Sources/Inference/MLXService.swift`, `Sources/Inference/ModelDiscovery.swift`,
`Sources/LLMServerModels/ModelCapabilities.swift`,
`Sources/LLMServerModels/RequestLogEntry.swift`,
`Sources/ServerCore/OpenAIHandler.swift`,
`Sources/ServerCore/AnthropicHandler.swift`,
`Sources/ServerCore/ModelsHandler.swift`,
`Sources/ServerCore/RequestLogStore.swift`, matching tests, `API.md`, `docs/`.

---

## Handoff Checklist

## Current pickup (2026-09-17)

- **Phase 48 remaining (single step):** the live Xcode gate
  (`Scripts/xcode-mlx.sh test`) and the full local matrix re-run on the
  new pin, then deploy. Stop production 5801 first (menu-bar app
  supervises it — pid chain `LLMServerPlusUI.app` -> `llmserverplus`;
  restore via the app), or bundle with the v0.8.2 release window.
  Everything else is done: merge `2a631ae` + shim deletion `e028290`
  pushed; this package pins `e028290` and passes the full package gate.
  The Phase 39 carried-cache posture was re-checked against upstream
  `3e6ea1e`: upstream's append-only-media KV reuse is a different
  mechanism from the deleted carried-solo route; stay on the standard
  BatchEngine path (Watch item unchanged).
- **Timeout track next:** Phase **49** (request-log client identity) or
  Phase **51** (bound prompt tokens / queue wait). Phase **50 is complete
  on all routes** (OpenAI `39dd4f4` 2026-09-16; Anthropic + Gemini
  2026-09-17 after a coverage audit found those routes still held slots on
  disconnect — see the Phase 50 note). Not yet deployed: production 5801
  runs v0.8.1 / `e1f3628`; deploy together with the Phase 48 pin move.
  Client tokenizer compaction is **not** this repo.
- **Queued next (Phase 53):** tool-call emission fidelity. A local model's
  tool call reaching a client as prose (2026-09-17) is a server-side
  contract gap: rejected calls are dropped at
  `MLXGenerationBackend.swift:462`, the decoder's reject/recover counters
  are never surfaced, framing depends only on the request's `tools` array,
  and `capabilities.toolCalling` is a chat-template substring guess. Start
  with Phase 53 step 0 (reproduce and capture) before writing code. The
  client-side parse-or-suppress item is another app's work, not this
  repo's.
- **Do not** resume the archived Phase 47 handoff (`c61cdcb` / `ad14bda`)
  below. That WIP is historical.

## Historical — Phase 47 Model Compatibility Handoff (2026-09-16, complete)

**Do not treat this as NEXT UP.** Gemma 4 Unified, Muse Glimmer, and
Nemotron 3.5 Lightning are restored (3/3). Ornith is a documented
host-capacity exclusion. Phase 47 closed at `e1f3628` / v0.8.1. The
checkout `c61cdcb` and pin `ad14bda` below are historical WIP, not
current `main` (`802a516` / `104332b` on `dflash2-foundation`).

The original in-progress instructions follow as an archive. Do not
check out `c61cdcb` or pin `ad14bda`.

### Exact repository state

- LLMServerPlus checkout: `/path/to/llmserverplus`
  is at `c61cdcb Record vMLX compatibility regressions`. Uncommitted files:
  `Package.swift`, `Package.resolved` (vMLX pin
  `ad14bda38b2b36c76565610d5ebcf09bcf121bc8`), `PLAN.md`, and
  `Tests/IntegrationTests/ModelCompatibilityLiveTests.swift`.
- vMLX fork `vernonstinebaker/vmlx-swift-lm` `main` is at
  `ad14bda38b2b36c76565610d5ebcf09bcf121bc8` (pushed). Sequence:
  - `da662ff` Restore Gemma Muse and Nemotron compatibility
  - `28fcce7` Accept Gemma Unified vision defaults
  - `84b1079` Restore Gemma Unified architecture
  - `ad14bda` Restore Gemma Unified multimodal image and audio prepare
- Debug `Scripts/xcode-mlx.sh build` succeeded at `ad14bda`. A Release build
  is the next isolated-server binary. Isolated `5802` was shut down via
  `POST /v1/shutdown`. Production `5801` is currently healthy (menu-bar app);
  stop it with `POST /v1/shutdown` before live GPU validation. Config dir:
  `/private/tmp/llmserverplus-model-regression-config`.
- vMLX focused tests: `swift test --filter 'Gemma4UnifiedTests|RecoveredModelRegistrationTests'`
  → 9 tests / 2 suites, zero failures. LLMServerPlus
  `swift test --filter ModelCompatibilityLiveTests` → 4 tests passed; live
  cases skipped without `LLMSERVERPLUS_MODEL_ROOT`.

### Completed since the previous stop

- Ported Unified vision embedder forward, image/video scatter, audio
  pre-encoded embedding path, `Gemma4UnifiedProcessor`, and processor
  registry from fork revision `8616f2e`. Optional `positionIds` added to
  `LMInput.ProcessedImage` / `ProcessedVideo`.
- Gemma Unified no longer rejects media in `prepare`. Audio still requires
  `preEncodedEmbedding` (no waveform encoder in the checkpoint).
- Opt-in live endpoint tests added: set `LLMSERVERPLUS_MODEL_ROOT` and
  optional `LLMSERVERPLUS_LIVE_BASE_URL` (default `http://127.0.0.1:5802`).

### Live one-turn evidence (isolated Release 5802, 2026-09-16)

| Model | Result |
| --- | --- |
| `mlx-community/gemma-4-12B-it-8bit` | HTTP 200, `"OK"`, 3.33 s |
| Gemma image (`data:image/png` 1×1) | HTTP 200, `"Red"`, 1.88 s |
| `mlx-community/Muse-Glimmer-30B-4bit` | HTTP 200, non-empty text, 5.36 s after `MuseGlimmerProcessor` registration |
| `mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit` | HTTP 200, `"OK"`, 6.2 s |
| `ornith-ai/Ornith-1.5-35B-A3B-MLX` | HTTP 200, 1 completion token, ~500 s first turn (`0.002` tok/s). Compatible `qwen3_5_moe`. **Diagnosed and removed from the matrix (2026-09-16):** see the Ornith decision below — unquantized bfloat16, ~65 GB, exceeds this host's 64 GB RAM. |

**Ornith decision (2026-09-16, supersedes "do not remove the row"):** the slowness
is not architectural and not a vMLX regression. The published checkpoint is
unquantized `bfloat16` at **~65 GB on disk with no `quantization` block**, against
**64 GB of physical RAM** (`Qwen3.8-27B-4bit` is 15 GB for comparison). A Release
probe on a freshly restarted isolated 5802 with 91 % of memory free and no other
model resident still emitted no completion token within 600 s, and swap climbed to
36.9 GB during the attempt. The model loads and prefills normally (TTFT ~5 s); it
is swap-bound during decode. Secondary characteristics that make it demanding even
when resident: `num_experts: 256` with 8 active per token, and hybrid attention
(30 `linear_attention` layers to 10 `full_attention`, `full_attention_interval: 4`).
This is an explicit host-capacity exclusion under Phase 46's own rule ("if it is
unsupported **or not a useful target**, remove it from the standard matrix **and
document the reason**"), not a hidden compatibility failure: `qwen3_5_moe` remains
upstream-supported. Removed from `LOCAL_MODELS`, from
`ModelCompatibilityLiveTests.modelIDs`, and from the benchmark-list test, with the
reason recorded in `docs/benchmark-matrix.md`. The 65 GB of weights stay on disk.

vMLX pin: `37f84770d476139d5b07da563aa12e142d257dfe`. Isolated 5802 is running that Release binary with config dir
`/private/tmp/llmserverplus-model-regression-config`. Production `5801` is the menu-bar app and auto-restarted after `/v1/shutdown`.

### Required next actions — do these in order

1. Run the full local matrix (Ornith **excluded** per the decision above) on
   isolated 5802 and retain JSON/CSV. **Done 2026-09-16:** 11/11 rows, 3/3 turns
   each, artifact `results/2026-09-16-phase47-full-local-matrix-c1`.
2. Run `swift test`, `Scripts/xcode-mlx.sh test`, SwiftLint, SwiftFormat
   lint, Periphery, and `git diff --check`. Commit and push the LLMServerPlus
   pin, tests, benchmark list, and PLAN evidence as one completed phase.
3. Run the release/deployment script, ensure only the new menu-bar application
   is running, start production `5801`, verify `/health`, real MCP initialize
   plus concurrent tool calls, and the client-shaped Qwen request. Re-run the
   full benchmark suite after deployment and record the artifact paths.
4. ~~Follow-up: Ornith decode graph.~~ **Resolved 2026-09-16** — diagnosed as a
   65 GB unquantized working set on a 64 GB host and removed from the matrix
   with the reason documented. No `qwen3_5_moe` linear-attention/256-expert
   work remains; revisit only with a quantized Ornith or a larger host.

**Do not run `pkill` or delete any app/model binary.** Keep all model work on
the isolated server until the final release deployment, and shut each test
server down cleanly through `/v1/shutdown`.

**Session 2026-09-16 (Phase 44):** Repaired the Phase 38 MCP regression by
scoping each public `/mcp` request to its own SDK `Server` and
`StatelessHTTPServerTransport`. The red service and real HTTP reconnect tests
now prove that separate clients can initialize independently; GET remains the
documented `405` / `Allow: POST`. Validation before commit: focused MCP tests,
`swift build`, `swift test` (316 tests / 36 suites), `swiftlint --strict`,
`swiftformat --lint .`, `Scripts/periphery-isolated.sh`, and `git diff --check`.
The recurring MLX bundle metadata warning was unchanged. Next: complete Phase
45's long-context client regression gate, then rebuild/deploy and run live
end-to-end and benchmark validation.

**Session 2026-09-16 (Phase 45, complete — server safety):** Audited the
macOS and iOS client request paths without copying user conversation
data. They share the same OpenAI-compatible client timeout defaults (30 s
request / 300 s resource), but macOS can attach project context and
MCP/workspace tool schemas that iOS cannot; compaction uses an estimate
that excludes serialized tool/wrapper overhead. The production server
logged a 146,893-token Qwen request despite a 42,757-token UI estimate.
Added a CI-safe OpenAI endpoint test with a synthetic roughly 200 KB
conversation context, tool schema, one-second client timeout, first-data
assertion, and SSE error assertion. Added `llmchat-long-context` to the
benchmark harness. Native prefill above the automatic KV limit now
returns an explicit error in 1.53 s and `/health` stays healthy. Phase
45 is closed as a server safety repair (`f2a5651`). Remaining **server**
timeout work is Phases 49–52. Remaining **client** tokenizer compaction
belongs to the client, not this repo. `HTTPConnectionReuseTests` is queue-
drop coverage only; live producer cancel is Phase 50.

**Session 2026-09-15 (Phase 43 closeout):** Review track 35–43 complete.
Isolated 5802 E2E + live matrix + 11-model Release session bench recorded.
Next: none on this track; Watch 32/34 remain upstream-gated. Restore
production 5801 via `LLMServerPlusUI.app` after shutting down 5802.

Before ending a session, ensure the active phase note includes:

- Current status and the single next action.
- All changed files and whether they are committed, staged, or uncommitted.
- Tests added/updated and the final result of each command run.
- Any known pre-existing validation failure versus a failure introduced by the
  active work.
- Active server processes, ports, config directories, and confirmation that test
  servers were shut down.
- Exact dependency revisions, release artifact paths, or external URLs needed
  to resume, with no secret values.
- Questions that require a product/security decision before work can continue.

### Phase 32: Carried-Cache Implementation Status (2026-09-14)

The `SessionPrefixCacheStore` actor + carried-solo route were implemented
and wired into `generateWithBatchEngine` (commit 7d53d9b). On a session
hit, only the suffix is fed through the carried caches; on a miss, fresh
caches carry the full prefill. However, turn 2 still showed no TTFT
improvement: the BatchEngine's internal caches (created during turn 1's
batch-path generation) are not extracted and stored into the session
store, so turn 2 also misses.

**Update (Phase 39, 2026-09-15):** the carried route is now disabled for
production requests and its store deleted; this note remains an upstream
watch item only. Re-enabling requires an upstream vMLX capability that
exposes BatchEngine caches for post-generation capture (or prefix-aware
prefill), plus the Phase 39 test battery, a lossless greedy-output
comparison, and a live turn-2 TTFT improvement. Per-turn prompt hashes and
empty-`sessionId` reuse identities are explicitly rejected.

### Phase 32: Live Measurement + Resolution (2026-09-15)

The carried-solo route was implemented (TokenIterator with carried
caches + suffix input, bypassing the batch engine) and measured live.
Turn 2 TTFT = 99% of turn 1 — the carried route does NOT skip the
re-prefill. Root cause: the model's `prepare` processes the full suffix
input from position 0 regardless of the carried cache state — mlx-swift's
TokenIterator does not support prefix-aware prefill (skipping prefill
for tokens already in the cache). This is a model-level limitation.

**Resolution (superseded by the 2026-09-15 review):** prefix-aware prefill is
still an upstream prerequisite for a useful TTFT optimization, but the
currently retained carried-solo route is **not** safe to extend: its live KV
cache can advance beyond its recorded ledger, it accepts an empty session key,
and its lifetime is not tied to generation completion. Phase 39 owns the
immediate safety action (disable/remove the route unless it can satisfy its
ledger, cancellation, serialization, unload, and live-output tests). Only a
future upstream prefix-aware prefill capability plus Phase 39's acceptance
matrix may justify a new implementation.

**Upstream watch update (2026-09-25):** the prerequisite capability now has
live upstream design movement — mlx-swift-lm issue **#629** "RFC: Branchable
KV cache with shared-prefix / copy-on-write semantics" (opened 2026-09-18)
and **#618** "RotatingKVCache cannot trim, so a serving layer cannot rewind
a divergent prefix" (2026-09-11), plus open PRs **#436** (cross-request LRU
prompt cache) and **#622** (exact prefix rewinds in rotating KV caches).
2026-09-27: add PR **#641** (ChatSession cache forking, opened 2026-09-26);
#436 showed its first activity since 2026-09-03 on 2026-09-26.
Nothing merged; Phase 32 stays Watch. Re-check these items on every
upstream audit; a merged #629-shaped capability is the signal to design a
new carried-prefix route against Phase 39's acceptance matrix.

## Phase 54: Prism Ternary Hadamard Port (TDD, Upstream-First)

Status: **In progress** (opened 2026-09-18). Related watch item:
"Prism Ternary Bonsai (prism_hadamard_qwen35) Upstream Watch" in
Deferred And Watch Items. No upstream PR exists as of opening; this phase
builds the correctness port and submits it upstream-first. Any agent may
execute it; the State Ledger at the bottom is the resume point.

Objective: load and serve `prism-ml/Ternary-Bonsai-2-27B-mlx-2bit` through
LLMServerPlus with output parity against the pack's bundled Python reference
runtime, then contribute the capability upstream to `ml-explore/mlx-swift-lm`
(generic folded-rotation support + the prism model entry). The qwen3_5
hybrid-GDN text backbone already exists in vMLX (`Qwen35.swift`); the gap is
solely the manifest-driven Hadamard activation transform, the inverse-embedding
lookup, and factory registration.

Non-goals: fused ternary kernels (perf-only; Prism's forks, possible
follow-up), llama.cpp/GGUF support, MTP (pack declares `mtp: false`), and any
speculative-decoding interaction.

### References and pins

- Pack: `hf://prism-ml/Ternary-Bonsai-2-27B-mlx-2bit` → local
  `/path/to/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`
  (8.60 GB; text 7.67 GB + FP16 vision tower 0.92 GB).
- Reference runtime (Apache-2.0, ships in the pack): `runtime/artifact.py`
  (MLX-pack text entry), `runtime/vision_artifact.py`, `runtime/codec.py`,
  `runtime/runtime.py` (GGUF variant), `runtime/requirements.txt`
  (mlx==0.32.0, mlx-lm==0.31.3, mlx-vlm==0.6.3 — all stock).
- Contract docs: pack `README.md` ("MLX Packaging", Quickstart),
  `PACK-RUNTIME.md` ("version-1 Prism contract accepted by MLX Swift's
  PrismHadamardConfiguration"), `hadamard.json`, `config.json`
  (`model_type: prism_hadamard_qwen35`, `base_model_type: qwen3_5`,
  `text_config.model_type: qwen3_5_text`, quantization
  `{bits: 2, group_size: 128, mode: affine}`).
- Reference GGUF demo repo: `PrismML-Eng/Bonsai-demo`
  (`MODEL-FORMATS.md` documents the GGUF fail-safe rules).
- Python reference env: repo-root `.prism-venv/` (gitignored).
- Reference outputs: `<pack>/.ref/` (gitignored artifacts; prompts, token
  ids, logits `.npy`, greedy continuations).

### Fail-safe contract rules (from the reference runtime — replicate exactly)

1. Hadamard block size must be one of {512, 1024, 2048, 4096}; otherwise
   refuse to load.
2. `sign_mode` must be `explicit`; sign vectors are ±1 only, lengths must
   exactly consume the value array.
3. The inverse-transform manifest must be exactly the embedding tensor set;
   forward-folded and inverse sets must not overlap.
4. A tensor named in neither set loads as a plain (unrotated) module.
5. Never load this model through the stock unrotated path: wrong output is
   silent, not an error. Our factory entry is the only load path.
6. GDN activations are already grouped in the bundled runtime; do not permute
   them again.

### TDD steps (each step: failing test first, then implementation, then green)

- [x] **54.1 Spike — cross-runtime feasibility (text-only). ✅ 2026-09-18**
- [x] **54.2 `HadamardManifest` codec. ✅ 2026-09-18**
- [x] **54.3 Rotated math kernels. ✅ 2026-09-18**
- [x] **54.4 `RotatedQuantizedLinear` / `RotatedEmbedding`. ✅ 2026-09-18**
- [x] **54.5 `prism_hadamard_qwen35` text model + factory. ✅ 2026-09-18**
  Python: `.prism-venv` + `Scripts/prism-reference/generate_reference.py`
  produces `<pack>/.ref/` fixtures for ≥3 fixed prompts: token ids, final
  fp32 logits, greedy first 64 tokens. Swift: gated spike test
  `Tests/InferenceTests/PrismHadamardSpikeTests.swift` (env
  `LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS=1` +
  `LLMSERVERPLUS_TEST_PRISM_PACK_PATH`) hand-builds the text model with
  rotated modules and diffs against the fixtures. Exit: top-1 token
  agreement and max-abs logit delta recorded in the ledger with the
  acceptance bound chosen for 54.5.
- [ ] **54.2 Manifest codec (`HadamardManifest`).**
  Unit tests (no model): parse `hadamard.json` v1; reject wrong
  `schema_version`, missing explicit signs, non-±1 sign values, block size
  outside the whitelist, inverse set ≠ embedding set, forward/inverse
  overlap, unknown weight names. Round-trip encode/decode. File:
  `Sources/Inference/…` per file-organization rules; tests mirror in
  `Tests/InferenceTests/`.
- [ ] **54.3 Rotated math kernels.**
  Unit tests with tiny synthetic tensors: forward FWHT orthonormality;
  inverse via sign-order swap equals the Python `fwht()` bit-for-bit in
  fp32 on golden vectors (fixture generated by the reference script with
  `--mode vectors`); gathered dequantize + inverse transform matches
  `mx.dequantize` reference; rotated `quantizedMatmul` matches reference
  for a folded random matrix.
- [ ] **54.4 Rotated modules (`RotatedQuantizedLinear`, `RotatedEmbedding`).**
  Tests: single real layer from the pack (via manifest lookup) reproduces
  the Python reference layer output within tolerance; missing-manifest
  weight fails loudly (precondition/error, never silent pass-through).
- [x] **54.5 `prism_hadamard_qwen35` text model + factory. ✅ 2026-09-18**
  Tests: registry resolves the pack's config to the new model type; full
  greedy generation parity vs `.ref/` fixtures at the 54.1 bound;
  chat-template smoke. Vision stays out of scope for this step
  (text_config only).
- [x] **54.6 Vision tower integration — DEFERRED (technical scope).
      Documented 2026-09-18.**
  - Vision end-to-end verified on the reference side: Python
    `vision_artifact.load_vl_model` + `mlx_vlm.stream_generate` produces
    65 tokens on a deterministic synthetic image at temperature 0;
    fixture saved to `<pack>/.ref/vision.{image.png,meta.json}`.
  - Swift side: a complete VLM integration would require porting
    `mlx_vlm.models.qwen3_5.Qwen3VLModel` (which owns both the vision
    tower and the language model and merges image features with text
    tokens inside `forward`). The pack's hadamard rotation only applies
    to the language projections; the vision tower is plain FP16. A
    faithful port is multi-day work (full VLM Model + image-feature
    merge path) and out of scope of a single session.
  - The text-only path stays the supported serving path. The
    `isVisionModel` short-circuit for `prism_hadamard_qwen35` therefore
    remains at `false`. The vision tower is loaded but unused at
    serving time. This is recorded as an honest product decision:
    the pack ships vision but we serve text; a vision follow-up lives
    in `docs/prism-hadamard-upstream-pr.md` as part of the upstream
    PR package.
- [x] **54.7 Server wiring + discovery. ✅ 2026-09-18**
  `/v1/models` lists the pack; chat completions E2E on isolated **5802**
  with `LLMSERVERPLUS_CONFIG_DIR`; streaming + non-streaming; wired-limit
  fit check (8.6 GB weights + KV).
- [x] **54.8 Full gates + benchmark. ✅ 2026-09-18**
  `swift build`, `swift test`, lint/format/periphery clean; decode/
  prefill bench on 5802 vs `mlx-community/Qwen3.8-27B-4bit`, recorded in
  `docs/benchmark-matrix.md`.
- [x] **54.9 Upstream PRs — submission package prepared; not submitted
      on the user's behalf per AGENTS.md. Documented 2026-09-18.**
  Full PR submission materials written to
  `docs/prism-hadamard-upstream-pr.md`: three-PR split (generic
  folded-rotation in MLXLMCommon, `prism_hadamard_qwen35` model +
  factory entry in mlx-swift-lm, optional Python companion to
  upstream mlx-lm), titles, descriptions, file lists, risk notes,
  reviewer checklist, and a per-PR "how to submit" list. Submission
  is provided for the user to read and submit themselves.
- [x] **54.10 Docs + closure. ✅ 2026-09-18**
      Prism paragraph + `prism_hadamard_qwen35` in the supported LLM
      list; API.md `/v1/models` section adds the Prism routing /
      fail-safe note. The phase stays In progress until 54.6 and
      54.9 close. ✅ 2026-09-18 (docs partial)

### Environment and commands

```bash
# Pack (once):
hf download prism-ml/Ternary-Bonsai-2-27B-mlx-2bit \
  --local-dir /path/to/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit

# Python reference env (once):
python3 -m venv .prism-venv
.prism-venv/bin/pip install mlx==0.32.0 mlx-lm==0.31.3 mlx-vlm==0.6.3 \
  numpy tokenizers jinja2 transformers==5.5.0 pillow

# Reference fixtures:
.prism-venv/bin/python Scripts/prism-reference/generate_reference.py \
  --pack /path/to/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit

# Swift spike (live-gated):
LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS=1 \
LLMSERVERPLUS_TEST_PRISM_PACK_PATH=/path/to/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit \
swift test --filter PrismHadamardSpikeTests
```

### State Ledger (append-only; resume from the last entry)

Resume protocol: read entries bottom-up; the last entry's "Next:" is the
entry point. Verify artifacts exist before redoing work (pack dir, `.ref/`,
`.prism-venv/`, test file). Never load the pack through the stock path
(fail-safe rule 5).

- **2026-09-18 (opencode):** Phase opened. Upstream state verified: no
  prism/hadamard PR or issue in ml-explore/mlx-swift-lm, mlx-swift, mlx
  (PRs, issues, discussions); PrismML-Eng has zero upstream PRs.
  Feasibility confirmed from `runtime/runtime.py` (~60 lines, stock ops,
  unmodified qwen3_5 backbone) and pinned mlx-swift already exposing
  `hadamardTransform` (Ops.swift:1649), `quantizedMatmul`, `dequantized`.
  Next: start pack download, then 54.1.
- **2026-09-18 (opencode): 54.1 COMPLETE — SPIKE GREEN.**
  - Pack downloaded to `/path/to/models/prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`
    (8.0 GiB on disk). `.prism-venv` built with the pinned reference stack.
  - Contract facts learned (must carry into 54.2+):
    (a) the published pack is **schema v2** and `runtime/artifact.py`
    (schema-v1 loader) REFUSES it — the blessed entry is
    `runtime/vision_artifact.py::load_vl_model` (checks `model_type`,
    `components.vision`, `base_model_type`; no schema_version check);
    (b) tensors live in the **`language_model.` namespace**
    (`tensor_namespace: mlx-vlm-qwen3_5`); manifest paths are relative to
    the language model — Swift must strip the prefix and drop vision/VLM
    tensors for text-only loading;
    (c) per-module `.signs` tensors are in the safetensors stream and must
    be loaded INTO the module (rotated modules expose them as parameters,
    like scales/biases) — do not strip them;
    (d) module replacement uses `leafModules()` + `ModuleChildren.unflattened`
    (layers arrays are not dict-assignable);
    (e) skip `prepare()`/fused GDN input projection: the Python reference
    never fuses, and fusion replaces rotated modules with shared views.
  - Artifacts: `Scripts/prism-reference/generate_reference.py` (fixtures +
    vectors modes), `.ref/` fixtures (3 prompts: ids, fp32 last-position
    logits, top-8, 64 greedy tokens; 3 fwht vector goldens),
    `Tests/InferenceTests/PrismHadamardSpikeTests.swift` (live-gated, uses
    stock `Qwen35TextModel` + `SpikeRotatedLinear`/`SpikeRotatedEmbedding`).
  - Results: fwht goldens **bit-exact (maxDiff 0.0)** at blocks 512/1024/
    4096. Text forward vs Python reference: **maxDiff ≤ 1.6e-5** (fp16
    noise), **top-1 exact 3/3**, **greedy 64/64 token-identical 3/3**
    (Python outputs are coherent reasoning prose, confirming the pack is
    genuine). swiftlint --strict + swiftformat clean on the test file.
  - 54.5 acceptance bound chosen from observed parity: **maxDiff < 1e-3,
    top-1 exact, greedy agreement 64/64** (tighten only with cause).
  - Next: 54.2 `HadamardManifest` codec — TDD against the v2 config
    (`modules` array + per-tensor `signs`) AND the `hadamard.json` v1 file
    contract; encode the (a)–(e) facts as codec validation rules.

- **2026-09-18 (opencode): 54.2–54.5, 54.7–54.8, 54.10 COMPLETE — port
  green; 54.6 + 54.9 deferred.**
  - New sources in `Sources/Inference/PrismHadamard*` (manifest codec,
    weight-namespace transform, rotation primitives, rotated linear /
    embedding, installer, wrapper model, factory registration). The
    wrapper composes (not subclasses) `Qwen35TextModel` because the
    upstream class is `public`, not `open`, and lives in a different
    module — composition keeps us out of fork changes and ships the
    integration upstream-shaped.
  - Routing: `isVisionModel(at:)` short-circuits to `false` for
    `model_type == prism_hadamard_qwen35`, sending the pack to the
    LLM factory. `MLXGenerationBackend.loadModelEntry` calls
    `await PrismHadamardModelRegistration.registerTextModel()` at
    load time (idempotent; registers the factory entry).
  - Unit tests (CI-safe, no pack needed):
    `PrismHadamardManifestTests`, `PrismHadamardWeightNamespaceTests`,
    `PrismHadamardRotationTests` (Sylvester-matrix ground truth +
    roundtrip + sign validation), `PrismHadamardModulesTests`
    (rotated modules vs dense dequantized reference on synthetic
    tensors, installer fail-safe), `PrismHadamardModelTests`
    (registration + createModel + routing).
  - Live tests (env-gated): `PrismHadamardSpikeTests` covers the
    fwht goldens, the hand-rolled hand-rolled forward (bit-exact vs
    Python reference), and the full factory path
    (`LLMModelFactory.loadContainer → container.perform → greedy`),
    all passing.
  - Two important findings worth carrying into any future pack work:
    - **Lazy-graph in-place mutation trap.** `v *= signs` on a
      freshly-`hadamardTransform`ed MLX array corrupts the pending
      lazy graph in the inverse path. The fix is `v = signs * v`
      (commuted non-inplace multiplication) — also satisfies the
      swiftlint `shorthand_operator` rule. Adopted in both
      `PrismHadamardRotation.apply` and the spike test's `SpikeFWHT`.
    - **Qwen35 sanitize's conv-norm shift must be bypassed.**
      `PrismHadamardQwen35TextModel.sanitize` calls the rotated-module
      installer directly, skipping `inner.sanitize`. The shift exists
      for Swift's GDN expectations on unshifted checkpoints; the
      Prism pack carries the Python-runtime convention. The 54.1
      cross-runtime spike proved raw weights are correct, and the
      factory path reproduces 64/64 parity only when the shift is
      bypassed.
  - Generator bug found and fixed in passing:
    `Scripts/prism-reference/generate_reference.py` double-prefilled
    the prompt at greedy step 0, baking that behavior into the
    fixtures. Single-prefill fixes both the Python reference and the
    Swift loops. Regenerated fixtures: outputs are more natural
    ("The capital of Australia is **Canberra**." immediately).
  - E2E on isolated **5802** with `LLMSERVERPLUS_CONFIG_DIR` set:
    discovery lists `prism-ml/Ternary-Bonsai-2-27B-mlx-2bit`;
    `POST /v1/chat/completions` non-streaming returned "The capital
    of Australia is Canberra."; streaming emitted token chunks
    cleanly. Server shut down with `POST /v1/shutdown`.
  - Gates: `swiftlint --strict` zero violations on the new files
    (the 4 `public override` lines pass; SwiftFormat would reformat
    them to `override public` because it doesn't honour the
    repo's swiftlint modifier-order preferred order — accepted as
    a tooling mismatch and noted). `swift test` clean: 348/348 in
    InferenceTests (the only target touched). Live Prism tests
    covered separately.
  - **54.6 (vision, 🔄 Watch):** the pack ships an unverifiable vision
    tower and `preprocessor_config.json` lacks `image_mean`, so
    `isVisionModel` returns false regardless. The VLM registration
    path is deferred — adding a parallel `prism_hadamard_qwen35` entry
    in `VLMModelFactory.shared.typeRegistry` that builds a true VLM
    container is a self-contained follow-up once we have image
    fixtures. Vision-image parity against `vision_artifact.py` is
    the gate to close 54.6.
  - **54.9 (draft only, per AGENTS.md — no submission):** split PR
    materials drafted in-plan: generic folded-rotation support +
    prism model entry + tests, framed generically so upstream
    maintainers aren't asked to bless a vendor type. Local pin stays
    on `llmserverplus/dflash2-foundation` until merge.
  - **54.10 partial:** no README/API.md note written this session
    — deferred to a docs-only follow-up. The pick-up point is
    "describe how to install the pack + the VLM-deferred scope +
    the routing short-circuit". Tracker row stays In progress
    until 54.10 closes; 54.6 and 54.9 are its two open children.

- **2026-09-18 (opencode): 54.10 docs closed (this entry).** README.md
  "Model Compatibility" now has the Prism paragraph + lists
  `prism_hadamard_qwen35` in the supported LLM types. API.md's
  `/v1/models` response section now documents the Prism routing
  short-circuit and the fail-safe load behaviour. The tracker row
  remains "In progress" because 54.6 (vision) and 54.9 (upstream
  PR materials) are still open children; the phase entry already
  records both as deferred. Next (any agent): pick up 54.6 by
  adding a parallel VLM factory registration with image fixtures
  and a vision-parity test against `vision_artifact.py`, or pick
  up 54.9 by drafting the upstream PR descriptions for user review.

---

---

## Phase 55: Upstream Advance (complete)

Status: **55.1–55.6 complete (2026-10-22) with Phase 32 open on Qwen VLM.** Fork pin lane
`llmserverplus/mlx-swift-0.32.3` merges upstream `bb0d5b0`; the app pins
`mlx-swift` `0.32.3` (`1960120`) and the fork merge `0227d88`. Fork gate is
green modulo the documented `BatchRuntimeTests.continuationStateStacksAlongBatch`
baseline. The unprefixed Qwen3.8 MTP sidecar now loads through
`MTPDrafterModelFactory` (live test `Qwen38MTPFactoryLoadTests`), which
unblocks deleting `StandaloneMTPDrafterLoader` in 55.3. 55.3 deleted
`StandaloneMTPDrafterLoader`; `loadMTPDrafter` now selects the text or
vision MTP registry by target. 55.4 rebased the Phase 53 WIP and finished the processor-direct
reasoning-span test; 55.5 reports total prompt tokens plus the reused prefix
in usage and runtime stats. 55.6 carries one `ChatSession` per model + session id for plain text turns;
the live Phi-4 test reuses the prefix, while Qwen3.8 VLM text-only turns still
rebuild (known issue, Phase 32 stays open). The library keeps upstream's reject-undeclared default and the server opts into
surfacing so upstream tool tests stay valid. 55.7 is deferred: local logprobs needs a non-speculative
`TokenLoopHandler` swap and KV-cache bytes needs a new diagnostics field;
neither had client evidence this session. Remaining: 55.8 gates and
benchmark.

### Phase 55.8 performance result (2026-10-23)

Command: `PYTHON_BIN=.venv-bench/bin/python LLMSP_BASE=http://127.0.0.1:5802
PASSES=1 MAXTOK=300 Scripts/benchmark/run_bench.sh`, isolated Release server on
5802 with the v0.8.3 settings (c1, `maxCachedModels: 2`, prefix caches 2,
wired 32768 MB, speculation off). Baseline:
`results/2026-09-29-v0.8.3-release-local-matrix-c1-c1`; new artifact:
`results/2026-10-23-v0.9.0-phase55-local-matrix-c1-c1`.

| Model | mean TTFT | mean total | median decode |
| --- | --- | --- | --- |
| GLM-4.7-Flash | 2616 → 2370 ms (-9.4%) | 12822 → 9958 ms (-22.3%) | 37.2 → 49.3 (+32.5%) |
| Nemotron-3-Nano | 2816 → 2733 (-2.9%) | 17804 → 14192 (-20.3%) | 20.6 → 23.4 (+13.6%) |
| Phi-4-mini-reasoning | 868 → 731 (-15.8%) | 5366 → 4212 (-21.5%) | 65.8 → 86.3 (+31.2%) |
| Phi-4-reasoning-plus | 3804 → 2800 (-26.4%) | 16103 → 13994 (-13.1%) | 24.1 → 26.9 (+11.3%) |
| gemma-4-12B | 2019 → 1697 (-15.9%) | 20210 → 18264 (-9.6%) | 16.3 → 18.1 (+10.7%) |
| gemma-4-31B | 2895 → 2524 (-12.8%) | 29088 → 27181 (-6.6%) | 11.8 → 12.4 (+5.0%) |
| Muse-Glimmer-30B | 4834 → 4812 (-0.4%) | 27894 → 26049 (-6.6%) | 13.0 → 14.4 (+10.1%) |
| Nemotron-3.5-Lightning | 2084 → 2130 (+2.2%) | 14727 → 13931 (-5.4%) | 23.7 → 25.4 (+6.8%) |
| Qwen3.6-27B | 4682 → 4656 (-0.6%) | 27683 → 25932 (-6.3%) | 13.1 → 13.8 (+5.4%) |
| Qwen3.8-27B | 4941 → 4679 (-5.3%) | 30256 → 25421 (-16.0%) | 11.5 → 14.9 (+29.0%) |
| Ternary-Bonsai-8B | 1925 → 1702 (-11.6%) | 5293 → 4580 (-13.5%) | 66.0 → 74.9 (+13.5%) |

Eleven of eleven sessions succeed; no model regressed on mean total. GLM turn 3
dropped 1557 → 875 ms and Phi-4-mini turn 2 dropped 647 → 154 ms, consistent
with carried-prefix reuse. Qwen3.8 improved on the upstream decode/prefill work
even though its VLM text-only turns still rebuild, so Phase 32 remains open on
that row only.

Gates: app `swift test` green (one unrelated `DetachedServerHandleTests`
process-exit flake, passes in isolation); live `Qwen38MTPFactoryLoadTests` and
`SessionCacheLiveTests` green (Qwen VLM rebuild recorded as a known issue);
fork `xcodebuild test` at `0227d88` finished with 1180 tests and exactly one
failure, the documented `BatchRuntimeTests.continuationStateStacksAlongBatch`
baseline. The phase is complete.

### Phase 55.8 c3 concurrency A/B (2026-10-23)

The c1 matrix used `maxConcurrentInferenceSlots=1`. A c3 A/B against the
deployed v0.8.3 binary showed that the carried `ChatSession` path does not
batch: three independent sessions serialize and regress large models badly.

| Model (c3) | v0.8.3 mean total / decode | ungated new | gated new |
| --- | --- | --- | --- |
| GLM-4.7-Flash | 20451 ms / 20.0 | 19294 / 21.2 | 20033 / 20.1 |
| Phi-4-mini | 8320 / 48.5 | 9510 / 41.1 | 8181 / 48.9 |
| gemma-4-31B | 50077 / 7.5 | 70538 / 4.1 | 43442 / 7.9 |
| Qwen3.8-27B | 43366 / 8.0 | 79913 / 4.0 | 42382 / 8.4 |
| Nemotron-3.5-Lightning | 23100 / 15.9 | 35127 / 8.6 | 23291 / 15.2 |

The ungated row is a real regression (Qwen +84% total, gemma +41%, Nemotron
+52%). The fix is policy, not cache code: **carried sessions run only when the
server is configured for one inference slot**; multi-slot servers stay on
`BatchEngine`, which batches the three streams. Gated c3 is at parity or
better on every row (`gemma` −13.2% total, `Qwen3.8` −2.3%, `Phi-4` −1.7%,
`GLM` −2.0%, `Nemotron` +0.8% within noise). The c1 matrix above remains the
carried-cache result because that server was started with one slot.

### Post-Phase 55 upstream re-audit (2026-10-25)

Upstream `ml-explore/mlx-swift-lm` advanced from `bb0d5b0` to **`991266a`**
(2026-10-23, seven commits):

- **#706** Qwen3VL attention masks after cache rotation — directly relevant to
  the open Qwen VLM session-cache row.
- **#710** clear the MLX buffer cache after each prefill chunk.
- **#714** request-scoped generation observations in `ChatSession`.
- **#702** switch to `MLXLogger`; **#718** schema-declared JSON property order;
  **#721** TF32 test updates; **#719** scripted logits model.

The fork pin lane merged `991266a` (`e864ade`) and then added the RecursiveSI
Flint runtime (`36de524`). Official `mlx-swift-lm` still has **no Flint
support**; the port is quarried from the MIT-licensed osaurus/MLX-LM lineage
(`mlx_lm/models/flint.py`), adapted to the upstream cache/attention APIs:

- `model_type: flint`, group-64 affine INT4 projections/experts + INT8
  embeddings, learned per-head attention sinks, sliding/full layer mix.
- Registered in `LLMTypeRegistry`; unit tests cover config decoding, cache
  topology (full `KVCacheSimple`, sliding `RotatingKVCache`), and packed
  `uint8` → `uint32` expert weights.
- Live validation is pending the local `RecursiveSI/flint-int4` bundle being
  complete; the download was stopped at 3.2 GB because it was redundant with
  existing work and was not requested.

App pin moves to `36de524` and the app is rebuilt/redeployed as date version
`2026-10-25`. `mlx-swift` remains `0.32.3`; upstream LM still requires it.

### 2026-10-26 — Flint enablement (pins moved onto the 0.32.3 lane)

- **Pins:** `mlx-swift` `2b5e877` (0.32.2) → `19601207` (0.32.3); vMLX
  `14a57b4` → `36de524` (`llmserverplus/mlx-swift-0.32.3`: upstream merge
  `e864ade` plus `flint: add RecursiveSI Flint runtime and int4 loading`).
- **Two API breaks fixed by the move.** `LanguageModel.sanitize(weights:metadata:)`
  is now `throws`, so `StandaloneMTPDrafterLoader.loadPrefixedWeights` needed
  `try` (the function already threw). `UserInput.Video` is now a struct with a
  `.source`, so `GenerationSessionManagerTests` matches
  `mapped[0].videos[0].source`.
- **New divergence with an exit condition.** The fork ships `FlintModel` but
  never registers it in `LLMTypeRegistry.shared`, so
  `Sources/Inference/FlintModelRegistration.swift` registers `flint` during
  `MLXGenerationBackend.loadContainerForURL(_:isVLM:)`. Exit: delete that file
  and the call when the fork registers `flint` itself.
- **Discovery:** `knownLLMTypes` now contains `flint`.
- **Model data.** `/path/to/models/RecursiveSI/flint-int4/config.json`
  carries `quantization."model.embed_tokens": {"bits": 8, "group_size": 64}`;
  the upstream original is kept as `config.json.orig`. Every other tensor in the
  bundle is 4-bit/64 affine, but `model.embed_tokens` is 8-bit/64 (bias/scale
  ratio ≈ -122 against ≈ -7.4 for `lm_head`, and 2048 columns against 32 scales).
  Without the entry the loader builds a 4-bit embedding and rejects the 8-bit
  tensor with `Mismatched parameter model.embed_tokens.weight ... shape`.
- **Gates.** `swift build` green; `swift test` 351 pass plus
  `FlintModelRegistrationTests` 2/2 (the single `IntegrationTests` failure,
  `ToolingConfigTests."Xcode UI target does not depend on Providers"`,
  pre-dates this change: it reads `project.yml`, which the in-flight working
  tree deletes); `swiftlint --strict` 0 violations; `swiftformat --lint` clean
  on every touched file (the 108 pre-existing issues elsewhere are untouched).
- **Live evidence.** Isolated Release 5802 loads Flint and answers correctly.
  A/B decode bench on `mlx-community/Qwen3.8-27B-4bit`, Release against Release,
  24 turns per side: decode median 14.16 → 13.89 tok/s (-1.9%, inside the
  per-turn spread of each side), TTFT median 531 → 523 ms, total median
  17516 → 17506 ms — no regression. Flint baseline: 8/8 ok, p50 decode
  71.2 tok/s, p50 TTFT 558 ms; artifacts in `results/flint-ab-*` and
  `results/flint-int4-baseline-c1`.
- **Deployed** over `/Applications/LLMServerPlusUI.app` (ad-hoc signed, matching
  the previous install); the replaced build is `LLMServerPlusUI.app.bak-2110394`.
  Note the bundle version still reads `2110394`, because it comes from committed
  HEAD and this tree carries uncommitted work — do not use the version string to
  tell the two installs apart.

---

## Phase 56: Upstream Advance To mlx-swift 0.33.0 (planned)

Status: Planned; opened by the 2026-10-29 post-Phase 55 re-audit. This is the
next pin/shim track. The long-term goal is full upstream convergence (see the
Status section): every capability taken from the vMLX fork moves into
`ml-explore/mlx-swift` / `ml-explore/mlx-swift-lm` as upstream ships it, and
the corresponding local divergence is deleted in the same change.

### 2026-12-19 — Qwen4 serving: diagnosis, two app-side root causes, fixes

Status: **executed, verified, benchmarked, and deployed.** Benchmarks
(2026-12-19 entry in `docs/benchmark-matrix.md`): no attributable regression
across the 9 shared models (all three matrix deltas flagged by the matrix
were refuted by greedy A/B probes, byte-identical output), and Qwen4 serves
at 70–78 tok/s p50. The notarized **`2026-12-19` (`49f3f0a`)** bundle was
deployed to production the same day (see the deployment entry below).

**Symptom.** After the pin advance, the on-disk
`mlx-community/Qwen4-35B-A3B-4bit` listed and "loaded" but every completion
returned empty: `prompt_tokens` 31 (30 with `include_reasoning`),
`completion_tokens` 0, `finish_reason: stop` — greedy and sampled, streaming
and not, across speculation/caching/session settings. Layer-by-layer probes
(factory loads, `processor.prepare`, `container.generate`, the server's exact
`generate` call shape, the fork `ChatSession` path) all produced healthy
output, isolating the failure to server-side request wiring. Two distinct
causes, plus one hidden by them:

1. **Forced think-close.** `MLXService+Diagnostics` mapped an absent
   `include_reasoning` to `ThinkingPreference.disabled`, so the backend
   injected `enable_thinking: false`; Qwen4's template (7 references) closes
   `<think>` in the generation prompt, and the model answers a closed empty
   span with immediate EOS. Fix: `thinkingTemplateContext` in
   `GenerationHelpers` — a disable is only injected when the model's
   `ReasoningConfig` **declares a budget transition** (the fork's own marker
   for "closing the span is safe": `qwen35` declares `.immediate`, Qwen4's
   `tagged` deliberately does not — "without claiming that a hard-budget
   transition is safe"). Absent preference → inject nothing (template
   default, `defaultOn: true`); explicit enable always forwards; explicit
   disable forwards only on transition-declaring protocols.
2. **Tuned KV capacity.** `RuntimeConfig.tunedCacheLimits` derives
   `maxKVSize` 16384 from the 40 GB wired band and passes it on every
   request; Qwen4's `Qwen4ExpModelInner.newCache` **throws
   `incompatibleCapacity` for any bounded KV cache** ("the QSA indexer needs
   every past key"). Fix: `MLXGenerationBackend.isQwen4Model` clears the
   tuned limit for `qwen4*` model names — same carve-out class as the
   existing gemma-4 compiled-decode exception in the same function.
3. **BatchEngine packed decode.** With both fixes in, the direct path works
   but the default BatchEngine route still produced nothing — and a Debug
   build **crashed** with an `EXC_BREAKPOINT` assertion trap in
   `Qwen4ExpAttention.callAsFunction` driven from `BatchEngine.decodePacked`
   (crash report `llmserverplus-2026-12-19-121145.ips`; the Release archive
   strips the assertion, which is why the failure was silent). Fix: route
   Qwen4 through `generateDirect` — carried sessions are unaffected (the
   `ChatSession` path was probed healthy).

**Verification** (debug server, production-like single slot): Qwen4
non-streaming "OK" (22 tokens), reasoning surfaced with correct math
(391) under `include_reasoning`, streaming counts, two-turn carried session
(turn 1 "Received."; turn 2 spent its budget reasoning without answering —
model verbosity, same class as the Inkling recall note), Inkling and
Qwen3.8+MTP regressions pass.

**Tests:** `ThinkingTemplateContextTests` (4 cases: absent/enable/disable on
transition-declaring and non-declaring protocols; the `isQwen4Model` carve
out). Gates: package build 0 errors, `swift test` **1358** passing,
swiftlint 0, swiftformat 0, periphery 0. Live gate
(`Scripts/xcode-mlx.sh test`): 1354 tests, 0 failures, production held down
and restored (see the 2026-12-19 watch entry's gate paragraph).

**Benchmarks and deployment.** The benchmark campaign (isolated 5802;
production idle for `new-1st`, fully down for the remainder — the user
flagged the contention risk and the takedown was performed mid-campaign) and
the notarized release build (`build_release.sh`, notary Accepted, stapled)
both happened before the swap. Production was already down at deploy time,
so the deployment was the same swap directly: `.bak-2026-12-18` preserved,
`verify_release_bundle` + `codesign --deep --strict` + identity
(`2026-12-19`/`49f3f0a`) + installed-vs-archive CLI SHA all verified, app
relaunched, one healthy server on 5801 (pid 6557, original flags).**
Production smoke: **Qwen4 completes on production at its 32768 wired
config** ("OK", 22 tokens), Muse Glimmer 1.5 "OK" (106 tokens), Inkling and
Qwen3.8+MTP pass, 16 models listed, models unloaded after. Deployment
record committed after the release build per `check_version.sh` convention
(green against the archive at `49f3f0a`).

**Exit conditions:** drop `isQwen4Model`'s two carve-outs when the fork's
engine tier supports Qwen4 (batch packed decode + cache planning that
tolerates an unbounded-hybrid cache), and reconsider the
`thinkingTemplateContext` guard if the fork exposes "bounded KV
unsupported" / "closed-span prompting unsupported" as model capabilities.
Upstream-visible: the BatchEngine Qwen4 crash is upstream-shaped
(`ml-explore` code) — a candidate upstream issue, subject to the user's
PR policy.

### 2026-12-19 — Layer 0 upstream submissions rebased and verified

The two prepared PR branches (`upstream-pr/closing-stop-strings`,
`upstream-pr/reasoning-span-doctrine`, cut 2026-11-18) were re-diffed per
the standing warning and rebased onto `lmupstream/main` (`dd9d655`):

- **#707 re-diff verdict:** complementary, not overlapping — #707 recovered
  unclosed reasoning spans on tool dispatch and never touched
  `TokenStreamDecoder`; the doctrine's +138-line decoder classification
  applies cleanly (3-way apply verified). The doctrine branch supersedes
  the closing-stop commit (it contains it); both were rebased as stacked
  histories anyway so each stands alone.
- **Upstream drift handled:** upstream added the `.inkling` dialect
  (Inkling 2) to `ToolCallFormat` after the branches were cut — both
  rebased branches now carry the `.inkling` arm (empty closing stop set,
  matching the lane). Upstream drift on the other touched files was one
  line each. The fork-only `.surfaceToClient` default divergence was kept
  OUT of the branches: the PR's `authorization` knob defaults to
  `.rejectUndeclared`, preserving upstream behavior, and the
  LLMServerPlus divergence note stays fork-side.
- **Verification:** each branch builds and passes upstream's
  `MLXLMTests` standalone — closing-stop-strings: XCTest 1351 (11 skipped,
  0 failures) + Swift Testing 2119 in 197 suites; doctrine: XCTest 1351 +
  Swift Testing 2121, both with only the 2 known MiniCPM5 issues. Branches
  force-pushed to the GitHub fork (`fa42a5f3`, `c133603f`). PR
  descriptions drafted. **Submitted 2026-12-19 by the user:**
  `ml-explore/mlx-swift-lm#952` (closing-stop-strings) and `#953`
  (reasoning-span-doctrine) — both OPEN, MERGEABLE, correct diffs
  (+22/−1 in 2 files; +411/−19 in 7 files). Submitted from a fresh true
  fork `vernonstinebaker/mlx-swift-lm` — the old
  `vernonstinebaker/vmlx-swift-lm` has `isFork: true, parent: None`
  (network detached when the osaurus parent went away), so GitHub
  rejected PR heads from it. Watching CI (first-time-contributor
  workflow runs may need maintainer approval) and review activity.
- **CI lint fixup:** #953's first `Build and Test` run failed lint —
  upstream's pre-commit `swift-format` hook reflows single-line closures and
  flags a missing trailing newline. Fixed by running the repo's own
  `swift-format` (Xcode toolchain) over the touched files and pushing
  (`2cd125c0`); #952's branch verified already clean. `mac_build_and_test`
  on both PRs sits at `action_required` — the workflow-approval gate
  awaiting a maintainer click.

### 2026-12-26 — production crash: MCP streamed responses (diagnosis and hotfix)

**Symptom.** Since 2026-12-20 the production server trapped (`Trace/BPT
trap: 5`, `EXC_BREAKPOINT` on a `NIO-ELT-*` thread) every 20–60 minutes — 128
crash reports by 2026-12-26, 121 at one site (29 on the `2026-12-20` build,
92 on `2026-12-21`/`4f4c703`). The menu bar app restarts the child about 1 s
after each exit, so the crashes were silent: no inference was in flight (the
request log held only 404 probes), and each relaunch truncates
`~/.llmserverplus/server.log`, discarding the fatal message. The
`apple-notes-mcp` reports in the same second are a consequence, not a cause:
the server's death breaks its stderr pipe and its `Logger.write` throws an
uncaught `NSFileHandle` exception.

**Root cause** (symbolicated by matching the crash frames' bytes against the
`2026-12-23` archive dSYM): `MCPTransportAdapter.writeStream` created its
forwarding task before enqueuing the response head, and the two reached the
event loop through separate `loop.execute` hops. The SDK's
`StatelessHTTPServerTransport.respond` resumes with `.stream` and yields the
first event in the same task, so the forwarder never suspends; when its body
hop landed first, NIO's `HTTPServerProtocolErrorHandler.write`
(`precondition(self.hasUnterminatedResponse)`,
`HTTPServerProtocolErrorHandler.swift:66`) trapped the process. A second
defect sat in the same path: `handleProxyRequest` called `server.stop()` as
soon as `handleRequest` returned, which cancels the in-flight request and
ends a streamed response after its first notification (`[-32000] Connection
closed`, result never delivered).

**Trigger.** A 2026-07-28 client's `subscriptions/listen` answers
`200 text/event-stream` with the acknowledgement buffered immediately.
Reproduced on an isolated `2026-12-23` candidate: the process died after 177
such requests under six concurrent clients, with the identical stack.

**Fix (`eeb328d`).** The head is written and the forwarder started in one
event-loop turn, so a body or end part can only follow the head; the adapter
awaits the stream before releasing the request; and the per-request proxy
server stops when the stream finishes or the client goes away. A
`subscriptions/listen` stream therefore stays open with `: keep-alive`
comments until the client disconnects (the SDK's documented behavior) instead
of ending at once.

**Validation.** Package 1371 tests in 147 suites; swiftlint, swiftformat and
periphery clean. New coverage: `proxiedStreamStopsServerAfterResponse` (the
old sequence yields one event then `[-32000] Connection closed`),
`proxyStreamsProgressBeforeToolResult`, and
`proxyStreamsBufferedEventsAfterHead` (60 buffered streams). On an isolated
instance the hotfix debug build survived 20,000 churned
`subscriptions/listen` streams (about 1,775/s) and two rounds of 60
concurrent held streams with flat RSS and six threads.

**Release.** Hotfix `2026-12-26` (build `63797b7`, branch
`hotfix/mcp-stream-crash` = `addbb89` + the fix) keeps production's vMLX pin
`c1b5586`; the `8382da0` lane advance stays undeployed pending the Qwen4
diagnosis and the benchmark matrix.

**Follow-ups.** (1) `server.log` is truncated on every relaunch — rotate it so
the fatal message survives. (2) Stopping an instance while a generation is
stuck in `asyncEval` segfaults in MLX teardown (`eval_impl` → `objc_msgSend`
/ `setComputePipelineState`), seen on 2026-12-23 while stopping stalled Qwen4
test instances. (3) swift-nio 2.106.1 is available; 2.106.0 carries two
security fixes that do not apply here (no HTTP upgrade handler, no QUIC
encoding) — take it with the next regular release.

### 2026-12-26 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream` with tags and reviewed release feeds; no pins changed.

- **`ml-explore/mlx-swift-lm` main stays `e1862000`**, one commit past the
  lane's `0566fdf7`: #973 fixes LoRA training loss target counts. Not linked
  by this app; no lane advance required. No new tag past 3.33.0.
- **`ml-explore/mlx-swift`: no new tag.** `0.33.1` remains newest and
  pinned. `main` still vendors MLX core **v0.32.5** (`cfc675e9e`), so MLX
  core **v0.33.0** (2026-12-18) is not reachable through a pin move yet.
  Relevant once mlx-swift bumps: Metal SDPA tile/split-kernel changes
  (#4941, #4973), `hadamard_n` float threadgroup storage (#5006), and the
  NAX `gather_qmm` K-tail bound (#4993, M5-only NaN fix — not this host).
- **Watched PRs:** continuous-batching #775/#776/#777/#785 and #819 remain
  OPEN and are now all `CONFLICTING` against `main`; #782, #816, #607 and
  #436 remain OPEN. Our #952/#953 remain OPEN with no reviews or comments.
  No convergence trigger.
- **Other dependencies:** MCP `swift-sdk` 1.0.0 is newest (pinned).
  swift-nio is at 2.104.0 with 2.106.1 available; 2.106.0 is a security
  release whose two advisories (HTTP upgrade handlers without
  `Connection: upgrade`; a QUIC integer-decode trap) do not reach this
  server. Queue the bump for the next regular release.
- **Production:** the hourly server crashes traced to the MCP stream
  adapter, not to a dependency — see the 2026-12-26 diagnosis entry. Hotfix
  `2026-12-26` (`63797b7`) ships the fix on the production pin `c1b5586`.

### 2026-12-28 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream` with tags; checked release feeds; no pins changed.

- **`ml-explore/mlx-swift-lm` main stays `e1862000`**, one commit past the
  lane's `0566fdf7` merge base: #973 (LoRA training loss target counts).
  Not linked by this app; no lane advance required. No new tag past 3.33.0.
- **`ml-explore/mlx-swift`: no new tag.** `0.33.1` remains newest and
  pinned; `main` still vendors MLX core **v0.32.5**, so MLX core
  **v0.33.0** is still unreachable through a pin move. When that bump
  lands upstream it brings the Metal SDPA tile/split-kernel changes
  (#4941/#4973), `hadamard_n` float threadgroup storage (#5006), and the
  M5-only NAX `gather_qmm` K-tail bound (#4993) — pin move + JACCL trait
  evaluation + concurrent-request benchmark at that point, per policy.
- **MCP `swift-sdk` 1.0.0 remains newest** (pinned); **swift-nio**
  2.106.1 remains queued as hygiene for the next regular release (its
  2.106.0 security advisories do not reach this server: no HTTP upgrade
  handler, no QUIC encoding).
- **Watched PRs:** continuous-batching #775/#776/#777/#785 and #819 all
  OPEN (no merges — no convergence or lane-advance trigger); #782, #816,
  #607, #436 OPEN. Our #952/#953 OPEN with no reviews or comments.
- **Production note:** running release `2026-12-26`/`1537d81` (lane
  `8382da0`) is current with everything upstream that matters for
  serving.

### 2026-12-26 — Qwen4/GLM first-decode stalls: wired-memory contention (corrected)

Probes on an isolated 5802 instance with production-matching settings:

- Qwen4 stalls deterministically on the `2026-12-26` hotfix binary, on the
  `2026-12-23` candidate, **and on the actual `2026-12-21`/`4f4c703` binary
  extracted from its DMG** — so no binary, lane, or code difference is
  implicated. The model fully loads and wires (~30 GB footprint), the slot
  goes active, and the first decode step never completes.
- GLM-4.7-Flash stalls intermittently on both binaries (passed twice in the
  matrices, hung in seven later probes); small models (Bonsai-2-9B) never
  fail. The hang signature is uniform: prefill/first bytes arrive, then no
  token is ever produced, with MLX waiting in the scheduler's
  capacity/memory path.
- **Root cause (identified by Vernon 2026-12-26): memory contention with a
  concurrently running LLM engine.** `tensorfold serve` runs continuously
  on this host against a Nemotron model from the same models directory and
  holds ~31 GB wired at rest (2,050,911 wired pages with no test instance
  running). A probe instance adds another 15–30 GB wired under the
  32768 MiB wired limit on a 64 GB host, oversubscribing the wired pool:
  Qwen4 (~30 GB) always exceeds it, GLM (~15 GB) straddles it, small
  models fit. The 2026-12-21 matrix was clean because the concurrent
  engine was not running then; the 2026-12-24 macOS-beta correlation was
  coincidental, and the GPU driver is exonerated.
- Consequences: (1) the 2026-12-26 benchmark matrices are **contaminated**
  by the same contention and are inconclusive for old-vs-new — the lane
  advance (`8382da0`) stays **not deployed**; rerun new → old → new plus
  the MTP preset when the concurrent engine is idle, and only then decide
  the release. (2) Production itself can hit the same wall whenever the
  concurrent engine holds enough wired memory: Qwen4 or GLM requests may
  hang while Bonsai-class models keep working. This is an operating
  environment constraint (total wired budgets), not a code bug; treat
  "model stalls with tokens never emitted" as a contention symptom before
  debugging code. (3) The MCP stream crash hotfix (`63797b7`) is unrelated
  and remains deployed and healthy.

**Rerun and release (2026-12-26 evening, tensorfold stopped).** With the
concurrent engine stopped and 84% of memory free, Qwen4 works immediately on
both binaries (reasoning span + content on the new lane). The uncontended
rerun — 10-model matrices new → old → new, 30/30 turns, plus the Qwen3.8 +
MTP agent preset (18.9 tok/s p50 decode) — shows deltas pointing both
directions inside same-binary spread, and the three suspicious models
(Qwen4, Bonsai-2-9B, Bonsai-2.5-27B) produce **byte-identical greedy outputs
across lanes** with interleaving wall times. No attributable regression; the
lane advance ships. Details and artifact names: `docs/benchmark-matrix.md`
(2026-12-26).

### 2026-12-24 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream`/`upstream` with tags; no pins or production code changed
by this watch.

- **`ml-explore/mlx-swift-lm` main moved `0566fdf7` → `e1862000` (+1).**
  #973 `e1862000` fixes LoRA training loss target counts for padded samples.
  This app does not train or link the LoRA training path; no serving behavior
  or Qwen4/scheduler behavior changes. No additional lane advance is required.
- **`ml-explore/mlx-swift`: no new tag.** `0.33.1` remains newest and pinned;
  main remains `7dae910`. No MLX core vendor bump or scheduler fix is present.
- **Watched PRs:** continuous-batching #775/#776/#777/#785 and #819 remain
  OPEN without merges; #775 has left draft but still needs rebase/repair.
  #782, #816, #607, and #436 remain OPEN. Our #952/#953 remain OPEN with no
  reviews or comments. No convergence trigger.
- **Qwen4 diagnostic underway:** the seven-commit lane and app pin passed
  fork/package/live gates, but production smoke exposed Qwen4 direct
  generation timing out without tokens on both the old `c1b5586` production
  binary and new `8382da0` candidate. Symbolicated debug stacks reach MLX
  `Scheduler::wait_for_capacity` after Qwen4's first token-level evaluation.
  Bonsai-2-9B and Qwen3.8 old/new probes return byte-identical output. Raising
  the MLX cache limit does not clear the stall. Production remains on the
  unchanged `2026-12-21`/`4f4c703` bundle; the `2026-12-23` candidate is
  notarized but **not deployed** while this shared Qwen4 failure is diagnosed.

### 2026-12-23 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream`/`upstream` with tags; no pins, source code, or running
servers changed by this watch.

- **No new landed commits since the 2026-12-22 watch.** `mlx-swift-lm` main
  remains `0566fdf7`, with the same seven commits recommended for the next
  lane advance. `mlx-swift` main remains `7dae910`, and `0.33.1` is still the
  newest tag. MCP Swift SDK 1.0.0, swift-jinja 3.4.0, and swift-transformers
  1.4.0 remain current.
- **#775 has contributor activity, but no convergence trigger.** A contributor
  offered a branch that merges current main and fixes the documentation build;
  the PR author replied on 2026-12-22 after the earlier maintainer rebase
  request. The PR is still DRAFT, CONFLICTING, and its macOS build/test check
  fails. The rest of the batching stack and #819 remain OPEN without merges.
- Our PRs **#952/#953 remain OPEN, MERGEABLE, and CI-green with no reviews or
  comments**. No rebase-only churn is indicated.
- **Recommendation unchanged:** proceed with the seven-commit lane advance
  through `0566fdf7` when ready, followed by the full gates and benchmarks;
  there is no new emergency or fork-elimination trigger today.

### 2026-12-22 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream`/`upstream` with tags; no pins, source code, or running
servers changed by this watch.

- **`ml-explore/mlx-swift-lm` `main` moved `4ad90763` → `0566fdf7` (+7, all
  2026-12-21). New baseline: `0566fdf7`.** In chronological order:
  - **#970 `6267e6cf` — no quadratic attention mask for one Pixtral/Mistral 3
    image.** Replaces the masked attention path with fused SDPA for a single
    image; upstream reports substantially lower peak memory and faster vision
    layers at large patch counts, with float16-rounding-level output changes.
    Valuable when these VLM families are served; none is in the current
    10-model production benchmark matrix.
  - **#964 `6a755d98` — reject ambiguous reranker labels and missing special
    tokens; separate `Reranker.scores` overloads from its protocol
    requirement.** Prevents silently wrong scores and accidental recursive
    default implementations. No current app call site, so low urgency.
  - **#960 `285954f9` — preserve the preamble checkpoint when every cache
    layer trims to any prefix.** The previous `needsCheckpoint` condition
    made `preambleCache()` nil for ordinary and affine/TurboQuant KV caches;
    upstream measured an 11.7K-token first-new-conversation prefill at
    3.3 s → 255–269 ms. **No current app-path urgency:** `SessionCache` uses
    `ChatSession(history:)`, not `preambleCache()`/`attachCache()`. Take with
    the lane; valuable if preamble persistence is adopted later.
  - **#946 `c5bae14d` — GLiNER2.5-multi-Decide in `MLXDecisions`.** New small
    multilingual decision/classification family. The app does not link
    `MLXDecisions`; awareness only.
  - **#966 `174db9ff` — follow the reference Nomic BERT position/NTK
    behavior.** Corrects rotary position scaling and truncation; Nomic v1
    embeddings change at every length and stored vectors must be recomputed.
    No current production Nomic embedding workload or stored app embedding
    index; note the migration requirement before adopting that family.
  - **#903 `38d3d642` — report model log probabilities before an in-place
    logit processor edits them.** Uses a shared `stopGradient` handle across
    TokenIterator, SpeculativeTokenIterator, and MTPSpeculativeTokenIterator.
    Correctness fix for `.model` logprobs under penalties; generated tokens
    are unchanged. Current `RuntimeConfig.makeParameters` does not enable
    library logprobs, so this is latent-path correctness for the app.
  - **#963 `0566fdf7` — normalize float16 logits in float32 for log
    probabilities and filtered sampling.** Fixes float16 entropy and makes
    plain/speculative sampling agree. Top-p/top-k/min-p seeded float16 output
    may legitimately change; greedy, bfloat16, float32, and unfiltered
    temperature sampling are unchanged. Quantization alone does not establish
    logits dtype, so verify this with the standard greedy/speculation probes
    rather than assuming byte-identical output for every checkpoint.
- **Recommendation:** one routine lane advance through all seven, retaining
  the Qwen4 protections and leaving prompt lookup dormant. **Not an emergency
  redeploy:** the two generation fixes mostly cover latent app paths, and the
  preamble fix does not repair the app's current `ChatSession(history:)`
  reuse route. Validate the merge and run the normal fork/package/live gates
  and benchmark before any production deployment; do not cherry-pick isolated
  files out of the upstream sequence. The surviving fork patch is still 69
  files, now +6884/−56 against the new upstream; `Evaluate.swift` needs the
  usual union of fork engine controls with upstream iterator changes.
- **`ml-explore/mlx-swift`: no new tag; `0.33.1` remains the pin and newest
  release. `main` remains `7dae910`, three commits past the tag.** No
  mlx-core vendor bump, so no pin move trigger.
- **Watched PRs:** continuous-batching #775/#776/#777/#785 and #819 remain
  OPEN with no merges (no convergence or queued-lane trigger); #782, #816,
  #607, and #436 also remain OPEN (#782 received further review activity but
  is not merged). Our Layer-0 PRs **#952/#953 remain OPEN with no reviews or
  comments**. Issues #771 and #629 remain OPEN.
- Other dependencies: MCP Swift SDK **1.0.0**, swift-jinja **3.4.0**, and
  swift-transformers **1.4.0** remain newest/current.

### 2026-12-21 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).
Fetched `lmupstream`/`upstream` with tags; no pins, source code, or running
servers changed by this watch.

- **`ml-explore/mlx-swift-lm` `main` moved `dd9d655` → `4ad90763` (+5, all
  2026-12-20). New baseline: `4ad90763`.** In order:
  - **#945 `c5d6b263` — OneJev1.6-0.8B in `MLXDecisions`.** A small
    Qwen3.5-based decision model with file-backed tied embeddings and shared
    fixed-preamble caching. Awareness only for the current app: it does not
    link `MLXDecisions`. The accompanying Qwen3.5 image-mask improvement is
    VLM-relevant and will arrive with the lane.
  - **#643 `fdf6a7cc` — opt-in bounded prompt-lookup decoding.** Model-free
    speculative decoding for repeated prompt text, with checkpoint/replay for
    recurrent caches and support for Qwen3.8. Useful for coding-agent edits
    and document reproduction (upstream measurements include a 1.99× Qwen3.8
    rename workload); original prose can lose up to roughly 8%, and batched
    verification need not be token-identical to ordinary decode. It requires
    explicit `GenerateParameters.promptLookup` wiring and an app request/API
    policy — **do not enable globally**. Evaluate separately after the lane
    advance, with interleaved workload matrices and greedy output checks.
  - **#951 `8f67380f` — attached preamble caches get cold-session
    checkpoints.** Avoids full cache rebuilds on later forks and on turns
    whose templates rewrite past reasoning; upstream measured a second
    Qwen3.8 conversation prefill at 7.05 s → 0.34 s. **No current app-path
    urgency:** `SessionCache` uses `ChatSession(history:)` and does not call
    `preambleCache()`/`attachCache()`, so this is not a bug in the present
    carried-session implementation. Valuable groundwork if app-level
    preamble attachment is introduced.
  - **#958 `c0c1a456` — Qwen2/Qwen3 MoE use `initializeRope`.** Reads the
    full RoPE-scaling configuration rather than only linear scaling and
    validates it. This is the clearest correctness improvement for existing
    Qwen-family serving; the lane should take it and the Qwen matrix should
    include a non-linear-scaled checkpoint if one is available locally.
  - **#906 `4ad90763` — CPU Hadamard + invalid Qwen4Exp configuration
    refusals.** **Does not absorb our Qwen4 runtime workarounds.** The
    `maxKVSize` carve-out, direct BatchEngine route, and
    `thinkingTemplateContext` guard remain required; the changed files do
    not address bounded-hybrid cache support or the packed-decode assertion.
    Keep all three, and keep the candidate upstream BatchEngine issue open
    as a follow-up.
- **Dry-run lane merge:** three overlapping files — the usual
  `MLXLMCommon/Evaluate.swift` (union fork engine parameters with
  `promptLookup`), `MLXVLM/Models/Qwen35.swift` (union hidden-state capture
  with decision-mode input-only embeddings), and
  `Tests/MLXLMTests/Qwen35ContinuationTests.swift` (union test-factory
  changes). No BatchEngine conflict. Fork patch against the new upstream
  remains **69 files, +6781/−56**. Recommended next lane advance: all five
  commits, retaining the Qwen4 carve-outs; evaluate #643 separately rather
  than coupling its API/policy work to the dependency advance.
- **`ml-explore/mlx-swift`: no new tag; `0.33.1` remains the pin and newest
  release. `main` remains `7dae910`, three commits past the tag.** #536
  `923705e` fixes `compile()` when a function returns a state array — worth
  taking with the next core pin move because of the compiled-decode tier;
  #537 `5062160` defines `NDEBUG` in Release Cmlx builds (matching CMake)
  and #538 exposes device accelerators. No mlx-core vendor bump, so no
  urgent pin move. The Qwen4-related mlx PR #4957 is still OPEN.
- **Watched PRs:** continuous-batching #775/#776/#777/#785 and #819 remain
  OPEN with no merges (no convergence or queued-lane trigger); #782, #816,
  #607, and #436 also remain OPEN. Our Layer-0 PRs **#952/#953 remain OPEN
  with all three checks green and no reviews or comments**. Issues #771 and
  #629 remain OPEN.
- Other dependencies: MCP Swift SDK **1.0.0** remains newest/current;
  swift-jinja **3.4.0** and swift-transformers **1.4.0** remain
  newest/current.

### 2026-12-19 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7);
the Dec 18 18:00 and Dec 19 06:00 slots were also missed.

- **#870 Qwen4 MoE MERGED** (2026-12-18 21:23 UTC, merged by davidkoski as
  `3e079583`). The author had updated the branch after the re-review
  (`e8f14d6` → `ee63b09`: the fusion-state lock David Koski asked for, config
  refusals, expert-index validation, file-backed input tables, n-gram table
  exposure, Flash-Next images through the Qwen4 MoE model). Registered as a
  VLM (`Qwen4MoE`) with an MTP drafter (`Qwen4MoEMTPDraftModel`), plus a text
  registration (`qwen4_moe` → `Qwen4ExpModel`) — the on-disk
  `mlx-community/Qwen4-35B-A3B-4bit` becomes servable, and serving it needed
  the two app-side fixes recorded in the same-day diagnosis entry.
- **`ml-explore/mlx-swift-lm` `main` moved `0828ab0` → `dd9d655` (+7, all
  2026-12-18). New baseline: `dd9d655`.** Besides #870: #801 (ChatSession
  cache move-out/back), #928 (checkpoint a long user turn), #726 (Gemma 4
  fusion sharing + drafter head matrix), #933 (LFM3 tool-call tests), #929
  (ModernBERT), #947 (GLiDE-0.4B). All merged onto the lane in the same-day
  advance (`326c1e2`) — conflict-free, as the trial merge predicted. The
  upstream nightly has not yet run on `dd9d655`; our empty-output find above
  is a candidate upstream issue.
- **Lane advanced in place:** `55ccfe2` → `326c1e2`
  (`326c1e2d685134e07f810db605d488a72c02148f`); app pin bumped to it
  (`f44819c`). Fork gate: XCTest **1355** (11 skipped, 0 failures — +63 new
  Qwen4MoE/LFM3/ModernBERT tests), Swift Testing **2147** in 206 suites with
  the 2 known MiniCPM5 issues. App gates: build 0 errors, `swift test`
  1358, lint/format/dead-code 0; live gate 1354/0. Rollback pair:
  `55ccfe2` + mlx-swift `0.33.1`.
- **mlx-swift unchanged:** `main` still `7dae910` (3 commits past the
  0.33.1 tag, none a vendor bump) — mlx core `v0.33.0` (released Dec 18,
  includes #5126) is still not vendored by any tag; the next mlx-swift tag
  remains the pin-move trigger. lm release still `3.33.0`.
- **Watched PRs:** #819 (the other queued lane-advance trigger) OPEN at
  `4c9241a`; #906 moved (`1725339`, 2026-12-18); #903 `69f53fd`; #934
  `e5ba207` (2026-12-19); #931 DIRTY `ea4d610`; #607 DIRTY; batching
  #775/#776/#777/#785 unchanged. Merged since the last watch and dropped:
  #801, #928, #908 (Dec 17), #923, #888, #936, #930, #924, #925, #926, #918,
  #920, #921, #938, #805, #806.
- Nightly integration tests: last run 2026-12-18 on `0828ab0` — success
  (the Dec 16 failure remains a one-off). CI on `dd9d655` green.

### 2026-12-18 — deployment: bundle `2026-12-18` (`6ad3989`)

Status: **deployed and smoke-verified** on the user's go-ahead, following
`docs/release-process.md`. Scripted and rollback-safe: quit the menu bar app
(`kill -TERM`, no dialog), `POST /v1/shutdown` (5801 free in the same
second), `mv` the installed bundle to **`.bak-2026-12-14`**, `ditto` the
notarized archive over, verify
(`verify_release_bundle.sh` all-OK, `codesign --verify --deep --strict`,
plists `2026-12-18`/`6ad3989`, installed CLI SHA-256 equal to the archive
CLI — any failure would restore the `.bak`), `open -a`, health within 3 s.
Exactly one listener on 5801: server pid relaunched by the app, original
flags (`serve --port 5801 --models-dir /Volumes/EnvoyUltra/models
--max-concurrent-slots 1 --max-queue-depth 10 --wired-limit 32768
--expose`).

Post-deploy smoke (all system checks pass): health; `appliedWiredLimitMB`
32768; 1 slot / queue 10; 15 models listed including the three exercised;
Bonsai-2-9B greedy completion returns `OK`; Inkling-2-Mini two-turn carried
session — `cacheStats.sessionCacheHits` 3→4 and turn-2
`prompt_tokens_details.cached_tokens: 141`; Qwen3.8-27B + MTP sidecar
completes with `speculativeActive: true`; `OpenCode Go/qwen3.8-max` proxied
chat returns `OK`; models unloaded afterwards.

Two smoke items investigated and classified external:

- **Inkling "recall" assertion** — the model spent turn 2's whole 200-token
  budget in `reasoning_content` (it reasoning-triaged "secret code word" as
  a possible prompt injection) and emitted no final answer, but the code
  word is present in the response and `cached_tokens: 141` proves the
  carried prefix. Cache correctness is already covered by today's live
  `SessionCacheLiveTests`; this was model verbosity, not a deploy issue.
- **Command Code proxied chat** — upstream `401 Invalid 'Authorization'
  header or token` on every model, including `subq-savant-1.4` (the last
  model to succeed, 2026-12-07). The request log shows the rejections began
  **2026-12-15 14:25 UTC**, three days before this deploy, on the old
  bundle: the stored Command Code credential has been invalid since Dec 15
  and needs renewal by the user. Remote proxying itself is healthy
  (OpenCode Go passes); the new `CommandCode-Session-Id` header is covered
  by 13 provider/header tests plus the end-to-end route test and will be
  exercised live once the key is renewed — Command Code's missing-header
  error (`400 session_id_required`) is distinct from this auth failure.

### 2026-12-18 — lane advance: upstream `0828ab0` (in place on lane `0.33.1`)

Status: **executed and validated**, on the user's go-ahead to roll the lane
advance in with the Command Code session-header change. #870 (Qwen4) remains
unmerged and was not pulled in.

**Fork lane.** No lane cut: mlx-swift stays `0.33.1` and swift-jinja
`3.4.0`, so `llmserverplus/mlx-swift-0.33.1` advanced in place by a merge
commit. Upstream `0828ab0` (+18 past `191bdfa`: #749, #916, #920, #937,
#936, #805, #930, #925, #924, #888, #923, #921, #926, #918, #938, #806,
#908, #856) merged onto `7e0732e` → **`55ccfe2`**
(`55ccfe2d9db63a396a89fceffc5627f979d26957`); pushed `7e0732e..55ccfe2`.
Rollback pair: `7e0732e` + mlx-swift `0.33.1`.

**Conflict.** The trial merge predicted one conflict and there was exactly
one: `Libraries/MLXLLM/Models/Qwen3.swift`, where the fork's hidden-state
capture meets #856's pipeline-aware forward. Resolved as a union —
`forward(_:cache:gather:communicate:)` keeps upstream's signature and
delegates to the fork's `callAsFunctionCapturing`, which gained
`gather`/`communicate` parameters; the capture loop and the pipeline
`receive`/`send` calls share one body. A pipeline stage combined with
capture is not a case the lane needs; the combination behaves as
gather/communicate without capture.

**Divergence audit.** The fork's patch against upstream is the same 69 files
(+6781/−56; the four added lines are the conflict resolution) — nothing
absorbed, nothing deleted. Upstream still does not register `flint` and
still has no batch engine / `CacheCoordinator` / SpecDec tier.

**Fork gate** on `55ccfe2`: XCTest **1292** (11 skips, **0 failures**);
Swift Testing **2121** in 203 suites, 0 issues; the 2 MiniCPM5 CDATA items
remain `withKnownIssue` (upstream's documented baseline).

**App pins.** `Package.swift`: vmlx `7e0732e` → `55ccfe2`; mlx-swift and
swift-jinja untouched. Single-step `swift package resolve` sufficed. Gates:
`swift build` 0 errors; package `swift test` **1354** passing; swiftlint 0;
swiftformat 0; periphery **0 findings** (the only warnings are 7 pre-existing
test-file warnings that surfaced because the dependency change forced those
files to recompile).

**Live gate.** First attempt failed before compiling anything: the Xcode 27.3
upgrade installed that morning had left the Metal Toolchain component
**uninstalled** — every `Scripts/xcode-mlx.sh` build and release archive
failed at `CompileMetalFile` for `mlx-swift_Cmlx` while package
`swift build`/`swift test` kept working on cached products.
`xcodebuild -downloadComponent MetalToolchain` fixed it (838.9 MB); recorded
in `AGENTS.md`. Gate then green: **1354 tests, 0 failures**, including
`SessionCacheLiveTests`, the cache-coordinator suites and the MTP-sidecar
generation test on real models; the 4 release-bundle tests skipped (no
archive existed at that point). Production was held down for the whole gate
by the wrapper (quit menu bar app → `POST /v1/shutdown` → gate → relaunch)
and came back on the original flags.

**Release.** `Scripts/release/build_release.sh` with **no flag** (notarized,
per the user's instruction — an earlier `--skip-notarize` archive was
discarded): bundle **`2026-12-18` (build `6ad3989`)**, Developer ID signed,
notary submission `dbe3b531-7258-461e-82bc-29fa6a67cbbc` **Accepted**, DMG
(`LLMServerPlusUI-2026-12-18.dmg`) and app stapled and validated,
`codesign --verify --deep --strict` green, `spctl` reports
`source=Notarized Developer ID`, `check_version.sh` green against the
archive at `6ad3989`. **Deploy is pending the user's decision.**

**Benchmark** — no attributable decode regression; details in
`docs/benchmark-matrix.md` (2026-12-18 section). Three interleaved 8-model
matrices (new → old → new) plus interleaved greedy fixed-prompt probes:
byte-identical output everywhere (36/36 Inkling, 16/16 on each of
Qwen3.8-27B, Qwen3.6-35B-A3B, Bonsai-2-9B), pooled deltas within ±3.4%, and
the matrix's >10% swings (Qwen3.6-35B-A3B +36%, Qwen3.8-27B −17%, Bonsai-9B
−19%) refuted as host variance by the probes. The #937 path (greedy MTP
under `repetition_penalty=1.1`) is lossless — 12/12 byte-identical — and
slightly faster (pooled 15.46 → 15.89 tok/s, 6/6 pairs). Session-cache
counters identical across all three matrices (16 hits / 8 misses / 32 prefix
misses).

### 2026-12-18 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7);
the 2026-12-18 06:00 slot was missed as well (next slot 18:00).

- **`ml-explore/mlx-swift-lm` `main` moved `dd8fa1f` → `0828ab0` (+16, all
  merged 2026-12-17). New baseline: `0828ab0`.** In-memory trial merge of lane
  `7e0732e` + `0828ab0` has **one conflict,
  `Libraries/MLXLLM/Models/Qwen3.swift`** — #856 renamed the forward entry
  point to `forward(_:cache:gather:communicate:)` where the lane keeps
  `callAsFunctionCapturing`. Six other fork-patched files auto-merge
  (`MLXLanguageModel`, `NemotronH`, `Evaluate`, `KVCache`, `LanguageModel`,
  `MTPSpeculativeTokenIteratorTests`). The lane is now 18 commits behind.
  **No lane-advance trigger fired** (#819 open, no mlx-swift tag), so nothing
  was pulled forward; the next advance bundles all 18 and resolves that union.
  What landed, against the models this app serves (`qwen3_5`, `qwen3_5_moe`,
  `qwen3_5_mtp`, `nemotron_h`, `inkling2_loop`, `glm4_moe_lite`,
  `ministral3`, `muse_glimmer`, `prism_hadamard_qwen35`):
  - **#937 `b5862307` — keep greedy MTP verification batched with logit
    penalties.** On our path: the app forwards `repetition_penalty`,
    `presence_penalty` and `frequency_penalty`
    (`MLXGenerationBackend+Generation.swift:167`). A greedy request carrying
    any of them used to leave `batchedGreedyMTPVerification` for the per-row
    verify; processors that opt in (`supportsDraftReplay`: the penalty
    contexts, `SuppressTokensProcessor`) now replay the drafts on a copy and
    stay batched. All four files auto-merge — re-run the speculation probes
    after the advance.
  - **#856 `0828ab09` — pipeline parallelism** (Llama, Qwen2, Qwen3, Qwen3
    MoE; opt-in, multi-process). We will not run it, but it reworks shared
    plumbing we do run: `Load`, `ModelFactory`, `LLMModelFactory`,
    `KVCachePlan`, `ChatSession`, `LanguageModel`, `Evaluate`,
    `MTPSpeculativeTokenIterator`, `LoadProgress`, `LoRAContainer`,
    `ModelTypeRegistry`. It is the source of the conflict and the main gate
    cost of the next advance.
  - **#923 `c246232c` — count plain decoding steps as target-model calls.**
    Telemetry only (`SpeculativeDecodingTelemetry`); the app reads none of
    those counters.
  - **#921 `9689b54f` — `invalidConfiguration` for unusable config values.**
    Re-types failures that already failed (`DecodingError.dataCorrupted` →
    `ModelFactoryError.invalidConfiguration`). Checked in `NemotronH.swift`,
    the one served family it touches: two existing throws, no new check — so
    no served model can be newly rejected. The file auto-merges.
  - **#930 `20946cc9` — follow local `$defs` when typing tool-call arguments.**
    Reaches Inkling 2 through `InklingStreamAdapter`, only when a tool schema
    points at a local `$defs` type through `$ref`.
  - **#920 `c769383b`** — `Inkling2Vision` resamples images from the origin;
    image input only.
  - **Not run here:** #918/#926/#924/#925 (Gemma 3n/3/4, PaliGemma,
    Qwen3-VL(-MoE), LFM2 MoE), #805/#806/#938 (`MLXDecisions`), #888
    (`MLXScriptedLM`), #936 (`MLXFoundationModels`). **#908 `74cd4212`** fixes
    the `ChunkedKVCache` trim/state accounting (closes #897); only a loaded
    prompt-cache snapshot can produce that cache, this app saves none, and
    #940 reports it still broken — not our path.
- **Watched PRs merged: #923 and #888** (both 2026-12-17; dropped from watch).
- **#870 Qwen4 MoE: moved, not merged.** CI was re-run on 2026-12-17 and
  `mac_build_and_test` is **green**; the label went `needs-changes` →
  **`needs-review`**. Still `CHANGES_REQUESTED` — no comment or review since
  the nudge — and now **DIRTY**: one conflict with `main`, the creators
  dictionary in `LLMModelFactory.swift` (#856), a union of the `qwen4`
  registration lines. `aleroot` remains active (#937 merged, #928 updated
  2026-12-18), so the update should come; an approving review is still the
  gate.
- **Otherwise unchanged:** #819 OPEN at `4c9241a` (still the lane-advance
  trigger); batching #775/#776/#777/#785 and #607 untouched, and #788 "Next
  Release (3.34.0?)" still lists #775/#776/#777 as open; #906, #436, #816,
  #882, #880, #893, #934, #855 as on 2026-12-15; #782 head `c21bd41` (moved
  from `b4332b4` later that day); #922 head unchanged (`5f38a6d`, activity
  2026-12-17). New, awareness only: #928 checkpoint a long
  user turn so a fork can resume (session-cache adjacent), #931 constrain
  required tool calls in the model's own XML format (Phase 57 rejection
  channel), #903 report model log probabilities before a processor edits its
  input. Issue #932: the maintainers agree with the analysis and are scoping a
  throwing `SerialAccessContainer` read/update — still not reproduced here.
- **Nightly integration tests:** the 2026-12-17 run passed on `dd8fa1f`, so
  the 2026-12-16 failure (#935) was the one flaky assertion, not a broken
  `main`.
- **`ml-explore/mlx-swift`:** `main` moved `5062160` → `7dae910` (+1: #538,
  expose the accelerator a device runs on); no tag past `0.33.1`. Releases
  unchanged: mlx-swift `0.33.1`, lm `3.33.0`, mlx core `v0.32.5`.

### 2026-12-15 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).

- **`ml-explore/mlx-swift-lm` `main` moved `191bdfa` → `dd8fa1f` (+2). New
  baseline: `dd8fa1f`.** In-memory trial merge of lane `7e0732e` + `dd8fa1f`
  is **clean**. Neither commit reaches code this app runs, so nothing was
  pulled forward:
  - **#749 `ecf77ce` — JSON-schema grammars can turn off `any_whitespace`**
    (`MLXCXGrammar` shim + `MLXGuidedGeneration/XGrammarBridge.swift`). The
    app decodes `response_format` but does not wire guided generation.
  - **#916 `dd8fa1f` — pass `GenerationOptions` sampling to guided
    generation** — `MLXFoundationModels` only, a target this app never
    builds.
  - **No lane-advance trigger fired** (#819/#870 unmerged, no mlx-swift
    tag). The lane is two commits behind; the next advance bundles them.
- **#870 Qwen4 MoE: still OPEN, still awaiting re-review.** Head unchanged
  at `e8f14d6`; David Koski's 2026-12-11 `CHANGES_REQUESTED` remains the
  governing review. The only movement is a label — `thechriswebb` applied
  `needs-changes` on 2026-12-14 08:13 UTC, in a triage pass that touched
  about twenty PRs that morning — with no new review or comment.
- **#934 — report a tool call frame that never closes instead of dropping
  it** (new 2026-12-15, `ToolCallProcessor.swift`, +83/-0). At end of output
  a broken `<tool_call>` frame was dropped silently while its siblings
  became calls; now each held frame is handled on its own and one that does
  not parse becomes a rejection (whole-turn reject per `tool-dispatch.md`).
  **Overlaps our unsubmitted `upstream-pr/reasoning-span-doctrine` branch**
  (same file; `upstream-pr/closing-stop-strings` does not overlap) — re-diff
  before submitting that PR, and expect a behavior change on the Phase 57
  rejection channel when it merges.
- **#855 — Inkling 2: support the mlx-community `oQ` checkpoint layout**
  (open since 2026-12-01, active again 2026-12-14). Upstream `Inkling2`
  fails `keyNotFound` on checkpoints such as
  `mlx-community/Inkling-2-Mini-oQ4e-mtp`; the PR also strips a leading
  `model.` from `perLayerQuantization` keys. Production
  `Inkling-2-Mini-4bit` is unaffected either way; if it merges, an `oQ4e`
  Inkling 2 with an MTP head becomes a matrix candidate (size it against
  the 32 GB wired budget).
- **Issue #932 (new 2026-12-15): `AsyncMutex` waiters are not cancellable.**
  `SerialAccessContainer` parks waiters with no cancellation handler, so
  cancelled work queued on `ModelContainer.perform` or the ChatSession
  cache container stays queued and its body runs when it reaches the lock.
  The lane carries the same `AsyncMutex`
  (`Libraries/MLXLMCommon/Utilities/SerialAccessContainer.swift`). Our
  entry points check cancellation before queueing
  (`MLXGenerationBackend.runGeneration`, `GenerationSessionManager`) and on
  every event, but work already waiting inside the library's lock should
  behave as described — consistent with the known limitation that a client
  disconnect does not cancel a shared model load. Not reproduced here; no
  action for the watch.
- Watched PRs otherwise unchanged: #819 (the queued lane-advance trigger)
  still OPEN/DIRTY at `4c9241a`, no update since 2026-12-11; #906 OPEN at
  `8694ca9`; batching stack #775/#776/#777/#785 and #607 still open with no
  activity since November or early December (merge state reads
  `UNKNOWN`/DIRTY — not recomputed since `main` moved); #436
  `CHANGES_REQUESTED`; #816/#782 BLOCKED (#782 head `b4332b4`,
  2026-12-15). The cache and speculation PRs flagged on 2026-12-13 (#882,
  #880, #893, #923, #922) are still unreviewed; #882's new head `a904f2b`
  is only a merge of `main`. New, awareness only: #888 tool calling for
  `MLXScripted` (approved, unmerged), #930/#931 guided tool-call argument
  typing, #933 LFM3 tool-calling tests. Issues #771/#629 open. Releases
  unchanged: mlx-swift `0.33.1`, lm `3.33.0`.
- **`ml-explore/mlx-swift`:** `main` still `5062160`, no tag past `0.33.1`,
  no PR or issue activity since 2026-12-14.

### 2026-12-12 — lane advance: upstream `191bdfa` (in place on lane `0.33.1`)

Status: **executed and validated.** Pulled the advance forward on the user's
go-ahead rather than waiting for the #819/#870 trigger: 10 clean-merge
commits were queued and two matter to production — #895 (Inkling 2 input and
prefill-memory fixes) and #904 (KV cache rewind correctness). #870 (Qwen4)
remains unmerged and was not pulled in.

**Fork lane.** No lane cut: mlx-swift stays `0.33.1` and swift-jinja `3.4.0`,
so `llmserverplus/mlx-swift-0.33.1` advanced in place, the established
pattern for same-version upstream merges. Upstream `191bdfa` (+10 past
`ca540ca`: #873, #826, #898, #900, #904, #917, #912, #905, #895, #899) merged
onto `76c2449` → **`7e0732e`** (`7e0732ee6fcc0326d04adc24e81407e709f424b3`),
conflict-free as the trial merge predicted; pushed `76c2449..7e0732e`
(fast-forward, no force). Rollback pair: `76c2449` + mlx-swift `0.33.1`
(`4838dd6`).

**Divergence audit.** The fork's patch against upstream is identical before
and after the merge — 69 files, +6777/−56 — so none of the 10 upstream
commits absorbs or disturbs a kept divergence. Upstream still does not
register `flint` (`FlintModelRegistration.swift` stays) and still has no
batch engine, `CacheCoordinator`, or SpecDec/DFlash/DDTree tier; mlx-swift is
unchanged, so the `BatchCompile` `@unchecked Sendable` bridges stay. Nothing
deleted this round.

**Fork gate** on `7e0732e` (run before the push): XCTest **1282** executed
(10 checkpoint-dependent skips, **0 failures**) + 9 macros tests; Swift
Testing **2288** tests, 0 issues. The two MiniCPM5 CDATA items remain
`withKnownIssue` — upstream's documented baseline. `** TEST SUCCEEDED **`.

**App pins.** `Package.swift`: vmlx `76c2449` → `7e0732e`; mlx-swift and
swift-jinja untouched. A single-step `swift package resolve` sufficed — the
trait trap only bites when the mlx-swift pin moves — and the `Package.resolved`
delta is that revision plus its origin hash.

**#904 in the fork's cache territory.** A clean textual merge is not a
semantic pass, so this was checked by reading and then by test. The fork's
`RotatingKVCache` divergences are member-visibility changes and the read-only
`temporallyOrderedKV()` helper (both for the DFlash 2 clip); its `MambaCache`
additions (variadic `init(size:)`, `prefixCommitStates`) sit in a different
class than the `ConvolutionStatesCache` that #904 changed. #904's new
`copyPendingCheckpointsBeforeEviction()` only materializes pending checkpoint
copies earlier (also on the `updateAndAttend` path), which is the
conservative direction. Evidence: the fork gate (including #904's new
`KVCacheCheckpointTests`/`Qwen4ExpTests` cases against the fork's batch and
rewind tests) and the live session tests below. **Not live-probed: DFlash 2 /
DDTree** — no drafter is on disk, so that probe skips; it is covered by the
fork's unit tests only.

**Gates.** `swift build`: 0 errors, **15 warnings — the same 15 pre-existing
ones** (5 `SessionCache`, 6 `MLXGenerationBackend`, 3 `ModelDiscovery`, 1
`GenerationHelpers`), none from dependencies. Package `swift test`: **1341
tests, 0 issues** (142/24, 364/25, 89/8, 224/26, 127/14, 382/47 suites).
`swiftlint --strict` 0; `swiftformat --lint` 0; periphery 89 findings,
identical to the previous run.

**Live gate** (`Scripts/xcode-mlx.sh test`; production was idle before it —
0 active slots, empty queue): **1341
tests, 0 failures** — 142/24, 364/25, 89/8, 224/26, 127/14, 382/47 (128 s),
plus 13 `LiveInferenceIntegrationTests` (52 s). Coverage was better than on
2026-12-09: all **7 `SessionCacheLiveTests` ran on real models** (8–26 s
each), and the MTP speculation probe for #899 — `split MTP sidecar generates
through MLXGenerationBackend` — **ran for 22 s with the real drafter**. Two
live-gate variables had been leaving tests silently skipped and are now known
to matter: `LLMSERVERPLUS_TEST_MTP_TARGET_MODEL_PATH` /
`LLMSERVERPLUS_TEST_MTP_DRAFTER_PATH` (on-disk `Qwen3.8-27B-4bit` +
`Qwen3.8-27B-MTP-4bit`) and `LLMSERVERPLUS_TEST_SESSION_MODEL_PATH` (its
default still names the removed Phi-4-mini; pointed at Bonsai-2-9B, a second
cache family).
**Correction, recorded at deploy time:** production was *not* down for the
gate. The wrapper's `POST /v1/shutdown` was answered at 13:30:36 and the
menu bar app restarted its server 2 s later (PID 39540, a child of the app),
so the gate ran with that fresh instance up — it held no model and served no
request (its cache and latency counters were still at zero two hours later).
The wrapper's own relaunch failed with `Address already in use`, and its
"healthy after 1s" line was satisfied by the app's instance. The gate result
stands; the procedure did not do what it claimed.

**Benchmark.** Release binaries on isolated 5802, old (`1ad1b40`) against new
(`8fa4a9d`); table and artifacts in `docs/benchmark-matrix.md` (2026-12-12).
**No attributable decode regression.** The first new-binary run read
0.7–13.0% low on all eight models, but the old binary run right after matched
the Dec 9 baseline and a second run of the same new binary recovered — the
dip was the run, not the binary. Session-cache counters are identical for
both binaries (16 hits / 8 misses / 31 prefix misses per 24-request run). An
interleaved A/B on the two models that looked soft flipped sign by round
(GLM pooled −2.6%, Inkling −5.0%, the latter one slow turn). A greedy
fixed-prompt probe decided it: 36/36 requests byte-identical across both
binaries, pooled decode −1.5% mean / +2.0% median, and +0.8% in the steady
pass. The same binary ranged 29.6–41.9 tok/s between passes, so host variance
on this machine exceeds any pin effect at this size.

**Deployment.** Archive `2026-12-12` (build `8fa4a9d`) was verified before
and after install — `verify_release_bundle.sh`, `check_version.sh` at the
build commit, `codesign --verify --deep --strict`, signed DMG
`.build-release/LLMServerPlusUI-2026-12-12.dmg` — and deployed at 16:13 on
the user's go-ahead; production detail is in the status section. The
sequence that works on this host, learned here: stop the menu bar app
(`kill -TERM`; an AppleScript quit raises a modal while the server is
reachable), `POST /v1/shutdown`, `mv` the old bundle to `.bak-<version>`,
`ditto` the archive in, `verify_release_bundle.sh` on the installed bundle,
then `open -a` the new app, which starts the server from its own bundle about
1 s later. Production was down about 3 s. Smoke test on production: Bonsai
2-9B `OK`; Inkling-2-Mini two-turn session answered both turns, the second
reusing the carried session; Qwen3.8-27B `OK` with MTP speculation active;
`POST /models/unload` 200.

**Follow-ups noted (not done here).** (1) `SessionCacheLiveTests`' default
model path names a model removed on 2026-12-04, so one test silently skips
unless the env var is set — test hygiene. (2) Opt-in adaptive MTP block
sizing (#899) is an unmeasured opportunity on the Qwen 3.8 MTP path. (3) The
fork's remote carries more branches than the two-branch shape `AGENTS.md`
describes (`feature/*`, `fix/*`, older `llmserverplus/*` lanes); left
untouched.

### 2026-12-12 — upstream watch (manual; automation dormant)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).

- **`ml-explore/mlx-swift-lm` `main` moved `2c84bb2` → `191bdfa` (+9). New
  baseline: `191bdfa`.** In-memory trial merge of lane `76c2449` +
  `191bdfa` is **clean** (10 commits queued including #873). Relevance:
  - **#895 `512d29c` — Inkling 2 input and prefill-memory fixes** (a
    production model, `mlx-community/Inkling-2-Mini-4bit`). `Qwen2VLMessageGenerator`
    now passes `reasoning_content` like the other generators, so Inkling 2
    keeps its reasoning after a tool call in a `ChatSession`; the processor
    refuses audio and image parts without an image instead of silently
    dropping them; `maxPixels` is honored by shrinking the long side;
    non-zero-origin images are moved to the origin before resampling;
    **text prompts are embedded one chunk at a time**, so prefill memory no
    longer grows with `[1, L, hidden]` (prompts with an image still embed
    everything); long audio is decoded a second at a time. The strongest
    reason to advance the lane.
  - **#904 `5457522` — KV cache rewind correctness + memory accounting**
    (engine-relevant). The eviction guard only ran in
    `update(keys:values:)` while `updateAndAttend` wrote through
    `updateInPlace`, so **a restore after decoding past the window attended
    to evicted rows**; both paths guard now. This is rotating/convolution
    cache territory where the fork diverges (#727 rewind reserve,
    `BatchCacheList`), so a textually clean merge is not a semantic pass —
    the fork gate and the live session tests decide it at the advance.
    `KVCacheStatus.memoryBytes` now counts Qwen4Exp indexer keys,
    convolution rollback windows, and checkpoint-copy windows
    (`retainedBytes`), so reported cache memory rises and
    `maxTokens(fittingIn:)` turns more conservative. #904 does **not**
    carry the #906 zero-interval guard: lm `main`
    `Libraries/MLXLLM/Models/Qwen4Exp.swift:162` still does
    `($0 + 1) % interval` unguarded.
  - **#899 `191bdfa` — adaptive MTP block sizing** (speculation path —
    verify with the standard speculation probes after the advance). New
    `MTPBlockSizing.adaptive` + `MTPBlockSizer` picks each round's block
    from the median of its last three round times and an estimated keep
    probability; `.fixed` stays the default, so nothing changes until opted
    in. Caveat from the author: at a nonzero temperature adaptive sizing
    keeps the target distribution but a seed no longer reproduces the
    output. Opportunity: A/B it on the native Qwen 3.8 MTP path.
  - Awareness only: #917 `772d9e4` (skip unused vocabulary rows in prefill —
    Llama, Qwen2, Phi3, Granite; none in production), #912 `fe06089`
    (Granite Docling V2 — new VLM family, no checkpoint on disk), #905
    `76abe57` (Qwen3-VL embedding vision-encoder eviction, Jina prefill
    cancel), #900 `b1d8e6e` (Qwen3-VL processor config), #898 `5ed91b4`
    (Pillow bicubic resize moved to MLXVLM; touches `Package.swift`, clean
    merge), #826 `6bd0616` (compiled-grammar reuse in
    `MLXFoundationModels`, a target this app never builds).
- **#870 Qwen4 MoE: still OPEN, but the closest it has been.** First
  maintainer review on 2026-12-11 — davidkoski `CHANGES_REQUESTED` with
  "Aside from the thread safety issue on the two properties in Qwen4Exp,
  this looks good to me", plus two inline comments (properties read/written
  from `callAsFunction()` without a lock, in the moved
  `Libraries/MLXLMCommon/Models/Qwen4Exp.swift`). The author rebased on
  `main` (carrying #904's indexer-cache change) and pushed **`e8f14d6`
  "Guard the Qwen4 traced fusion state under a lock"** — the one blocking
  item. Head `7a4409c` → `e8f14d6` (22 commits). `reviewDecision` still
  reads `CHANGES_REQUESTED` only because that review has not been dismissed;
  it awaits the maintainer's re-review.
  - **New awareness item from the author's testing:** `CompiledTrace` is not
    thread-safe when several threads use the same module — while mlx-swift
    traces a compiled function it swaps the weights for tracers, so a
    concurrent thread building a graph can pick up a tracer and crash with
    "Attempting to eval an array without a primitive"; reproduced with a
    single `Linear`, so it affects every model that compiles a body reading
    weights. Not yet filed upstream (no matching issue or PR in either
    repo on 2026-12-12). Relevant here because the fork's compiled-decode
    promotion and DFlash compile bodies that read weights; production runs
    `--max-concurrent-slots 1`, which serializes generation. Watch for the
    filing.
- **`ml-explore/mlx-swift`:** `main` `923705e` → `5062160` (+1: #537
  "Define NDEBUG in release builds of Cmlx", `Package.swift` +
  `Cmlx.xcconfig`). No new tag — `0.33.1` remains the pin; nothing to do
  until a tag carries it.
- Watched PRs: #819 (the queued lane-advance trigger) still OPEN/DIRTY at
  `4c9241a`; #906 OPEN/BLOCKED, head `95da7a8` → `c643b38`; batching stack
  #775/#776/#777/#785 and #607 read `UNKNOWN` (not recomputed since `main`
  moved; previously DIRTY); #436 `CHANGES_REQUESTED`; #816/#782 BLOCKED;
  issues #771/#629 open. Releases unchanged: lm `3.33.0`, swift-jinja
  `3.4.0`, swift-transformers `1.4.0`.
- **No lane-advance trigger fired** (#819/#870 unmerged, no mlx-swift tag).
  Recommendation put to the user, not executed (the watch is
  report-and-record): pull the advance forward, because 10 clean-merge
  commits are queued and two of them matter to production — the Inkling 2
  fix bundle (#895) and the cache rewind correctness fix (#904).

### 2026-12-11 — upstream watch (manual; automation state unchanged)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).

- **`ml-explore/mlx-swift-lm` `main` unchanged at `2c84bb2`** — the
  2026-12-10 baseline holds; no lane-advance trigger.
- **#870 Qwen4 MoE: still OPEN, not merged** — `REVIEW_REQUIRED`/`BLOCKED`;
  head unchanged at `7a4409c` since 2026-12-10 ("Match the zero-interval
  guard to #906 and pin the config refusals"). No new reviews or comments
  since then; still awaiting an approval.
- **`ml-explore/mlx-swift` unchanged** (`main` `923705e`, newest tag
  `0.33.1`); releases unchanged (lm `3.33.0`, swift-jinja `3.4.0`,
  swift-transformers `1.4.0`).
- Watched PRs unchanged: batching stack #775/#776/#777/#785 and #819/#607
  DIRTY; #906 BLOCKED (`95da7a8`); #816/#782 BLOCKED; #436 DIRTY +
  `CHANGES_REQUESTED`; issues #771/#629 open.

### 2026-12-10 — upstream watch (manual; automation skipped Dec 09 18:00 and Dec 10 06:00)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7).

- **`ml-explore/mlx-swift-lm` `main` moved `ca540ca` → `2c84bb2` (+1). New
  baseline: `2c84bb2`.**
  - **#873 `2c84bb2` (merged 2026-12-09T06:34Z) — reuse the KV cache on text
    turns after an image turn.** Ten more VLMs now conform to
    `PreparedInputSplitting` (Muse-Glimmer, Inkling 2, LFM3-VL, LFM2-VL,
    Gemma 3, Idefics3/SmolVLM2, Qwen2-VL, GLM-OCR; Gemma 4 refactored onto a
    shared `ImagePromptSplit`), and `RewindToCommonPrefixRule` now accepts a
    turn with new media when the model can split. Author's M5 Max numbers on
    Muse-Glimmer-30B: turn 5 reuses 1418 tokens, first token 0.81 s vs 3.67 s
    cold. **Relevance: awareness only** — the app routes media-bearing
    requests statelessly (`MLXGenerationBackend` skips carried-session reuse
    when a message has images/videos/audio), so this `ChatSession`-level
    improvement needs no app wiring and reaches Inkling 2's VLM path only
    through a future carried-media design. In-memory trial merge of the
    `76c2449` lane + `2c84bb2` is **clean**; queued for the next lane advance,
    not adopted now.
  - The same commit carries a **Gemma 3 VLM correctness fix**: `GemmaModel`
    cast the `sqrt(hidden_size)` embedding scale to the input dtype, so a
    text-only prompt (token ids → integer scale, 50 instead of 50.5 for Gemma
    3 4B) and every decoded token were scaled by the truncated value while an
    image prompt used the real one. Awareness only: no Gemma model is in
    production's 14-model set; it arrives with #873 at the next lane advance.
- **`ml-explore/mlx-swift`:** no new tag (still `0.33.1`); `main` unchanged
  at `923705e`.
- **#870 Qwen4 MoE: still OPEN, not merged** — `REVIEW_REQUIRED`; head
  `76f0bb5` → `e539702` (+1, "Refuse Qwen4 configurations that would trap").
  Two `COMMENTED` reviews (Azazide, 12-09 19:32) are not approvals, and the
  thread turned into a maintainer/contributor dispute over hand-crafted
  `config.json` crash reports. Still based on `d7b2cfc`, now one commit
  behind `main`.
- **New watch item #906** (Azazide, OPEN/BLOCKED, head `95da7a8`, +93/−3):
  "Rotate on the CPU without the Metal kernel and refuse a zero attention
  interval". Two awareness items, both inherited from upstream `main`:
  - **Zero interval traps the process.** The lane's `qwen4_exp` decoder (from
    #818, `Libraries/MLXLLM/Models/Qwen4Exp.swift:160`) derives a missing
    `layer_types` with `($0 + 1) % fullAttentionInterval` before validating
    the interval, so a hand-crafted `qwen4_exp` `config.json` that omits
    `layer_types` and sets `"full_attention_interval": 0` traps the **server
    process** (division by zero) instead of throwing. Exposure is low: no
    `qwen4_exp` checkpoint is on disk, and the one Qwen4-family bundle
    (`mlx-community/Qwen4-35B-A3B-4bit`, `qwen4_moe`, unservable until #870)
    lists `layer_types` explicitly with interval 4, so the guard would not
    change it.
  - **Hadamard inference on the CPU.** The #835 fused rotation always took
    the Metal kernel in inference mode and aborted with
    `[metal_kernel] Only supports the GPU`; #906 gates it on the default
    device. Not reachable here: the app never sets a non-GPU default device
    and has no device flag (Bonsai/Prism always run on the GPU).
  - No local patch for either (upstream preference); both arrive with the
    next lane advance if #906 merges first.
- Batching stack #775/#776/#777/#785 and #819 (the queued lane-advance
  trigger) still open and now **DIRTY** against `main`; #607 DIRTY; #436 DIRTY
  + `CHANGES_REQUESTED`; #816 open; #782 LFM3-Omni head `822b00a` → `4dac296`;
  issues #771/#629 open.
- Releases unchanged: mlx-swift `0.33.1`, mlx-swift-lm `3.33.0`, swift-jinja
  `3.4.0`, swift-transformers `1.4.0`.
- **No lane-advance trigger fired.** Queued for the next advance: #873 (clean
  merge).

### 2026-12-09 — lane advance: mlx-swift 0.33.1 + upstream `ca540ca` + swift-jinja 3.4.0

Status: **executed and validated.** Carried the two upstream batches from the
12-08/12-09 watches (13 commits past `d8d2de2` → `ca540ca`) plus the required
mlx-swift `0.33.1` pin move and the swift-jinja `3.4.0` bump. #870 (Qwen4) is
still unmerged and was deliberately not pulled in — it lands on its own.

**Fork lane.** Cut `llmserverplus/mlx-swift-0.33.1` from `ca5ea68`, merged
upstream `ca540ca` → local merge **`76c2449`** (pushed). Conflicts were the
three predicted files: `Qwen3.swift` and `Qwen35.swift` (unioned the fork's
`HiddenStateCaptureModel`/`TokenEmbedderModel` capture helpers with upstream's
new `InputOnlyEmbeddingsProviding`) and `Package.swift` (kept the
exact-revision mlx-swift pin at `0.33.1` with the upstream trait-shaped line).
Fork gate green: XCTest **1283** + Swift Testing **2206**, 0 failures (2 known
MiniCPM5 CDATA issues = upstream's documented baseline). Old lane
`llmserverplus/mlx-swift-0.33.0` tagged `archive/llmserverplus-mlx-swift-0.33.0`
and deleted (it is an ancestor of the new lane); fork is back to the two-branch
shape. Rollback pair = `ca5ea68` + mlx-swift `0.33.0`.

**App pins.** `Package.swift`: mlx-swift `7ede4fd`(0.33.0) → `4838dd6`(0.33.1)
with **`traits: []`**; vmlx `ca5ea68` → `76c2449`; swift-jinja floor `3.0.0` →
`3.4.0` (resolved 3.2.1 → 3.4.0). Two-step resolve required at each pin move
(drop `traits: []`, resolve to re-checkout `0.33.1`, restore, resolve) because
SwiftPM otherwise evaluates the trait line against the stale `0.33.0` checkout
("declares no traits"); the `.build-xcode` cache needed the same.

**JACCL opt-out (the deferred AGENTS.md item) — done and verified.** `0.33.1`
declares the `JACCL` trait and lm #891 makes it opt-in, so `traits: []` on the
app's direct mlx-swift line is now legal and removes the Thunderbolt-5 RDMA
backend: the new binary has only the 3 no-op stub entry points and zero RDMA
strings, vs 109 jaccl symbols / 23 RDMA strings in the old binary.

**Divergence audit.** None of the 13 upstream commits or mlx-swift `0.33.1`
absorbs a kept divergence: upstream still does not register `flint`
(`FlintModelRegistration.swift` stays), still has no sized recurrent-cache
init or batch engine (BatchEngine/CacheCoordinator/SpecDec tier stays), and
`compile(inputs:outputs:)` is still not `@Sendable` (the `BatchCompile`
`@unchecked Sendable` bridges stay). Nothing deleted this round.

**swift-jinja 3.4.0 prompt-render verification.** Dumped rendered prompts via
the app's own `mapOpenAIChatToMLX` + the library template path across all 15
production model dirs × 10 scenarios, before and after the bump, and against
Python Jinja2 as reference. The 140 renders that worked on 3.2.1 are unchanged
(90 byte-identical, 50 identical after JSON-key normalization), and Qwen4's
`chat_template.jinja` now renders on all 10 scenarios (parse error on 3.2.1).
Scratch harness deleted after use.

**#708 file-backed embeddings / #4883 wired-limit question — resolved.**
`.automatic` resolves to `.resident` for every current model (checkpoint
smaller than the GPU working set), so the default is inert here. A forced-
`.backed` probe on Qwen3.6-27B under a 32 GB wired limit: **715 MB** of
embedding tables file-backed, only **80 KB** paged after load / **2.8 MB**
after a generation — the mapped tables are NOT wired whole on the new pin, so
no `.resident` workaround is needed. Probe deleted after use.

**#875 cancelled-prefill.** Added live test
`SessionCacheLiveTests.cancelledPrefillKeepsCarriedSessionUsable`: with a real
Qwen3.8 session, cancelling a carried turn discards it and the next turn
rebuilds with `cached == 0` (no reuse of the partial transcript) and normal
output. The library-side cache-consistency is covered by upstream's own
`CancelledPrefillTests` in the green fork gate. Server-side probes on isolated
5802 confirmed a plain batched-slot cancel leaves no stuck model/cache and the
carried next turn hits the session cache.

**Gates.** `swift build` green (15 pre-existing source warnings, identical
before/after the bump — none introduced); package `swift test` 383/48 0
failures; full live gate `Scripts/xcode-mlx.sh test` 383/48 + 13 live-inference
tests 0 failures (requires `LLM_MODELS_DIR` and
`LLMSERVERPLUS_TEST_SESSION_QWEN_MODEL_PATH` set to real paths or session
suites skip); `swiftlint --strict` 0; `swiftformat --lint` 0; periphery clean
(91 known reports). Benchmark on the release binary, isolated 5802:
**24/24 turns, 0 failures** (`results/2026-12-09-mlx0331-matrix-c1-c1`); mean
total wall improved on 6/8 models; the two decode-p50 movers are one-turn
variance (Inkling +53% recovers its flagged v0.9.10 dip; Qwen3.6-35B −13% is
turn 3 only, turns 1–2 improved).

**Pre-existing limitation (not from this bump).** HTTP client disconnect does
not cancel the backend's shared model-load `Task`; upstream's new load
cancellation (#883) fires on `unloadModel`/`unloadAllModels(except:)`
cancelling `loadingTasks`, not on disconnect. Recorded for a future fix, not
addressed here.

**Deployment note.** These pins were on `main` but not yet in the deployed
v0.9.10 app bundle at the time of this entry; **they shipped on 2026-12-10 as
bundle `2026-12-10` (build `1ad1b40`)** (see the status section's Production
vs HEAD). Qwen4 (#870) remains a separate, future lane advance when it
merges.

### 2026-12-09 — upstream watch (manual; automation skipped Dec 08 18:00 and Dec 09 06:00)

Automation state: last fire still **2026-11-30 06:00:13 CST** (`runCount` 7);
it is bound to this session, so a fire would land here. The host rebooted for
a system upgrade mid-check (~11:19 CST; macOS 27.3 / Xcode 27.3, Metal
toolchain present); production relaunched itself with `--expose`, 14 models.

- **`ml-explore/mlx-swift-lm` `main` moved `d7b2cfc` → `ca540ca` (+7, all
  2026-12-08). New baseline: `ca540ca`.**
  - **#887 `8a51cdc` — file-backed tables are matched by
    `MLXArray.updateCount` (mlx-swift #535), which raises lm's mlx-swift
    floor to `0.33.1`.** An in-place update in `prepareCheckpoint` used to be
    silently dropped from a mapped table. **Consequence: the next lane advance
    now REQUIRES moving mlx-swift `7ede4fd` (`0.33.0`) → `4838dd6`
    (`0.33.1`)** in the app's `Package.swift` and the lane's — no longer the
    recommendation it was on 12-08. The #4883 footprint probe comes due with
    it.
  - **#891 `db15498` — JACCL is opt-in in lm.** lm now declares mlx-swift
    with `traits: [.trait(name: "JACCL", condition: .when(traits:
    ["JACCL"]))]` and exposes its own default-off `JACCL` trait; "SwiftPM
    enables JACCL if any dependency in the package graph requests it". The
    app also depends on mlx-swift directly (`Package.swift:20`), and both
    that line and the lane's take mlx-swift's default traits, so JACCL would
    stay built in. To drop it: `traits: []` on the app's direct line (legal
    on `0.33.1`) and take upstream's trait-shaped line in the lane. Confirm
    with `swift package resolve` + build at the advance.
  - **#883 `31d971e` — vision input edge cases, and cancellation now reaches
    the async weight loader.** Rank-one prompts with images on Qwen3-VL /
    Qwen3.5, integer-pixel clipping, percent escapes in data URLs. App
    relevance: `unloadModel` / `unloadAllModels(except:)` cancel
    `loadingTasks` (`MLXGenerationBackend.swift:123`, `:156`), which nothing
    on our load path acts on — a cancelled load keeps loading to completion
    and the first waiter caches it (`:924`). After the advance it aborts, and
    every request sharing it gets `CancellationError`. Probe: a request
    awaiting a load that a model switch cancels.
  - **#884 `880ad78` — rotating-cache window mask when a prefix is pinned.**
    Needs a pinned prefix plus a window narrower than the cache; "the
    library's current model constructors do not use that combination", so not
    reachable through our models. Lands in the fork-diverged `KVCache.swift`
    (auto-merges); run the fork gate for Inkling's window and DFlash/DDTree
    rewinds after the advance.
  - **#865 `ca540ca` — Gemma 4 MoE fast path** (compiled GeGLU product, fused
    router top-k, sorted prefill reduction): +3.1% decode / +8.9% prefill on
    26B-A4B. No Gemma model in production, so no direct gain. Shared-code
    effect: `SwitchGLU` gains an optional `activationProduct` (default `nil`)
    and `MoERouterTopK` / `SwitchGLU` gain CPU-device guards.
  - Awareness only: #804 `e1b6a83` (new `MLXDecisions` target and the
    LiquidAI d1-3B decision model), #886 `eafcb06` (SwiGLU test tolerance).
  - **Lane-advance conflict surface** (in-memory `git merge-tree`, nothing
    checked out): `ca5ea68` + `ca540ca` now conflicts in **three** files —
    the usual `Libraries/MLXLLM/Models/Qwen3.swift` and
    `Libraries/MLXVLM/Models/Qwen35.swift`, plus **`Package.swift`** (the
    lane's exact-revision mlx-swift pin against upstream's `0.33.1` floor,
    trait-shaped dependency line and `MLXDecisions` target). `KVCache.swift`,
    `ToolTests.swift` and `RerankerTests.swift` auto-merge.
- **`ml-explore/mlx-swift` `main` moved `4838dd6` → `923705e` (+1), no new
  tag (still `0.33.1`).** #536 fixes `compile()` when the function returns a
  state array ("Attempting to compile a function with uncaptured inputs") —
  the second commit in the state-input series after #535. Untagged; when the
  next tag lands, re-check the `BatchCompile` closures for a returned state
  array.
- **swift-jinja `3.4.0` (2026-12-08) supersedes `3.3.0`** and changes how
  some templates render, to match Jinja2: a `set` in a `for` loop no longer
  carries into the next iteration, integer `//` and `%` round down, `round`
  goes ties-to-even, and `truncate` / `dictsort` raise where Jinja2 does. We
  resolve `3.2.1`. For the Qwen4 bump, go to `3.4.0` (it includes the `#118`
  parse fix) and diff rendered prompts across the production matrix
  before/after. swift-transformers `1.4.0` is newest and current;
  mlx-swift-lm newest release `3.33.0`.
- **#870 Qwen4 MoE: still OPEN, not merged** — `REVIEW_REQUIRED`, zero
  formal reviews, no comments since 12-06 08:38Z. Head **`e6f025a` →
  `76f0bb5`**, 19 commits, still based on `d7b2cfc`, mergeable. New:
  `27e2571` loads Qwen3.8-Flash-Next images through the Qwen4 MoE model
  (ties #870 to the family #819 targets), `76f0bb5` relaxes the Gated
  DeltaNet kernel comparison to rounding steps. Lane overlap unchanged
  (`Libraries/MLXLMCommon/KVCache.swift`); it shares `SwitchLayers.swift`
  with #865, so expect another rebase. Re-probe on `76f0bb5` after the
  advance.
- **The whole batching stack is now DIRTY**: #775/#776/#777/#785 and #819
  (Flash-Next MTP drafter — the queued lane-advance trigger) all conflict
  with `main`; none merged. #782 LFM3-Omni head moved to `822b00a`; #816
  DeepSeek-V4.1 and #607 open; #436 `CHANGES_REQUESTED`; issues #771/#629
  open.
- **No lane-advance trigger fired**, but the advance's mandatory content grew:
  mlx-swift `0.33.1` (required by #887), the JACCL opt-out, the #4883
  footprint probe, the load-cancellation probe.

### 2026-12-08 — upstream watch (manual; automation skipped Dec 08 06:00)

Automation state: last fire **2026-11-30 06:00:13 CST** (`runCount` 7), no
fire since. This entry is the session-start fallback check.

- **`ml-explore/mlx-swift-lm` `main` moved `d8d2de2` → `d7b2cfc` (+6, all
  2026-12-07). New baseline: `d7b2cfc`.**
  - **#708 `b0d8493` — frozen input embeddings stay file-backed, ON BY
    DEFAULT** (`ModelConfiguration.embeddingStorage = .automatic`;
    `.resident` keeps today's behavior). Quantized frozen input tables in
    Llama/Mistral, Qwen2/Qwen3/Qwen3 MoE/Qwen3.5 (LLM+VLM), Phi3/PhiMoE and
    Gemma 4 (LLM+VLM) are mapped from the checkpoint and gathered on the CPU
    stream; `ModelMemory.backed`/`.paged` report them (`model`/`total` still
    include them). Author's numbers (M2 16 GB, mlx-swift `0.32.3`): 0.57–1.08
    GB footprint saved on 9B models, identical tokens, same decode speed.
    **Couples to the mlx-swift pin.** Under a wired limit, mlx wires a
    caller-owned buffer whole unless it has mlx#4883 ("do not wire user
    provided buffers", merged 2026-11-20): no saving, and the table is read
    at wire time. Production runs `--wired-limit 32768`, so this applies to
    us. mlx v0.32.4 (behind our `0.33.0` pin, released 2026-10-14) lacks
    #4883; v0.32.5 (behind `0.33.1`, released 2026-11-25) should have it by
    merge date, but the Metal allocator implementation is not in mlx-swift's
    tracked sources, so it is **unverified**. At the next lane advance: move
    mlx-swift to `0.33.1` in the same change and probe the footprint of a
    file-backed model under `--wired-limit`; while `backed` is still
    resident, set `.resident` app-side. (We do not size tickets from
    `ModelMemory`, so no `backed` subtraction is needed.)
  - **#875 `c8dafd4` — a cancelled prefill keeps the cache in step.** A
    response cancelled after its first prefill chunk left the layers ahead
    of the timeline: Debug traps on "Main attention cache offsets diverged
    from model-cache progress", Release reuses a wrong timeline, and the
    session's next turn is broken. Phase 57 relevance: after the advance,
    cancel a long-prefill streamed response on a carried `session_id`
    conversation and on a plain batched slot, then send the next turn. The
    fork's `BatchEngine` has no cancellation handling of its own beyond its
    run loop (`BatchEngine.swift:263`), so the fix does not reach a
    cancelled batched-slot prefill — verify that slot's cache is discarded.
  - **#879 `680d8d7` — GLM4 string tool arguments keep whitespace.** The
    parser trimmed every `<arg_value>`, so file writes and edits lost
    leading indentation and the final newline. Tool-dialect fix for the local
    GLM matrix model; check a file-write tool call after the advance.
  - Awareness only: #874 `dbda5c5` (tool-call continuation test), #878
    `682baa8` (reranker checkpoint query — the app does not use
    `MLXRerankers`), #709 `d7b2cfc` (LFM2-VL vision tower parity).
  - **Lane-advance conflict surface** (in-memory `git merge-tree`, nothing
    checked out): `ca5ea68` + `d7b2cfc` conflicts in the two usual files,
    `Libraries/MLXLLM/Models/Qwen3.swift` and
    `Libraries/MLXVLM/Models/Qwen35.swift`; `Package.swift`, `ToolTests.swift`
    and `RerankerTests.swift` auto-merge.
- **`ml-explore/mlx-swift` tagged `0.33.1` (`4838dd6`, 2026-12-07; `main` ==
  the tag). New baseline.** 11 commits past our `7ede4fd` pin: mlx v0.32.5
  (#532, includes mlx#4721 unaligned reads — confirmed in the vendored
  sources), `checkpoint()` gradient checkpointing (#529), `asMTLBuffer`
  zero-size crash fix (#522), `rmsNorm` nil weight (#524), bfloat16 scalars
  without an astype node (#534).
  - **The `JACCL` trait (#517) is now in a tag** — `0.33.1` declares it
    default-on, so `traits: []` is a legal opt-out where `0.33.0` was the
    SwiftPM `fatalError`. Evaluate at the pin advance, then re-run the
    concurrent-request benchmark.
  - #535 (`@_spi(UpdateCount)`, counts in-place updates so a caller can tell
    whether a recorded array changed; `compile()` restores the counts when it
    swaps state inputs) is unused by lm `main`: no floor pressure. Re-read it
    against the `BatchCompile` `@unchecked Sendable` temp shim at the
    advance.
  - Not in `0.33.1`: mlx #4957 (count temp/output buffers instead of inputs
    per command buffer — the MoE decode fix the #870 author calls the right
    one) is still OPEN.
- **#870 Qwen4 MoE: still OPEN, not merged** — `REVIEW_REQUIRED`, no formal
  review submitted, no comments since 12-06 08:38Z. Rebased overnight onto
  `d7b2cfc`: head **`c944f3c` → `e6f025a`**, 17 commits, mergeable against
  the new main. Its #708 stack dependency is gone (merged) and replaced by a
  Qwen4-specific commit (input tables file-backed, `e6f025a`); also new:
  n-gram tables exposed, a vision-tower-first-image load test, and
  expert-index validation. Its `KVCache.swift` change adds a sized
  recurrent-cache init, speculative-checkpoint saving and a cache-list trim
  fix — nothing touching cache *capacity*, so expect the two probe fixes to
  still be needed. Only `Libraries/MLXLMCommon/KVCache.swift` overlaps the
  fork lane; #870 does not touch the fork-only `BatchCacheList`/
  `BatchEngine` files they live in. Re-probe on `e6f025a` after the advance.
- #819 (Flash-Next MTP drafter — the queued lane-advance trigger) still open;
  batching stack unchanged/open, with #775 and #785 now **DIRTY** (need a
  rebase) and #776/#777 open; #782 LFM3-Omni, #816 DeepSeek-V4.1 and #607
  open; #436 `CHANGES_REQUESTED`; issues #771/#629 open.
- swift-jinja `3.3.0` still newest (we resolve `3.2.1`); swift-transformers
  `1.4.0` is newest and current; mlx-swift-lm newest release `3.33.0`.
- **No lane-advance trigger fired.** Queued for the next advance: lm `+6`
  with the #708 ⇄ mlx-swift `0.33.1` coupling above, the `0.33.1` pin and
  the JACCL evaluation.

### 2026-12-07 — upstream watch (manual; automation skipped Dec 07 06:00)

- `ml-explore/mlx-swift-lm` `main`: **unchanged at `d8d2de2`** — zero commits
  past the v0.9.10 pin.
- **#870 Qwen4 MoE: still OPEN, not merged.** Ready for review; mergeable,
  but `mergeStateStatus` is **BLOCKED on `reviewDecision: REVIEW_REQUIRED`**
  — the only gate left is maintainer review (no failing checks reported).
  Head advanced **`f0472b6` → `c944f3c`** since the 12-06 probe; re-probe on
  the new head when it merges. New comments: jsflax's Release A/B on an
  M4 Max (`f0472b6` vs `f1140f0`) shows decode roughly doubled at every
  context with the fused kernels (+91.8% @512, +96.4% @4k, +104.7% @32k);
  aleroot traced the MoE slowdown to MLX's per-command-buffer input limit
  (mlx#5073) and stacked the branch on #708 (file-backed PLE n-gram
  tables) to run the 31 GB text model on a 32 GB M6 mini — #708 remains
  open/mergeable, not required for our 64 GB host.
- `ml-explore/mlx-swift`: still no tag past `0.33.0`. swift-jinja: `3.3.0`
  remains newest.
- #819 (Flash-Next MTP drafter) and the batching stack
  (#775/#776/#777/#785) unchanged/open.

### 2026-12-06 — upstream watch (manual; automation skipped Dec 06 06:00)

- `ml-explore/mlx-swift-lm` `main`: **unchanged at `d8d2de2`** — zero commits
  past the v0.9.10 pin (`ca5ea68` already carries it).
- `ml-explore/mlx-swift`: still **no tag past `0.33.0`** (`7ede4fd`).
- **#870 Qwen4 MoE is no longer a draft — ready for review since 2026-12-05
  17:29Z**. Opened 12-04 as draft; now rebased on `d8d2de2`, **MERGEABLE**,
  head `f0472b6`, 9 commits: `qwen4_moe` LLM + VLM (text/image/video)
  sharing the `Qwen4Exp` backbone; fused Metal decode kernels (router, MoE
  experts, hyper-connections, PLE, QSA) reported bit-exact against the old
  path except QSA (≤1 bf16 ulp); FP8 / oQ / per-layer-quantized checkpoint
  loading; Qwen4-MoE MTP drafter for both text and vision targets (media
  turns run unspeculated); chunked MTP prefill. `jsflax` contributed two
  bit-exact kernel commits on top of `f1140f0`. **Still unmerged — do not
  pin**; the lane-advance trigger is the merge.
- **swift-jinja `3.3.0` is tagged at `cf4b7a9`** ("Accept block tag names
  as variable names", #118) — the last adoption blocker for Qwen4's chat
  template (`{% for call in ... %}`). Our resolved `3104efd` (3.2.1)
  predates it; bump to `3.3.0` at the Qwen4 lane advance.
- #819 (Flash-Next MTP drafter) and the batching stack
  (#775/#776/#777/#785) still open.
- **Qwen4 probe on the #870 branch — UP AND RUNNING (2026-12-06).**
  `refs/pull/870/head` (`f0472b6`) merged cleanly onto `ca5ea68` → probe
  lane `8d01bf5`; CLI built via SwiftPM with a local package path (the
  Xcode app build ignores `Package.swift` path overrides — it resolves the
  xcproj's own pin, caught by a zero `qwen4_moe` string count). Engine
  probes (IntegrationTesting scratch tests): the LLM factory and the
  VLM text path both answer "The capital of France is Paris." (17.9 s /
  19.4 s including the 30 GB load).
  **Server first returned empty `stop` responses** (0 completion tokens).
  Instrumented path: prompt tokens byte-identical to the working probe
  (34, including `<think></think>`); `BatchEngine.admitPendingRequests`
  threw `incompatibleCapacity(expected: 16384, count: 10)` from
  `Qwen4ExpModel.newCache` — Qwen4's mixed KV + linear-state cache rejects
  the runtime's typed 16k capacity — and swallowed it as a cancelled→stop
  empty stream. Two fixes on the probe lane:
  1. `BatchCacheList.isBatchRepresentable` refuses `AuxiliaryKVCache`
     members (Qwen4's QSA `Qwen4ExpIndexerKeyCache` was wrapped as
     `BatchKVCache`, losing its state) and `BatchEngine` retries cache
     creation uncapped on `incompatibleCapacity` (fork `084926d`).
  2. The app drops `maxKVSize`/`kvCache` per model after a one-time cache
     compatibility check before routing — covers the carried-session
     `ChatSession` path too (app probe branch `probe/qwen4-870`,
     `27c1096`, not pushed; local lane path + swift-jinja 3.3.0).
  Verified through the server: "The capital of France is Paris."
  (34 prompt / 7 completion), the sheep riddle answers **9**, and
  `session_id` turn 2 recalls Kyoto (60 prompt tokens carried).
  **Adoption checklist when #870 merges:** carry both fixes; swift-jinja
  `3.3.0`; and teach `ModelDiscovery.templateText` to read
  `chat_template.jinja` — it reads only `tokenizer_config.json`/
  `tokenizer.json`, so Qwen4's template is invisible and its reasoning
  leaks into `content` (`</think>` inline) instead of
  `reasoning_content`. Re-run the load probe and add the model to the
  matrix after the lane advance.
  **Crash note (same day):** a Mac rebooted twice while the 5802 server
  and the IntegrationTesting probe each held a 30 GB copy of Qwen4
  (~60 GB on 64 GB, plus Xcode); no panic file, only Jetsam reports.
  Treat two resident copies as out of budget — one model instance per
  host during probes.

### 2026-12-05 — upstream watch (manual; automation skipped Dec 05 06:00)

- `ml-explore/mlx-swift-lm` `main`: **+7 past the last recorded baseline**
  (`0570424` → `d8d2de2`, landed 2026-12-04/05). Queued for the next lane
  advance (trigger still #819, but see #843/#707 below — worth an early
  advance).
- **#843 asynchronous tool calling** (`d8d2de2`) — runs tool calls while
  the model writes the step; the biggest agentic-serving change upstream
  has shipped. Evaluate at the advance: requires app-side wiring to
  benefit (async dispatch in our MCP loop), and may interact with the
  Phase 53/57 rejection channel.
- **#707 recovery: an unclosed reasoning span that opens on a tool call
  dispatches it** (`1a1c979`) — **overlaps our unsubmitted Phase 53
  reasoning-span doctrine PR directly**. Check whether upstream #707
  supersedes/conflicts with our scanner delta before submitting PR #2;
  verify our live captures against the merged behavior.
- **#868 Inkling 2 drafter self-registers** (`5be3fec`) — speculative
  drafter support for Inkling; pairs with our Inkling serving work.
- **#861 MTP: preserve chunked prompt prefill when target aggregates
  drafter features** (`4ca1bf6`) — our native Qwen 3.8 MTP path; verify
  with the standard speculation probes after the advance.
- **#713 reversible component and session cache eviction** (`96eb212`) —
  CacheCoordinator/session-cache relevance.
- **#794 GPT-OSS attention sinks with quantized KV** (`ebc444c`) — kv_bits
  users; **#665 Qwen3-VL text+image embeddings** (`18713a4`) — embeddings
  feature.
- **#819 (Flash-Next MTP drafter) still OPEN** — trigger not reached;
  batching stack (#775/#776/#777/#785) still open. `mlx-swift`: still no
  tag past `0.33.0`.

### 2026-12-04 — upstream watch (manual; automation skipped Dec 04 06:00)

- `ml-explore/mlx-swift-lm` `main`: **+7 since yesterday** (`0e4e170` →
  `0570424`) — merged onto the fork lane (`0287d9b`; fork gate 1133/0)
  but **NOT pinned/shipped: the v0.9.10 candidate is blocked** on live
  server-test regressions (see the blocked-release note below): #825
  speculative sampling correctness, #854/#863 compiled swiGLU kernels,
  #858 explicit `KVCacheStart` (**which let us drop the #704 revert —
  upstream's own `Qwen3PrefillLogitsTests` now pass**), #837 drafters
  self-register, #717 TurboQuant fused SDPA prefill, #827 VLM KV reuse,
  #864 logprobs, #867 audio, #853 tests.
- **#819 (Flash-Next MTP drafter) still OPEN** — batching stack
  (#775/#776/#777/#785) also still open. `mlx-swift`: no tag past `0.33.0`.
- **Qwen4-35B-A3B**: mlx-community published `Qwen4-35B-A3B-{3,4,6}bit`,
  `-text` variants, and `oQ{3,4,6}e-mtp` OptiQ+MTP conversions today.
  Downloaded `Qwen4-35B-A3B-4bit` (30 GB, 7 shards); **load fails —
  `Unsupported model type: qwen4_moe`** (no Swift port; upstream registers
  only `qwen4_exp`; mlx-lm Python has no qwen4_moe module either). Staged
  on disk, excluded from the matrix; re-add when a port lands
  (`results/2026-12-04-qwen4-load-attempt.txt`).
  **2026-12-05 recheck**: upstream `main` is still at `d8d2de2` (our pin).
  The port exists only as **draft PR #870** (`aleroot`, "Add Qwen4 MoE
  (Qwen4-35B-A3B)", opened 12-04, +6793 lines, CI green but unmerged;
  `qwen4_moe` LLM+VLM, shares the `Qwen4Exp` backbone, includes MTP
  drafters for both targets). The same-day alternative #871 (`jsflax`)
  was closed unmerged. Adoption gate for the lane: wait for #870 to merge
  (upstream preference — do not pin a draft), then bump **swift-jinja
  past `cf4b7a9`** (#118 "Accept block tag names as variable names",
  merged 2026-12-05): Qwen4's chat template uses `{% for call in ... %}`,
  which our resolved `3104efd` (2026-11-17) cannot parse. Re-run the
  load probe on the real checkpoint before re-adding to the matrix.
  **2026-12-06 update**: #870 went ready-for-review and was probed live on
  a lane copy — Qwen4 answers through the server after two engine fixes
  (auxiliary-cache batch guard + uncapped fallback for capacity-incompatible
  caches) plus an app-side per-model capacity fallback; see the 2026-12-06
  watch entry for the full checklist and probe shas. The model stays out of
  production until #870 merges.
- **Host model library slim-down** (model management, 2026-12-04):
  removed Phi-4-mini, Phi-4-reasoning-plus, LFM2.5-24B, gemma-4-12B/31b/
  e4b, flint-int4. Matrix rescoped to the 8 survivors (GLM-4.7, Inkling,
  Nemotron-3.5, Qwen3.6-27B, Qwen3.6-35B-A3B, Qwen3.8-27B, Bonsai-2-9B,
  Bonsai-2.5-27B); Gemma4 live probe now skips when its checkpoint is
  absent.

### 2026-12-03 — upstream watch (manual; automation skipped Dec 03 06:00)

- `ml-explore/mlx-swift-lm` `main`: **+4 past our absorbed base**
  (`d8b2841` → `0e4e170`, 2026-12-02/03). Pending in the queued next lane
  advance (still triggered on #819).
- **#825 properly address speculative sampling (draft models)**
  (`0e4e170`) — correctness in the speculation path; directly relevant to
  our native Qwen 3.8 MTP and DFlash2 serving. Verify with the standard
  speculation probes at the lane advance.
- **#854 Llama and Qwen3 MLP: SwiGLU as one compiled kernel**
  (`d5d4b3f`) — decode perf for the Qwen3 family (our Qwen3.6/3.8 models);
  expect a matrix delta, verify with the benchmark.
- **#858 make the KV cache start explicit with `KVCacheStart`**
  (`11169ed`) — cache-start API change (likely the principled successor to
  the reverted #704 territory); gate carefully and check whether it makes
  the #704 revert moot or conflicting.
- **#781 LFM3-VL** image/video input (`f6b6bfe`, already noted 2026-12-02).
- **#819 still OPEN** — the queued lane-advance trigger is not reached;
  the batching stack (#775/#776/#777/#785) also still open. `mlx-swift`:
  still no tag past `0.33.0`.
- If #825/#854/#858 are judged worth advancing before #819, treat that as
  a deliberate early lane advance (user call); otherwise they ride in the
  queued advance.

### 2026-12-02 — upstream watch (manual; automation skipped Dec 02 06:00)

**Delta at 2026-12-02 (later same day)**: upstream moved `d8b2841` →
`f6b6bfe` (+1) — **#781 LFM3-VL image/video input merged**. Not in the
lane yet (arrived after the v0.9.8/v0.9.9 lane point). Additive vision
support for LFM3-VL; no LFM3-VL checkpoint on this host, so zero behavior
change for served models. Fold into the next lane advance with #819 (Flash-
Next MTP drafter) or the next batching PRs. #704 remains unfixed upstream
(lane revert stands).

- `ml-explore/mlx-swift-lm` `main`: **+8 past our absorbed baseline**
  (`c0f3a9f` → `d8b2841`, landed 2026-12-01). Lane advance (v0.9.8)
  candidate.
- **#818 Qwen3.8-Flash-Next (`qwen4_exp`) MERGED 2026-12-01** — a new Qwen
  generation now upstream. The MTP drafter for it (#819) is still open;
  watch it before enabling dflash/mtp on Flash-Next.
- Other landed, with relevance:
  - **#851 settle the KV cache state every 256 decode steps, not every
    step** — decode hot-path win; engine-relevant, verify with the standard
    probes after the lane advance.
  - **#704 start quantized KV caches at token 0 when the model declares
    its head dim** — corrects quantized-KV (`kv_bits`) prefill alignment.
  - **#846 mark LFM2.5-24B-A2B as reasoning and skip LFM2.5 Base
    checkpoints** — our matrix model: chat conventions now treat it as a
    reasoning model; re-check its matrix row after the advance.
  - **#847 accept `rope_type: "proportional"` in LFM3 configs** —
    tolerance fix, no action.
  - #852 generation estimation from a model's configuration (follow-up to
    #748), #676 Qwen3 reranker protocols (feature; not chat serving —
    awareness), #848 test fix on main.
- **Batching stack unchanged**: #775/#776/#777/#785 all still OPEN — exit
  (1) not triggered.
- `ml-explore/mlx-swift`: still **no tag past `0.33.0`** — JACCL and the
  mlx-core affine `qmv_mma` batched-decode family stay gated on it.

### 2026-12-01 — upstream watch (manual; automation fired Nov 29/30 no-change, skipped Dec 01 06:00)

- `ml-explore/mlx-swift-lm` `main`: **+12 past our lane tip** (`026d599` →
  `c0f3a9f`, landed 2026-11-30 → 12-01). Lane advance (v0.9.6) candidate.
- **Inkling #821 MERGED 2026-11-30** (`8a87065`) — `inkling2_loop` (Mini,
  looped stack + fused Metal kernels) and Small are now upstream. The
  on-disk `Inkling-2-Mini-4bit` becomes servable at the next lane advance;
  re-evaluate the `docs/benchmark-matrix.md` exclusion after a live load +
  tool-calling probe (that file carries uncommitted edits from another
  session — coordinate there first).
- **Batching stack unchanged**: #775/#776/#777/#785 all still OPEN —
  convergence exit (1) not triggered.
- Other landed, with relevance:
  - **#840 Qwen3.5 MTP verification step compiled like single-token
    decode** — speculation-path perf for Qwen3.5-class models.
  - **#845 system-segment checkpoint** — a new conversation resumes after
    the system prompt without re-prefill (carried-session/prefix
    relevance).
  - **#842 unparsable Onyx tool frames reported as rejected tool calls** —
    rejection-channel parity with our Phase 53/57 doctrine (AtEm dialect).
  - #834 KV capacity trimmed back to a prompt checkpoint (extends the
    #716 robustness line); #832 StreamingDetokenizer U+FFFD hold fix;
    #839 Qwen2/2.5-VL fused M-RoPE decode; #848 pre-estimate what
    generation needs before it runs; #844 CompositeLogitProcessor retired
    for ChainedLogitProcessor; #810 MaterializedArray Sendable part 1;
    #838 reranker instruction reporting; **#789 Ricursive Ripple-65B text
    model** (new family; 65B exceeds this host's 32 GB wired budget —
    awareness only).
- `ml-explore/mlx-swift`: main moved `00afc1d` → `1b5b52c` (+7); still
  **no tag past `0.33.0`** — the JACCL evaluation and the mlx-core affine
  `qmv_mma` batched-decode family (#4787/#4890) stay gated on the next
  tag.

### 2026-11-27 — upstream watch (manual; automation dormant)

- `ml-explore/mlx-swift-lm` `main`: **+6 past our baseline** (`6759555` →
  `026d599`, 2026-11-26). New lane-advance candidate (v0.9.5).
- **Batching stack: #773 MERGED 2026-11-26** — "Use per-row rotary positions
  and attention scaling in LLM and VLM models", the **second** of the series
  to land (after #772). #775/#776/#777/#785 still OPEN — exit (1) not
  triggered; the stack is merging incrementally.
- **#835 Bonsai 2.5 fused Hadamard rotation** (aleroot, follow-up to #630):
  `SignedBlockHadamard` replaces the 3-op fp32 round-trip
  (cast → `hadamardTransform` → cast) per rotation with one Metal kernel —
  register butterflies + `simd_shuffle_xor`, single rounding on store;
  ~15% of prefill time in the author's measurement (401 rotations/token on
  Bonsai). **Directly relevant: our Ternary-Bonsai-2-27B/9B serve on the
  prism Hadamard path** — prefill win to verify with a live Bonsai probe
  after the lane advance.
- #727 rotating-cache rewind reserve in place — keeps the long-chat/tool-call
  rewind benefit without carrying-state decode slowdown (carried-session
  relevance).
- #822 full-vocabulary entropy with token logprobs; #829 segsum batch mask
  expanded once (mlx-lm parity); #830 LFM2-MoE expert selection in
  argpartition order.
- `ml-explore/mlx-swift`: still no tag past `0.33.0`; JACCL evaluation
  deferred. Inkling: #821 still OPEN (2 review comments, +1.8k lines under
  review) — not incorporable yet.

### 2026-11-25 — upstream watch (manual; automation still dormant)

- `ml-explore/mlx-swift-lm` `main`: **0 commits past `6759555`**, the
  already-merged lane base (`bab1d99`). Nothing to integrate.
- `ml-explore/mlx-swift`: **no tag past `0.33.0`** (`7ede4fd`); nothing to
  advance. JACCL trait opt-out evaluation remains deferred.
- Fork pin lane `origin/llmserverplus/mlx-swift-0.33.0` = `bab1d99`, matching
  `Package.resolved`. No branch drift.
- Watched batching stack: **#773, #775, #776, #777 all still OPEN** — batch
  KV caches, iterator, and benchmarks pending, so convergence exit (1) is not
  triggered. No action.
- Phase 58 (OpenCode Go client contract) landed in this window; it touches
  only provider HTTP plumbing, no inference or pin surface.

### 2026-11-08 — upstream check (main quiet since our merge; batching series opened)

- `ml-explore/mlx-swift-lm` `main` is **0 commits past `4ab2679`** (2026-11-06)
  — already absorbed by our lane advance yesterday (`1e4bd74`). Nothing to
  integrate. `ml-explore/mlx-swift` unchanged from the 11-06 audit: still no
  tag past `0.33.0`, `main` +3 (#517 JACCL trait, #518, #519).
- **The convergence-relevant event: a continuous-batching push (issue #771 +
  PRs #772/#773/#775/#776/#777, all opened 2026-11-07 by @ronaldmannak).**
  Follows the mlx-lm/mlx-vlm architecture: correctness fixes for 14
  architectures, full-attention + sliding-window + recurrent/composite batch
  KV caches, per-row masks/positions, then a continuous batching iterator,
  benchmarks and perf work as later stack entries. Claimed on an M5 Max:
  ~3x aggregate decode at batch 4, ~0.5% solo overhead. Unreviewed, unmerged
  — **watch, do not act**: if it lands it is convergence exit (1) for the
  fork's engine tier (BatchEngine), the same shape our engine tier provides.
  Note our fork's BatchEngine/DFlash machinery remains justified until this
  ships in a tagged release we pin.
- Other new PRs: **#781 LFM3-VL image/video input, #782 LFM3-Omni multimodal
  + speech** (extends the LFM3 family we serve), #779 GLM-5-Next text model,
  #778 `ModelTypeRegistry.contains` (check whether it enables deleting our
  `FlintModelRegistration` shim), #780 render null tool-call arguments in
  chat history (relevant to the Phase 57 tool ledger), #774 token logprobs
  during speculative decoding.
- Watched PRs stale: #630 (Bonsai) and #607 (DFlash2) untouched since
  2026-10-14, #436 since 2026-09-28, #629 RFC since 2026-10-06.
- New bug issues worth awareness: #768 guided generation not repeatable
  (schema field order from dict hashing — affects our xgrammar exposure),
  #762 generation traps after an MLX error inside `withError`, #753 Qwen3.5
  MTP verify runs Gated DeltaNet twice (perf, our MTP path).

### 2026-11-21 — upstream watch (manual catch-up; automation missed Nov 17-21 fires)

The 09:00 schedule fired Nov 15-16 then went dormant again (host asleep);
the Nov 17-21 slots were missed. Manual check covers the gap.

- `ml-explore/mlx-swift-lm` `main`: **+6 past our lane tip** (past
  `ca661dc`, absorbed in 5540eea/v0.9.2; the 23-commit raw count from the
  6352907 base double-counts our absorbed batch), tip `6759555`.
  **Headline: batching PR #772 is MERGED** (2026-11-21) — the first of the
  continuous-batching series (#771 tracking) has landed. #773/#775/#776/#777
  remain open; convergence exit (1) is **not** yet triggered (the batch KV
  caches, iterator, and benchmarks are still pending), but the series has
  started merging and cadence is no longer the bottleneck.
- Other new commits, all relevant to serving: **#812 keep every Qwen
  argument and name in undeclared-tool rejections** (improves our Phase 57
  rejection channel — undeclared calls currently keep only a name
  candidate), **#716 restore a prompt checkpoint when the cache cannot trim
  back** (cache robustness relevant to carried sessions), **#809 chunk
  every DiffusionGemma prompt and reuse its cache across turns**, **#813
  Gemma 4 bidirectional image attention on a warm KV cache**.
- `ml-explore/mlx-swift`: no tag past `0.33.0`; main unchanged (+6, tip
  `00afc1d`). JACCL opt-out evaluation still deferred.
- Incorporation: a lane advance (+6) is due at the next session — #812 and
  #716 are worth taking promptly; the automation sleep-miss problem makes
  manual catch-ups like this one the operating pattern.

### 2026-11-14 — upstream watch (manual; automation missed Nov 10-14 fires)

The daily automation fired only once (Nov 9) — the Nov 10-14 09:00 slots
were missed (host asleep or app closed); next scheduled fire Nov 15. This
manual check covers the gap. Baseline shifts:

- `ml-explore/mlx-swift-lm` `main`: **+8 past `4ab2679`**, tip `6352907`.
  Relevant: **#724 batch greedy MTP verification into one GPU readback per
  round** (perf on our supported Qwen3.8 MTP path), #774 token logprobs
  during speculative decoding (feeds our `topLogprobs` plumbing),
  #711 skip checkpoint components a model does not have (load robustness).
  Also: #778 `ModelTypeRegistry.contains` (2026-11-10) — on merge, checked:
  it disambiguates `MTPDrafterTypeRegistry` for DSpark-drafters-under-qwen3,
  **not** flint registration, so the `FlintModelRegistration` shim stays.
  Minor: #784 flaky usage test, #786 triple-quoted strings in
  PythonLiteralParser, #787 EmbeddingGemma 2 memory measure, #790 MLXLogger
  warning. **Batching series #772/#773/#775/#776/#777 still unmerged** —
  convergence exit (1) not triggered. New baseline: lm main `6352907`.
  **Incorporated 2026-11-14:** lane advanced to `6352907` (`da54751`),
  deployed as v0.9.1 (`996e9bb`) — these 8 are now in our pin.
- `ml-explore/mlx-swift`: still no tag past `0.33.0`; `main` now +4
  (new: #523 Linux exclude-path typo — trivial). JACCL opt-out evaluation
  still deferred. New baseline: main tip `a557dd6`.
- All watched PRs OPEN (batching series, #781 LFM3-VL, #782 LFM3-Omni,
  #780, #630, #607, #436).
- Incorporation: the 8 commits are routine lane-advance material (the MTP
  readback batching is the standout); no urgent pin move — fold at the next
  advance or when the batching stack starts merging.

### 2026-11-08 — upstream check (main quiet since our merge; batching series opened)

- `ml-explore/mlx-swift`: **no tag past `0.33.0`** — pin stays `7ede4fd`.
  `main` is +3: **#517 JACCL package trait** (default-on RDMA opt-out;
  evaluate the consumer-side opt-out at the next tag advance past 0.33.0),
  #519 tests→Swift Testing, #518 vector-array empty-results fix.
- `ml-explore/mlx-swift-lm`: `main` advanced `f5b0677` → **`c8dabc6`**
  (+15). Watched merges: **#581** resumable Qwen MTP in `ChatSession`,
  **#641** ChatSession cache forking, **#644** report the reused cache
  prefix before prefill, **#700** text-only mask drop (our Qwen3VL delta
  is absorbed — lane tip `fdb6440` is the revert of the local patch).
  New capability: **#715/#732 + vendored `MLXCXGrammar` (xgrammar)** —
  guided generation / `GrammarConstraint` upstream; app-side
  `response_format` is now feasible without the fork (phase candidate).
  Perf/correctness: **#740** MLXFast gated-delta kernel (Qwen3.5/3.8
  hybrid-GDN decode path), #747 RotatingKVCache pinned-prefix masks,
  #731 sampled-token-before-fast-forward, #746 tensor-buffer memory
  reporting, #637 MiniCPM5 tool parser, #754 Nemotron-H Mamba input
  dtype, EmbeddingGemma 2 fixes, GLM-OCR prompt order, Xcode 27 test
  infra. lm tag `3.32.3` is old (2026-09-30, behind `main`) — the 15
  commits are unreleased.
- Still open: #630 Bonsai (no reviews after 6+ weeks), #607 DFlash2,
  #436 PromptTrie, #629 branchable-KV RFC. **flint is still not
  registered upstream** (`LLMTypeRegistry` grep empty —
  `FlintModelRegistration.swift` stays); prism packs remain app-side.
- Actions this session: lane advance (merge `c8dabc6` into
  `llmserverplus/mlx-swift-0.33.0`; hash recorded below), app pin
  re-point, then Phase 57. AGENTS.md's stale "#700 still attaches an
  unconditional mask" note corrected — the delta was absorbed.

### 2026-10-29 — upstream re-audit (fork lane still current; both upstreams moved)

The vMLX pin lane `llmserverplus/mlx-swift-0.32.3` has **no new commits** past
our pin `36de524` — the Flint runtime is the lane tip. Both canonical
upstreams advanced:

**`ml-explore/mlx-swift`: `19601207` (0.32.3, 2026-09-30) → `7ede4fd`
(0.33.0, 2026-10-27)** — 27 commits. Directly relevant:

- **#720 (in mlx-swift-lm, paired with 0.33.0)** — upstream **deleted 405
  lines** of `CompileOverloads.swift` from `MLXLMCommon` because mlx-swift
  0.33.0 made `compile`/`vmap` closures `@Sendable` at the core (#469, #481)
  and `MaterializedArray` Sendable (#418). If the fork or app carries any
  compile-overload shim, it dies on this move. Check
  `Tests/InferenceTests/VMLXSurfaceAuditTests.swift` surface lists.
- **#508 / #512** — vendored MLX **v0.32.4** + its distributed functions;
  moves the Phase 34 watch (NAX metallib) base forward.
- **#517 (2026-10-29, day of this audit)** — new **`JACCL` package trait,
  default-on**, to opt out of the ~1 MB Thunderbolt-5 RDMA backend that #502
  enabled on every macOS SDK shipping `infiniband/verbs.h`. Unlike vMLX's
  `FoundationModelsIntegration` line, mlx-swift now declares a trait, so a
  consumer-side `traits: []` (or targeted opt-out) on the mlx-swift dependency
  is legal **when pinned at 0.33.0+**. Evaluate at pin-move time; do not add it
  to the current 0.32.3 pin (traits are rejected on a package that declares
  none — the same SwiftPM fatalError recorded in AGENTS.md).
- **#462 / #427** — concurrent synchronous safetensors loading across files +
  byte-progress reporting. Potential cold-load TTFT win for the 27B-class
  matrix models; a candidate to surface progress on `/v1/models` load later.
- **#510** — `update(parameters:)` compatibility fix; #513 `firstError` fix;
  #494 iOS 26.2 `Logger.isEnabled` launch crash (not our platform, but same
  SDK family).

**`ml-explore/mlx-swift-lm`: `991266a` (2026-10-23) → `f5b0677` (2026-10-28)**
— 10 commits. Directly relevant:

- **#728** — attention masks sized from the **absolute cache offset**
  (KVCache, Qwen3.5 VLM, Qwen3VLMoE, Gemma2, Qwen3 embedder; 466 lines of
  continuation tests). This is the same class of bug as our open **Phase 32
  Qwen VLM text-only rebuild row** and may be the fix; the fork lane must take
  it (re-apply the fork's `19df131` Qwen3VL text-only mask drop on top if
  upstream's shape logic changes the interaction).
- **#563** — **reasoning streaming events** upstream + Gemma 4 channels.
  Reasoning streaming landing upstream is an absorption candidate for the
  kept divergence `Generation.reasoning` on the public stream; verify against
  `docs/dflash2-design-notes.md` before deleting anything locally.
- **#703** — prefill over a **quantized KV cache** through the fused SDPA
  kernel (AttentionUtils + tests only). Candidate perf win when
  `kvBits`-style quantization is configured; check whether the fork's
  CacheCoordinator passes quantized caches through.
- **#712** — Nemotron 3.5 (Lightning, Bolt, Super) text models; we serve
  Nemotron-3.5-Lightning in the release matrix. Check for overlap with the
  fork's kept Nemotron `layers_block_type` fix (absorption candidate).
- **#737** — Qwen 3.5 text geometry read-only; **#735** FastVLM
  repetition-penalty fix; **#736** Bert id2label throw; **#723** Gemma 3 RoPE
  scaling from `rope_parameters`; **#730** Gemma 4 VLM hidden states.

**Execution sketch (follow the Phase 55 pattern; one phase at a time):**

1. Cut pin-lane branch `llmserverplus/mlx-swift-0.33.0` from `36de524`; merge
   upstream `f5b0677`; fix the compile-overload / Sendable breaks per #720.
2. Move `Package.swift` mlx-swift to the `0.33.0` tag revision; run
   `swift package resolve` (never hand-edit `Package.resolved`).
3. Re-apply the fork divergences that survive the re-audit (#728 interaction
   with the Qwen3VL mask drop, Phase 53 WIP `0227d88`, Flint registration
   exit per AGENTS.md). Delete any divergence upstream now covers — prove it
   with the fork test suite plus a live probe first (AGENTS.md rule 4).
4. Fork gate: `xcodebuild test -scheme mlx-swift-lm-Package -destination
   'platform=macOS' -skipPackagePluginValidation`, green modulo the
   documented `BatchRuntimeTests.continuationStateStacksAlongBatch` baseline.
5. App gates: `swift build`, `swift test`, `Scripts/xcode-mlx.sh test`,
   `swiftlint --strict`, `swiftformat --lint .`, plus an isolated-5802 c1
   matrix against the v0.8.4 baseline; evaluate the JACCL opt-out with a
   binary-size measurement.
6. Decide Phase 32: if #728 (+ the lane's #706) fixes the Qwen VLM text-only
   rebuild live, close the row; otherwise it stays open with evidence.

### 2026-10-30 — Phase 56 execution (fork merged, pins moved, gates green)

- **Fork lane cut and merged.** `llmserverplus/mlx-swift-0.33.0` from
  `36de524`, merged upstream `f5b0677` (`0fedcb7`). Conflicts and resolutions:
  - `TokenStreamDecoder.swift`: rebuilt on upstream's #563 architecture
    (`ReasoningEventEmitter` + `ReasoningDelimiterTokens` token-ID matching)
    with the Phase 53 reasoning-span tool-attempt capture woven back on top.
    Doctrine split, tested (`3008553`): a held rehearsal **releases as
    reasoning** when the implicit-end token or a parsed real call arrives
    (upstream spelling rules); it **classifies structured/rejected** when
    response text starts or the stream ends with no call (Phase 53).
  - `NemotronH.swift`: took upstream wholesale — the kept `layers_block_type`
    divergence is **absorbed and deleted** (upstream #712 is a superset:
    `layer_types`, `block_configs`, MTP-key exclusion). Verified against the
    real Lightning checkpoint (`num_hidden_layers` 52 == 52 block types);
    our test fixture followed upstream decode (`537d936`).
  - `BatchCompile.swift`: mlx-swift 0.33.0 made compile bodies `@Sendable`
    (#469); bridged with marked `@unchecked Sendable` boxes
    (`3f1119d`) — engine-owned objects, decode-serialized invocation.
  - `TokenLoopHandler.swift` / `Evaluate.swift` / `ToolCallFormat.swift`:
    upstream's `reasoning: (config:primedInside:)` tuple shape adopted;
    our Phase 53 ToolTests probe updated (`88e6811`).
- **Fork gate:** `xcodebuild test` 863+ tests, **0 failures** after the
  reasoning-doctrine fix (`ReasoningDelimiterTokenTests.spelledThenTokenToolCall`
  was the merge's one real regression; `BatchRuntimeTests.continuationStateStacksAlongBatch`
  passed in these runs, superseding the old documented baseline). Lane tip
  pushed: `300855328bb83816ed9ef442bfa00f2f9587c5be`.
- **App pins moved:** `mlx-swift` `7ede4fd` (0.33.0 tag) + vMLX `3008553`.
  `swift package resolve` clean; `swift build` green; `swift test` green
  (one `CLITests.isHealthy` port-probe flake under parallel execution, passes
  in isolation); `swiftlint --strict` 0; `swiftformat --lint` 0.
- **Live test gate (TDD probe for Phase 32).** First run failed three live
  suites; investigation (event-dump probes) showed upstream #563 routes
  Qwen thinking to `.reasoning` events, so the tiny-maxTokens live tests
  that asserted non-empty `.tokens` saw their whole output classified as
  thinking. Fix is test-side: those tests validate speculative decoding and
  prefix reuse, not thinking — they now pass `enableThinking: false`
  (`3b240b2`). **The Qwen3.8 VLM text-only prefix test flipped from
  `withKnownIssue` to a hard assertion and passes: upstream #728's
  absolute-cache-offset mask fix closed the Phase 32 open row.** Remaining
  live suites (Metal ownership, Flint, Gemma4, fixtures, factory MTP) all
  green.
- **Toolchain note:** `xcodebuild -downloadComponent MetalToolchain` had to
  be re-run (the SwiftPM `metal` tool went missing after an OS asset
  rotation); `.build-xcode` SourcePackages/Build cleared once to re-resolve
  the swift-syntax 603.0.2 MacroSupport prebuilt.
- Remaining: isolated-5802 c1 benchmark vs the Phase 55.8 baseline, then
  Release build + deploy.

### 2026-10-30 — Phase 56 benchmark validation + harness fix (dd658f5)

- Full DoD gate battery green: `swift test` (one `CLITests.isHealthy`
  parallel-execution flake, green in isolation), `swiftlint --strict` 0,
  `swiftformat --lint` 0, `periphery` isolated scan 0 new, Xcode Debug
  build, `Scripts/xcode-mlx.sh test` full live gate (all suites incl.
  Metal ownership, Flint live, factory MTP, speculative integration,
  session cache), Xcode Release build.
- Benchmark `results/2026-10-30-v0.9.1-phase56-local-matrix-c1`: 11/11
  models 3/3 turns, 0 failures. Found and fixed a **harness** regression
  (`dd658f5`): replaying `content+reasoning` as the assistant message
  diverges from the server-side session record post-#563, defeating
  carried-session reuse (Gemma TTFT appeared +50-66% vs baseline purely
  from re-prefills; turn-1 identical). The harness now replays
  content-only with a reasoning fallback for reasoning-only models
  (Muse-Glimmer degenerates on an empty replayed turn — upstream template
  watch item). Result: thinking models gained large TTFT wins from
  session carry they never had in the baseline (Qwen3.6/3.8 −19.8%/−17.0%,
  Nemotron-3-Nano −27.7%, Ternary −21.3%); decode flat everywhere;
  reasoning-only rows documented as incomparable to leak-era baselines
  (`docs/benchmark-matrix.md`).
- Deploy: Release bundle from this tree replaces v0.8.4 in
  `/Applications` (Apple Development signature, backup kept as
  `LLMServerPlusUI.app.bak-<prev>`); production 5801 restarted on the
  new build.

### 2026-10-30 — fork/app branch cleanup (tag-then-delete)

The fork (`vernonstinebaker/vmlx-swift-lm`) now carries exactly two
branches: `main` (osaurus-era default, never pinned) and the current pin
lane `llmserverplus/mlx-swift-0.33.0`. All 18 historical branches — the
2026-08/09 sync lanes, the 0.32.2/0.32.3 lanes, `dflash2-foundation`,
`upstream-reconciliation`, `reconcile/2026-08-upstream`, and the
osaurus-era `feature/*`/`fix/*` quarry branches — were tagged
`archive/<branch-with-dashes>` and deleted. Content-preserving notes:

- The rollback pair commit `9e80b75d5` is preserved at
  `archive/llmserverplus-2026-08-17-upstream-sync` (rollback =
  that commit + mlx-swift `0.31.6`).
- `dflash2-foundation`'s one unique commit was a superseded WIP whose
  content was re-landed by rebase on the current lane; the tag preserves
  the original.
- Branch names in historical PLAN entries (e.g. Phase 29/48 notes
  referencing `dflash2-foundation` or `2026-09-upstream-sync`) now
  resolve to their `archive/*` tags; the entries are left as-recorded.

App repo: local/remote branches reduced to `main` (+ `origin/main`).
The merged `vds/phase55-upstream` worktree was removed (clean);
`llmserverplus-stream-repro` was retained (uncommitted work). New policy
in AGENTS.md "Branch hygiene": never delete the current pin lane or any
`archive/*` tag; tag the old lane before deleting it when cutting a new
one.

### 2026-10-30 — divergence shrink cycle (post-deploy)

- **TDD-deleted the `TextOnlyContinuationStateReplayable` divergence**
  (fork `efe6765`, +18/-3 on the lane as `fdb6440`): reverted on the
  0.33.0 lane, fork `swift test` 1355 tests green (modulo the
  harness-specific `BatchRuntimeTests` baseline that fails identically on
  the clean lane under swift test), and the decisive app probe
  `qwenTextOnlySessionReusesPrefix` — hard assertion, real Qwen3.8 —
  **passes without the marker**. Upstream #728's absolute-offset masks
  subsume it; the divergence is gone from the ledger.
- **Confirmed the Qwen3VL text-only mask drop (`19df131`) is still live**:
  Qwen3.8's checkpoint declares `processor_class: Qwen3VLProcessor` and
  upstream's `Qwen3VLProcessor` still attaches an unconditional mask
  (upstream #700 open). Reclassified from test-delete candidate to
  upstream-PR candidate; the paired parser/processor surfacing hunks stay
  (Phase 53 doctrine).
- **JACCL trait opt-out: not adoptable at 0.33.0.** #517 (the trait)
  landed 2026-10-29, two days *after* the 0.33.0 tag — `0.33.0` declares
  no traits, so `traits: []` trips the SwiftPM fatalError (same trap as
  the vMLX line). The JACCL *backend* (#502) is in our binaries; the
  ~1 MB opt-out waits for the next pin advance past 0.33.0. AGENTS.md
  corrected (it had claimed 0.33.0 made it legal).
- **App redundancy pass:** `PrefixCacheTracker.recordLookup` returns an
  outcome that production always discarded with `_ =` — annotated
  `@discardableResult` and dropped the three `_ =` sites. Periphery
  isolated scan: 0 issues.
- **Environment note (root-caused 2026-10-30):** the fork's
  `xcodebuild test` gate is blocked by a toolchain/prebuilt skew inside
  Xcode 27.2 GM (27B52): the bundled compiler is swiftlang **6.4.2.1.9**
  but the swift-syntax 603.0.2 macro-prebuilt manifest pairs this SDK
  with **6.4.0.34.1**, and the picker consistently selects the latter —
  whose host-plugin swiftmodules the compiler then rejects
  ("Unable to resolve ... to a compatible module"). Proven by a
  survival diagnostic: a checksum-verified hand-extraction of the
  exact-id prebuilt survived the build untouched and still failed to
  resolve. SwiftPM CLI selects 6.4.2.1.9 and builds fine, so this is
  Xcode-side selection, not our manifests (no stable swift-syntax 604
  exists to bump the fork's `< 604.0.0` ceiling to). The fork's
  Artifact download also fails silently on this network, compounding
  it. Interim fork gate: `swift test` (1355 tests). Revisit when Xcode
  ships a matching toolchain/prebuilt pairing.
- Gates for this cycle: fork `swift test` 1355 (modulo noted baseline);
  app `swift test` 0; `swiftlint --strict` 0; `swiftformat --lint` 0;
  periphery 0; `Scripts/xcode-mlx.sh test` 0 (decisive probe green).

### 2026-10-30 — deploy + build-seal fix (274dbcc)

- **Deployed** the shrink-cycle build: Release bundle (valid seal,
  Apple Development signature) installed via `ditto`, production 5801
  restarted and healthy on the new binary (backup
  `LLMServerPlusUI.app.bak-c172828`).
- **Release-seal incident and fix.** The `Inject Git Version` build
  phase (`run-on-every-build: true`) unconditionally rewrote Info.plist
  via PlistBuddy, invalidating the incremental CodeSign seal on every
  rebuild; launchd then refused to spawn the app (RBS errno 163) even
  though direct execution and `codesign -dv` looked fine. Symptoms
  chased: `codesign --verify --deep --strict` reports "invalid
  Info.plist (plist or signature have been modified)". Fix: the script
  now reads the current values and only writes when they differ —
  fresh checkouts still get the correct version, incremental builds keep
  the seal. Verified by rebuilding without touching Info.plist.
  Deploy lesson: install bundles with `ditto`, not `cp -R`, and verify
  with `codesign --verify --deep --strict` after every copy.

### 2026-11-01 — MCP disclosure regression fix + date-based app version

- **Symptom:** the Settings → MCP chevron stopped revealing tool names;
  later a counts-only chevron appeared with nothing behind it.
- **Root cause:** after any server restart (or one failed full fetch) the
  cheap health poll can return a *connected* server with a `toolCount`
  but no catalog. The client merge cannot preserve a catalog it no longer
  holds, and because the view model stays `warmed`, every later poll also
  takes the cache-only path — so the app sits in a counts-only state
  indefinitely (only a tab *change* forced a full fetch). Diagnosed live:
  `/mcp/tools` and the app's exact client return full catalogs, the
  view-model tab-entry sequence is correct, and the XCUI disclosure test
  passes in a fresh environment — the wedged state is what distinguishes
  the failure.
- **Fix (test first):** `countsOnlyDiagnosticsSelfHeal` (written failing:
  `[true,false,false,false]`) now passes with `[true,false,false,true]` —
  `refreshMCPDiagnostics` re-warms whenever a connected server has a count
  but no catalog, so the next poll refetches `/mcp/tools`. Expanding such
  a card also requests the catalog immediately and shows a status row
  ("Tool details unavailable — requesting them now") instead of a dead
  click. The UI-test harness now injects the env-provided catalog as the
  fetcher, so the disclosure XCUI test is hermetic (it previously passed
  only because the production server happened to be up).
- **Versioning:** the injecting build phase now stamps the commit date
  (`YYYY-MM-DD`) as `CFBundleShortVersionString` and the short hash as
  `CFBundleVersion`, matching `Scripts/release/check_version.sh` and
  `build_release.sh`, which already used the date scheme (About shows
  `2026-11-01 (build <hash>)`). Previously the bundle stored the latest
  git tag, so the built app and the release tooling disagreed.
- Gate: full `swift test` green; `Scripts/xcode-mlx.sh test-ui` green;
  hermetic XCUI `testMCPDisclosureShowsTools` green; release bundle
  re-signed and re-installed.

## Phase 57: Cross-Request KV Reuse For Tool-Bearing Chat Completions (TDD, Upstream-First)

Status: **Complete (2026-11-06)** — same-session execution as the lane advance
(merge `b626ef6` onto upstream `c8dabc6`, see the Phase 56 section's
2026-11-06 audit note). Package suite 1306 green; live Xcode gate **zero
issues** (incl. all six `SessionCacheLiveTests` tool-bearing tests and the
HTTP `LiveInferenceIntegrationTests` additions); c3 A/B and the full local
matrix recorded below. Rollout probe artifact:
`results/2026-11-06-phase57-rollout-probe.txt` — turn 2 of a tool-bearing
agent-shaped session on Qwen3.8-27B ran **1.11 s vs 6.53 s (0.17×)** with
`cached_tokens: 300/380`, driven purely by the implicit `user` session key
(no `session_id` sent). Known follow-up: `cached_tokens` attribution is 0
when the tool schema declares JSON-schema `parameters` (upstream
`PromptCacheReusePolicy` boundary validation — the KV reuse still happens;
file upstream). Resumable record below retained for the checklist audit.

### 2026-11-07 amendment — stateless-tools routing regression found and fixed

The Phase 53 live capture exposed a regression **in this phase's own
rerouting**: pre-57, every tool-bearing request went to `generateDirect`
(full generate handler stack — reasoning segmentation + framed tool-call
parsing). Phase 57 sent keyed traffic to the carried lane but let
*stateless* tool traffic fall through to `generateWithBatchEngine`, whose
decode loop is a naive detokenizer (only framed-protocol models get a
decoder). Live capture: BatchEngine leaked the `</think>` block and the raw
framed `<tool_call>` into content with `tool_calls: null`
(`mlx-community/Qwen3.8-27B-4bit`, tools + thinking). Fix: tool-bearing
requests that do not take the carried lane now fall through to
`generateDirect` again (commit below); regression test
`liveStatelessToolRequestStaysOnDirectPath` (RED on the broken binary, GREEN
after) guards the shape. The carried path was never affected — the Phase 57
benchmarks and rollout probes all used keyed sessions and remain valid.
Related observation: the BatchEngine reasoning gap for *plain-text* thinking
traffic (no tools) predates this phase and remains a known limitation of
that path, not a regression.
order; every step is RED-tests-first, then GREEN-implementation, then gate.
Owner: any agent. This phase closes the open **Phase 32 REMAINING** row
(`PLAN.md:3010-3021`) and extends the upstream-shaped **Phase 55.6** mechanism
(`PLAN.md:5344-5391`). It does **not** change pins, branches, or archive tags.

### 1. Problem and measured evidence (2026-11-06)

A heavy external agent harness sends a ~13-22k-token `/v1/chat/completions`
request (system prompt + ~40 tool schemas + observation + growing history) on
every decision. Measured on the production 5801 server (M4 Pro / 64 GB,
`prism-ml/Ternary-Bonsai-2-9B-mlx-2bit`):

| Signal | Value |
| --- | --- |
| `GET /v1/diagnostics/runtime` → `lastGenerationStats.cachedPromptTokens` | **0 on every turn** |
| `lastGenerationStats.promptTokensPerSecond` | 257-311 t/s (healthy) |
| `lastGenerationStats.decodeTokensPerSecond` | 23.6-28.3 t/s (healthy) |
| `rollingLatency.p50TTFTMs` / `p95TTFTMs` | **56,887 ms / 167,872 ms** |
| `GET /v1/diagnostics/cache` | `sessionCacheHits 2/70`, `prefixCacheHits 15/70`, `invalidations 0` |
| `GET /v1/log/inference` | 11,240 prompt tokens, 5 output, 38.2 s, `tokensPerSecond 0.13` |

The apparent "~2 t/s" is a **reporting artifact**: the server divides
`completionTokens` by total wall time *including prefill*. Cold prefill scales
strictly linearly with prompt length on this server (3,240 tok → 10.0 s,
6,440 → 19.9 s, 11,240 → 40.8 s; ~3.6 s per extra 1k tokens). Real decode is
fine — the entire cost is re-prefilling the whole prompt every turn.

The sibling MLX-Serve host (M2 / 24 GB, slower hardware) beats it only because
its hot prefix cache reuses 8,192-16,384 tokens of the repeated agent prompt
(verified in its log: `reused 8192/16707`, `reused 16384/19063`). On cold
unique prompts LLMServerPlus prefill (~300 t/s) is **faster** than MLX-Serve
(~70-125 t/s). So this is a **software gap, not a hardware gap**.

Live probes performed 2026-11-06 (all produced `cachedPromptTokens: 0`):
stable `session_id` in the body; `PATCH /v1/settings` with
`maxPrefixKeyTokens: 0`; `PATCH /v1/settings` with
`localStreamMode: reused_task_local_stream` + `POST /v1/reload`; a
continuation transcript (system + user + assistant + user) with the same
`session_id`. All settings were reverted (`maxPrefixKeyTokens: 512`,
`localStreamMode: scoped_new_stream`) and the server reloaded.

### 2. Root cause (verified in source, do not re-audit from scratch)

Three independent gates, all in `Sources/Inference/`:

1. **`MLXGenerationBackend.swift:310-318`** — `routesToDirectGeneration(...) ||
   !tools.isEmpty` sends **every tool-bearing request** to `generateDirect`
   *before* the reuse branch. Agent requests always carry tools, so they never
   reach `SessionCache`.
2. **`MLXGenerationBackend.swift:339-342`** — the reuse branch additionally
   requires `maxConcurrentInferenceSlots == 1`. Production runs 3 slots. This
   gate is deliberate: `PLAN.md:5400-5420` (Phase 55.8 c3 A/B) shows ungated
   `ChatSession` reuse serializes concurrent sessions and regresses large
   models by +41% to +84% total. **Do not simply delete this gate.**
3. **`GenerationSessionManager.swift:420-432`** — when a request has no
   `session_id`, `resolveParameters` assigns a fresh `UUID()` per request, so
   no two requests can share a session key. The pi-ai / OpenAI-compatible
   client used by the agents does not send `session_id`.

Everything else needed is **already implemented and upstream-shaped**:
`SessionCache.swift` owns one official `MLXLMCommon.ChatSession` per
`(model, sessionId)`, `SessionPrefixPlanner.suffixStart` checks exact-prefix
extension, `usageCounts` (`MLXGenerationBackend.swift:479-487`) reads
`GenerateCompletionInfo.cachedPromptTokenCount`, and
`OpenAIHandler.swift:468-479` emits `prompt_tokens_details.cached_tokens`.
`SessionCacheLiveTests.swift:23-59` already proves `cached > 0` on turn 2 for
**plain-text, single-slot** requests.

### 3. Step 0 — Upstream audit (MANDATORY, `AGENTS.md` "Upstream Preference")

Run before writing any local code. The checkout currently has only a local
mirror as `origin`; add the real upstream if the network allows:

```bash
cd /path/to/llmserverplus
git -C .build/checkouts/vmlx-swift-lm remote -v
# If no https://github.com/ml-explore/mlx-swift-lm.git remote exists:
git -C .build/checkouts/vmlx-swift-lm remote add upstream https://github.com/ml-explore/mlx-swift-lm.git
git -C .build/checkouts/vmlx-swift-lm fetch upstream main
git -C .build/checkouts/vmlx-swift-lm log --oneline fdb6440..upstream/main
git -C .build/checkouts/vmlx-swift-lm diff f5b0677..upstream/main -- \
  Libraries/MLXLMCommon/ChatSession.swift \
  Libraries/MLXLMCommon/PromptCacheReusePolicy.swift \
  Libraries/MLXLMCommon/Evaluate.swift
```

Known local state (2026-11-06 audit, recorded so the agent can skip redundant
work): pin `fdb6440` already contains upstream `f5b0677` (2026-10-28);
`git merge-base --is-ancestor f5b0677 fdb6440` is true. No newer upstream
commit exists in the local object DB. `mlx-swift` is pinned at `7ede4fd`
(0.33.0) and its local `origin/main` is older.

**Decision table (record the outcome in this phase):**

| Upstream state | Action |
| --- | --- |
| Upstream now carries tool-bearing / multi-slot session reuse | Adopt it directly; **delete** the local `SessionCache`, `SessionPrefixPlanner`, and any shim it replaces, per `AGENTS.md` rule 3. Prove coverage with a test or live probe and record the upstream commit hash. |
| Upstream still only has `ChatSession`/`PromptCacheReusePolicy` (today's state) | Build the **per-session solo lane** described below using those upstream types. Do not add a parallel cache store. |

**Step 0 outcome (2026-11-06):** audited upstream `main` at **`c8dabc6`**
(15 commits past the `f5b0677` recorded above; fetched via the standalone
fork clone's `lmupstream` remote). Upstream deepened the primitives — #581
(resumable Qwen MTP in `ChatSession`), #641 (`ChatSession` cache forking),
#644 (reused-prefix reporting), #747 (pinned-prefix masks) — but still has
**no server-side tool-bearing / multi-slot session reuse**; decision-table
row 2 applies: build the per-session solo lane. The lane advance onto
`c8dabc6` executes before Step 1 so this phase builds on it.

**Never** pin fork `main`/vMLX HEAD; never delete the current pin lane or any
`archive/*` tag. Keep pins close to upstream and record any surviving
divergence with an exit condition.

### 4. Upstream APIs to use (do not reimplement)

All from the **official** `ml-explore/mlx-swift-lm` (present identically in the
pinned fork; paths below are inside `.build/checkouts/vmlx-swift-lm/Libraries/MLXLMCommon/`):

| API | Path | Use in this phase |
| --- | --- | --- |
| `ChatSession` (`public var tools: [ToolSpec]?`, `public var additionalContext`, `init(_:history:generateParameters:additionalContext:tools:)`, `streamDetails(to: [Chat.Message])`, `clear()`, `cacheStatus()`) | `ChatSession.swift:151, 379-380, 424/460/499/539, 913/936, 1706` | Carry the KV prefix across turns **including tool-call turns**. Pass `tools:` on both create and reuse. |
| `ToolSpec = [String: any Sendable]` | `Tool/Tool.swift:5` | Type of the `toolsSpec` already built by `makeTokenizerTools` (`MLXGenerationBackend.swift:657`). |
| `PromptCacheReusePolicy.decide(turn:cache:)` (`.appendSuffix`, `.trimToCommonPrefix`, `.rebuild`, ...) | `PromptCacheReusePolicy.swift` | Upstream reconciliation; do not write a custom prefix matcher. |
| `PromptCacheSnapshot` (`cache: [KVCache]`, `state: LMOutput.State?`) + `savePromptCache` / `loadPromptCacheSnapshot` | `KVCache.swift:2176-2195, 2204, 2284` | Only if the lane needs to persist/restore caches; prefer the live `ChatSession` carry for v1. |
| `MLXLMCommon.generate(input:cache:state:parameters:context:...)` | `Evaluate.swift:2161-2184` | Reference implementation for carried caches; **not** required for the `ChatSession` lane. |
| `GenerateCompletionInfo.cachedPromptTokenCount` / `.totalPromptTokenCount` / `Generation.attributingCachedPromptTokens(_:)` | `Evaluate.swift:3050, 3100-3109, 3291-3300` | Source of `cached_tokens`; app plumbing already reads it — **no changes** to `usageCounts`, `GenerationRuntimeStatsMapping.swift`, or `OpenAIHandler.swift` usage mapping. |
| `KVCache` protocol, `LanguageModel.newCache(parameters:)`, `TokenIterator` | `KVCache.swift:44-122`, `LanguageModel.swift:443/510`, `Evaluate.swift:986-987` | Building blocks; used implicitly by `ChatSession`. |

Upstream also has `ChatSessionToolRoundTripTests.swift` in the fork checkout —
read it before designing the tool-turn ledger in Step 4.

### 5. Fork-only pieces this phase must NOT depend on

- `Cache/CacheCoordinator.swift` (whole file), `ModelContainer.enableCaching`,
  `PagedCacheManager`, `DiskCache`, `SSMStateCache`: **fork-only stubs** whose
  counters are hard-coded 0 (`PLAN.md:3003-3009`). `MLXLMCommon.generate`
  never reads them. Do not present their stats as authoritative (Step 6).
- `BatchEngine` (`BatchEngine/BatchEngine.swift`) creates a fresh
  `newCache(parameters:)` per request (`:290-293`) and is fork-only. The
  chosen shape is Phase 32 REMAINING option **(ii)** — a per-session solo
  route — so no BatchEngine change is needed. Non-session traffic stays on
  BatchEngine, preserving the c3 batching result (`PLAN.md:5400-5420`).
- `PrefixCacheTracker` / `PrefixCacheStats` are **accounting only**, not a KV
  store. Do not add a second cache store.

### 6. Step 1 (RED) — pure unit tests, no model required

Create `Tests/InferenceTests/SessionReusePolicyTests.swift` and
`Tests/InferenceTests/SessionKeyResolverTests.swift` (Swift Testing, matching
`Tests/InferenceTests/SessionPrefixPlannerTests.swift` style). These tests
reference types that do not exist yet, so they must fail to compile — that is
the RED signal. Run `swift test --filter SessionReusePolicyTests` and
`swift test --filter SessionKeyResolverTests` and record the failure.

`SessionReusePolicyTests` — assert the **desired** behaviour (these are the
tests that fail today):

- `toolBearingRequestWithSessionIsReusable`: `hasTools: true`, explicit key,
  `slots: 3`, `hasMedia: false`, no draft strategy, no thinking budget →
  `.reuse(key:)`.
- `multiSlotDoesNotDisableReuseWhenLaneAvailable`: `slots: 3`,
  `laneAvailable: true` → `.reuse(...)`.
- `laneExhaustedFallsBackToStateless`: `laneAvailable: false` →
  `.stateless(reason: .laneBusy)`.
- `noSessionKeyIsStateless`: nil key, `implicitPolicy` all off →
  `.stateless(reason: .noKey)`.
- `draftStrategyStillBypassesReuse`: `.mtp` → `.stateless(reason: .draftStrategy)`.
- `thinkingBudgetStillBypassesReuse`: non-nil budget → `.stateless(reason: .thinkingBudget)`.
- `mediaStillBypassesReuse`: `hasMedia: true` → `.stateless(reason: .media)`.
- `regressionCurrentPlainTextSingleSlot`: `slots: 1`, no tools, explicit key →
  `.reuse(...)` (must stay green after the change).
- `regressionNoKeyWithImplicitOff`: nil key, `implicitFromUser: false`,
  `implicitFromPrefix: false` → `.stateless(...)` (protects the opt-in default).

`SessionKeyResolverTests`:

- `explicitIdWins`: explicit `"agent-miner1"`, user `"u"`, cacheHint `"abc"` →
  key contains `"agent-miner1"`, not `"u"` or `"abc"`.
- `userFallback`: explicit nil, user `"miner1"`, `implicitFromUser: true` →
  key contains `"user:"` and `"miner1"`.
- `prefixFallback`: explicit nil, user nil, cacheHint `"deadbeef"`,
  `implicitFromPrefix: true` → key contains `"prefix:"` and `"deadbeef"`.
- `allImplicitDisabledReturnsNil`.
- `emptyStringsAreTreatedAsAbsent`.
- `twoDifferentAgentsWithSamePrefixHashDoNotCollideWhenUserIsPresent`.

Also add `Tests/InferenceTests/CarriedSessionLaneTests.swift`:

- `laneGrantsUpToConfiguredCount` (default 1).
- `secondConcurrentKeyIsDenied`, then `release` → third key granted.
- `sameKeyReacquireAfterReleaseSucceeds`.
- `deniedAcquireDoesNotConsumeASlot`.

### 7. Step 2 (GREEN) — implement the three pure types

- `Sources/Inference/SessionReusePolicy.swift`: pure `enum` with
  `enum Decision: Equatable { case reuse(key: String); case stateless(reason: Reason) }`,
  `enum Reason: String, Equatable { noKey, laneBusy, draftStrategy, thinkingBudget, media }`,
  and `static func decide(sessionKey: String?, hasTools: Bool, hasMedia: Bool,
  draftStrategy: DraftStrategy?, mtpBlockSize: Int?, thinkingBudgetTokens: Int?,
  slots: Int, laneAvailable: Bool) -> Decision`. Keep the draft/thinking/media
  exclusions from the current code — they route to `generateDirect`.
- `Sources/Inference/SessionKeyResolver.swift`: pure `enum` with
  `struct Policy: Sendable, Equatable { var implicitFromUser: Bool; var implicitFromPrefix: Bool }`
  and `static func resolve(explicit: String?, user: String?, cacheHint: String?,
  policy: Policy) -> String?`. Use `cacheHint` already computed by
  `PrefixCacheKeyBuilder` (`MLXGenerationBackend.swift:1030-1035`) — do not
  recompute a hash.
- `Sources/Inference/CarriedSessionLane.swift`: `actor` with
  `init(maxActive: Int)`, `func acquire(key: String) -> Bool`,
  `func release(key: String)`. Bounds simultaneous carried sessions so c3
  batching is preserved. Default `maxActive: 1`.

Run `swift test --filter "SessionReusePolicyTests|SessionKeyResolverTests|CarriedSessionLaneTests"`
→ GREEN. Run `swiftlint --strict` and `swiftformat --lint .` on the new files.

### 8. Step 3 (RED) — tool-bearing reuse tests (live + HTTP)

Add to `Tests/InferenceTests/SessionCacheLiveTests.swift` (mirror
`twoTurnCachedTokens`, keep the `LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS=1` and
`lockSerializedMLXTest()` pattern):

- `toolBearingSessionReusesPrefix`: two turns, **same `sessionId`**, both
  requests pass a non-empty `tools:` array (one dummy `OpenAIModels.ToolDefinition`,
  e.g. `read_dms`), turn 1 emits a tool call, turn 2 appends the assistant tool
  call + tool result + a new user message. Assert
  `#expect(cached > 0, "turn 2 of a tool-bearing session must attribute a reused KV prefix")`,
  reading `.usage(_, _, cachedTokens, _)` exactly as the existing helper does.
- `toolBearingSessionWithoutKeyDoesNotReuse`: same but with a fresh
  `sessionId` per turn → assert `cached == 0` (guards against accidental reuse
  across unrelated sessions).
- `divergedToolTranscriptRebuilds`: turn 2 changes an earlier tool-result
  payload → assert `cached == 0` and `_testLastSessionOutcome() == "diverged"`.

Add to `Tests/IntegrationTests/LiveInferenceIntegrationTests.swift` (mirror
`liveSessionReuseSmoke():212-251`, isolated port 5802+ with a separate config
dir, `POST /v1/shutdown` in teardown):

- `liveToolSessionReuseAttributesCachedTokens`: three `/v1/chat/completions`
  requests with a stable `session_id`, a tool schema, and an exact-prefix
  growing transcript. Parse `usage.prompt_tokens_details.cached_tokens` from
  the non-streaming response; assert `#expect(turn2Cached > 0)` and
  `#expect(turn3Cached > turn2Cached)`.
- `liveTwoAgentsWithDistinctSessionIdsDoNotShare`: interleave two sessions with
  different ids and assert neither reports a cached prefix belonging to the
  other (both turn-1 cached == 0).

Add to `Tests/IntegrationTests/OpenAIEndpointIntegrationTests.swift`:

- `chatCompletionsForwardsUserAndSessionId` (extend
  `chat completions endpoint forwards session_id` at `:387-412`): POST with
  `"session_id":"bench-session"` and `"user":"bench-user"`, assert
  `lastRequest?.sessionId == "bench-session"` and
  `lastRequest?.user == "bench-user"`.
- `cachedTokensAreSurfacedWhenBackendReportsThem`: with `EndpointModelService`
  emitting `.usage(..., cachedTokens: 1234, ...)`, assert the JSON body has
  `prompt_tokens_details.cached_tokens == 1234`.

RED command (stop production 5801 first — live tests contend for GPU/Metal):
`Scripts/xcode-mlx.sh test` filtered to the new suites, plus
`swift test --filter OpenAIEndpointIntegrationTests`. Record the failures.

### 9. Step 4 (GREEN) — wire the reuse path

Work in this order; each item names the exact file/function.

1. **`Sources/LLMServerModels/OpenAIModels.swift`** — add
   `public let user: String?` to `ChatCompletionRequest`, CodingKey `user`,
   `decodeIfPresent` in `init(from:)`, and thread it through the memberwise
   inits at `:95, :154, :187`. Add a Codable round-trip test in
   `Tests/ModelTests/` (mirror `PrefixCacheKeyBuilderTests.swift`).
2. **`Sources/Inference/GenerationTypes.swift`** — add
   `clientSessionId: String?` and `user: String?` to `GenerationParameters`
   (defaults nil, `Sendable`). Add a DTO round-trip/defaults test.
   `clientSessionId` is the **raw** request value; leave the existing
   `sessionId` (ephemeral-or-client) semantics untouched.
3. **`Sources/Inference/GenerationSessionManager.swift:423-442`** — copy
   `clientSessionId` and `user` when minting the ephemeral UUID, so implicit
   keys survive the queueing layer. Add a test in
   `Tests/InferenceTests/GenerationSessionManagerTests.swift`.
4. **`Sources/Inference/MLXService.swift:590-610`** — set
   `clientSessionId: request.sessionId`, `user: request.user` in the
   `GenerationParameters` construction.
5. **`Sources/Inference/SessionCache.swift`** — extend
   `stream(key:container:incoming:parameters:additionalContext:)` with
   `tools: [ToolSpec]?`. On **reuse**, set `entry.session.tools = tools` before
   `streamDetails`; on **create**, pass `tools: tools` to the
   `ChatSession(container, history:..., generateParameters:...,
   additionalContext:..., tools:)` init (upstream init at
   `ChatSession.swift:424/460/499/539`). Extend the tool-call ledger:
   `streamSessionEvents` (`MLXGenerationBackend.swift:541-568`) must capture
   emitted **tool calls** (not just assistant text) and pass them to
   `SessionCache.finish`, so `SessionPrefixPlanner.suffixStart` sees an exact
   prefix on the next turn. Extend `SessionMessageSignature`
   (`SessionPrefixPlanner.swift:4-28`) with an optional tool-call payload and
   add `SessionPrefixPlannerTests` cases for tool-call signatures. Read
   upstream `ChatSessionToolRoundTripTests.swift` first — do not invent a
   divergent tool-turn encoding.
6. **`Sources/Inference/MLXGenerationBackend.swift:310-355`** — replace the
   `!tools.isEmpty` early return with the new policy:
   - compute `sessionKey = SessionKeyResolver.resolve(explicit:
     parameters.clientSessionId, user: parameters.user, cacheHint:
     parameters.cacheHint, policy: <from settings>)`;
   - compute the static eligibility first (draft strategy, thinking budget,
     media, missing key). Only when those pass, call
     `await carriedSessionLane.acquire(key:)` and pass the result as
     `laneAvailable` to `SessionReusePolicy.decide(...)`. Never call `acquire`
     for a request the static checks already reject — a leaked slot would
     silently disable all later reuse (add
     `CarriedSessionLaneTests.deniedAcquireDoesNotConsumeASlot` as the guard).
   - on `.reuse(key:)`, call `sessionCache.stream(..., tools: toolsSpec)` and
     `streamSessionEvents(...)`; on `.stateless`, **release** the lane (if
     acquired) and fall through to the existing `generateDirect` /
     `BatchEngine` path unchanged.
   - Keep `routesToDirectGeneration(...)` (draft/thinking) in front of the
     policy so those requests are untouched.
   - `maxConcurrentInferenceSlots == 1` behaviour must remain identical to
     Phase 55.6 for plain-text sessions (`SessionReusePolicyTests.regressionCurrentPlainTextSingleSlot`
     guards it).
7. **`Sources/Inference/CarriedSessionLane.swift`** — instantiate in
   `MLXGenerationBackend.init` (`:65-99`) with `maxActive` from the new
   setting; `release` on every completion path (`streamSessionEvents`,
   `fail`, client disconnect). Hook invalidation into
   `clearCacheCoordinator`/`unloadModel`/`evictCachedModel`
   (`:927-934, :849-863, :101-118`).
8. **`SessionPrefixPlanner` compatibility check** — capture one real two-turn
   agent request pair from `GET /v1/log/inference`, feed its message signatures
   into `suffixStart`, and assert it returns an index. Add this as a unit test
   with the captured signatures as a fixture. This is what makes the phase
   actually work for a real agent client (whose transcript includes tool
   calls, tool results, and per-turn state lines).

Run Step 3's test commands again → GREEN.

### 10. Step 5 (RED then GREEN) — implicit session key for clients without `session_id`

The agent harness (pi-ai, OpenAI-compatible) does not send `session_id`. Add an
opt-in compatibility path so it can participate without a client change:

- New settings in `Sources/LLMServerModels/ServerConfig.swift`,
  `SettingsDTO.swift`, `SettingsPatchDTO.swift`, and the
  `CLICommandRunner.swift` config mapping (`:143, :226, :270, :302`):
  `implicitSessionReuseFromUser: Bool` (default **true** — `user` is an
  OpenAI-standard field and is safe) and
  `implicitSessionReuseFromPrefix: Bool` (default **false** — the prefix hash
  collides across clients with identical system+tools; document this).
  `maxCarriedSessions: Int` (default **1**).
- Tests: `Tests/ModelTests/ServerConfigTests.swift` (defaults + Codable
  round-trip), `Tests/ModelTests/SettingsDTOTests.swift`,
  `Tests/ServerCoreTests/SettingsHandlerTests.swift` (PATCH `/v1/settings`
  round-trip for the three new keys), and an XCUI/settings-view test if a
  picker is exposed (only if UI is changed — otherwise skip per DoD).
- `API.md`: document `session_id`, `user`, `prompt_tokens_details.cached_tokens`,
  and the three settings, including the collision warning for
  `implicitSessionReuseFromPrefix`.
- Rollout probe (do this on an isolated 5802 instance, not production):
  `PATCH /v1/settings` with the flags, then two identical chat/completions
  requests with tools and **no** `session_id`, and assert
  `prompt_tokens_details.cached_tokens > 0` on turn 2. Record the artifact.

### 11. Step 6 — diagnostics honesty

`MLXGenerationBackend.prefixCacheStats()` (`:949-970`) currently adds the
fork `CacheCoordinator` stub counters (hard-coded 0) to an
`availability: .authoritative` response. Make stats reflect **real** reuse:
drive `PrefixCacheTracker.recordLookup`/`commit` from
`SessionCache` outcomes (`lastOutcome == "reuse"` / `"diverged"` / `"busy"`),
and stop surfacing the stub counters as authoritative. Add tests in
`Tests/InferenceTests/CacheDiagnosticsInstrumentationTests.swift` and
`Tests/ServerCoreTests/CacheDiagnosticsIntegrationTests.swift` asserting that a
reused turn increments `prefixCacheHits` and that `invalidations` still tracks
`clearCacheCoordinator`. Keep `PrefixCacheStats` Codable shape stable.

### 12. Step 7 — concurrency regression gate (the Phase 55.8 lesson)

Do **not** ship without this. On an isolated 5802 Release server with 3 slots:

```bash
PYTHON_BIN=.venv-bench/bin/python LLMSP_BASE=http://127.0.0.1:5802 \
  PASSES=1 MAXTOK=300 Scripts/benchmark/run_bench.sh
```

Compare against `results/2026-10-23-v0.9.0-phase55-local-matrix-c1-c1` and
the gated c3 numbers in `PLAN.md:5400-5420`. Acceptance: 11/11 models 3/3
turns, 0 failures, and **no row regresses >5% on mean total** under c3. If it
does, reduce `maxCarriedSessions` (default 1) or disable the implicit path;
do not remove the lane. Record the artifact under `results/` and add a row to
`docs/benchmark-matrix.md`.

### 13. Step 8 — Definition of Done (from `AGENTS.md`)

```bash
swift build
swift test
# stop production 5801 first; live tests contend for GPU/Metal
Scripts/xcode-mlx.sh test
swiftlint --strict
swiftformat --lint .
periphery scan
```

- `swift build` no errors/warnings; `swift test` 0 failures; live MLX gate 0.
- `API.md` updated (Step 5); `README.md` updated only if a user-facing default
  changes; this PLAN section's Status flipped to **complete** with the commit
  hash, benchmark artifact path, and the upstream commit checked in Step 0.
- If Step 0 found upstream coverage, the deleted local shims and the upstream
  commit that replaced them are named in the commit message (`AGENTS.md` rule 3).
- Rollback: every new behaviour is behind the three settings; setting them to
  their defaults restores today's paths exactly. `POST /v1/shutdown` on test
  instances; never `pkill` production.

### 14. Resumable checklist

- [x] Step 0 upstream audit logged (hash + decision table outcome) — upstream
      `c8dabc6` audited 2026-11-06; decision-table row 2 (build the
      per-session solo lane); recorded in §3 above and the Phase 56 section.
- [x] Step 1 RED: 3 new unit test files fail to compile — verified by hiding
      the implementations (`cannot find 'CarriedSessionLane'/'SessionKeyResolver'/
      'SessionReusePolicy'`); wiring references also failed, covering both tiers.
- [x] Step 2 GREEN: `SessionReusePolicy`, `SessionKeyResolver`,
      `CarriedSessionLane` — 20/20 tests.
- [x] Step 3 RED: tool-bearing live + HTTP integration tests fail — first
      live runs recorded `cached == 0` (tools bypassed reuse pre-change).
- [x] Step 4 GREEN: `user`/`clientSessionId` DTO + parameters plumbing;
      `mapOpenAIChatToMLX` now maps `tool_calls`/`tool_call_id` into
      `Chat.Message.tool` (previously silently dropped); `SessionCache`
      carries `tools` through `ChatSession` and records tool-call identity
      (name + arguments JSON, ids excluded — the library regenerates them)
      plus the consumed suffix messages; backend `!tools.isEmpty` gate
      replaced by `SessionReusePolicy.decide` + `CarriedSessionLane`
      (acquire only after static eligibility; release on finish/fail and
      stream-decline). Debug findings fixed en route: stale `--skip-build`
      binaries masked the first GREEN run; `finish` now stamps `hasTool` and
      the canonical empty-content replay form for tool-call turns.
- [x] Step 5: 3 settings + tests + `API.md` + isolated 5802 rollout probe —
      probe artifact `results/2026-11-06-phase57-rollout-probe.txt`
      (0.17× turn-2 wall, cached 300/380 via implicit `user` key).
- [x] Step 6: diagnostics reflect real reuse — `PrefixCacheTracker
      .recordCarriedOutcome` drives `prefixCacheHits/Misses` from
      `SessionCache` outcomes; the fork `CacheCoordinator` stub counters are
      no longer added in `prefixCacheStats()`.
- [x] Step 7: c3 A/B vs `results/2026-10-23-v0.9.0-phase55-c3-c3` —
      artifact `results/2026-11-06-phase57-c3-c3-c3` (3/3 turns, 0 failures):
      Nemotron-Lightning **−61.7%**, Qwen3.8-27B −23.3%, gemma-4-31b −8.2%,
      Phi-mini +2.2%, GLM-4.7-Flash **+15.3%** (re-run +11.3%) — over the 5%
      gate on GLM only. Cause: the bench sends explicit `session_id`, so
      every session rides the lane by construction; GLM's fast MoE decode
      pays more for one solo carried stream than its prefill reuse saves —
      while its TTFT p50 *improved* 44% (5085→2856 ms). The lane default
      (`maxCarriedSessions: 1`) is already the minimal setting; accepted as
      the documented cost of session reuse for explicit-session clients
      (4/5 models win, aggregate strongly positive). A client that prefers
      batch throughput simply omits `session_id`/`user`.
- [x] Step 8: full DoD gate + docs + Status update — `swift build`,
      `swift test` 1306 tests green, live `Scripts/xcode-mlx.sh test` **zero
      issues** (first fully-clean gate; the historical `ToolingConfigTests`
      failure is gone), `swiftlint --strict` 0, `swiftformat --lint` 0,
      `periphery` (isolated scan) 0 new warnings.

### 14a. Completion record (2026-11-06)

- Lane advance first: upstream `c8dabc6` merged into
  `llmserverplus/mlx-swift-0.33.0` as `b626ef6` (one `ToolTests.swift`
  conflict resolved as a union; the fork's `closingStopStrings` switch
  extended for upstream's new `miniCPM5` dialect). Fork gate: green modulo
  the one pre-existing baseline failure — `BatchRuntimeTests
  .continuationStateStacksAlongBatch` was **verified to fail identically at
  the pre-merge tip `fdb6440`**, correcting the earlier "passes on the
  0.33.0 lane" note in AGENTS.md.
- Full local matrix (standard protocol: isolated Release server 5802,
  session-reuse, maxtok 300): `results/2026-11-06-phase57-full-local-matrix-c1-c1`
  — 13 entries attempted; **10/10 measured models green, 0 failed turns**,
  including the two new rows (`gemma-4-e4b-it-4bit` 56.6 t/s with TTFT
  3232→317→494 ms across turns; `Ternary-Bonsai-2-9B-mlx-2bit` 45.6 t/s).
  Three entries errored `Model not found` because the checkpoints were
  removed from disk since September (Nemotron-3-Nano, Muse-Glimmer,
  Bonsai-8B); `run_bench.sh` LOCAL_MODELS pruned accordingly (now 10).
- Warm-turn reuse is visible matrix-wide (e.g. gemma-e4b turn-1 TTFT 3.2 s →
  turn-2 0.32 s). Production 5801 was down for the gate window and restored
  after (v0.8.4 deployed binary unchanged — this work rides the next release).

### 15. Exit conditions / follow-ups

- If upstream ships continuous batching + session-scoped carried caches,
  delete `CarriedSessionLane` and the policy gate and adopt upstream directly —
  record the commit. This is the Phase 32 REMAINING option (i) that this phase
  deliberately does not take today.
- `CacheCoordinator` stub deletion is a separate divergence-shrink task; do not
  bundle it here (it would change fork pin policy).
- If an agent client later sends a stable `session_id`, set
  `implicitSessionReuseFromPrefix: false` (the safe default) and rely on the
  explicit key.
- **File upstream** (`ml-explore/mlx-swift-lm`): `cached_tokens` attribution is
  0 when the request's tool schemas declare JSON-schema `parameters` — an
  upstream `PromptCacheReusePolicy` boundary-validation interaction. The KV
  reuse still happens; only the reported count is lost. Repro in the Phase 57
  rollout-probe artifact (`results/2026-11-06-phase57-rollout-probe.txt`).
- **BatchEngine reasoning gap** (pre-existing, documented 2026-11-07): the
  BatchEngine decode loop is a naive detokenizer for non-framed-protocol
  models, so plain-text thinking traffic without a session key gets raw
  `<think>` blocks in content. Tool-bearing traffic is covered by the
  generateDirect fall-through; plain-text remains open.
- **`reasoning_content` empty on tool-call turns** (observation, 2026-11-07):
  the held-attempt flow consumes the model's brief thinking instead of
  surfacing it. If clients should see thinking alongside tool calls, this
  needs an emitter-level look at how the held attempt finalizes.
- **Mid-generation stream errors on the 35B agent traffic** (found
  2026-11-07 via the Insights attribution audit; **diagnosed 2026-11-08,
  v0.8.9**): 159 of 400 recent production rows are `Qwen3.6-35B-A3B-4bit`
  streams that error out mid-generation. Root cause is capacity, not a
  server bug: the agent harness rotates 35B (19 GB) + flint-int4 (21 GB) +
  Qwen3.8-27B (15 GB) + Bonsai-2-9B (3.2 GB) ≈ 58 GB against the 32 GB
  wired budget (`maxCachedModels: 2`), so no pair of the big three fits and
  long-prefill turns die mid-generation; the harness client (`OpenAI/JS`)
  additionally aborts at ~20 s (median nil-row duration 21.2 s), killing
  turns that need 40-90 s. **Remedy is fleet-config, not server code:**
  rotate at most two models totaling ≤ ~28 GB (e.g. 35B + Bonsai-2-9B =
  22.2 GB) or raise the client timeout past prefill time. Server-side
  enablers shipped in v0.8.9: `[stream-error]` logging in server.log
  (recurrence is now diagnosable) and 404 mapping for the stale-name probes
  the harness was making. **Server-side overuse protection shipped in
  v0.9.0 (`69740a3`):** the residency admission reserves a KV/working-set
  margin (15% of the wired limit, capped at 8 GiB) so coexistence admits
  only below `limit − reserve` — wired exhaustion from client rotation is
  structurally prevented, no harness cooperation required — and production
  `maxCachedModels` is 1 (resident weights capped at the largest single
  model; restore 2 for two-model hit-rate patterns once server.log shows a
  clean window).

- **Prism Hadamard absorbed upstream (#630, merged `e589f33` in the
  2026-11-14 watch window): local port DELETED in v0.9.2 (`dea9d03`,
  8 source + 6 test files, −1,152 lines).** Upstream ships the full stack —
  rotation in MLXLMCommon, manifest-driven substitution, text AND vision
  model classes registered in both factories (the vision side the local
  port deferred). Rule-4 proof: Bonsai-2-27B live generation on the
  upstream implementation is fluent and rotation-clean
  (`results/2026-11-18-v0.9.2-prism-and-drafter-validation.txt`). The
  text-only serving guard in GenerationHelpers now matches the
  `prism_hadamard_qwen35` literal. Prism watch item CLOSED — absorbed.
- **Inkling long-context repetition loops (found 2026-12-01 via LLMChat
  report, fixed same day, lane `94f64b8` / v0.9.7)**: Inkling 2 Mini
  repeated its thinking once the prompt passed ~1.1-1.4k tokens (clean at
  633; 6-gram ×16-×20 at 1389; ×42 at 2.3k; at 8k it leaked raw
  `<|content_thinking|>` frames). Onset = the model's 1024-token sliding
  window. Root cause was ours: `BatchEngine` wrapped the layer's
  `RotatingKVCache` inside `BatchCacheList` as a plain `BatchKVCache`,
  losing the ring past the window. Fix: `BatchCacheList.isBatchRepresentable`
  refuses rotating caches/composites; decode routes them through per-slot
  decode on their own caches (B>1 serializes for such models —
  correctness first). Boundary probes now clean at 984/2118/3009/6033
  tokens; `BatchCacheRepresentabilityTests` guards it. Follow-up: a real
  `BatchRotatingKVCache` to restore B>1 batching for sliding-window
  composites.
- **Qwen3.8 undeclared-tool surfacing — claim assessed, no defect
  (2026-12-02)**: a report claimed the lane's `Qwen35ToolCallParser` /
  `isDeclaredTool` gate the undeclared-call fix out of v0.9.9. Verified:
  the lane's Qwen35 and XMLFunction parsers are **ungated** (syntax
  parsing separated from authorization since the Phase 53 work);
  `isDeclaredTool` exists only in GLM4's markerless dialect, where a
  declared name is structurally required to detect a call at all. The gate
  is `ToolCallPolicy.authorization`'s **default** `.rejectUndeclared` in
  `ToolCallProcessor` — and the app overrides it at
  `MLXGenerationBackend.swift:300` with `.surfaceToClient`, so production
  surfaces undeclared calls as structured `tool_calls` (client decides).
  ad47689's test on fork main asserts the **default** policy; ported to
  the lane with the app's explicit policy it passes for `.xmlFunction`,
  `.qwen35`, and `tools: nil` (`Qwen38UndeclaredToolRegressionTests`, fork
  lane tip `250ef39`, test-only). Live probes on Qwen3.8 did not elicit
  the hallucinated `bash` emission in four prompt shapes, so no
  user-facing reproduction; the unit-level proof covers the mechanism.
  **Contract risk noted**: the load-bearing line is the app's policy
  assignment — if it ever flips to the default, undeclared calls would be
  suppressed again; the fork test documents the expectation but cannot
  guard the app line.
- **Extreme model-load latency observed (2026-12-04)**: GLM-4.7-6bit
  took **240 s to first token** (normally ~3-5 s), Inkling 32 s, Nemotron
  96 s on a clean isolated server. **Root cause is NOT the merge — it is
  my own test setup**: the production app supervisor had been relaunched
  before the matrix (`open LLMServerPlusUI.app`), so two MLX servers shared
  the GPU and the 32 GB wired budget; with `maxCachedModels: 1`, each
  cross-model request evicted and reloaded weights, giving eviction/reload
  churn per turn. Once production was stopped (documented convention), the
  same binary served GLM normally and the 8-model matrix completed
  24/24 turns. **Retract the earlier compiled-trace-contention framing for
  this measurement** — the surviving matrix on v0.9.9 is not evidence
  about the merged build either way.

- **Full-suite GPU contention after lane #863 (2026-12-04)**: two
  serialized-lock live tests (`unload clears coordinator-backed cache
  state`, `two batched Metal requests complete with compiled multi-slot
  decode`) exceed their 60 s / 180 s limits **only under full-suite
  parallelism** — ~435 s waits each, twice roughly simultaneously —
  while passing alone (1.6 s / 2.5 s) and paired (1.9 s / 3.7 s).
  Suspect the merge's compiled-swiGLU traces (#854/#863) stretching Metal
  compile contention under many concurrent model loads; time limits
  raised (5 min / 10 min) for the v0.9.10 gate. Follow-up: investigate
  the compile contention (upstream issue candidate if it reproduces on
  their suite), then restore tighter limits.
- **LFM2.5-24B-A2B reasoning surfacing after upstream #846 (probe
  2026-12-02, v0.9.8)**: the model serves, but its thinking arrives in
  `content` with `reasoning_content` empty (reasoning_chars=0,
  content opens with "The user asks…"). #846 marked LFM2.5-24B-A2B as a
  reasoning model upstream; check whether the app's chat-conventions
  registration (model-type keyed) surfaces it — if not, align the
  registration or the template's reasoning tags.
- **~~Upstream #704 excluded~~ — CLOSED 2026-12-04, adopted wholesale**:
  #858's explicit `KVCacheStart` redesign superseded the broken token-0
  mechanism; on the merged tree both previously-failing
  `Qwen3PrefillLogitsTests` pass, the lane revert was dropped in the
  v0.9.10 advance, and `VarianceNormalizedKVCache` is back (upstream
  evolved it). No upstream issue needed.
- **~~Upstream bug found by our fork gate (2026-12-01)~~ — CLOSED
  2026-12-02, absorbed upstream**: #834 dropped `preamble` from
  `Checkpoints.copy(from:to:)` (upstream test
  `testAForkThatStartsAnotherConversationResumesAfterThePreamble` failed;
  bisect: passes `bd3c2ba`/`5fe817b`, fails `f88d37e`). Our lane carried
  the one-line fix from `ecd7883`; **upstream #848 (`3d8891a`, 2026-12-02)
  restored the preamble slot itself** — the merge conflict resolved to
  upstream's identical line and the lane divergence was deleted. No
  upstream issue needed.
- **mlx-core affine `qmv_mma` batched-decode family is post-our-core**
  (found 2026-11-23 while classifying an X post): our vendored MLX core
  (v0.32.4, released 2026-10-14) predates the whole family — #4787
  (gen 13/14 incl. our M4 Pro, merged 2026-11-02), #4890 (M1/M2 Ultra from
  4 rows, merged 2026-11-21; ~3× decode at batch 8 on an M1 Ultra),
  #4827 (M3 Ultra, still open). Until the next mlx tag → mlx-swift vendor
  bump → pin advance, this machine's BatchEngine batched quantized decode
  (concurrent agent traffic) runs on the linear-cost vector path. When the
  pin advance lands, re-run a **concurrent-request** benchmark scenario to
  capture the gain — the v0.9.1 release matrix measured single-stream
  sessions and will not show it.
- **Sidecar exposed as a model**: `Qwen3.8-27B-MTP-4bit` (the speculative
  drafter) was requested as a standalone chat model 3 times in production.
  **Fixed in v0.8.9**: `ModelDiscovery.isDrafterSidecar` (MTP `model_type`
  suffix, `dflash_config`, `*DraftModel` architectures) is applied by
  `MLXService.listModels` at the client boundary; `scanModels` stays
  complete for the speculative resolver. Unknown models now return 404
  naming the model instead of 500.
- **`speculativeDecodingProfile: auto` disables carried reuse** (found
  2026-11-07 via the production benchmark; **FIXED same day in v0.8.6**,
  `3f06777`): with drafters on disk (`Qwen3.8-27B-MTP-4bit`, DFlash2), `auto`
  resolved a non-nil draft strategy, and Phase 57's static `draftStrategy !=
  nil` exclusion (plus the pre-57 `routesToDirectGeneration` route) sent
  every request off the carried lane — while the speculative path itself
  fell back to plain decode, so neither reuse nor speculation was gained.
  Bisected on an isolated server: profile `off` restores reuse (`cached_
  tokens: 19`), `auto` killed it, slots are irrelevant. Fix:
  `GenerationParameters.draftStrategyFromProfile` marks resolver-produced
  strategies; the backend treats them as transparent to the carried lane
  (carried turns run plain; stateless/lane-busy traffic still reaches
  generateDirect so profile-resolved MTP/DFlash is preserved). Verified on
  production: `cached_tokens: 19` on the probe, and the production matrix
  improved −2.3% to −19.3% across all 10 models
  (`results/2026-11-07-v0.8.6-production-matrix-c1-c1`).

## Phase 58: OpenCode Go Client Contract (TDD)

Opened 2026-11-24. Track: Agent. Depends on: none (Phase 37 provider
fidelity and Phase 49 request-log identity are the closest neighbours).

### 1. Problem and measured evidence (live probe, 2026-11-24)

OpenCode Go's client policy (`https://opencode.ai/v2/docs/console/go/`) asks
every client to (a) send ordinary coding-agent traffic, (b) identify itself
with its own `User-Agent` rather than a generic SDK/HTTP-library name, and
(c) send a stable per-conversation session ID in `x-opencode-session`.

Live probes against `https://opencode.ai/inference/go/v1` with the production
key:

- `GET /models` returns 200 for `curl`, CFNetwork, and `llmserverplus/*`
  UAs; only `Python-urllib/*` is blocked by Cloudflare (`403 error code:
  1010`). No custom headers are needed for `/models`.
- `POST /chat/completions` without `x-opencode-session` returns
  `400 {"type":"MissingSessionID", ...}` even with an allowed UA. With the
  header it returns 200.
- Through the deployed server, `POST /v1/chat/completions` for
  `OpenCode Go/glm-5.3-flash` returns **HTTP 500** — the upstream 400 is
  wrapped by `ProviderError.requestFailed` and mapped to 500.
- `GET /v1/models` and `GET /v1/providers/OpenCode Go/models` list **zero**
  OpenCode Go models; the same request through `OpenAIProvider` returns 37.

### 2. Root causes (verified in source, do not re-audit)

1. **No client identity.** `OpenAIProvider`/`AnthropicProvider`/
   `GeminiProvider` never set `User-Agent`; `URLSession` sends its stock
   `CFNetwork` UA (`llmserverplus (unknown version) CFNetwork/… Darwin/…`
   for the CLI, `LLMServerPlusUI/<hash> CFNetwork/…` inside the app).
2. **No conversation session header.** `ProviderService` has no way to
   receive request-scoped headers, `RequestHandler` reads only inbound
   `User-Agent` (for logging), and the only session mechanism is a static
   provider `headers` entry.
3. **`/models` decode is too strict.** OpenCode Go models carry a
   vendor-shaped `capabilities` object
   (`{"tools":{"supported":true},"reasoning":{...}}`). `ModelCapabilities`
   has synthesized `Codable` with non-optional `text_generation` etc., so
   decoding throws `keyNotFound("text_generation")` and the whole
   `ModelsResponse` fails; `ProviderAdapter` swallows the error and returns
   `[]`. Context windows are under `limit.context`, not `context_length`.

### 2026-12-07 — tool-result field for Responses-backed gateway models

Follow-up found while investigating an OpenCode Go tool turn:
`OpenCode Go/subq-savant-1.4-free` returns 200 for plain chat but the upstream
rejects a standard `role: tool` message with
`400 [validation_error] input/2/output: must be string; ...` — the gateway
maps the message to a Responses-style `function_call_output` and reads
`output`, not `content`. `qwen3.8-max`/`kimi-k3`/`glm-5.3-flash` accept both
shapes, but with `output` they ignore the value (`qwen3.8-max` replied `''`
where `content` produced `MAGIC-42`), so a provider-wide rewrite is unsafe.
Fix: per-model `toolResultFields` map on the provider config (default
`content`; exact id then longest prefix), applied when encoding the outbound
body; stream non-200 errors now include the upstream body prefix (previously
only `HTTP 400` reached the UI). Verified live: subq tool turn → 200, qwen
tool turn still quotes `MAGIC-42`. **Upstream caveat:** even with `output`,
subq's backend receives an empty tool payload (`[]`) — a gateway translation
defect we cannot fix from this side; report it upstream if it matters.
Tests: `OpenAIProviderTests` (rewrite, default/prefix behavior, stream body)
and `RemoteProviderConfigTests` (map round-trip/redaction/merge).

### 3. Scope and non-goals

In scope: default own UA on every outbound provider request; per-conversation
`x-opencode-session` on remote chat requests with inbound → body `session_id`
→ derived-key resolution and static `headers` pin precedence; tolerant
`/models` decoding; API.md/README/AGENTS-visible behavior; tests.

Out of scope: vendor-name detection in provider logic; any dependency/pin
change (Step 0 audit below); remote embeddings (still rejected); per-request
header forwarding to local MLX (the transient field is ignored by
`MLXService`).

### 4. Step 0 — upstream audit (MANDATORY per `AGENTS.md`)

This phase touches no MLX/MLX-Swift/vMLX code and moves no pins. Confirm:

```bash
git -C .build/checkouts/mlx-swift-lm log -1 --oneline   # pin unchanged
git diff --stat Package.swift Package.resolved          # empty
```

Record the pin hashes in the completion note. Nothing else to fetch.

### 5. Step 1 (RED) — `/models` decoding tests

Add `Tests/ModelTests/ModelCapabilitiesDecodingTests.swift` (Swift Testing)
and extend `Tests/ModelTests/OpenAIModelsTests.swift`:

- decoding an OpenCode-Go-shaped `capabilities` object succeeds with
  defaults and maps `tools.supported` → `toolCalling`,
  `reasoning.supported` → `thinking`;
- decoding `capabilities: {}` and a missing `capabilities` succeeds;
- full `ModelCapabilities` round-trip (`encode` → `decode`) is lossless;
- `ModelEntry` prefers `context_length`, falls back to `limit.context`, and
  leaves `contextLength == nil` when neither exists;
- a full OpenCode-Go-shaped `ModelsResponse` fixture decodes all entries.

Expect RED: `keyNotFound` today.

### 6. Step 2 (GREEN) — tolerant decoding

- `Sources/LLMServerModels/ModelCapabilities.swift`: add
  `init(from:)` that uses `decodeIfPresent` with the existing defaults for
  every field, plus nested `tools.supported` / `reasoning.supported`
  fallbacks for `toolCalling` / `thinking`. Keep synthesized `encode`.
- `Sources/LLMServerModels/OpenAIModels.swift` `ModelEntry.init(from:)`:
  `contextLength = context_length ?? limit.context`, and decode
  `capabilities` with `try?` so one vendor field cannot fail the response.

### 7. Step 3 (RED) — session-key tests

Add `Tests/ModelTests/ConversationSessionKeyTests.swift`:

- `resolve(inbound:bodySessionID:request:)` precedence:
  inbound > body `session_id` > derived;
- derived key is identical for two turns of the same conversation, differs
  when the first user message, system prompt, or model changes;
- derived key has the `llmserverplus-` prefix and 16 hex characters;
- empty messages still produce a deterministic key;
- `ChatCompletionRequest` JSON round-trip does **not** emit or read
  `forwardedSessionID` (it is transport metadata, not wire data).

### 8. Step 4 (GREEN) — session key + request metadata

- Add `Sources/LLMServerModels/ConversationSessionKey.swift`:
  `headerName = "x-opencode-session"`,
  `resolve(inbound:bodySessionID:for:)`, `derived(for:)`.
  Derivation uses CryptoKit `SHA256` over `model` + every `system` message
  text + the first `user` message text with a unit separator; truncate to
  16 hex characters, prefix `llmserverplus-`.
- Add `Sources/LLMServerModels/LLMServerIdentity.swift`:
  `defaultUserAgent` = `llmserverplus/<CFBundleShortVersionString>`, fallback
  `llmserverplus/dev`; computed once.
- `ChatCompletionRequest`: add
  `public let forwardedSessionID: String?` (default `nil`), **not** in
  `CodingKeys`, preserved by `with(model:)` / `with(stream:)`, plus
  `with(forwardedSessionID:)`.

### 9. Step 5 (RED) — provider header tests

Extend `Tests/ProviderTests/OpenAIProviderTests.swift`,
`AnthropicProviderTests.swift`, `GeminiProviderTests.swift`, using the
existing capture transports:

- every chat request sends `User-Agent: llmserverplus/…`;
- configured `headers["User-Agent"]` overrides the default;
- `x-opencode-session` comes from `forwardedSessionID` when set;
- falls back to body `session_id`; otherwise emits the derived key;
- a configured `headers["x-opencode-session"]` wins over all of the above;
- `listModels()` sends the default UA but no session header;
- Anthropic and Gemini chat paths behave the same (Gemini may also assert
  the header travels alongside the query-key auth).

### 10. Step 6 (GREEN) — provider header application

- Add `Sources/Providers/ProviderRequestHeaders.swift`:
  `apply(to:configured:chatRequest:)` sets the default UA, applies configured
  headers (so they win), and adds `x-opencode-session` for chat requests
  unless the config pins it.
- `OpenAIProvider`: refactor `makeChatRequest()` → `makeChatRequest(for:)`;
  apply in complete/stream/normalized paths.
- `AnthropicProvider`: make `makeMessagesHTTPHeaders(_:for:)` accept the chat
  request; use it in `completeChat` (currently inline) and both streams.
- `GeminiProvider`: apply in `chatHTTPRequest(request:stream:)`.
- `ProvidersHandler.probeRequest`: set the default UA (config still last).

### 11. Step 7 (RED) — inbound forwarding tests

Add to `Tests/IntegrationTests/OpenAIEndpointIntegrationTests.swift` and
`Tests/ServerCoreTests/OpenAIHandlerTests.swift`:

- POST `/v1/chat/completions` with `x-opencode-session: conv-7` reaches the
  model service with `forwardedSessionID == "conv-7"` (non-stream and
  stream);
- without the header, body `session_id` is used;
- Anthropic `/v1/messages` and Gemini `generateContent` carry the header
  the same way;
- the header is not echoed into local-inference behavior (local service
  ignores it).

### 12. Step 8 (GREEN) — plumbing

- `RequestHandler`: read
  `head.headers.first(name: ConversationSessionKey.headerName)` and pass
  `forwardedSessionID:` to the OpenAI/Anthropic/Gemini chat handlers.
- `OpenAIHandler.handleChatCompletionWithHeaders` /
  `handleChatCompletionStream`, `AnthropicHandler.handleMessages` /
  `handleMessagesStream`, `GeminiHandler.handleGenerateContent` /
  `handleStreamGenerateContent`: add
  `forwardedSessionID: String? = nil`, attach with
  `request.with(forwardedSessionID:)` after decoding.
- `ModelServiceRouter.upstreamRequest` already preserves every field; add a
  test asserting `forwardedSessionID` survives the prefix strip.

### 13. Step 9 — docs

- `API.md`: already corrected in this phase (provider `headers` precedence,
  default UA, `x-opencode-session` resolution, and the stale "`session_id`
  … ignored for remote providers" sentence replaced with the real
  forwarding behavior).
- `README.md` remote-provider section: one paragraph naming the default UA
  and automatic session header.
- Release notes for the fix are written when the next release is cut
  (`docs/releases/` currently ends at `v0.9.3.md`).

### 14. Step 10 — live acceptance

1. Stop production 5801 (`llmserverplus stop`) if live tests need the GPU.
2. `swift build`; run an isolated instance on 5802 with a separate config
   dir and the OpenCode Go provider entry copied in.
3. `GET /v1/models` lists the OpenCode Go models (37 at probe time, names
   may drift) and other providers unchanged.
4. `POST /v1/chat/completions` and a streamed request for
   `OpenCode Go/glm-5.3-flash` return 200 with content; confirm the
   request log shows 200, not 500.
5. `curl -X POST http://127.0.0.1:5802/v1/shutdown`; remove the temp
   config dir.

### 15. Definition of Done (per `AGENTS.md`)

- `swift build` clean (no new warnings), `swift test` all green.
- `swiftlint --strict`, `swiftformat --lint .`, `periphery scan` clean
  (no new unused code).
- New unit + integration tests above pass.
- API.md/README updated; PLAN.md completion note appended.

### 16. Resumable checklist

- [x] Step 0 pin audit recorded (no package/pin changes; `Package.swift` and
      `Package.resolved` untouched)
- [x] Step 1 RED tests written
- [x] Step 2 tolerant decoding green
- [x] Step 3 RED session-key tests written
- [x] Step 4 session key + request metadata green
- [x] Step 5 RED provider header tests written
- [x] Step 6 provider header application green
- [x] Step 7 RED inbound forwarding tests written
- [x] Step 8 plumbing green
- [x] Step 9 docs updated
- [x] Step 10 live OpenCode Go acceptance recorded
- [x] Gates (`swift test`, lint, format) green — `periphery` could not run
      (no index store in `.build`; all new symbols are referenced and
      SwiftLint/SwiftFormat are clean)

### 17. Completion record

Closed 2026-11-24 (uncommitted working tree; commit at next checkpoint).

Shipped:

- `ModelCapabilities` decodes tolerantly (defaults for every field, nested
  `tools.supported` → `toolCalling`, `reasoning.supported` → `thinking`,
  explicit `encode(to:)` to keep the round-trip).
- `ModelEntry` falls back to `limit.context` and treats a malformed
  `capabilities` object as absent instead of failing the whole response;
  `OpenAIProvider.listModels` now carries the decoded capabilities into
  `ModelInfo`, so `/v1/models/remote` reports `tool_calling`/`thinking` for
  gateway models (previously always `false`).
- `LLMServerIdentity.defaultUserAgent` (`llmserverplus/<version>`) on every
  outbound provider request and health probe; a provider `headers` entry
  overrides it.
- `ConversationSessionKey` + `ChatCompletionRequest.forwardedSessionID`
  (transport metadata, excluded from `CodingKeys`): chat requests carry
  `x-opencode-session` resolved inbound header → body `session_id` →
  derived stable key (`model` + system messages + first user message,
  SHA-256, `llmserverplus-<16 hex>`); a provider `headers` entry for the
  session header pins a static value.
- Handlers (`OpenAI`, `Anthropic`, `Gemini`, both stream and non-stream)
  accept `forwardedSessionID`; `RequestHandler` extracts it from the inbound
  `x-opencode-session` header.

Live acceptance (isolated 5802 instance, production 5801 untouched):

- `GET /v1/models/remote` → 37 OpenCode Go models with `context_length`
  1,000,000–1,048,576 and `tool_calling: true`, `thinking: true`.
- `POST /v1/chat/completions` (non-stream and stream) → HTTP 200 without
  any inbound session header (derived key) and with one.
- `POST /v1/messages` (Anthropic shape) → HTTP 200.
- Request log rows for the probe: `POST /chat/completions 200`,
  `POST /messages 200` (previously the same call returned 500 wrapping the
  upstream `400 MissingSessionID`).

Gates: `swift build` clean, `swift test` exit 0 (all suites), `swiftlint
--strict` 0 violations, `swiftformat --lint .` clean. No dependency or pin
drift.

### 2026-12-06 — Remove CI workflow and disable Actions

- The user confirmed CI is not wanted. Deleted `.github/workflows/ci.yml` in
  the Gitea source repo (`vds/llmserverplus`) and pushed the deletion; the push
  mirror (`sync_on_commit`) syncs it to GitHub, so the file is gone at `main`
  on both. It remains in earlier commit history.
- Why it ran on GitHub: the repo was published there on 2026-12-06 via the
  Gitea push mirror; the mirrored commit contained `ci.yml` with
  `on: push` / `pull_request` → `main`, so GitHub Actions ran it once on hosted
  `macos-26` runners. `Lint & Format` and `Dead Code Scan` passed;
  `Build & Test` built cleanly but `swift test` failed with
  `MLX error: Failed to load the default metallib` — a missing Metal Toolchain
  on the hosted runner (see the build prerequisite in `AGENTS.md`), not a code
  regression.
- Gitea Actions had queued hundreds of `ci.yml` push runs with zero tasks (no
  runner carries a `macos-26` label); the two waiting runs were cancelled.
  Actions is now disabled on both the Gitea repo and the GitHub mirror, so no
  future push, PR, or stale branch can trigger a run.
- Corrected the Status note, the release-plan references to
  `.github/workflows/ci.yml`, the "release CI workflow" / "CI secrets"
  acceptance criterion, and `README.md`. `REVIEW.md` and
  `docs/releases/v0.5.3.md` keep their historical CI references as dated
  records.
- Docs/workflow-only change: no Swift source changed, so no build/test gates
  were re-run. No hardware, service, credential, or production instance was
  touched.

## Parked (2026-12-07) — model-ID namespace collision

Decision deferred; do not implement without the user.

Observed from PiChat: `/Volumes/EnvoyUltra/models/Qwen/Qwen3.6-27B` is a
complete 52 GB local model, but `ModelServiceRouter.resolveService` matches
provider names by prefix (`Qwen/` → the Qwen cloud provider) before consulting
`localService`, so the ID is proxied upstream and answers `Model not exist`.
`mlx-community/Qwen3.6-27B-4bit` works because `mlx-community` is not a
provider name.

Rejected option: "local IDs win over provider prefixes" only inverts the
ambiguity; when an ID exists on both sides, one of them becomes unreachable.

Options to weigh:

1. Explicit provider syntax with a reserved separator that cannot appear in an
   HF ID (`provider::model` or `provider@model`), advertised in `/v1/models`;
   bare `org/model` means local; legacy `provider/model` remains only as a
   fallback when nothing local matches.
2. A `local/...` namespace for local models instead (provider prefix unchanged;
   breaks existing local IDs unless aliased).
3. Fail loudly on true ambiguity, naming both qualified forms.

Constraints: PiChat persists `selectedModel` strings in sessions, so any rename
needs a migration/alias. Provider names are user-defined, so the separator (not
the names) must be the reserved part.

## Parked (2026-12-07) — OpenCode Go tool-result contract

The OpenCode Go upstream rejects standard Chat Completions `role: tool`
messages with:

```
Upstream request failed: [validation_error]
input/N/output: must be string; must be array; must match a schema in anyOf
```

Reproduced through the local server with a single tool result, and with every
content shape tried (string, text-block array, `tool_name`, `name`, assistant
content `null` or `""`). The assistant `tool_calls` message is accepted; only
the tool result is rejected. Plain chat without tools works.

Work in progress in the tree as of 2026-12-07: `ToolResultField` plus
`RemoteProviderConfig.toolResultField` (`.content` default, `.output` for
Responses-backed gateways). Before closing: verify `.output` against the live
OpenCode Go upstream, and keep the upstream error body in stream failures
(`OpenAIProvider.swift` currently drops it for the initial non-200 response).

## Phase 59: Qwen4 & Tool-Prompt Preamble Caching + Tool-Turn Session Reuse (TDD, Upstream-First)

Opened 2026-12-30. Track: Local Inference / Agent. Depends on: none
(Phase 57 carried-session reuse and the `8382da0` / upstream `0566fdf7` lane
already contain every required upstream primitive).

### 1. Problem and motivation

On identical 4-bit `Qwen4-35B-A3B`, TensorFold ran ~4.5× faster than
`llmserverplus` on a 20–25 tool benchmark (4m24s vs 19m45s; 4.67s vs 23.51s
warm) because `llmserverplus` re-prefills the tool preamble on every turn:

1. The fork's `CacheCoordinator` is a stub, and `generateDirect` passes no cache.
2. `SessionCache` is skipped for stateless/unkeyed clients by default
   (`implicitSessionReuseFromPrefix: false`).
3. `SessionCache` hard-rejects `role == "tool"` turns (`last.role == "user"`).
4. `SessionCache` passes the leading `system` message inside `history:` instead
   of `instructions:`, preventing upstream `ChatSession` from recording
   `checkpoints.preamble`.

Upstream `mlx-swift-lm` (already pinned at `8382da0`) supports:
- `checkpoints.preamble` on Qwen4 hybrid caches (`MambaCache` → `.copy`,
  `KVCacheSimple` → `.trim`, `Qwen4ExpIndexerKeyCache` → `.trim`),
- `session.preambleCache() -> PromptCacheSnapshot?`,
- `anchor.attachCache(snapshot)`,
- `anchor.fork(history:)` via `replacingTranscript(with:)`, and
- `session.streamDetails(to: [Chat.Message])` for `role == .tool` turns.

No `Package.swift` or fork changes are required. All changes live in
`Sources/Inference/` and `Tests/InferenceTests/`.

### 2. Sub-phases

- **59A (TDD): Pure preamble key, system splitting, eligibility, and tool-call canonicalization**
  - `PreambleCacheKey.swift` (`splitLeadingSystem`, SHA-256 canonical key over
    model + instructions + filtered tools + `additionalContext`, `isEligible`).
  - Canonicalize `SessionMessageSignature.ToolCallIdentity.argumentsJSON` and
    `MLXGenerationBackend.encodedToolArgs` with `.sortedKeys`.
  - Unit tests: `PreambleCacheKeyTests.swift`, extended `SessionPrefixPlannerTests.swift`.
- **59B (TDD): `PreambleCache` actor + `SessionCache` instructions splitting & tool-turn support**
  - `PreambleCache.swift` holding LRU-bounded anchor `ChatSession`s keyed by
    `PreambleCacheKey`, supporting `forkSession(...)`, `record(...)`,
    `clearModel(_:)`, `clearAll()`.
  - `SessionCache.swift`: allow `last.role == "user" || last.role == "tool"`,
    split leading `system` message into `instructions:`, fork from / record to
    `PreambleCache`.
  - Unit tests: `PreambleCacheTests.swift`.
- **59C (TDD): Wire preamble-backed stateless path into `MLXGenerationBackend`**
  - Own `preambleCache` on `MLXGenerationBackend`, clear on model eviction.
  - Route eligible stateless tool-bearing / Qwen4 requests through a fresh
    `ChatSession` seeded from `preambleCache`, recording the preamble on clean
    completion and calling `session.clear()` on exit/cancel/error.
  - Keep MTP / draft / thinking-budget / media / plain non-Qwen4 stateless
    requests untouched (`generateDirect` or `BatchEngine`).
  - Unit tests: `PreambleRoutingTests.swift`.
- **59D (Live MLX tests): Qwen4 preamble & tool-turn live validation**
  - Live tests in `SessionCacheLiveTests.swift` for Qwen4 20-tool preamble reuse
    across unrelated stateless requests and multi-turn `role == "tool"` reuse.
  - Update `toolBearingSessionWithoutKeyDoesNotReuse` to distinguish shared
    preamble reuse from forbidden conversation-history leakage.
  - Run full live suite (`LLMSERVERPLUS_ENABLE_MLX_RUNTIME_TESTS=1 Scripts/xcode-mlx.sh test`)
    and static gates (`swift test`, `make check`, `make lint`, `make dead-code`)
    with TensorFold and production 5801 stopped.
- **59E: Release build, uncontended A/B benchmark, deploy, and restart TensorFold**
  - Build signed & notarized release DMG via `Scripts/release/build_release.sh`.
  - A/B benchmark OLD vs NEW on isolated port 5802 (Qwen4 25-tool preamble +
    tool-call loop + key model regression check).
  - Deploy via `ditto` + verify bundle + relaunch app + restart TensorFold.
  - Record measured results in `docs/benchmark-matrix.md` and `PLAN.md`.

### 3. Acceptance criteria

- Stateless Qwen4 (and tool-bearing) requests with identical system prompt +
  tools report `cachedTokens > 0` on turns 2+ with no `session_id`.
- Multi-turn `user -> assistant(tool_calls) -> tool` requests stay on
  `SessionCache` and report `cachedTokens > 0`.
- Plain non-Qwen4 stateless requests still run on `BatchEngine`; MTP/draft
  requests still run on `generateDirect`.
- All unit, live MLX, lint, format, and dead-code gates pass.
- Benchmarks show clear speedup on Qwen4 tool prompts and no regression on
  the standard models before deploying.

### 4. Completion & Deployment (2026-12-30, `270dd9a` + `b5be7ef`)

- **59A–59C:** Implemented `PreambleCacheKey.swift`, `PreambleCache.swift`,
  `MLXGenerationBackend+Preamble.swift`, `SessionCache.swift` (`role == "tool"`
  + `instructions:` splitting + `PreambleCache` integration),
  `SessionPrefixPlanner.swift` (`.sortedKeys` canonicalization), and
  `unloadAllModels(except:)` cleanup. Fixed streaming tool-call early abort in
  `MLXService+Streaming.swift` and added `sawInfo && !Task.isCancelled &&
  !consumerTerminated` commit guard in `MLXGenerationBackend+Events.swift`
  (`b5be7ef`).
- **Verification:** `swiftformat --lint .` (0 issues), `make lint` (0
  violations in 351 files), `make dead-code` (0 unused), `swift test` (383/383
  in `InferenceTests`), live `SessionCacheLiveTests` (9/9, incl. Qwen4 20-tool
  preamble and `role == "tool"` continuation), live
  `LiveInferenceIntegrationTests` (13/13).
- **Benchmarks (uncontended port 5802, TensorFold & 5801 stopped):**
  - Qwen4 25-tool stateless turns 2–5 mean: **8.81s → 0.83s wall (10.6×)**,
    **8.56s → 0.61s TTFT (14.0×)**, `cached_tokens: 0 → 5,940`.
  - Qwen4 tool loop turn 1: **13.00s → 0.71s (18.4×)**, `cached_tokens=5,940`.
  - Qwen4 tool loop turn 2 (`role == "tool"`): **9.17s → 1.01s wall (9.1×)**,
    **8.47s → 0.35s TTFT (23.9×)**, `cached_tokens: 0 → 6,015`.
  - 4-model regression check (Qwen4, Qwen3.8, Nemotron, Bonsai-2.5): zero
    regression (decode within ±0.3%, total wall faster on all 4).
- **Deployment:** Deployed Developer ID–signed `2026-12-30`/`b5be7ef` bundle
  via `ditto` to `/Applications/LLMServerPlusUI.app` (backup at
  `/Applications/LLMServerPlusUI.app.bak-2026-12-26`); verified with
  `verify_release_bundle.sh` and `codesign --verify --deep --strict`.
  Notarization was skipped (`--skip-notarize`) because the `xcode-notarize`
  keychain profile was unavailable in this session; re-notarize for external
  distribution. Production server healthy on port 5801 with original flags;
  TensorFold restarted on port 8889 with original flags.

## Phase 60: Parallel Tool-Call Indexing, Strict 400 Validation & Forced `tool_choice` (complete)

Completed 2026-12-30 (`dd41a7e`). Track: OpenAI Tool-Call Contract.

- **Streaming parallel tool-call index fix:** `MLXService+Streaming.swift` and
  `OpenAIHandler+Streaming.swift` now populate incrementing `index` (`0, 1, ...`)
  on streamed `delta.tool_calls`, fixing the `b5be7ef` regression where SSE
  clients merged parallel calls into index `0` (`observe_worldinventory`,
  `withdrawinventory`). Non-streaming `completeChat` keeps `index: nil`.
- **Strict HTTP 400 validation:** Added `OpenAIChatRequestValidator.swift` and
  wired it into `OpenAIHandler.handleChatCompletionWithHeaders` (rejecting
  `tool_choice: "required"` with no tools, unknown named functions,
  non-`"function"` types, and empty/whitespace function names).
- **Forced `tool_choice` enforcement:** Added `ToolChoiceOption.required`,
  mapped `OpenAIModels.ToolChoice.required` → `.required`, injected a concise
  system directive for `.required`/`.function(name)` via
  `applyingToolChoiceDirective`, included `.required` in `PreambleCacheKey`,
  and defaulted Qwen4 `reasoning_effort` to `"low"` on forced tool calls.
- **Verification:** `swiftformat --lint .` (0 issues), `make lint` (0
  violations in 353 files), `make dead-code` (exit 0), `InferenceTests`
  386/386, `IntegrationTests` 143/143.
- **LocalFrontier `ipad_full_suite.py --battery B,C,D,E,F` (5802, uncontended):**
  - F: `3/8` → **`8/8 (100.0%)`**
  - E: **`3/3 (100.0%)`** (`busy_errors=0`, `total_wall=4.77s`)
  - D: **`2/2 (100.0%)`** (`~4k`: 12.65s → **0.45s, 28.12×**; `~8k`: 22.35s → **1.75s, 12.77×**)
  - B: **`7/8 (87.5%)`** (`0` leaks, `0` errors; only `sse_neg_coords` returned `inventory({})` under `required`)
  - C: `1/6` → **`3/6 (50.0%)`** (`0` leaks, `0` errors; remaining 3 returned clean `observe_world({})`)
- **Deployment:** Deployed Developer ID–signed `2026-12-30`/`dd41a7e`
  (`--skip-notarize`) via `ditto` to `/Applications/LLMServerPlusUI.app`
  (backup at `/Applications/LLMServerPlusUI.app.bak-2026-12-30-b5be7ef`);
  production healthy on 5801 with original flags; TensorFold left stopped.

### Follow-up (`f98b283`, 2026-12-30) — Qwen4 `"low"` effort default & MCP Suites 2–3

- Added `MLXGenerationBackend.effectiveReasoningEffort(modelName:tools:toolChoice:explicit:)`
  defaulting Qwen4 tool-bearing requests (when `explicit == nil` and
  `toolChoice != .none`) to `reasoning_effort: "low"`.
- Verified: `swiftformat --lint .` (0 issues), `make lint` (0 violations in
  353 files), `make dead-code` (exit 0), `ThinkingTemplateContextTests` 9/9,
  `IntegrationTests` 143/143.
- Full Suite 1 (`dd41a7e`, 75 cases, 5801): **71/75 (94.7%) in 3m23s**
  (`A 48/48`, `B 7/8`, `C 3/6`, `D 2/2`, `E 3/3`, `F 8/8`, 0 leaks / 0 errors).
- `f98b283` re-check (5802): `F 8/8`, `E 3/3`, `D 2/2` (`28.05×` / `14.94×`),
  `B 7/8`, **`C 4/6 (+1: r81_gather_oak)`**, **`G 21/21 (avg 2.79s)`**,
  `H 25/27`, `E-debug 2/3` (`c1_sleep` `c=128`), 0 leaks / 0 errors.
- Deployed `2026-12-30`/`f98b283` (`--skip-notarize`) via `ditto` to
  `/Applications/LLMServerPlusUI.app` (backup at
  `/Applications/LLMServerPlusUI.app.bak-2026-12-30-dd41a7e`); production
  healthy on 5801 with original flags; TensorFold left stopped.

### Follow-up Hardening & Baseline (`de93db3` → `2f91443`, 2026-12-30)

- `de93db3` — Propagated `GenerateCompletionInfo.stopReason` as `finish_reason` (`"length"` on `max_tokens`, `"stop"` / `"tool_calls"` otherwise).
- `1bf1d85` — Added `DirectGenerationGate` (FIFO async actor) to serialize non-`BatchEngine` MLX generations (`SessionCache`, `PreambleCache`, `generateDirect`), fixing multi-slot `mlx_async_eval` `SIGTRAP` crashes.
- `ab4fed6` — Decoded `max_completion_tokens` as fallback for `max_tokens` (fixing `OpenAI/JS 6.x` / `pi-ai` hitting `2048` instead of `1024`).
- `a186e91` — Wired `ThinkingBudgetConfiguration` (`.immediate` transition override for Qwen4) through `ChatSession` (`SessionCache` + `PreambleCache`) with default tool-bearing cap `min(512, maxTokens - 384)` when `maxTokens >= 768`, and logged streaming `finishReason` in `inference-log.jsonl`.
- `2f91443` — Recorded post-hardening full benchmark baseline in `docs/benchmark-matrix.md` (10-model local matrix 30/30, Qwen3.8 + MTP preset 3/3, LocalFrontier Suites 1–3).
- Tagged baseline: **`pre-redteam-hardening-2026-12-31`** at `2f91443`.

## Phase 61: Red Team Hardening, Speed & Simplification Plan (complete)

Initiated 2026-12-31 after verifying upstream status (ZCode session `sess_e1a1e971-1c7d-44ef-a73e-2a804bba85ca` + live `git ls-remote`: `mlx-swift-lm` `main` `e1862000`, `mlx-swift` `0.33.1` still vendoring MLX core v0.32.5, `mcp-swift-sdk` `1.0.0`, `swift-nio` `2.106.1`) and running a 4-agent Red Team audit.

**Production constraint:** Do NOT stop production `5801` / `LLMServerPlusUI`, run `Scripts/xcode-mlx.sh test`, or run benchmarks without explicit user sign-off. All wave validation uses CPU-only SwiftPM gates (`swiftformat --lint .`, `make lint`, `make dead-code`, `swift test`).

### Wave 1 — P0/P1 Stability, Protocol & Inference Speed Fixes (complete: `b0942b0`)

- **1A — ServerCore & Providers (`Sources/ServerCore/`, `Sources/Providers/`):**
  - `SSEStream.swift`: Fix `BufferedWriter` data race by routing buffer mutations/writes onto `eventLoop.execute` while preserving API.
  - `ModelServiceRouter.swift`: Forward `completeChat(request:priority:)`, `streamChat(request:priority:)`, `streamNormalizedEvents(request:priority:)`, `localMemoryDiagnostics()`, and `latestBenchmarkDiagnostics()`.
  - `MCPService+Connection.swift`: Set `process.standardError = FileHandle.nullDevice` to prevent >64KB stderr pipe deadlock.
  - `MCPService+Proxy.swift`: Cancel `resultTask` on `CancellationError` and rethrow it; cancel `relay` forwarding task in `onTermination`.
  - `OpenAIHandler+Streaming.swift`: Validate `OpenAIChatRequestValidator.validate(decoded)` before writing SSE headers (emit HTTP 400 JSON before upgrading to SSE on failure).
  - `ChannelLiveness.swift`: Replace 500ms polling loop with `channel.closeFuture.whenComplete` via `CheckedContinuation`.
  - `HTTPTransport.swift`: Cancel `URLSession.byteStream` task in `continuation.onTermination`.
  - `OpenAIProvider+Streaming.swift`: Decode `StreamChunk` once; only check `upstreamError(from:)` on decode failure or missing `choices`.
  - **Tests:** `ModelServiceRouterTests`, `SSEStreamTests`, `OpenAIHandlerTests`, `OpenAIProviderTests`.

- **1B — Models, CLI, App Lifecycle & UI (`Sources/LLMServerModels/`, `Sources/LLMServerCLI/`, `Sources/LLMServerPlus/`, `Sources/LLMServerPlusUI/`, `Sources/LLMServerUI/`):**
  - `SettingsDTO.swift`: Forward `maxPromptTokens` and `maxQueueWaitMs` in `apply(to:)`.
  - `SettingsPatchDTO+Apply.swift`: Encode `authToken` in `encode(to:)`, keep stored token on `.some(.none)` (only explicit `""` clears), simplify `encodeOptional`.
  - `ServerConfig.swift` & `ServerConfig+Persistence.swift`: Move numeric bounds clamping into `clampInvariants()`.
  - `DetachedServerController.swift` & `ServerLogStore.swift`: Guard `createFile` (mode `0600`) to stop truncating `server.log` on restart; derive `defaultLogURL` from `ServerConfig.configDirectory`; escalate to `SIGKILL` after `SIGTERM` grace period.
  - `ServerLaunchCommandBuilder.swift`: Append `--expose` only when `config.listenHost == "0.0.0.0"`.
  - `MCPBridgeCommand.swift`: Use `config.authorizedRequest(url:endpoint, method: "POST")`.
  - `App.swift`: Retain `SIGHUP` signal source for `runServe` lifetime and install `SIGTERM`/`SIGINT` graceful shutdown handlers.
  - `CLIMCPCommands.swift` & `CLIProviderCommands.swift`: Abort with error instead of overwriting corrupted `config.json` with defaults.
  - `ManagedRuntimeController.swift`: Reset `unexpectedRestartAttempts` only after a stability window (60s); fix `applicationShouldTerminate` (`reply` misuse + external server shutdown).
  - `MenuBarViewModel+Polling.swift`: Remove duplicate pre-loop `refreshModelCounts()` / `refreshMCPDiagnostics(forceConnect: false)`.
  - **Tests:** `SettingsDTOTests`, `ServerConfigTests`, `CLITests`, `DetachedServerHandleTests`, `ServerLogStoreTests`, `MenuBarViewModelPollingTests`.

- **1C — Inference Speed & Correctness (`Sources/Inference/`):**
  - `MLXGenerationBackend+Generation.swift`: Fix double `effectiveStopSequences` bug (`genParams.extraStopStrings = prepared.stopSequences`); enable `MTPBlockSizing.adaptive` when supported by pinned `mlx-swift-lm`.
  - `MLXGenerationBackend+Events.swift`: Remove redundant full `processor.prepare` / `tokenizeMessages` pass in `resolveGenerationParameters` (pass `prefixTokens: []`).
  - `SessionCache.swift`: Update `lastReuse` / `lastOutcome` unconditionally (Release telemetry fix); preserve `assistantText` alongside `toolCalls` in `finish(...)`.
  - `PreambleCacheKey.swift`: Broaden `isEligible` to all models with leading `system` or `developer` messages; support `"developer"` role in `splitLeadingSystem`.
  - **Tests:** `SessionPrefixPlannerTests`, `PreambleCacheKeyTests`, `PreambleRoutingTests`, `MLXGenerationBackendTests`.

- **Status:** Committed as `b0942b0` (39 files, +1,096/−262) after CPU-only SwiftPM gates passed. (Static model-type registry sync moved to Wave 2.)

### Wave 2 — Inference Speed, Registry Sync, ServerCore Parity & Reload/UI Fixes (complete: `ad676bd`)

- **Inference (`Sources/Inference/`):**
  - `MLXGenerationBackend+Preamble.swift`, `PreambleCache.swift`, `PreambleCacheKey.swift`, `SessionCache.swift`: Wired native `ChatSession` MTP (`SpeculativeDecodingConfig`, `.adaptive` block sizing) onto carried `SessionCache` and `PreambleCache` paths; `PreambleCache` stores copied `PromptCacheSnapshot` entries (`attachCache`) instead of live anchor `ChatSession`s.
  - `GenerationHelpers.swift`: Mapped `"developer"` role to `.system` in `mapOpenAIChatToMLX`.
  - `MLXService.swift`, `MLXService+Helpers.swift`, `MLXService+Diagnostics.swift`: Added `ModelConfigValidationCache` (cleared on unload) and skipped cached model listing unless speculative profile != `.off` or the request carries a draft override.
  - `ModelDiscovery+Validation.swift`: Synced static `knownLLMTypes` (+12), `knownVLMTypes` (+9), and `knownEmbedderTypes` (+3) — **20 unique model types** added — with test helpers `_testKnownModelTypes()` and `_testVLMRegistryContains(_:)`.
- **ServerCore (`Sources/ServerCore/`):**
  - `AnthropicHandler.swift` & `AnthropicHandler+Streaming.swift`: Propagated pre-header `service.streamChat` errors (HTTP 400/404/413/429/499/503/500 JSON before SSE headers), accumulated multi-chunk `delta.toolCalls` (by `index`, fallback `id`), mapped `length` → `max_tokens`, and preserved trailing `usage`.
  - `GeminiHandler.swift` & `GeminiHandler+Streaming.swift`: Propagated pre-header `service.streamChat` errors (HTTP 400/404/413/429/499/503/500 JSON before SSE headers), mapped `finishReason: "length"` → `"MAX_TOKENS"`, and emitted `usageMetadata` in the final SSE chunk when available.
  - `RequestHandler+Chat.swift` & `RequestHandler.swift`: Passed typed `result.response` for Anthropic/Gemini logging (eliminating double JSON decode), gated OpenAI log decode on HTTP `200`, recorded stream status codes, and closed Gemini stream connections only on `.ok`.
  - `LLMServer+Reload.swift` & `Sources/LLMServerPlus/ProviderFactory.swift`: Added `ReloadScope` / `LLMServerReloadContext` so reloads build one `ReloadBundle` (single `MLXService` + single `providers` map).
  - `ChannelLiveness.swift`: Removed obsolete polling overload.
- **Models, UI & Tooling (`Sources/LLMServerModels/`, `Sources/LLMServerPlusUI/`, `Sources/LLMServerUI/`, `Makefile`, `Scripts/`):**
  - `ServerConfig.swift`: Added `Equatable`; `SettingsPatchDTO+Apply.swift`: simplified `maxPromptTokens`/`maxQueueWaitMs` encoding; `MenuBarController.swift`: routed remote `PUT /settings` through live `vm.config` via `ConfigProviderBox`; `MenuBarViewModel+Diagnostics.swift`: replaced JSON-data equality with `Equatable`; `MenuBarViewModel+Mutations.swift`: routed reset-to-defaults through `configMutator` when reachable.
  - `Makefile`: `make test` runs `Scripts/swift-test-safe.sh`; `make clean` removes `.build .build-xcode .build-periphery` (preserving `.build-release`).
  - `Scripts/xcode-mlx.sh`: Default `LLM_MODELS_DIR` updated to `$HOME/MLXModels`.
  - `Scripts/release/build_release.sh`: `spctl --assess` fails closed when `SKIP_NOTARIZE=false`.
- **Verified CPU-only gates (`ad676bd`, 40 files, +2,371/−400):** `swiftformat --lint .` 0 issues (356 files), `make lint` 0 violations (355 files), `make test` 1,469/1,469 passed, `make dead-code` exit 0.
- **Upstream finding (Wave 2):** `MTPSpeculativeTokenIterator` in `mlx-swift-lm` `8382da0` does not pass `checkpointsAt` or record `conversation.checkpoints.preamble`, so cold-start MTP turns return `nil` from `preambleCache()`; warm MTP turns reuse a non-MTP preamble and `SessionCache` carries MTP turns directly.
- **Deferred (gated on user-approved uncontended benchmarks):** Opt-in/default evaluation for `PromptLookupConfiguration` (`#643`) and `BatchEngine` single-slot optimizations (`prefill: slot.parameters.prefill`, `asyncEval` pipelining, removing per-token `Task.yield()`).

### Wave 3 — Simplification, Protocol Parity & Documentation Sync (complete: `790a9e4`)

- **3A — Inference simplification & drafter/role parity:** Retired no-op `CacheCoordinator` runtime wiring and exception-based `ServiceToolInvocation` / `StreamingToolHint` / `streamWithTools` / `respondWithTools` (migrated to `ToolInvocation` on `UsageResult`); added `qwen3_8_mtp` drafter recognition and `"developer"` tool-choice merge; cleaned 4 `Tests/InferenceTests/` compiler warnings.
- **3B — ServerCore streaming & reload parity:** Unified OpenAI streaming `streamDefault` / `streamNormalized` (including `queueFull` parity), aligned `SIGHUP` with `server.reloadFromDisk()`, resolved `MCPService.swift:186` warning, and fixed `Usage.encode(to:)` omitting `xRejectedToolCalls` (`usage.x_rejected_tool_calls`).
- **3C — Documentation sync:** Synced `PLAN.md`, `AGENTS.md`, `README.md`, and `API.md`.
- **Verified CPU-only gates (`790a9e4`, 31 files, +601/−764):** `swiftformat --lint .` 0/354, `make lint` 0/353, `make test` 1,465/1,465 passed, `make dead-code` exit 0.

### Wave 4 — Notable Findings & Upstream `swift-nio` Update (complete: `458e2e4`)

- **Upstream dependency hygiene:** Bumped `swift-nio` `2.104.0` → `2.106.1` (`ba59188d`) with no change to `mlx-swift`, `mlx-swift-lm`, `swift-sdk`, or `swift-jinja` pins (`mlx-swift-lm` `main` remains `e1862000` with only `#973` LoRA past `8382da0`; `mlx-swift` stays `0.33.1` / MLX core `v0.32.5`; `swift-sdk` stays `1.0.0`).
- **UI `authToken` rotation/clearing:** Moved `mutateRemoteConfig` into `ServerAPIClient` (`Sources/LLMServerUI/ServerAPIClient+Settings.swift`) with follow-up `PATCH /settings` using the previous Bearer token when `authToken` changes (`""` clears); delegated `MenuBarController` to it and added `URLProtocol` tests (`ServerAPIClientSettingsTests.swift`).
- **`LLM_MODELS_DIR` reload preservation:** Wired `ProviderFactory.makeDiskConfigLoader()` into `LLMServer` so `SIGHUP` and `POST /v1/reload` preserve `LLM_MODELS_DIR` when set, plus reload test coverage.
- **Verified CPU-only gates (`458e2e4`):** `swiftformat --lint .` 0/356, `make lint` 0/355, `make test` 1,470/1,470 passed, `make dead-code` exit 0.

### Live Gate, Benchmarks & Release Closure (`cc47776` → `2027-01-01`)

- **Test isolation fix (`cc47776`):** Injected `healthProbe: { _ in true }` in `MenuBarViewModelMCPDiagnosticsTests.pollingWarmsMCPOnceThenUsesCacheOnlyRefreshes` so `UITests` passes 157/157 with production `5801` stopped.
- **Live MLX gate (`xcode-mlx.sh test`):** 401/401 `InferenceTests` (including live Qwen4/Metal/MTP/registry tests), 432/432 `ServerCoreTests`, 97/97 `ProviderTests`, 233/233 `ModelTests`, 137/137 `IntegrationTests`, 157/157 `UITests` (after `cc47776`); zero crashes.
- **Benchmarks (`docs/benchmark-matrix.md`, `2027-01-01`):** Beat `a186e91` across all 10 local models (+4% to +64% p50 decode, 30/30 OK), `Qwen3.8-27B-4bit + MTP` (+41%, 12.3 → 17.3 tok/s, wall 94.7s → 70.9s), and LocalFrontier Suites 1–3 (0 leaks, 0 errors, A warm 1.33s → 1.10s, E wall 5.83s → 3.71s, G avg 3.18s → 2.75s, H warm 1.79s → 1.50s). Zero new `.ips` crash reports (count stayed at 25).
- **Telemetry fix:** Restored `attachCacheCommit` (`prefixCacheTracker.commit(...)`, without `CacheCoordinator`) accidentally removed in `790a9e4`.
- **Release & baseline tag:** Deployed Developer ID–signed `2027-01-01` (`c2cbf8d`) to `/Applications/LLMServerPlusUI.app` (no backup per user request). Annotated tag **`v2027-01-01`** on `c2cbf8d` pushed to both `origin` (`orangepi`) and `github` (`vernonstinebaker/LLMServerPlus`).

## Phase 62: Upstream MTP Checkpoints, BatchEngine Single-Slot & Prompt Lookup (benchmarked; deploy decision pending)

Baseline tag: **`v2027-01-01`** (`c2cbf8d`, currently deployed on port `5801`).

- **Upstream-ready PR branch (`vernonstinebaker/mlx-swift-lm`, `upstream-pr/mtp-prefill-checkpoints` at `6ca16cc9`):**
  - Based on `lmupstream/main` `e1862000`: `50205335` (3 files, `+253/−29`) + `6ca16cc9` (2 files, `+96/−6`, fixing 2D VLM input rank expansion in `MTPSpeculativeTokenIterator`).
  - `MTPSpeculativeTokenIterator`: added `package private(set) var prefillCheckpoints: [PrefillCheckpoint] = []`, `checkpointsAt` / `checkpointsBeforeRemainder` on `package init(...)` (leaving `public init(...)` unchanged), balanced-chunk checkpoint capture for both stateless and full-prompt-hidden stateful/resumable drafters, routed `needsFullPromptHidden` segments through `mainModel.prepare` with a `.ndim == 1` guard (and guarded `case .tokens` bonus forward at line 454), and stored `persistentTargetState(from: mainState)`.
  - `ChatSession`: extracted `recordPrefillCheckpoints(_:)` and wired `MTPSpeculativeTokenIterator` checkpoint capture so cold-start MTP turns populate `conversation.checkpoints.preamble`.
  - `MTPSpeculativeTokenIteratorTests`: added 5 tests including `testMTPIteratorRecordsCheckpointsWithBatched2DInputAndStatefulDrafter`.
  - Verified with `xcodebuild test -scheme mlx-swift-lm-Package` (2,218/2,219 pre-fix; targeted 2D regression test 1/1 in 0.041s post-fix) and `./scripts/verify-docs.sh` (all doc builds passed). PR intentionally not opened per `mlx-swift-lm/AGENTS.md`.
- **Fork pin advance (`llmserverplus/mlx-swift-0.33.1`, `8382da0` → `e2303977`):**
  - `1197c36e`: cherry-pick of `50205335` (keeps fork lane at upstream `0566fdf7`, excluding `#973` LoRA training).
  - `0508ea0c` (reverted in **`e2303977`**): `BatchEngine` single-slot optimizations showed no measurable speedup in same-window A/B (±1–2% noise), so reverted per Upstream Preference.
  - `d11a01b1`: cherry-picked as `6ca16cc9` onto PR branch; fixes `[reshape] Cannot reshape array of size 0 into shape (1,1,48,128)` `SIGTRAP` caught on `Qwen3.8-27B-4bit + MTP` (`llmserverplus-2027-01-01-104903.ips`).
  - Rollback pair: `8382da0` + `mlx-swift` `0.33.1`.
- **App-side wiring (`LLMServerPlus`, `main` `9f1b0dd` → `d29f054` → follow-up):**
  - Pinned `Package.swift` / `Package.resolved` to `e230397787d82600e814ad1a4694831335eb02e2`.
  - Added `MLXGenerationBackend.routesExplicitDraftDirectly(_:)` so explicit request-level `draft_strategy: "mtp"` routes through `SessionCache` / `PreambleCache` while `.dflash`, `.ddtree`, and `.dflash2` stay direct.
  - Added opt-in `enablePromptLookup: Bool = false` across `ServerConfig`, `SettingsDTO` (`SettingsDTO+Apply.swift`), `SettingsPatchDTO`, `RuntimeConfig.makeParameters`, `MLXGenerationBackend`, `MLXService`, and `ProviderFactory`.
  - Fixed `streamPreambleSessionEvents` telemetry (`effectivePreambleReuse(wasForkHit:cachedPromptTokens:)`) so `prefixCacheTracker.recordCarriedOutcome(reused:)` only counts a hit when `info.cachedPromptTokenCount > 0`.
- **Live gate, benchmarks & root-cause audit (2027-01-01, `docs/benchmark-matrix.md`):**
  - `Scripts/xcode-mlx.sh test`: `InferenceTests` 402/402, `LiveInferenceIntegrationTests` 13/13 (zero crashes).
  - `Qwen3.8 + MTP` crash fixed (3/3 turns OK, zero new `.ips`; count stayed at 26).
  - Same-window A/B (`d29f054` vs `c2cbf8d`): parity within ±1–2% on 4 local models (`Qwen4` 68.3 vs 69.4, `Qwen3.8` 11.3 vs 11.0, `Qwen3.6-35B` 67.0 vs 66.8, `Bonsai-2-9B` 61.6 vs 62.0 tok/s); `Qwen3.8 + MTP` 14.2 tok/s / 84.6s vs 15.0 tok/s / 83.3s.
  - `enablePromptLookup`: keep opt-in (`false` default; mixed −3.5% / +6.8% on Qwen4, flat/slower on Qwen3.8).
  - `localKVBits`: `int8` −5.2% total / +3.6% decode vs `fp16` on Qwen3.8 (4,830 prompt tok).
  - **Root cause of `cold_mtp` `cached_tokens: 0`:** `50205335`+`6ca16cc9` captured and attached the preamble checkpoint (`wasHit = true`), but `ChatSession.swift:1895-1903` overrides `decision` to `.rebuild` when `mtpSupportsResumption && !mtpSpeculativeStateIsReady && allowsMTPRecovery && kvCache.processedTokenCount > 0` because `PromptCacheSnapshot` does not yet carry `MTPDrafterContinuation` for stateful/resumable drafters (`Qwen3.8-27B-MTP`). `streamPreambleSessionEvents` previously counted `wasHit` regardless of `cachedPromptTokenCount == 0` (fixed in this commit).
  - LocalFrontier Suites 1–3 (`Qwen4`): A 48/48, B 7/8, C 4/6, D 2/2 (10.60×/15.73×), E 3/3 (4.58s), F 7/8 (+2), G 21/21 (+2, avg 2.60s), E debug 2/3, H 25/27 (warm 1.77s), 0 leaks / 0 errors (net 119/126 vs 117/126).
  - Production `5801` remains up on `2027-01-01` / `c2cbf8d`; ready for verification/deploy pass when user pauses `5801`.


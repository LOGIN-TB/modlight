# spec/: what every Modlight implementation must agree on

Modlight implements the same rules more than once: in Swift inside the Mac app (local mode), in
Node in the server container, and later in C# for Windows. This folder holds those rules in a
language-neutral form, so that every implementation can be checked against one source instead of
against each other.

| Path | Contents | Status |
|---|---|---|
| `cases/scheduler.json` | When a pod starts, stops or is left alone (window, idle, runtime ceiling, spend limits, pause, manual start). 49 cases. | Recorded from the RunPod Launcher tests; Swift and the server pass them |
| `cases/scheduler-modlight.json` | "Läuft bis" (`run-until`), wake refused at a spend limit (`admitWake`), the schedule (`scheduleWindow`: start ahead, always on, held after a stop, retries). 35 cases. | Swift and the server |
| `cases/capacity.json` | VRAM need, context and concurrency per card, card support for FP8/NVFP4. 91 cases. | Swift and the server |
| `cases/gpu-suggest.json` | Which cards are offered for a model, best first per goal, under each hosting policy. | Recorded from Swift (0.3.2); Swift and the server |
| `cases/pod-plan.json` | The pod request (image, env, disks, command), the order of cards tried, the image a stopped pod resumes with. | Recorded from Swift; Swift and the server |
| `cases/engines.json` | Strata and Basalt (since 0.19): which models and cards get them, the pod request, when a stopped pod is replaced. 15 cases. | Swift and the server |
| `cases/hosting.json` | Regions, Secure Cloud, placement check, data centers to request, storage prices. | Recorded from Swift; Swift and the server |
| `cases/gateway.json` | System entries rewritten for the Messages API, error status and codes, the served-name rule, the engine-log summary, whether a dead engine was the machine's fault. | Recorded from Swift; Swift and the server |
| `cases/anthropic-bridge.json` | Anthropic Messages ⇄ Chat Completions for per-token providers without `/messages` (Venice): the request, the response, the stream events, errors, the `count_tokens` estimate. 41 cases. | Written by hand (0.11.0); Swift and the server |
| `cases/kv-profile.json`, `cases/gguf.json` | KV cache per token from `config.json` or a GGUF header; GGUF quantisations. | Planning, done in the app only (`status: swift`) |
| `cases/telemetry.json` | What the pod's watchdog reads from `nvidia-smi` and the engine's `/metrics` (requests, KV cache, token rates). | Parsed in the pod only (`status: pod`), run by `tools/test_watchdog.py`; the app and the server store and show the result |
| `cases/api-provider.json` | API providers (Venice, since 0.11): catalog entry → offer, cost of a request from its usage, the request rewrite, paths a provider serves, provider errors, the account, which Hetzner price list counts. 71 cases. | Swift and the server |
| `cases/codex-models.json` | The model list in Codex's own format (since 0.20), which Codex shows under `/model`. 2 cases. | Swift and the server |
| `cases/feedback.json` | What is taken out of messages before they go into the diagnostics for feedback (addresses, keys, given names). 10 cases. | Written by hand (0.16.0); Swift and the server |
| `fixtures/catalog.json` | A RunPod GPU catalog the card cases are computed against. | |
| `fixtures/venice-models.json` | Five entries of Venice's text catalog, recorded from `GET /models?type=text` on 2026-11-26. | |
| `data/gpus.json` | Memory bandwidth per card for the speed estimate. | Swift bundles a byte-identical copy (tested) |
| `data/engines.json` | Strata and Basalt: pinned versions, the models and cards they serve. | The server reads it; Swift bundles a byte-identical copy (tested) |
| `data/codex-instructions.md` | The instructions Codex uses for models it does not know, unchanged from `codex-rs/models-manager/prompt.md` of openai/codex 0.180.0 (© OpenAI, Apache License 2.0). Codex requires them for every model in a list. | The server reads it; Swift bundles a byte-identical copy (tested) |
| `data/regions.json` | Region prefixes and RunPod storage prices. | The server reads it; Swift's constants are tested against it |
| `data/hetzner-models.json` | Hetzner's models and prices. Published at `https://modlight.ai/data/hetzner-models.json`, see below. | Swift bundles a byte-identical copy (tested), the server image contains it; both prefer the published one |
| `pod/boot.sh`, `pod/watchdog.py` | The pod's start script and dead-man switch. | The server sends these; Swift bundles byte-identical copies (tested) |
| `schema/model.json` | The model both sides store (JSON Schema). | Generated from `server/src/model.ts` |
| `openapi.json` | The server's gateway and control API. | Generated from the server; CI fails when stale |
| `help/` | Help pages as Markdown, de and en, with screenshots. | Bundled into the Mac app |

## A new Hetzner model or price

Installed apps and servers read the published list within a day, so no release is needed:

1. Change `data/hetzner-models.json` (prices from hetzner.com/ai/inference-api) and set `pricedAt` to
   today. Copy it to `apps/mac/ModlightEngine/Sources/ModlightEngine/Resources/`.
2. After the merge, deploy the website (`modlight-cloud`, `website/scripts/deploy.sh`), which copies it.

A list that does not parse, has an entry without a price above 0, or is older than the one an app was
shipped with is ignored (`hetznerPriceList` in `cases/api-provider.json`). The fields of an entry may
only be added to: older apps read the same file. The portal compares the list with what Hetzner serves
once a day and mails the admins about new and missing models. It cannot see a changed price, because
Hetzner's API does not name prices.

## Rules for cases

- One case = `{id, title, function, input, expected}`. An optional `status` lists the implementations
  that already pass a new rule (e.g. `"swift"`). Every test runner runs every case anyway.
- Run the Swift side with `swift test` in `apps/mac/ModlightEngine`, the server with `npm test` in
  `server/`. Cases recorded from Swift come from `SpecRecorder.swift` (`MODLIGHT_RECORD_SPEC=1`), run
  once per rule; after that the expected values are the contract.
- Times are ISO 8601 in UTC. Weekdays are 0 = Sunday … 6 = Saturday. Money is USD as a number.
- Never edit an `expected` value to make an implementation pass. If a rule changes, the change
  goes here first, with the reason in `title`, and every implementation follows.
- `title` explains *why* the rule exists. Several come from incidents observed on real pods.

## Open questions

- A pod stuck in `STARTING`/`PROVISIONING` is only ever stopped by a spend limit; neither the
  runtime ceiling nor "Läuft bis" applies to it (inherited from RunPod Launcher). A boot that never
  finishes can therefore bill until the limit. Needs a rule and cases before milestone 1 ships.

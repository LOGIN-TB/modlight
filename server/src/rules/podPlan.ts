import { readFileSync } from 'node:fs'
import { type GPUChoice, type HostingPolicy, type InferenceEngine, type ModlightModel, type OtherCards, type PricedChoice, ANYWHERE } from '../model.ts'
import type { CreatePodRequest, GPUType } from '../runpod/types.ts'
import { pricePerHour } from '../runpod/types.ts'
import { sameChoice } from '../runpod/types.ts'
import { specPath } from '../spec.ts'
import { options } from './gpuSuggestion.ts'
import { downloadBytes, engineEntry, engineModel, engineOf, isExperimental } from './engines.ts'
import { clouds, StoragePricing } from './hosting.ts'

// The pod Modlight asks RunPod for: a stock engine image, Modlight's start script (spec/pod/boot.sh)
// as the command, the dead-man switch (spec/pod/watchdog.py) beside the engine, optionally a kept
// disk. Port of PodPlan.swift; held to spec/cases/pod-plan.json.

/** Pinned; v0.28.0 is the version Modlight was measured with. Needs CUDA 13.0 hosts. */
export const VLLM_IMAGE = 'vllm/vllm-openai:v0.28.0'
const LLAMA_IMAGE_FAMILY = 'ghcr.io/ggml-org/llama.cpp:full-cuda12-'
/** `full` carries the Python the watchdog needs. Needs CUDA 12.8 hosts. b13043 is the first build
 * measured with Qwen4; before another one, look at llama.cpp issue 34920 (see PodPlan.swift). */
export const LLAMA_IMAGE = `${LLAMA_IMAGE_FAMILY}b13043`
export const ENGINE_PORT = 8000
export const WATCHDOG_PORT = 8001
/** Extra time past "Läuft bis" before the pod's own deadline fires. */
export const DEADLINE_GRACE_MS = 10 * 60_000

export const imageFor = (engine: InferenceEngine): string => engineEntry(engine)?.image ?? (engine === 'vllm' ? VLLM_IMAGE : LLAMA_IMAGE)
export const minCudaVersion = (engine: InferenceEngine): string =>
  engineEntry(engine)?.minCudaVersion ?? (engine === 'vllm' ? '13.0' : '12.8')
/** What boot.sh calls the engine. */
export const bootName = (engine: InferenceEngine): string => (engine === 'llamaCpp' ? 'llamacpp' : engine)
/** Where a kept disk is mounted. Strata and Basalt keep everything under /data. */
const mountPath = (engine: InferenceEngine): string => (isExperimental(engine) ? '/data' : '/workspace')

const script = (name: string): string => readFileSync(specPath(`pod/${name}`)).toString('base64')
export const POD_SCRIPTS = { watchdog: script('watchdog.py'), boot: script('boot.sh') }

/** A stopped pod also keeps its engine image. This version's llama.cpp when the pod has another build
 * of the same image (same CUDA on the host); null when nothing changes. */
export function freshenedImage(image: string | null | undefined): string | null {
  return image?.startsWith(LLAMA_IMAGE_FAMILY) && image !== LLAMA_IMAGE ? LLAMA_IMAGE : null
}

export interface RequestOptions {
  podKey: string
  huggingFaceToken: string | null
  runUntil: Date | null
  heartbeatMinutes: number
  dataCenterIds?: string[] | null
  /** `modlight-` on the Mac, `modlight-srv-` on the server, so pods are told apart at RunPod. */
  namePrefix?: string
}

/** A stopped pod resumes with the environment it was created with; before a resume it gets this
 * version's start script, watchdog and the new deadline. Null when nothing changes. */
export function freshenedEnv(env: Record<string, string>, runUntil: Date | null): Record<string, string> | null {
  if (env.MODLIGHT_API_KEY === undefined) return null
  const fresh: Record<string, string> = { ...env, MODLIGHT_WATCHDOG_B64: POD_SCRIPTS.watchdog, MODLIGHT_BOOT_B64: POD_SCRIPTS.boot }
  if (runUntil) fresh.MODLIGHT_DEADLINE = String(Math.trunc((runUntil.getTime() + DEADLINE_GRACE_MS) / 1000))
  else delete fresh.MODLIGHT_DEADLINE
  const same = Object.keys(fresh).length === Object.keys(env).length && Object.entries(fresh).every(([k, v]) => env[k] === v)
  return same ? null : fresh
}

export function request(model: ModlightModel, o: RequestOptions): CreatePodRequest {
  const engine = engineOf(model)
  const cards = model.preferredGPU?.count ?? 1
  const env: Record<string, string> = {
    MODLIGHT_MODEL: model.repoId,
    MODLIGHT_SERVED_NAME: model.name,
    MODLIGHT_API_KEY: o.podKey,
    MODLIGHT_MAX_LEN: String(model.contextTokens),
    MODLIGHT_MAX_SEQS: String(Math.max(4, model.concurrency * 2)),
    MODLIGHT_HEARTBEAT_MINUTES: String(o.heartbeatMinutes),
    MODLIGHT_WATCHDOG_B64: POD_SCRIPTS.watchdog,
    MODLIGHT_BOOT_B64: POD_SCRIPTS.boot,
    MODLIGHT_TP: String(cards),
    MODLIGHT_ENGINE: bootName(engine),
    HF_XET_HIGH_PERFORMANCE: '1',
  }
  if (model.keepDisk && !isExperimental(engine)) {
    env.HF_HOME = '/workspace/hf'
    env.LLAMA_CACHE = '/workspace/llama-cache'
  }
  if (engine !== 'vllm') {
    // Basalt loads its own file instead.
    if (engine !== 'basalt') env.MODLIGHT_QUANT = model.quant ?? 'Q4_K_M'
    env.MODLIGHT_PARALLEL = String(Math.max(1, model.concurrency))
  }
  // The pinned version and the engine's own name or file for this model.
  Object.assign(env, engineEntry(engine)?.env, engineModel(model)?.env)
  if (model.keepDisk && isExperimental(engine)) env.MODLIGHT_VOLUME_PATH = mountPath(engine)
  if (model.toolCallParser) env.MODLIGHT_TOOL_PARSER = model.toolCallParser
  if (model.reasoningParser) env.MODLIGHT_REASONING_PARSER = model.reasoningParser
  if (o.huggingFaceToken) env.HF_TOKEN = o.huggingFaceToken
  if (o.runUntil) env.MODLIGHT_DEADLINE = String(Math.trunc((o.runUntil.getTime() + DEADLINE_GRACE_MS) / 1000))

  const body: CreatePodRequest = {
    name: `${o.namePrefix ?? 'modlight-'}${model.name}`.slice(0, 60),
    image: imageFor(engine),
    cloud: model.preferredGPU?.cloud ?? 'SECURE',
    gpu: { id: model.preferredGPU?.gpuId ?? 'placeholder', count: cards, minCudaVersion: minCudaVersion(engine) },
    disk: containerGB(model),
    ports: [`${ENGINE_PORT}/http`, `${WATCHDOG_PORT}/http`],
    env,
    entrypoint: ['/bin/bash', '-c'],
    cmd: ['echo "$MODLIGHT_BOOT_B64" | base64 -d > /tmp/modlight-boot.sh && exec bash /tmp/modlight-boot.sh'],
  }
  if (model.keepDisk) body.mounts = { persistent: { size: Math.max(10, persistentGB(model)), path: mountPath(engine) } }
  if (o.dataCenterIds) body.dataCenterIds = o.dataCenterIds
  return body
}

/** Room for the weights plus tokenizer, compile caches and a margin. */
const modelGB = (model: ModlightModel): number => Math.ceil((downloadBytes(model) / 1_000_000_000) * (engineEntry(engineOf(model))?.diskFactor ?? 1.15))
/** True when a stopped pod was made for another engine than the model uses now. It cannot be resumed
 * then: image, files and disk belong to the old engine. */
export function isForOtherEngine(env: Record<string, string> | null | undefined, model: ModlightModel): boolean {
  const made = env?.MODLIGHT_ENGINE
  return made != null && made !== bootName(engineOf(model))
}

export const persistentGB = (model: ModlightModel): number => modelGB(model) + 10

/** Without a kept disk the download lands on the container disk, which must hold it. */
export const containerGB = (model: ModlightModel): number =>
  model.keepDisk ? 30 : modelGB(model) + 20

export const storagePerHour = (model: ModlightModel): number =>
  StoragePricing.runningPerHour(containerGB(model), model.keepDisk ? persistentGB(model) : 0)

export const proxyURL = (podId: string, port: number): string => `https://${podId}-${port}.proxy.runpod.net`

/**
 * The fallback order for a start: the user's card first, then the suggestion for the goal. With a
 * price of its own for other cards the model gets more of them, so that one within it is not missed;
 * "only this card" gives none when the hosting rules exclude that card.
 */
export function choices(model: ModlightModel, catalog: GPUType[], hosting: HostingPolicy = ANYWHERE,
  limit = model.otherCards?.allowed ? 12 : 6): GPUChoice[] {
  const ordered = options(model, catalog, model.goal, { context: model.contextTokens, concurrency: model.concurrency, hosting })
    .map((o) => o.choice)
  const preferred = model.preferredGPU
  if (preferred && clouds(hosting).includes(preferred.cloud)) {
    const rest = ordered.filter((c) => !sameChoice(c, preferred))
    return [preferred, ...rest].slice(0, limit)
  }
  return preferred && model.otherCards?.allowed === false ? [] : ordered.slice(0, limit)
}

/** The cards a start may book without asking, and the pricier ones it may only offer. */
export interface PriceGuard {
  /** The first choice with its price; null when the catalog has no price for it. */
  wanted: PricedChoice | null
  /** The most a card may cost per hour; null when there is no reference price. */
  ceiling: number | null
  /** Cards to try, in the original order. */
  within: GPUChoice[]
  /** Cards above the ceiling, cheapest first. */
  above: PricedChoice[]
}

const round3 = (value: number): number => Math.round(value * 1000) / 1000

/**
 * The cards of a start split by price. The first choice sets the reference; a fallback may cost up
 * to `stepPercent` more, or up to `maxPricePerHour` when the user approved a pricier card. Prices
 * are per hour for the whole pod. A card without a price counts as too expensive; without a
 * reference price and no maximum, nothing is held back. The model's own rule (`otherCards`) replaces
 * the step: only the first choice, or any card up to its price. Port of PodPlan.priceGuard.
 */
export function priceGuard(choices: GPUChoice[], catalog: GPUType[], stepPercent: number, maxPricePerHour: number | null = null,
  otherCards: OtherCards | null = null): PriceGuard {
  const cards = new Map(catalog.map((g) => [g.id, g]))
  const priced = (choice: GPUChoice): PricedChoice | null => {
    const card = cards.get(choice.gpuId)
    const price = card ? pricePerHour(card, choice.cloud) : null
    if (!card || price == null) return null
    return { choice, name: choice.count > 1 ? `${choice.count} × ${card.name}` : card.name, pricePerHour: round3(price * choice.count) }
  }
  const first = choices[0]
  if (!first) return { wanted: null, ceiling: null, within: [], above: [] }
  const wanted = priced(first)
  const byPrice = (a: PricedChoice, b: PricedChoice): number => a.pricePerHour - b.pricePerHour
  if (maxPricePerHour == null && otherCards?.allowed === false) {
    const others = choices.slice(1).map(priced).filter((c) => c !== null)
    return { wanted, ceiling: wanted?.pricePerHour ?? null, within: [first], above: others.sort(byPrice) }
  }
  const ceiling = maxPricePerHour ?? otherCards?.maxPricePerHour ?? (wanted ? round3(wanted.pricePerHour * (1 + Math.max(0, stepPercent) / 100)) : null)
  if (ceiling == null) return { wanted, ceiling: null, within: choices, above: [] }
  const within: GPUChoice[] = []
  const above: PricedChoice[] = []
  for (const choice of choices) {
    const item = priced(choice)
    if (item && item.pricePerHour <= ceiling + 1e-9) within.push(choice)
    else if (item) above.push(item)
  }
  above.sort(byPrice)
  return { wanted, ceiling, within, above }
}

// API providers: models someone else serves and bills per token. Port of the pure parts of
// Providers/APIProvider.swift; held to spec/cases/api-provider.json.

import type { APIPricing, APIRates, ModelProvider } from '../model.ts'
import { type Currency, type ExchangeRates, FALLBACK_RATES, toUsd } from './currency.ts'
import { cacheKey } from './telemetry.ts'

type Json = Record<string, unknown>
const isObject = (value: unknown): value is Json => typeof value === 'object' && value !== null && !Array.isArray(value)
const num = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null)

export const VENICE_BASE_URL = 'https://api.venice.ai/api/v1'
export const HETZNER_BASE_URL = 'https://inference.hetzner.com/v1'

const API_PATHS = ['/v1/chat/completions', '/v1/responses', '/v1/embeddings', '/v1/messages', '/v1/messages/count_tokens']

/** What the server needs to know about each provider; ModelProvider's properties in Swift. */
export const PROVIDERS: Record<ModelProvider, {
  name: string
  baseURL: string | null
  currency: Currency
  website: string
  /** The server's secret holding its key. */
  secret: 'runpodApiKey' | 'veniceApiKey' | 'hetznerApiKey'
  /** API paths it serves; null: a pod's engine serves everything the gateway forwards. */
  paths: Set<string> | null
  addsVeniceParameters: boolean
  wantsPromptCacheKey: boolean
  /** It reports a balance; without one the server counts against the limit set in Modlight. */
  reportsBalance: boolean
}> = {
  runpod: { name: 'RunPod', baseURL: null, currency: 'USD', website: 'runpod.io', secret: 'runpodApiKey', paths: null,
    addsVeniceParameters: false, wantsPromptCacheKey: false, reportsBalance: true },
  venice: { name: 'Venice', baseURL: VENICE_BASE_URL, currency: 'USD', website: 'venice.ai', secret: 'veniceApiKey', paths: new Set(API_PATHS),
    addsVeniceParameters: true, wantsPromptCacheKey: true, reportsBalance: true },
  hetzner: { name: 'Hetzner', baseURL: HETZNER_BASE_URL, currency: 'EUR', website: 'console.hetzner.com', secret: 'hetznerApiKey', paths: new Set(API_PATHS),
    addsVeniceParameters: false, wantsPromptCacheKey: false, reportsBalance: false },
}

export const API_PROVIDERS = (Object.keys(PROVIDERS) as ModelProvider[]).filter((p) => PROVIDERS[p].baseURL !== null)

export const providerName = (provider: ModelProvider): string => PROVIDERS[provider]?.name ?? provider

export function providerBaseURL(provider: ModelProvider): string | null {
  return PROVIDERS[provider]?.baseURL ?? null
}

/** Tokens one request used. `promptTokens` includes cached ones (OpenAI's `prompt_tokens`). */
export interface APIUsage {
  promptTokens: number
  completionTokens: number
  cachedTokens: number
  cacheWriteTokens: number
  /** The provider's own price for the request, when the answer carries one. */
  providerCostUsd?: number
}

/** `usage` (Chat Completions or Responses shape) and `cost.usd` from an answer, a final stream
 * chunk or a `response.completed` event. Null without usage. */
export function usageFrom(json: Json): APIUsage | null {
  const holder = isObject(json.response) && json.response.usage !== undefined ? json.response : json
  const usage = holder.usage
  if (!isObject(usage)) return null
  const prompt = num(usage.prompt_tokens) ?? num(usage.input_tokens)
  const completion = num(usage.completion_tokens) ?? num(usage.output_tokens)
  if (prompt === null && completion === null) return null
  const details = (isObject(usage.prompt_tokens_details) ? usage.prompt_tokens_details
    : isObject(usage.input_tokens_details) ? usage.input_tokens_details : {}) as Json
  const cached = num(details.cached_tokens) ?? num(usage.cache_read_input_tokens) ?? 0
  const written = num(details.cache_creation_tokens) ?? num(details.cache_write_tokens) ?? num(usage.cache_creation_input_tokens) ?? 0
  const costHolder = isObject(holder.cost) ? holder.cost : isObject(json.cost) ? json.cost : null
  const result: APIUsage = { promptTokens: prompt ?? 0, completionTokens: completion ?? 0, cachedTokens: cached, cacheWriteTokens: written }
  const usd = costHolder ? num(costHolder.usd) : null
  if (usd !== null) result.providerCostUsd = usd
  return result
}

export function ratesFor(pricing: APIPricing, promptTokens: number): APIRates {
  if (pricing.extendedAboveTokens != null && pricing.extended && promptTokens > pricing.extendedAboveTokens) return pricing.extended
  return pricing
}

export interface APICost { usd: number; source: 'provider' | 'computed'; amount: number; currency: Currency }

/** The provider's own figure wins; otherwise tokens × prices, with cached and cache-written
 * prompt tokens taken out of the plain input and billed at their own rates. Euro prices are
 * converted to dollars at `rates`; `amount` stays in the price's currency. */
export function costOf(usage: APIUsage, pricing: APIPricing, rates: ExchangeRates = FALLBACK_RATES): APICost {
  if (usage.providerCostUsd != null && usage.providerCostUsd >= 0) {
    return { usd: usage.providerCostUsd, source: 'provider', amount: usage.providerCostUsd, currency: 'USD' }
  }
  const r = ratesFor(pricing, usage.promptTokens)
  const plain = Math.max(0, usage.promptTokens - usage.cachedTokens - usage.cacheWriteTokens)
  const amount = (plain * r.input + usage.cachedTokens * (r.cacheRead ?? r.input)
    + usage.cacheWriteTokens * (r.cacheWrite ?? r.input) + usage.completionTokens * r.output) / 1_000_000
  const currency: Currency = pricing.currency ?? 'USD'
  return { usd: toUsd(amount, currency, rates), source: 'computed', amount, currency }
}

/** `model` becomes the provider's id; a streamed chat completion always asks for usage; Venice's
 * own system prompt is turned off unless the agent set `venice_parameters`. */
export function rewriteForProvider(body: Json, path: string, provider: ModelProvider, providerModelId: string): { body: Json; clientWantsUsage: boolean } {
  const out: Json = { ...body, model: providerModelId }
  let wantsUsage = true
  if (path === '/v1/chat/completions') {
    if (out.stream === true) {
      const options: Json = isObject(out.stream_options) ? { ...out.stream_options } : {}
      wantsUsage = options.include_usage === true
      options.include_usage = true
      out.stream_options = options
    }
    if (PROVIDERS[provider]?.addsVeniceParameters && out.venice_parameters === undefined) out.venice_parameters = { include_venice_system_prompt: false }
  }
  // Without a routing hint Venice spreads requests over backends and its cache rarely hits.
  if (PROVIDERS[provider]?.wantsPromptCacheKey && (path === '/v1/chat/completions' || path === '/v1/responses') && out.prompt_cache_key === undefined) {
    const key = cacheKey(out, providerModelId)
    if (key) out.prompt_cache_key = key
  }
  return { body: out, clientWantsUsage: wantsUsage }
}

export function supportsPath(path: string, provider: ModelProvider): boolean {
  return PROVIDERS[provider]?.paths?.has(path) ?? true
}

export interface ProviderFailure { status: number; code: string; message: string }

/** A provider's error answer as Modlight's own: used-up balance, key limit, refused key, rate
 * limit; anything else keeps its status. */
export function providerFailure(provider: ModelProvider, status: number, text: string): ProviderFailure {
  let json: Json | null = null
  try { const parsed = JSON.parse(text); json = isObject(parsed) ? parsed : null } catch { /* not JSON */ }
  const error = json?.error
  const detail = typeof error === 'string' ? error
    : isObject(error) ? (typeof error.message === 'string' ? error.message : typeof error.code === 'string' ? error.code : text)
      : typeof json?.message === 'string' ? json.message : text
  const code = (isObject(error) && typeof error.code === 'string' ? error.code : typeof json?.code === 'string' ? json.code : '')
  const haystack = `${code} ${text}`.toUpperCase()
  const name = providerName(provider)
  if (haystack.includes('API_KEY_USD_SPEND_LIMIT_EXCEEDED') || haystack.includes('API_KEY_DIEM_SPEND_LIMIT_EXCEEDED')) {
    return { status: 402, code: 'provider_key_limit', message: `The ${name} API key reached its own spending limit for today. Raise it at venice.ai → Settings → API, or wait for the next day.` }
  }
  const website = PROVIDERS[provider]?.website ?? provider
  // Hetzner: each inference token has a monthly limit; past it, 429 "token limit exceeded". Retrying does not help.
  if (status === 429 && haystack.includes('TOKEN LIMIT EXCEEDED')) {
    return { status: 402, code: 'provider_key_limit', message: `The ${name} token reached its monthly limit. Raise it at ${website} → Inference, or wait for the next month.` }
  }
  if (status === 402 || haystack.includes('INSUFFICIENT_BALANCE')) {
    return { status: 402, code: 'provider_balance', message: `Your ${name} balance is used up. Top it up at ${website}, then try again.` }
  }
  // Hetzner answers 401 for an unknown model name too, by design.
  if ((status === 401 || status === 403) && provider === 'hetzner') {
    return { status: 502, code: 'provider_auth', message: `${name} refused the request (${status}): the server's token is not valid, or the model name is unknown (names are case-sensitive). Check the token in the ModLight app under this server.` }
  }
  if (status === 401 || status === 403) {
    return { status: 502, code: 'provider_auth', message: `${name} refused the server's API key (${status}). Check it in the ModLight app under this server.` }
  }
  if (status === 429) return { status: 429, code: 'provider_rate_limit', message: `${name} is rate-limiting this key. Try again in a moment.` }
  const shown = detail ? detail.slice(0, 300) : 'no details'
  return { status: status >= 400 && status < 600 ? status : 502, code: 'provider_error', message: `${name} answered ${status}: ${shown}` }
}

/** Tokens and cost one model used on one day. */
export interface APIUsageTotals { requests: number; promptTokens: number; completionTokens: number; cachedTokens: number; usd: number }

export const emptyTotals = (): APIUsageTotals => ({ requests: 0, promptTokens: 0, completionTokens: 0, cachedTokens: 0, usd: 0 })

export function addUsage(totals: APIUsageTotals, usage: APIUsage, usd: number): APIUsageTotals {
  return {
    requests: totals.requests + 1, promptTokens: totals.promptTokens + usage.promptTokens,
    completionTokens: totals.completionTokens + usage.completionTokens, cachedTokens: totals.cachedTokens + usage.cachedTokens,
    usd: totals.usd + usd,
  }
}

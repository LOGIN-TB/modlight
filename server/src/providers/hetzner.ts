// Hetzner's Inference API (https://docs.hetzner.com/de/ai/inference-api/overview/): a few ready models
// in Hetzner's European data centers, billed per token in euros. Port of HetznerClient.swift; the
// catalog parsing is held to spec/cases/api-provider.json. `GET /v1/models` only names the models,
// so names, capabilities and prices come from spec/data/hetzner-models.json.

import { readFileSync } from 'node:fs'
import { specPath } from '../spec.ts'
import { HETZNER_BASE_URL } from './api.ts'
import { type APIAccount, type APIModelOffer, type KeyCheck, suggestedName } from './venice.ts'

type Json = Record<string, unknown>
const isObject = (value: unknown): value is Json => typeof value === 'object' && value !== null && !Array.isArray(value)
const num = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null)

let bundled: unknown
/** spec/data/hetzner-models.json, read once. */
export function hetznerCatalog(): unknown {
  bundled ??= JSON.parse(readFileSync(specPath('data/hetzner-models.json'), 'utf8'))
  return bundled
}

/** `{data: [{id, max_model_len?}]}` as id → context length (null when not given). */
function servedModels(json: unknown): Map<string, number | null> {
  if (!isObject(json) || !Array.isArray(json.data)) throw new Error('no model list in the answer')
  const out = new Map<string, number | null>()
  for (const entry of json.data) {
    if (isObject(entry) && typeof entry.id === 'string') out.set(entry.id, num(entry.max_model_len))
  }
  return out
}

/** Offers from the catalog file; with `served` (the answer of `GET /v1/models`), only the models it
 * lists, under their name or an alias, with its context length when it gives one. */
export function hetznerOffers(catalog: unknown, served: unknown | null): APIModelOffer[] {
  if (!isObject(catalog) || !Array.isArray(catalog.models)) throw new Error('no models in the catalog')
  const currency = catalog.currency === 'USD' ? 'USD' : 'EUR'
  const listed = served == null ? null : servedModels(served)
  const out: APIModelOffer[] = []
  for (const entry of catalog.models) {
    if (!isObject(entry) || typeof entry.id !== 'string' || !isObject(entry.pricing)) continue
    const input = num(entry.pricing.input)
    const output = num(entry.pricing.output)
    if (input === null || output === null) continue
    let context = num(entry.contextTokens) ?? 0
    if (listed) {
      const names = [entry.id, ...(Array.isArray(entry.aliases) ? entry.aliases.filter((a): a is string => typeof a === 'string') : [])]
      const match = names.find((n) => listed.has(n))
      if (match === undefined) continue
      const length = listed.get(match)
      if (length != null && length > 0) context = length
    }
    if (!(context > 0)) continue
    const cacheRead = num(entry.pricing.cacheRead)
    const offer: APIModelOffer = {
      provider: 'hetzner',
      providerModelId: entry.id,
      displayName: typeof entry.name === 'string' ? entry.name : entry.id,
      contextTokens: context,
      privacy: 'private',
      capabilities: Array.isArray(entry.capabilities) ? entry.capabilities.filter((c): c is string => typeof c === 'string') : [],
      traits: entry.type === 'embedding' ? ['eu', 'embedding'] : ['eu'],
      pricing: { input, output, ...(cacheRead !== null ? { cacheRead } : {}), currency },
      suggestedName: suggestedName(entry.id),
    }
    if (typeof entry.description === 'string') offer.description = entry.description
    out.push(offer)
  }
  return out
}

export class HetznerClient {
  private readonly apiKey: string | null
  private readonly baseURL: string
  private readonly fetcher: typeof fetch

  constructor(apiKey: string | null, baseURL: string = HETZNER_BASE_URL, fetcher: typeof fetch = fetch) {
    this.apiKey = apiKey
    this.baseURL = baseURL
    this.fetcher = fetcher
  }

  /** The bundled catalog, narrowed to what the token's project lists when there is a token. */
  async catalog(): Promise<APIModelOffer[]> {
    let served: unknown = null
    if (this.apiKey) {
      try { served = await this.get('/models') } catch { served = null }
    }
    return hetznerOffers(hetznerCatalog(), served)
  }

  /** Hetzner reports no balance; the manager counts spend against the limit set in Modlight. */
  async account(): Promise<APIAccount> {
    return { balances: [], rateLimits: [] }
  }

  async checkKey(): Promise<KeyCheck> {
    try {
      await this.get('/models')
      return { valid: true, account: { balances: [], rateLimits: [] } }
    } catch (error) {
      if (error instanceof HetznerError && (error.status === 401 || error.status === 403)) return { valid: false, reason: 'invalid' }
      return { valid: false, reason: 'unreachable', message: error instanceof Error ? error.message : String(error) }
    }
  }

  private async get(path: string): Promise<unknown> {
    if (!this.apiKey) throw new HetznerError(401, 'no token')
    const response = await this.fetcher(`${this.baseURL}${path}`, {
      headers: { accept: 'application/json', authorization: `Bearer ${this.apiKey}` }, signal: AbortSignal.timeout(30_000),
    })
    const text = await response.text()
    if (!response.ok) throw new HetznerError(response.status, text.slice(0, 500))
    return JSON.parse(text)
  }
}

export class HetznerError extends Error {
  readonly status: number
  readonly body: string
  constructor(status: number, body: string) {
    super(`Hetzner answered ${status}: ${body.slice(0, 200)}`)
    this.status = status
    this.body = body
  }
}

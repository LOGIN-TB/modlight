// Hetzner's models and prices as published at modlight.ai, so that a new model or price reaches the
// server without an update. Port of HetznerPriceList.swift; held to spec/cases/api-provider.json.
// The copy of spec/data/hetzner-models.json in the image is the fallback, and wins while it is newer.

import type { StateStore } from '../store/state.ts'
import { currency } from './currency.ts'
import { bundledHetznerCatalog } from './hetzner.ts'

/** Public, no key, nothing about the server is sent. */
export const HETZNER_PRICE_LIST = 'https://modlight.ai/data/hetzner-models.json'

type Json = Record<string, unknown>
const isObject = (value: unknown): value is Json => typeof value === 'object' && value !== null && !Array.isArray(value)
const between = (value: unknown, min: number, max: number): value is number => typeof value === 'number' && value >= min && value <= max

/** The day a list's prices are from, or null when the list is not usable as a whole: costs and
 * spending limits are counted with it, so one entry without a plausible price refuses it all. */
function pricedAt(list: unknown): string | null {
  if (!isObject(list) || typeof list.pricedAt !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(list.pricedAt)) return null
  if (!currency.safeParse(list.currency).success || !Array.isArray(list.models) || !list.models.length) return null
  const usable = list.models.every((entry: unknown) => {
    if (!isObject(entry) || typeof entry.id !== 'string' || !entry.id || !between(entry.contextTokens, 1, Infinity) || !isObject(entry.pricing)) return false
    const { input, output, cacheRead } = entry.pricing
    return between(input, 0, 1000) && input > 0 && between(output, 0, 1000) && (cacheRead === undefined || between(cacheRead, 0, input))
  })
  return usable ? list.pricedAt : null
}

/** The published list, unless it is unusable or older than the bundled one. */
export function choosePriceList(bundled: unknown, published: unknown): unknown {
  const date = pricedAt(published)
  return date !== null && date >= (pricedAt(bundled) ?? '') ? published : bundled
}

/** Read when Hetzner's catalog is needed, at most once an hour; the last good download is kept in
 * the database for a server without internet. */
export class HetznerPriceList {
  private readonly store: StateStore
  private readonly fetcher: typeof fetch
  private readonly now: () => Date
  private readonly url: string | null
  private nextRead = 0
  private reading: Promise<void> | null = null

  constructor(store: StateStore, fetcher: typeof fetch, now: () => Date, url: string | null = HETZNER_PRICE_LIST) {
    this.store = store
    this.fetcher = fetcher
    this.now = now
    this.url = url
  }

  /** The list to use now. Never fails: without a usable download it is the bundled one. */
  async current(): Promise<unknown> {
    if (this.url && (this.reading || this.now().getTime() >= this.nextRead)) {
      this.reading ??= this.read(this.url).finally(() => { this.reading = null })
      await this.reading
    }
    let stored: unknown = null
    try { stored = JSON.parse(this.store.meta('hetznerPriceList') ?? 'null') } catch { /* the bundled one */ }
    return choosePriceList(bundledHetznerCatalog(), stored)
  }

  private async read(url: string): Promise<void> {
    this.nextRead = this.now().getTime() + 5 * 60_000
    try {
      const response = await this.fetcher(url, { headers: { accept: 'application/json' }, signal: AbortSignal.timeout(10_000) })
      const text = response.ok ? await response.text() : ''
      if (!text || text.length > 1_000_000 || pricedAt(JSON.parse(text)) === null) return
      this.store.setMeta('hetznerPriceList', text)
      this.nextRead = this.now().getTime() + 3600_000
    } catch { /* not reachable or not JSON: the last list stays */ }
  }
}

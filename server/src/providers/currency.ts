// Euro and US dollar. Port of Library/Currency.swift; held to spec/cases/currency.json.
// Every cost is booked in USD, as before 0.14; Hetzner bills in euros, and limits may be set in euros.

import { z } from 'zod'

export const currency = z.enum(['USD', 'EUR'])
export type Currency = z.infer<typeof currency>

/** US dollars for one euro, and the ECB's reference day (null for the built-in rate). */
export interface ExchangeRates { usdPerEur: number; date: string | null }

/** Used until the first rate was read. */
export const FALLBACK_RATES: ExchangeRates = { usdPerEur: 1.08, date: null }

export const ECB_DAILY = 'https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml'

export function toUsd(amount: number, from: Currency, rates: ExchangeRates): number {
  return from === 'EUR' ? amount * rates.usdPerEur : amount
}

export function fromUsd(usd: number, to: Currency, rates: ExchangeRates): number {
  return to === 'EUR' && rates.usdPerEur > 0 ? usd / rates.usdPerEur : usd
}

export function convert(amount: number, from: Currency, to: Currency, rates: ExchangeRates): number {
  return from === to ? amount : fromUsd(toUsd(amount, from, rates), to, rates)
}

/** The ECB's daily file: `<Cube time='2026-12-07'>` and `<Cube currency='USD' rate='1.0812'/>`. */
export function ecbRates(xml: string): ExchangeRates | null {
  const date = /<Cube\s[^>]*time=["']([^"']+)["']/.exec(xml)?.[1]
  const rate = /<Cube\s[^>]*currency=["']USD["'][^>]*rate=["']([^"']+)["']/.exec(xml)?.[1]
    ?? /<Cube\s[^>]*rate=["']([^"']+)["'][^>]*currency=["']USD["']/.exec(xml)?.[1]
  const value = rate === undefined ? NaN : Number(rate)
  if (!date || !(value > 0)) return null
  return { usdPerEur: value, date }
}

export async function fetchRates(fetcher: typeof fetch = fetch, url: string = ECB_DAILY): Promise<ExchangeRates> {
  const response = await fetcher(url, { signal: AbortSignal.timeout(20_000) })
  const rates = response.ok ? ecbRates(await response.text()) : null
  if (!rates) throw new Error(`ECB rates: ${response.status}`)
  return rates
}

import type { Lang } from '../connection-info.ts'
import type { Sealer } from '../crypto.ts'
import { serverSettings, type ServerSettings, type SettingsPatch } from '../model.ts'
import { convert, type ExchangeRates, FALLBACK_RATES } from '../providers/currency.ts'

export type SecretName = 'runpodApiKey' | 'huggingFaceToken' | 'veniceApiKey' | 'hetznerApiKey'
  /** ModLight Cloud (0.15): the tunnel's private key and the instance token. Never sent to an app. */
  | 'cloudWireguardKey' | 'cloudInstanceToken'
import type { Db } from './db.ts'

/** The server's settings: plain values as one JSON row, secrets encrypted and never read back out. */
export class SettingsStore {
  private readonly db: Db
  readonly sealer: Sealer
  constructor(db: Db, sealer: Sealer) {
    this.db = db
    this.sealer = sealer
  }

  read(): ServerSettings {
    const row = this.db.prepare(`SELECT value FROM settings WHERE key = 'settings'`).get() as { value: string } | undefined
    const stored = row ? (JSON.parse(row.value) as unknown) : {}
    const parsed = serverSettings.safeParse(stored)
    return parsed.success ? parsed.data : serverSettings.parse({})
  }

  /** Applies a change. A new currency without new limits converts the limits at `rates`, rounded. */
  update(patch: SettingsPatch, rates: ExchangeRates = FALLBACK_RATES): ServerSettings {
    const { runpodApiKey, huggingFaceToken, veniceApiKey, hetznerApiKey, ...plain } = patch
    const current = this.read()
    if (plain.currency && plain.currency !== current.currency) {
      const to = plain.currency
      const round = (v: number | null) => (v == null ? null : Math.max(1, Math.round(convert(v, current.currency, to, rates))))
      if (plain.dailyLimitUsd === undefined) plain.dailyLimitUsd = round(current.dailyLimitUsd)
      if (plain.monthlyLimitUsd === undefined) plain.monthlyLimitUsd = round(current.monthlyLimitUsd)
    }
    const next = serverSettings.parse({ ...current, ...plain })
    this.db.transaction(() => {
      this.db.prepare(`INSERT INTO settings (key, value) VALUES ('settings', ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value`).run(JSON.stringify(next))
      if (runpodApiKey !== undefined) this.setSecret('runpodApiKey', runpodApiKey)
      if (huggingFaceToken !== undefined) this.setSecret('huggingFaceToken', huggingFaceToken)
      if (veniceApiKey !== undefined) this.setSecret('veniceApiKey', veniceApiKey)
      if (hetznerApiKey !== undefined) this.setSecret('hetznerApiKey', hetznerApiKey)
    })()
    return next
  }

  /** The language of what the server prints in its container: that of the app that paired last, or
   * the one chosen with `modlight-info de`. Null until then. */
  language(): Lang | null {
    const row = this.db.prepare(`SELECT value FROM settings WHERE key = 'language'`).get() as { value: string } | undefined
    return row?.value === 'de' || row?.value === 'en' ? row.value : null
  }

  setLanguage(language: Lang): void {
    this.db.prepare(`INSERT INTO settings (key, value) VALUES ('language', ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value`).run(language)
  }

  secret(name: SecretName): string | null {
    const row = this.db.prepare('SELECT value FROM settings WHERE key = ? AND encrypted = 1').get(name) as { value: string } | undefined
    if (!row) return null
    try {
      return this.sealer.open(row.value)
    } catch {
      return null
    }
  }

  /** Stores a secret the server keeps for itself (not one an app sets); empty removes it. */
  storeSecret(name: SecretName, value: string): void {
    this.setSecret(name, value)
  }

  private setSecret(name: string, value: string): void {
    const trimmed = value.trim()
    if (trimmed === '') {
      this.db.prepare('DELETE FROM settings WHERE key = ?').run(name)
      return
    }
    this.db.prepare(`INSERT INTO settings (key, value, encrypted) VALUES (?, ?, 1)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, encrypted = 1`).run(name, this.sealer.seal(trimmed))
  }
}

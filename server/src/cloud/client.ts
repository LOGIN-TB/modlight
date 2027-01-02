import { generateKeyPairSync } from 'node:crypto'
import { activation, heartbeatAnswer, type Activation, type HeartbeatAnswer } from './model.ts'

// The cloud API at modlight.cloud, as the server calls it: activate with a code, report in every
// few hours, let go of the instance. The tunnel itself never passes through here.

export const CLOUD_BASE_URL = 'https://modlight.cloud'

export type CloudErrorCode = 'invalid_code' | 'subscription_inactive' | 'rate_limited' | 'unauthorized' | 'unreachable' | 'bad_answer'

export class CloudError extends Error {
  readonly code: CloudErrorCode
  constructor(code: CloudErrorCode, message: string) {
    super(message)
    this.code = code
  }
}

/** A WireGuard key pair, both halves in standard base64. The private half never leaves the server. */
export function wireguardKeyPair(): { privateKey: string; publicKey: string } {
  const pair = generateKeyPairSync('x25519')
  const d = pair.privateKey.export({ format: 'jwk' }).d
  const x = pair.publicKey.export({ format: 'jwk' }).x
  if (!d || !x) throw new Error('Could not export the WireGuard key pair')
  return { privateKey: Buffer.from(d, 'base64url').toString('base64'), publicKey: Buffer.from(x, 'base64url').toString('base64') }
}

export class CloudClient {
  readonly baseURL: string
  private readonly fetcher: typeof fetch
  private readonly timeoutMs: number

  constructor(baseURL: string = CLOUD_BASE_URL, fetcher: typeof fetch = fetch, timeoutMs = 20_000) {
    this.baseURL = baseURL.replace(/\/+$/, '')
    this.fetcher = fetcher
    this.timeoutMs = timeoutMs
  }

  async activate(code: string, publicKey: string, version: string): Promise<Activation> {
    const body = await this.call('/api/v1/activate', null, { code, publicKey, version })
    return this.parse(activation, body)
  }

  async heartbeat(token: string, version: string, handshakeAt: string | null): Promise<HeartbeatAnswer> {
    const body = await this.call('/api/v1/instance/heartbeat', token, { version, handshakeAt })
    return this.parse(heartbeatAnswer, body)
  }

  async disconnect(token: string): Promise<void> {
    await this.call('/api/v1/instance/disconnect', token, {})
  }

  private async call(path: string, token: string | null, payload: object): Promise<unknown> {
    let response: Response
    try {
      response = await this.fetcher(`${this.baseURL}${path}`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', accept: 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(this.timeoutMs),
      })
    } catch (error) {
      throw new CloudError('unreachable', `ModLight Cloud is not reachable: ${(error as Error).message}`)
    }
    const text = await response.text().catch(() => '')
    if (response.ok) {
      if (response.status === 204 || text === '') return {}
      try {
        return JSON.parse(text) as unknown
      } catch {
        throw new CloudError('bad_answer', 'ModLight Cloud answered with something that is not JSON.')
      }
    }
    switch (response.status) {
      case 400:
      case 401:
        if (token) throw new CloudError('unauthorized', 'ModLight Cloud no longer knows this server: it was disconnected in the account, or its address moved to another device.')
        throw new CloudError('invalid_code', 'This activation code is not valid. Copy it again from your account at modlight.ai.')
      case 402:
        throw new CloudError('subscription_inactive', 'The subscription behind this code is not active. Check it in your account at modlight.ai.')
      case 404:
        if (token) throw new CloudError('unauthorized', 'ModLight Cloud no longer knows this server.')
        throw new CloudError('invalid_code', 'This activation code is not valid.')
      case 429:
        throw new CloudError('rate_limited', 'Too many attempts. Wait a few minutes and try again.')
      default:
        throw new CloudError('unreachable', `ModLight Cloud answered ${response.status}. Try again later.`)
    }
  }

  private parse<T>(schema: { safeParse(v: unknown): { success: true; data: T } | { success: false } }, body: unknown): T {
    const parsed = schema.safeParse(body)
    if (!parsed.success) throw new CloudError('bad_answer', 'ModLight Cloud sent an answer this server does not understand. Update the server.')
    return parsed.data
  }
}

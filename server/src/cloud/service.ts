import { sha256 } from '../crypto.ts'
import { iso } from '../model.ts'
import { audit, type Db } from '../store/db.ts'
import type { SettingsStore } from '../store/settings.ts'
import type { StateStore } from '../store/state.ts'
import { CloudError, wireguardKeyPair, type CloudClient } from './client.ts'
import { cloudState, normalizeCode, type CloudInfo, type CloudState } from './model.ts'
import { wireproxyConfig, type Tunnel } from './tunnel.ts'

// ModLight Cloud on this server: activation with a code from modlight.cloud, the tunnel kept to
// match, a report every six hours. The state lives in the database, so `modlight-cloud` in the
// container (another process) can activate or disconnect and the running server follows on its
// next tick.

const META = 'cloud'
const ENV_CODE_META = 'cloudEnvCode'
const HEARTBEAT_MS = 6 * 3600_000
const RETRY_MS = 10 * 60_000
/** Without a tunnel for this long, modlight.cloud is asked why: the address may have moved. */
const ASK_WHEN_DOWN_MS = 3 * 60_000

export interface CloudDeps {
  db: Db
  settings: SettingsStore
  store: StateStore
  client: CloudClient
  /** Null where nothing runs the tunnel (the command line). */
  tunnel: Tunnel | null
  /** The port this server listens on inside the container. */
  port: number
  version: string
  log?: (message: string) => void
  now?: () => Date
  /**
   * Runs the tunnel's change a moment later. The request that asked for it may have come through
   * that very tunnel, and its answer has to get out first.
   */
  afterReply?: (change: () => void) => void
}

export class CloudService {
  private readonly d: CloudDeps
  private readonly log: (message: string) => void
  private readonly now: () => Date
  private lastAttempt = 0

  constructor(deps: CloudDeps) {
    this.d = deps
    this.log = deps.log ?? (() => {})
    this.now = deps.now ?? (() => new Date())
  }

  state(): CloudState | null {
    const raw = this.d.store.meta(META)
    if (!raw) return null
    try {
      const parsed = cloudState.safeParse(JSON.parse(raw))
      return parsed.success ? parsed.data : null
    } catch {
      return null
    }
  }

  info(): CloudInfo {
    const state = this.state()
    const tunnel = this.d.tunnel?.status() ?? { state: 'off' as const, lastHandshakeAt: null, error: null }
    return {
      activated: state !== null,
      url: state ? `https://${state.hostname}` : null,
      status: state?.status ?? null,
      tunnel: tunnel.state,
      lastHandshakeAt: tunnel.lastHandshakeAt,
      lastHeartbeatAt: state?.lastHeartbeatAt ?? null,
      activatedAt: state?.activatedAt ?? null,
      lastError: tunnel.error ?? state?.lastError ?? null,
      accountUrl: this.d.client.baseURL,
    }
  }

  /** The address for the connection box, while the subscription carries it. */
  publicUrl(): string | null {
    const state = this.state()
    return state && (state.status === 'active' || state.status === 'grace') ? `https://${state.hostname}` : null
  }

  /**
   * Activates with a code: a new key pair, the public half to the cloud, the answer stored. A
   * server already activated is activated again (new code, new hardware); a failure keeps the old
   * state untouched.
   */
  async activate(input: string, actor: string): Promise<CloudInfo> {
    const code = normalizeCode(input)
    if (!code) throw new CloudError('invalid_code', 'An activation code looks like MLC-XXXXX-XXXXX-XXXXX-X. Copy it from your account at modlight.ai.')
    const old = { hostname: this.state()?.hostname, token: this.d.settings.secret('cloudInstanceToken') }
    const keys = wireguardKeyPair()
    const answer = await this.d.client.activate(code, keys.publicKey, this.d.version)
    this.d.db.transaction(() => {
      this.d.settings.storeSecret('cloudWireguardKey', keys.privateKey)
      this.d.settings.storeSecret('cloudInstanceToken', answer.instanceToken)
      this.save({
        instanceId: answer.instanceId, hostname: answer.hostname, address: answer.address, hub: answer.hub,
        keepalive: answer.keepalive, status: 'active', activatedAt: iso(this.now()), lastHeartbeatAt: iso(this.now()), lastError: null,
      })
      audit(this.d.db, actor, 'cloud activated', answer.hostname)
    })()
    this.log(`cloud: activated as https://${answer.hostname}`)
    this.reconcileAfterReply()
    // At another address now: the one before is free again, instead of waiting for a server that left.
    if (old.token && old.hostname && old.hostname !== answer.hostname) {
      await this.d.client.disconnect(old.token).catch((error) => this.log(`cloud: ${old.hostname} not given back: ${(error as Error).message}`))
    }
    return this.info()
  }

  /** Lets go of the instance: the cloud is told (if it answers), the tunnel stops, keys are gone. */
  async disconnect(actor: string): Promise<void> {
    const token = this.d.settings.secret('cloudInstanceToken')
    if (token) await this.d.client.disconnect(token).catch((error) => this.log(`cloud: disconnect not confirmed: ${(error as Error).message}`))
    const hostname = this.state()?.hostname ?? ''
    this.d.db.transaction(() => {
      this.d.store.deleteMeta(META)
      this.d.settings.storeSecret('cloudWireguardKey', '')
      this.d.settings.storeSecret('cloudInstanceToken', '')
      audit(this.d.db, actor, 'cloud disconnected', hostname)
    })()
    this.reconcileAfterReply()
  }

  /**
   * Once at start: MODLIGHT_CLOUD_CODE activates a server that is not yet activated. The same code
   * is used once only, so a disconnect in the app is not undone by the next restart.
   */
  async autoActivate(input: string | undefined): Promise<void> {
    const code = input?.trim()
    if (!code || this.state()) return
    const seen = sha256(code.toUpperCase())
    if (this.d.store.meta(ENV_CODE_META) === seen) return
    try {
      await this.activate(code, 'MODLIGHT_CLOUD_CODE')
      this.d.store.setMeta(ENV_CODE_META, seen)
    } catch (error) {
      this.log(`cloud: MODLIGHT_CLOUD_CODE not activated: ${(error as Error).message}`)
      if (error instanceof CloudError && (error.code === 'invalid_code' || error.code === 'subscription_inactive')) this.d.store.setMeta(ENV_CODE_META, seen)
    }
  }

  /** Every 30 s: the tunnel to match the stored state, and the report when it is due. */
  async tick(): Promise<void> {
    this.reconcile()
    const state = this.state()
    if (!state || state.status === 'replaced') return
    const last = state.lastHeartbeatAt ? Date.parse(state.lastHeartbeatAt) : 0
    const now = this.now().getTime()
    const down = this.d.tunnel !== null && this.d.tunnel.status().state !== 'connected'
    if (now - last < (down ? ASK_WHEN_DOWN_MS : HEARTBEAT_MS) || now - this.lastAttempt < RETRY_MS) return
    this.lastAttempt = now
    await this.heartbeat()
  }

  async heartbeat(): Promise<void> {
    const state = this.state()
    const token = this.d.settings.secret('cloudInstanceToken')
    if (!state || !token) return
    try {
      const answer = await this.d.client.heartbeat(token, this.d.version, this.d.tunnel?.status().lastHandshakeAt ?? null)
      if (answer.status !== state.status) this.log(`cloud: subscription ${answer.status}`)
      this.save({ ...state, ...answer, lastHeartbeatAt: iso(this.now()), lastError: null })
    } catch (error) {
      if (error instanceof CloudError && error.code === 'unauthorized') {
        this.log('cloud: the address no longer belongs to this server (disconnected in the account, or moved to another device); activate it again to use ModLight Cloud')
        this.save({ ...state, status: 'replaced', lastError: error.message })
      } else {
        // Unreachable for now: the tunnel keeps running, the next try is in ten minutes.
        this.save({ ...state, lastError: (error as Error).message })
      }
    }
    this.reconcile()
  }

  private reconcileAfterReply(): void {
    if (this.d.afterReply) this.d.afterReply(() => this.reconcile())
    else this.reconcile()
  }

  /** Starts, changes or stops the tunnel to match the stored state. */
  reconcile(): void {
    const tunnel = this.d.tunnel
    if (!tunnel) return
    const state = this.state()
    const privateKey = this.d.settings.secret('cloudWireguardKey')
    if (!state || !privateKey || state.status === 'expired' || state.status === 'replaced') {
      tunnel.stop()
      return
    }
    tunnel.start(wireproxyConfig({ privateKey, address: state.address, hub: state.hub, keepalive: state.keepalive, targetPort: this.d.port }))
  }

  private save(state: CloudState): void {
    this.d.store.setMeta(META, JSON.stringify(cloudState.parse(state)))
  }
}

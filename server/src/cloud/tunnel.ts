import { spawn, type ChildProcess } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import type { HubConfig } from './model.ts'

// The tunnel to modlight.cloud: wireproxy, WireGuard in user space. No TUN device, no extra
// capabilities, nothing routed into the local network: the only thing it does is accept TCP on
// port 8080 of the tunnel address and hand it to this server on 127.0.0.1.

/** The port the hub connects to inside the tunnel, whatever PORT the server listens on. */
export const TUNNEL_PORT = 8080
/** WireGuard drops a session without a handshake for 180 s; a little slack on top. */
const HANDSHAKE_FRESH_MS = 200_000

export interface TunnelConfig {
  privateKey: string
  address: string
  hub: HubConfig
  keepalive: number
  /** The port this server listens on, inside the container. */
  targetPort: number
}

/** wireproxy's configuration. Every value was checked against a strict pattern before. */
export function wireproxyConfig(c: TunnelConfig): string {
  return [
    '[Interface]',
    `PrivateKey = ${c.privateKey}`,
    `Address = ${c.address}`,
    '',
    '[Peer]',
    `PublicKey = ${c.hub.publicKey}`,
    `Endpoint = ${c.hub.endpoint}`,
    `PersistentKeepalive = ${c.keepalive}`,
    '',
    '[TCPServerTunnel]',
    `ListenPort = ${TUNNEL_PORT}`,
    `Target = 127.0.0.1:${c.targetPort}`,
    '',
  ].join('\n')
}

/** The newest handshake in wireproxy's /metrics (the `wg show` dump), or null before the first. */
export function lastHandshake(metrics: string): Date | null {
  let newest = 0
  for (const match of metrics.matchAll(/^last_handshake_time_sec=(\d+)$/gm)) newest = Math.max(newest, Number(match[1]))
  return newest > 0 ? new Date(newest * 1000) : null
}

export async function readHandshake(infoAddress: string, fetcher: typeof fetch = fetch): Promise<Date | null | undefined> {
  try {
    const response = await fetcher(`http://${infoAddress}/metrics`, { signal: AbortSignal.timeout(2000) })
    if (!response.ok) return undefined
    return lastHandshake(await response.text())
  } catch {
    return undefined
  }
}

export type TunnelState = 'off' | 'connecting' | 'connected' | 'error'

export interface TunnelOptions {
  /** The program and its first arguments; wireproxy's own flags follow. */
  command?: string[]
  /** Where wireproxy answers /metrics, only on loopback. */
  infoAddress?: string
  log?: (message: string) => void
  pollMs?: number
  now?: () => number
  fetch?: typeof fetch
}

export class Tunnel {
  private readonly command: string[]
  readonly infoAddress: string
  private readonly log: (message: string) => void
  private readonly pollMs: number
  private readonly now: () => number
  private readonly fetcher: typeof fetch
  private child: ChildProcess | null = null
  private config: string | null = null
  private configDir: string | null = null
  private failures = 0
  private restartTimer: NodeJS.Timeout | null = null
  private pollTimer: NodeJS.Timeout | null = null
  private handshake: Date | null = null
  private error: string | null = null
  private output: string[] = []

  constructor(o: TunnelOptions = {}) {
    this.command = o.command ?? ['wireproxy']
    this.infoAddress = o.infoAddress ?? '127.0.0.1:9101'
    this.log = o.log ?? (() => {})
    this.pollMs = o.pollMs ?? 5000
    this.now = o.now ?? Date.now
    this.fetcher = o.fetch ?? fetch
  }

  /** Runs wireproxy with this configuration; the same configuration again changes nothing. */
  start(config: string): void {
    if (this.config === config && (this.child || this.restartTimer)) return
    this.stop()
    this.config = config
    this.failures = 0
    this.spawn()
  }

  stop(): void {
    this.config = null
    if (this.restartTimer) clearTimeout(this.restartTimer)
    if (this.pollTimer) clearInterval(this.pollTimer)
    this.restartTimer = null
    this.pollTimer = null
    const child = this.child
    this.child = null
    child?.kill('SIGTERM')
    this.removeConfig()
    this.handshake = null
    this.error = null
  }

  status(): { state: TunnelState; lastHandshakeAt: string | null; error: string | null } {
    const lastHandshakeAt = this.handshake?.toISOString() ?? null
    if (!this.config) return { state: 'off', lastHandshakeAt: null, error: null }
    if (this.handshake && this.now() - this.handshake.getTime() < HANDSHAKE_FRESH_MS) return { state: 'connected', lastHandshakeAt, error: null }
    if (!this.child) return { state: 'error', lastHandshakeAt, error: this.error }
    return { state: this.error ? 'error' : 'connecting', lastHandshakeAt, error: this.error }
  }

  private spawn(): void {
    const config = this.config
    if (!config) return
    // The configuration holds the private key: a folder only this user can read, gone again once
    // wireproxy has read it (its info server answering means it has).
    this.configDir = mkdtempSync(join(tmpdir(), 'modlight-tunnel-'))
    const file = join(this.configDir, 'wg.conf')
    writeFileSync(file, config, { mode: 0o600 })
    const [program, ...args] = this.command
    const child = spawn(program!, [...args, '-c', file, '-i', this.infoAddress], { stdio: ['ignore', 'pipe', 'pipe'] })
    this.child = child
    this.output = []
    const keep = (chunk: Buffer): void => {
      for (const line of chunk.toString('utf8').split('\n')) {
        // wireproxy logs every /metrics request; those say nothing.
        if (line.trim() && !line.includes('Health metric request')) this.output = [...this.output.slice(-9), line.trim()]
      }
    }
    child.stdout?.on('data', keep)
    child.stderr?.on('data', keep)
    // A program that cannot start reports `error` and may never report `exit`: both end the run.
    const ended = (reason: string): void => {
      if (this.child !== child) return
      this.child = null
      this.removeConfig()
      if (this.pollTimer) clearInterval(this.pollTimer)
      this.pollTimer = null
      if (!this.config) return
      this.error = reason
      this.log(`tunnel: ${reason}`)
      this.failures += 1
      const wait = Math.min(60_000, 1000 * 2 ** Math.min(this.failures - 1, 6))
      this.restartTimer = setTimeout(() => {
        this.restartTimer = null
        this.error = null
        this.spawn()
      }, wait)
      this.restartTimer.unref()
    }
    child.on('error', (error) => ended(`wireproxy could not start: ${error.message}`))
    child.on('exit', (code, signal) => ended(`wireproxy stopped (${signal ?? `exit ${code}`}): ${this.output.at(-1) ?? 'no output'}`))
    this.pollTimer = setInterval(() => void this.poll(child), this.pollMs)
    this.pollTimer.unref()
    void this.poll(child)
  }

  private async poll(child: ChildProcess): Promise<void> {
    const handshake = await readHandshake(this.infoAddress, this.fetcher)
    if (this.child !== child || handshake === undefined) return
    this.removeConfig()
    if (handshake && (!this.handshake || handshake > this.handshake)) {
      if (!this.handshake) this.log('tunnel: connected to ModLight Cloud')
      this.handshake = handshake
      this.failures = 0
      this.error = null
    }
  }

  private removeConfig(): void {
    if (!this.configDir) return
    rmSync(this.configDir, { recursive: true, force: true })
    this.configDir = null
  }
}

import { z } from 'zod'

// ModLight Cloud: what the cloud API at modlight.cloud answers, what the server keeps of it, and
// what the app sees. Every field that ends up in the WireGuard configuration is checked tightly
// here, so an answer can never inject a line into it.

/** A WireGuard key: 32 bytes in standard base64. */
const wgKey = z.string().regex(/^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=$/, 'not a WireGuard key')
const hostname = z.string().max(253).regex(/^(?=.{1,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$/, 'not a host name')
/** The instance's own address inside the tunnel: one IPv4 address. */
const tunnelAddress = z.string().regex(/^(25[0-5]|2[0-4]\d|1?\d?\d)(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}\/32$/, 'not an IPv4 /32')
const endpoint = z.string().max(260).regex(/^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?:\d{1,5}$/i, 'not host:port')

export const hubConfig = z.object({ endpoint, publicKey: wgKey })
export type HubConfig = z.infer<typeof hubConfig>

/** POST /api/v1/activate, 200. */
export const activation = z.object({
  instanceId: z.string().min(1).max(100),
  /** Printable ASCII only: it goes into an Authorization header. */
  instanceToken: z.string().min(16).max(512).regex(/^[\x21-\x7e]+$/),
  hostname,
  address: tunnelAddress,
  hub: hubConfig,
  keepalive: z.number().int().min(0).max(120).default(25),
})
export type Activation = z.infer<typeof activation>

export const cloudStatus = z.enum(['active', 'grace', 'expired'])

/** POST /api/v1/instance/heartbeat, 200. */
export const heartbeatAnswer = z.object({
  status: cloudStatus,
  hostname,
  address: tunnelAddress,
  hub: hubConfig,
  keepalive: z.number().int().min(0).max(120).default(25),
})
export type HeartbeatAnswer = z.infer<typeof heartbeatAnswer>

/** What the server keeps (meta `cloud`); the private key and the instance token are secrets. */
export const cloudState = z.object({
  instanceId: z.string(),
  hostname,
  address: tunnelAddress,
  hub: hubConfig,
  keepalive: z.number().int(),
  /** `replaced`: the cloud no longer knows this instance (activated elsewhere, code renewed). */
  status: z.enum(['active', 'grace', 'expired', 'replaced']),
  activatedAt: z.string(),
  lastHeartbeatAt: z.string().nullable(),
  lastError: z.string().nullable(),
})
export type CloudState = z.infer<typeof cloudState>

/** GET /admin/cloud, and `cloud` in /admin/state. */
export const cloudInfo = z.object({
  activated: z.boolean(),
  /** https://<name>.modlight.cloud, or null before activation. */
  url: z.string().nullable(),
  status: z.enum(['active', 'grace', 'expired', 'replaced']).nullable(),
  tunnel: z.enum(['off', 'connecting', 'connected', 'error']),
  lastHandshakeAt: z.string().nullable(),
  lastHeartbeatAt: z.string().nullable(),
  activatedAt: z.string().nullable(),
  lastError: z.string().nullable(),
  /** Where the subscription is managed. */
  accountUrl: z.string(),
})
export type CloudInfo = z.infer<typeof cloudInfo>

export const activateBody = z.object({ code: z.string().min(1).max(64) })

/** `MLC-XXXXX-XXXXX-XXXXX-C`, case and spaces forgiven. Null when it cannot be a code. */
export function normalizeCode(input: string): string | null {
  const code = input.trim().toUpperCase().replace(/\s+/g, '')
  return /^MLC(-[0-9A-Z]{1,8}){2,6}$/.test(code) ? code : null
}

import { buildServer } from './app.ts'
import { loadOrCreateMasterKey, sealer } from './crypto.ts'
import { openDatabase } from './store/db.ts'
import { VERSION } from './version.ts'
import { connectionInfo, lookupPublicIp } from './connection-info.ts'
import { CLOUD_BASE_URL } from './cloud/client.ts'
import { Tunnel } from './cloud/tunnel.ts'

// Modlight server: one container, one data volume. Speaks plain HTTP; put a reverse proxy with a
// certificate (Coolify, Traefik, Caddy) in front of it before it is reachable from the internet.

const env = process.env
const dataDir = env.DATA_DIR ?? '/data'
const port = Number.parseInt(env.PORT ?? '8080', 10)
const host = env.HOST ?? '0.0.0.0'

const db = openDatabase(env.DATABASE_PATH ?? `${dataDir}/modlight.db`)
const key = loadOrCreateMasterKey(env.MASTER_KEY_PATH ?? `${dataDir}/keys/master.key`)
// ModLight Cloud's tunnel, started only once the server is activated with a code.
const tunnel = new Tunnel({
  ...(env.WIREPROXY_BIN ? { command: [env.WIREPROXY_BIN] } : {}),
  ...(env.CLOUD_INFO_ADDRESS ? { infoAddress: env.CLOUD_INFO_ADDRESS } : {}),
  log: (message) => server.app.log.info(message),
})
const server = await buildServer({
  db, sealer: sealer(key),
  logger: { level: env.LOG_LEVEL ?? 'info' },
  trustProxy: env.TRUST_PROXY !== 'false',
  manager: { log: (message) => server.app.log.info(message) },
  cloud: { baseURL: env.MODLIGHT_CLOUD_URL?.trim() || CLOUD_BASE_URL, tunnel, port },
})

const code = server.pairing.codeAtStart(env.PAIRING_CODE?.trim() || null)
await server.app.listen({ port, host })
server.app.log.info(`ModLight server ${VERSION} listening on ${host}:${port}`)
// Printed plainly, not as log JSON, so it stands out in `docker logs` and Coolify's log view.
// MODLIGHT_CLOUD_CODE activates once, before the box, so the box can show the cloud address.
await server.cloud.autoActivate(env.MODLIGHT_CLOUD_CODE)
const publicIp = await lookupPublicIp(env)
console.log(connectionInfo({ env, version: VERSION, port, code, publicIp, cloudUrl: server.cloud.publicUrl(), appLanguage: server.settings.language() }).join('\n'))

// Every 10 s while something runs, every 20 s otherwise: re-read RunPod, feed the watchdogs,
// apply the rules. Without this loop nothing ever stops, so it never gives up on an error.
let stopping = false
const loop = async (): Promise<void> => {
  if (stopping) return
  try {
    await server.manager.tick()
  } catch (error) {
    server.app.log.error({ err: error }, 'tick failed')
  }
  setTimeout(loop, server.manager.isBusy() ? 10_000 : 20_000).unref()
}
void loop()

// The euro/dollar rate for Hetzner's prices and limits set in euros: the ECB publishes it once a
// working day; reading it every six hours is plenty.
const ratesLoop = async (): Promise<void> => {
  if (stopping) return
  await server.manager.refreshRates()
  setTimeout(ratesLoop, 6 * 3600_000).unref()
}
void ratesLoop()

// Prices of ready models, once a day each.
const pricesLoop = async (): Promise<void> => {
  if (stopping) return
  await server.manager.refreshPrices()
  setTimeout(pricesLoop, 3600_000).unref()
}
void pricesLoop()

// Apart from the tick, which can wait minutes on a start: every 10 s, let go of pods RunPod no
// longer has, so a pod deleted elsewhere does not linger in the app.
const reconcileLoop = async (): Promise<void> => {
  if (stopping) return
  await server.manager.reconcile().catch((error) => server.app.log.error({ err: error }, 'reconcile failed'))
  setTimeout(reconcileLoop, 10_000).unref()
}
setTimeout(reconcileLoop, 10_000).unref()

// ModLight Cloud: the tunnel kept to match the stored state (`modlight-cloud` in the container may
// change it), and the report to modlight.cloud every six hours.
const cloudLoop = async (): Promise<void> => {
  if (stopping) return
  await server.cloud.tick().catch((error) => server.app.log.error({ err: error }, 'cloud tick failed'))
  setTimeout(cloudLoop, 30_000).unref()
}
void cloudLoop()

// Pods keep running when the container stops: the server is the long-running side, and a pod
// without heartbeats stops itself after the configured minutes.
for (const signal of ['SIGTERM', 'SIGINT'] as const) {
  process.on(signal, () => {
    stopping = true
    tunnel.stop()
    server.app.log.info(`${signal}: closing; running pods stop themselves without heartbeats`)
    void server.app.close().then(() => { db.close(); process.exit(0) })
  })
}

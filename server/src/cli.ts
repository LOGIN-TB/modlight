import { Pairing } from './auth/pairing.ts'
import { TokenStore } from './auth/tokens.ts'
import { CLOUD_BASE_URL, CloudClient } from './cloud/client.ts'
import { CloudService } from './cloud/service.ts'
import { readHandshake } from './cloud/tunnel.ts'
import { connectionInfo, language, lookupPublicIp } from './connection-info.ts'
import { loadOrCreateMasterKey, sealer } from './crypto.ts'
import { openDatabase } from './store/db.ts'
import { SettingsStore } from './store/settings.ts'
import { StateStore } from './store/state.ts'
import { VERSION } from './version.ts'

// Run inside the container: `modlight-code` (a new pairing code, for another Mac or when the
// first code expired), `modlight-info` (the connection box again, with a code while nothing is
// paired) and `modlight-cloud` (activate ModLight Cloud with a code, its status, disconnect).
// Works next to the running server: SQLite in WAL mode takes the one short write, and the server
// picks up a cloud change on its next tick (within 30 seconds).

const env = process.env
const command = process.argv[2] ?? 'info'
if (command !== 'new-code' && command !== 'info' && command !== 'cloud') {
  console.error('Usage: cli.ts new-code | info | cloud [<code> | status | disconnect]')
  process.exit(2)
}
const dataDir = env.DATA_DIR ?? '/data'
const db = openDatabase(env.DATABASE_PATH ?? `${dataDir}/modlight.db`)
const port = Number.parseInt(env.PORT ?? '8080', 10)

if (command === 'cloud') {
  process.exitCode = await cloudCommand(process.argv[3] ?? 'status')
} else {
  const pairing = new Pairing(db, new TokenStore(db))
  // `info` follows the start's rule: while no device is paired, an expired code is replaced, so the
  // box never claims a pairing that has not happened. Once one is paired, it only shows an open code.
  const code = command === 'new-code' ? pairing.issue() : pairing.codeAtStart(null)
  const cloudUrl = cloudService().publicUrl()
  console.log(connectionInfo({ env, version: VERSION, port, code, publicIp: await lookupPublicIp(env), cloudUrl }).join('\n'))
}
db.close()

function cloudService(): CloudService {
  const seal = sealer(loadOrCreateMasterKey(env.MASTER_KEY_PATH ?? `${dataDir}/keys/master.key`))
  return new CloudService({
    db, settings: new SettingsStore(db, seal), store: new StateStore(db, seal),
    client: new CloudClient(env.MODLIGHT_CLOUD_URL?.trim() || CLOUD_BASE_URL), tunnel: null, port, version: VERSION,
  })
}

async function cloudCommand(argument: string): Promise<number> {
  const de = language(env) === 'de'
  const cloud = cloudService()
  if (argument === 'disconnect') {
    if (!cloud.state()) {
      console.log(de ? 'Dieser Server ist nicht mit ModLight Cloud verbunden.' : 'This server is not connected to ModLight Cloud.')
      return 0
    }
    await cloud.disconnect('modlight-cloud')
    console.log(de ? 'Getrennt. Der Tunnel schließt sich innerhalb von 30 Sekunden.' : 'Disconnected. The tunnel closes within 30 seconds.')
    return 0
  }
  if (argument !== 'status') {
    try {
      const info = await cloud.activate(argument, 'modlight-cloud')
      console.log(de
        ? `Aktiviert. In etwa 30 Sekunden ist dieser Server erreichbar unter\n  ${info.url}\nIn Claude Code, Codex oder Hermes diese Adresse und einen Zugangsschlüssel aus der ModLight-App eintragen.`
        : `Activated. In about 30 seconds this server is reachable at\n  ${info.url}\nEnter this address and an access key from the ModLight app in Claude Code, Codex or Hermes.`)
      return 0
    } catch (error) {
      console.error((error as Error).message)
      return 1
    }
  }
  const state = cloud.state()
  if (!state) {
    console.log(de
      ? `Nicht aktiviert. Code von ${CLOUD_BASE_URL} holen, dann: modlight-cloud <CODE>`
      : `Not activated. Get a code at ${CLOUD_BASE_URL}, then: modlight-cloud <CODE>`)
    return 0
  }
  const handshake = await readHandshake(env.CLOUD_INFO_ADDRESS ?? '127.0.0.1:9101')
  const tunnel = handshake === undefined ? (de ? 'läuft nicht' : 'not running')
    : handshake && Date.now() - handshake.getTime() < 200_000 ? (de ? 'verbunden' : 'connected')
      : (de ? 'verbindet …' : 'connecting…')
  console.log([
    `ModLight Cloud: https://${state.hostname}`,
    `  ${de ? 'Abo' : 'Subscription'}: ${state.status}`,
    `  Tunnel: ${tunnel}${handshake ? ` (${de ? 'letzter Handshake' : 'last handshake'} ${handshake.toISOString()})` : ''}`,
    `  ${de ? 'Zuletzt gemeldet' : 'Last report'}: ${state.lastHeartbeatAt ?? '–'}`,
    ...(state.lastError ? [`  ${de ? 'Fehler' : 'Error'}: ${state.lastError}`] : []),
  ].join('\n'))
  return 0
}

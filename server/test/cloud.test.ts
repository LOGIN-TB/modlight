import { strict as assert } from 'node:assert'
import { execFile } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs'
import { createServer, type Server as HttpServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, beforeEach, describe, test } from 'node:test'
import { buildServer, type Server } from '../src/app.ts'
import { CloudClient, CloudError, wireguardKeyPair } from '../src/cloud/client.ts'
import { normalizeCode } from '../src/cloud/model.ts'
import { CloudService } from '../src/cloud/service.ts'
import { lastHandshake, Tunnel, wireproxyConfig } from '../src/cloud/tunnel.ts'
import { connectionInfo } from '../src/connection-info.ts'
import { sealer } from '../src/crypto.ts'
import { openDatabase } from '../src/store/db.ts'

// ModLight Cloud on the server: the client against a fake modlight.cloud, the tunnel against a
// fake wireproxy, the admin routes and the command line. Nothing here reaches the internet.

const HUB_KEY = Buffer.alloc(32, 7).toString('base64')
const CODE = 'MLC-AB12C-DE34F-GH56J-K'

interface Call { path: string; body: any; authorization: string | undefined }

class FakeCloud {
  calls: Call[] = []
  activateStatus = 200
  heartbeatStatus = 200
  subscription: 'active' | 'grace' | 'expired' = 'active'
  hostname = 'blue-falcon.modlight.cloud'
  private counter = 0
  server: HttpServer = createServer(async (req, res) => {
    const chunks: Buffer[] = []
    for await (const chunk of req) chunks.push(chunk as Buffer)
    const text = Buffer.concat(chunks).toString('utf8')
    this.calls.push({ path: req.url ?? '', body: text ? JSON.parse(text) : null, authorization: req.headers.authorization })
    const json = (status: number, value: unknown): void => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(value)) }
    const config = { hostname: this.hostname, address: '10.88.0.7/32', hub: { endpoint: 'hub.modlight.cloud:51820', publicKey: HUB_KEY }, keepalive: 25 }
    if (req.url === '/api/v1/activate') {
      if (this.activateStatus !== 200) return json(this.activateStatus, { error: 'nope' })
      this.counter += 1
      return json(200, { instanceId: `inst-${this.counter}`, instanceToken: `mlt-${'x'.repeat(30)}-${this.counter}`, ...config })
    }
    if (req.url === '/api/v1/instance/heartbeat') {
      if (this.heartbeatStatus !== 200) return json(this.heartbeatStatus, { error: 'unknown instance' })
      return json(200, { status: this.subscription, ...config })
    }
    if (req.url === '/api/v1/instance/disconnect') { res.writeHead(204); res.end(); return }
    json(404, {})
  })
  url = ''
}

const cloud = new FakeCloud()
before(async () => {
  await new Promise<void>((resolve) => cloud.server.listen(0, '127.0.0.1', resolve))
  cloud.url = `http://127.0.0.1:${(cloud.server.address() as AddressInfo).port}`
})
after(() => cloud.server.close())
beforeEach(() => {
  cloud.calls = []
  cloud.activateStatus = 200
  cloud.heartbeatStatus = 200
  cloud.subscription = 'active'
})

describe('pieces', () => {
  test('a WireGuard key pair: 32 bytes each, standard base64, never twice the same', () => {
    const a = wireguardKeyPair()
    const b = wireguardKeyPair()
    for (const key of [a.privateKey, a.publicKey]) {
      assert.match(key, /^[A-Za-z0-9+/]{43}=$/)
      assert.equal(Buffer.from(key, 'base64').length, 32)
    }
    assert.notEqual(a.privateKey, b.privateKey)
  })

  test('codes are forgiven case and spaces, other text is refused', () => {
    assert.equal(normalizeCode(' mlc-ab12c-de34f-gh56j-k '), CODE)
    assert.equal(normalizeCode('MLC-AB12C DE34F'), null)
    assert.equal(normalizeCode('AAAA-BBBB-CCCC'), null)
  })

  test('the wireproxy configuration: only port 8080 inside the tunnel, handed to the local server', () => {
    const text = wireproxyConfig({ privateKey: 'PRIV', address: '10.88.0.7/32', hub: { endpoint: 'hub.modlight.cloud:51820', publicKey: HUB_KEY }, keepalive: 25, targetPort: 3000 })
    assert.match(text, /\[TCPServerTunnel\]\nListenPort = 8080\nTarget = 127\.0\.0\.1:3000/)
    assert.match(text, /Endpoint = hub\.modlight\.cloud:51820\nPersistentKeepalive = 25/)
    assert.doesNotMatch(text, /Socks5|http|AllowedIPs/i)
  })

  test('the newest handshake from the metrics dump; none before the first', () => {
    assert.equal(lastHandshake('public_key=a\nlast_handshake_time_sec=0\n'), null)
    assert.equal(lastHandshake('last_handshake_time_sec=100\nlast_handshake_time_sec=200\n')?.getTime(), 200_000)
  })

  test('the connection box puts the cloud address first and drops the reverse-proxy hint', () => {
    const box = connectionInfo({ env: { MODLIGHT_LANG: 'en' }, version: '0.15.0', port: 8080, code: null, publicIp: '203.0.113.5', cloudUrl: 'https://blue-falcon.modlight.cloud' }).join('\n')
    assert.match(box, /https:\/\/blue-falcon\.modlight\.cloud {3}\(ModLight Cloud/)
    assert.doesNotMatch(box, /reverse proxy/)
  })
})

describe('the client', () => {
  test('an answer that would put a second line into the configuration is refused', async () => {
    cloud.hostname = 'evil.modlight.cloud\nPostUp = rm -rf /'
    try {
      await assert.rejects(new CloudClient(cloud.url).activate(CODE, HUB_KEY, '0.15.0'), (e: CloudError) => e.code === 'bad_answer')
    } finally { cloud.hostname = 'blue-falcon.modlight.cloud' }
  })

  test('refusals become codes the app can show', async () => {
    const client = new CloudClient(cloud.url)
    cloud.activateStatus = 401
    await assert.rejects(client.activate(CODE, HUB_KEY, '0.15.0'), (e: CloudError) => e.code === 'invalid_code')
    cloud.activateStatus = 402
    await assert.rejects(client.activate(CODE, HUB_KEY, '0.15.0'), (e: CloudError) => e.code === 'subscription_inactive')
    cloud.heartbeatStatus = 401
    await assert.rejects(client.heartbeat('mlt-token-xxxxxxxxxxxx', '0.15.0', null), (e: CloudError) => e.code === 'unauthorized')
    await assert.rejects(new CloudClient('http://127.0.0.1:1').activate(CODE, HUB_KEY, '0.15.0'), (e: CloudError) => e.code === 'unreachable')
  })
})

describe('admin routes', () => {
  let s: Server
  let device = ''
  const admin = (method: 'GET' | 'POST', url: string, payload?: unknown) =>
    s.app.inject({ method, url, headers: { authorization: `Bearer ${device}` }, ...(payload === undefined ? {} : { payload: payload as object }) })

  beforeEach(async () => {
    s = await buildServer({ db: openDatabase(':memory:'), sealer: sealer(randomBytes(32)), wrongKeyDelayMs: 0, cloud: { baseURL: cloud.url } })
    const paired = await s.app.inject({ method: 'POST', url: '/pair', payload: { code: s.pairing.issue().code, deviceName: 'Test Mac' } })
    device = paired.json().token
  })

  test('activate: the public key goes out, the private key stays, encrypted; the address is shown', async () => {
    const before = (await admin('GET', '/admin/cloud')).json()
    assert.equal(before.activated, false)
    assert.equal(before.url, null)

    const reply = await admin('POST', '/admin/cloud/activate', { code: CODE.toLowerCase() })
    assert.equal(reply.statusCode, 200)
    assert.equal(reply.json().url, 'https://blue-falcon.modlight.cloud')
    const sent = cloud.calls.at(-1)!
    assert.equal(sent.body.code, CODE)
    assert.match(sent.body.publicKey, /^[A-Za-z0-9+/]{43}=$/)

    const privateKey = s.settings.secret('cloudWireguardKey')!
    assert.notEqual(privateKey, sent.body.publicKey)
    const stored = s.db.prepare("SELECT value, encrypted FROM settings WHERE key = 'cloudWireguardKey'").get() as { value: string; encrypted: number }
    assert.equal(stored.encrypted, 1)
    assert.ok(!stored.value.includes(privateKey))
    assert.equal((await admin('GET', '/admin/state')).json().cloud.url, 'https://blue-falcon.modlight.cloud')
    assert.equal(s.cloud.publicUrl(), 'https://blue-falcon.modlight.cloud')
  })

  test('a wrong code or an inactive subscription leaves nothing behind', async () => {
    assert.equal((await admin('POST', '/admin/cloud/activate', { code: 'hello' })).statusCode, 422)
    cloud.activateStatus = 402
    const refused = await admin('POST', '/admin/cloud/activate', { code: CODE })
    assert.equal(refused.statusCode, 402)
    assert.equal(refused.json().error.code, 'subscription_inactive')
    assert.equal(s.cloud.state(), null)
    assert.equal(s.settings.secret('cloudWireguardKey'), null)
  })

  test('heartbeat: expired takes the address away, an unknown instance becomes "replaced"', async () => {
    await admin('POST', '/admin/cloud/activate', { code: CODE })
    cloud.subscription = 'expired'
    await s.cloud.heartbeat()
    assert.equal(s.cloud.state()?.status, 'expired')
    assert.equal(s.cloud.publicUrl(), null)
    assert.match(cloud.calls.at(-1)!.authorization ?? '', /^Bearer mlt-/)

    cloud.subscription = 'active'
    await s.cloud.heartbeat()
    assert.equal(s.cloud.publicUrl(), 'https://blue-falcon.modlight.cloud')

    cloud.heartbeatStatus = 401
    await s.cloud.heartbeat()
    assert.equal(s.cloud.state()?.status, 'replaced')
  })

  test('disconnect tells the cloud and forgets keys and address', async () => {
    await admin('POST', '/admin/cloud/activate', { code: CODE })
    const reply = await admin('POST', '/admin/cloud/disconnect')
    assert.equal(reply.statusCode, 204)
    assert.equal(cloud.calls.at(-1)!.path, '/api/v1/instance/disconnect')
    assert.equal(s.cloud.state(), null)
    assert.equal(s.settings.secret('cloudInstanceToken'), null)
    assert.equal(s.settings.secret('cloudWireguardKey'), null)
  })

  test('another address: the one before is given back with its own token; the same address is not', async () => {
    await admin('POST', '/admin/cloud/activate', { code: CODE })
    const first = s.settings.secret('cloudInstanceToken')
    await admin('POST', '/admin/cloud/activate', { code: CODE })
    assert.equal(cloud.calls.at(-1)!.path, '/api/v1/activate')
    const second = s.settings.secret('cloudInstanceToken')
    assert.notEqual(first, second)
    cloud.hostname = 'wise-lynx.modlight.cloud'
    try {
      assert.equal((await admin('POST', '/admin/cloud/activate', { code: CODE })).json().url, 'https://wise-lynx.modlight.cloud')
    } finally { cloud.hostname = 'blue-falcon.modlight.cloud' }
    assert.equal(cloud.calls.at(-1)!.path, '/api/v1/instance/disconnect')
    assert.equal(cloud.calls.at(-1)!.authorization, `Bearer ${second}`)
    assert.ok(s.cloud.state())
  })

  test('without a tunnel it asks after minutes, with one after six hours; the change waits for the answer', async () => {
    let state: 'connected' | 'connecting' = 'connecting'
    const done: string[] = []
    const tunnel = { status: () => ({ state, lastHandshakeAt: null, error: null }), start: () => done.push('start'), stop: () => done.push('stop') } as unknown as Tunnel
    let now = Date.parse('2027-01-02T10:00:00Z')
    let later: (() => void) | null = null
    const service = new CloudService({
      db: s.db, settings: s.settings, store: s.store, client: new CloudClient(cloud.url), tunnel, port: 8080, version: '0.17.0',
      now: () => new Date(now), afterReply: (change) => { later = change },
    })
    await service.activate(CODE, 'test')
    assert.deepEqual(done, [], 'the answer first')
    later!()
    assert.deepEqual(done, ['start'])
    const asked = () => cloud.calls.filter((call) => call.path === '/api/v1/instance/heartbeat').length
    await service.tick()
    assert.equal(asked(), 0)
    now += 4 * 60_000
    state = 'connected'
    await service.tick()
    assert.equal(asked(), 0)
    state = 'connecting'
    cloud.heartbeatStatus = 401
    await service.tick()
    assert.equal(asked(), 1)
    assert.equal(service.state()?.status, 'replaced')
  })

  test('MODLIGHT_CLOUD_CODE activates once; after a disconnect a restart does not undo it', async () => {
    await s.cloud.autoActivate(CODE)
    assert.ok(s.cloud.state())
    await s.cloud.disconnect('test')
    const before = cloud.calls.length
    await s.cloud.autoActivate(CODE)
    assert.equal(s.cloud.state(), null)
    assert.equal(cloud.calls.length, before)
  })

  test('a client token does not reach the cloud routes', async () => {
    const client = (await admin('POST', '/admin/client-tokens', { name: 'agent' })).json().token
    const reply = await s.app.inject({ method: 'POST', url: '/admin/cloud/activate', headers: { authorization: `Bearer ${client}` }, payload: { code: CODE } })
    assert.equal(reply.statusCode, 401)
  })
})

describe('the tunnel', () => {
  const fake = join(import.meta.dirname, 'fixtures', 'fake-wireproxy.mjs')
  let port = 19_400
  const tunnel = (): Tunnel => new Tunnel({ command: [process.execPath, fake], infoAddress: `127.0.0.1:${port++}`, pollMs: 50 })
  const waitFor = async (check: () => boolean, ms = 5000): Promise<void> => {
    const until = Date.now() + ms
    while (!check()) {
      if (Date.now() > until) throw new Error('timed out')
      await new Promise((resolve) => setTimeout(resolve, 25))
    }
  }
  const config = (key = 'PRIV') => wireproxyConfig({ privateKey: key, address: '10.88.0.7/32', hub: { endpoint: 'hub.modlight.cloud:51820', publicKey: HUB_KEY }, keepalive: 25, targetPort: 8080 })
  const leftovers = () => readdirSync(tmpdir()).filter((name) => name.startsWith('modlight-tunnel-'))

  test('connects, removes the file with the private key, and stops', async () => {
    const before = leftovers().length
    const t = tunnel()
    t.start(config())
    await waitFor(() => t.status().state === 'connected')
    await waitFor(() => leftovers().length === before)
    t.stop()
    assert.equal(t.status().state, 'off')
  })

  test('a program that fails is reported and started again', async () => {
    process.env.FAKE_WIREPROXY_EXIT = '1'
    const t = tunnel()
    try {
      t.start(config())
      await waitFor(() => t.status().state === 'error')
      assert.match(t.status().error ?? '', /could not be resolved/)
    } finally {
      delete process.env.FAKE_WIREPROXY_EXIT
    }
    await waitFor(() => t.status().state === 'connected', 8000)
    t.stop()
  })

  test('a new configuration restarts it with that configuration', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'modlight-record-'))
    process.env.FAKE_WIREPROXY_RECORD = join(dir, 'seen.conf')
    const t = tunnel()
    try {
      t.start(config('FIRST'))
      await waitFor(() => existsSync(process.env.FAKE_WIREPROXY_RECORD!) && readFileSync(process.env.FAKE_WIREPROXY_RECORD!, 'utf8').includes('FIRST'))
      t.start(config('SECOND'))
      await waitFor(() => readFileSync(process.env.FAKE_WIREPROXY_RECORD!, 'utf8').includes('SECOND'))
    } finally {
      t.stop()
      delete process.env.FAKE_WIREPROXY_RECORD
      rmSync(dir, { recursive: true, force: true })
    }
  })
})

describe('modlight-cloud', () => {
  // Run asynchronously: a blocking call would stop the fake cloud in this process from answering.
  const cli = (dataDir: string, ...args: string[]): Promise<{ out: string; status: number }> =>
    new Promise((resolve) => {
      execFile(process.execPath, ['--disable-warning=ExperimentalWarning', 'src/cli.ts', 'cloud', ...args], {
        env: { PATH: process.env.PATH, DATA_DIR: dataDir, MODLIGHT_LANG: 'en', MODLIGHT_CLOUD_URL: cloud.url, CLOUD_INFO_ADDRESS: '127.0.0.1:1' },
        encoding: 'utf8',
      }, (error, stdout, stderr) => resolve({ out: stdout + stderr, status: error ? (error as { code?: number }).code ?? 1 : 0 }))
    })

  test('status, activate, status, disconnect', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'modlight-cli-cloud-'))
    try {
      assert.match((await cli(dir, 'status')).out, /Not activated/)
      cloud.activateStatus = 401
      const wrong = await cli(dir, CODE)
      assert.equal(wrong.status, 1)
      assert.match(wrong.out, /not valid/)
      cloud.activateStatus = 200
      const ok = await cli(dir, CODE)
      assert.equal(ok.status, 0, ok.out)
      assert.match(ok.out, /https:\/\/blue-falcon\.modlight\.cloud/)
      const status = (await cli(dir, 'status')).out
      assert.match(status, /Subscription: active/)
      assert.match(status, /Tunnel: not running/)
      assert.match((await cli(dir, 'disconnect')).out, /Disconnected/)
      assert.match((await cli(dir, 'status')).out, /Not activated/)
    } finally { rmSync(dir, { recursive: true, force: true }) }
  })
})

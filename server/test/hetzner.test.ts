import { strict as assert } from 'node:assert'
import { randomBytes } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { createServer, type IncomingMessage, type Server as HttpServer, type ServerResponse } from 'node:http'
import type { AddressInfo } from 'node:net'
import { after, before, beforeEach, describe, test } from 'node:test'
import { buildServer, type Server } from '../src/app.ts'
import { sealer } from '../src/crypto.ts'
import { openDatabase } from '../src/store/db.ts'
import { hetznerOffers } from '../src/providers/hetzner.ts'
import { specPath } from '../src/spec.ts'

// Hetzner models on the server, against a fake Hetzner Inference API: the server's token, no Venice
// parameters, costs counted in euros and booked in dollars, the monthly limit counted, Hetzner's
// plain-text errors mapped. Nothing here reaches the internet.

class FakeHetzner {
  requests: Array<{ path: string; auth: string; body: any }> = []
  modelsDown = false
  /** The price list as modlight.ai publishes it; null is down. */
  priceList: any = null
  handle = async (req: IncomingMessage, res: ServerResponse): Promise<void> => {
    const chunks: Buffer[] = []
    for await (const chunk of req) chunks.push(chunk as Buffer)
    const text = Buffer.concat(chunks).toString('utf8')
    const body = text ? JSON.parse(text) : null
    const path = req.url ?? ''
    const auth = req.headers.authorization ?? ''
    this.requests.push({ path, auth, body })
    const plain = (status: number, value: string): void => {
      res.writeHead(status, { 'content-type': 'text/plain' })
      res.end(value)
    }
    if (path === '/prices.json') return this.priceList ? plain(200, JSON.stringify(this.priceList)) : plain(404, 'not found')
    if (auth !== 'Bearer hetzner-token') return plain(401, 'unauthorized')
    if (path === '/v1/models') {
      if (this.modelsDown) return plain(503, 'try later')
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ object: 'list', data: [{ id: 'zai-org/GLM-5.3', max_model_len: 1048576 }, { id: 'BAAI/bge-m3' }, { id: 'Example/Neu-2', max_model_len: 262144 }] }))
      return
    }
    if (path === '/v1/chat/completions') {
      const prompt = body.messages?.at(-1)?.content
      if (prompt === 'limit') return plain(429, 'ResourceExhausted - token limit exceeded')
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ id: 'chatcmpl-1', object: 'chat.completion',
        choices: [{ index: 0, message: { role: 'assistant', content: 'Moin' }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 1_000_000, completion_tokens: 100_000, prompt_tokens_details: { cached_tokens: 200_000 } } }))
      return
    }
    plain(404, 'route not found')
  }
}

function listen(handler: (req: IncomingMessage, res: ServerResponse) => void): Promise<{ server: HttpServer; url: string }> {
  return new Promise((resolve) => {
    const server = createServer(handler)
    server.listen(0, '127.0.0.1', () => resolve({ server, url: `http://127.0.0.1:${(server.address() as AddressInfo).port}` }))
  })
}

const MODEL_ID = '7A2B3C4D-0000-4000-8000-00000000BB01'
const bundled = JSON.parse(readFileSync(specPath('data/hetzner-models.json'), 'utf8'))
const offer = hetznerOffers(bundled, null).find((o) => o.providerModelId === 'zai-org/GLM-5.3')!

function hetznerModel(): object {
  return {
    id: MODEL_ID, name: 'glm', repoId: offer.providerModelId, format: 'unknown', weightBytes: 0,
    nativeContextTokens: offer.contextTokens, contextTokens: offer.contextTokens, keepDisk: false, provider: 'hetzner',
    schedule: { enabled: false, timezone: 'UTC', weekdays: [1], startAt: '08:00', stopAt: '18:00', idleStopMinutes: 30, maxRuntimeHours: 12 },
    api: { providerModelId: offer.providerModelId, displayName: offer.displayName, privacy: offer.privacy, capabilities: offer.capabilities,
      pricing: offer.pricing, pricedAt: '2026-12-08T10:00:00Z' },
  }
}

describe('Hetzner models on the server', () => {
  let hetzner: FakeHetzner
  let server: HttpServer
  let hetznerURL = ''
  let s: Server
  let device = ''
  let client = ''
  let clock = new Date()

  before(async () => {
    hetzner = new FakeHetzner()
    const h = await listen(hetzner.handle)
    server = h.server
    hetznerURL = h.url
  })
  after(() => server.close())

  beforeEach(async () => {
    hetzner.requests = []
    hetzner.priceList = null
    clock = new Date()
    s = await buildServer({
      db: openDatabase(':memory:'), sealer: sealer(randomBytes(32)), wrongKeyDelayMs: 0,
      manager: { now: () => clock, priceListURL: `${hetznerURL}/prices.json`, runpodBase: 'http://127.0.0.1:9', apiBaseURL: (p) => (p === 'hetzner' ? `${hetznerURL}/v1` : null) },
    })
    s.store.setMeta('exchangeRates', JSON.stringify({ usdPerEur: 1.1, date: '2026-12-07' }))
    const code = s.pairing.issue().code
    device = (await s.app.inject({ method: 'POST', url: '/pair', payload: { code, deviceName: 'Test Mac' } })).json().token
    await admin('PATCH', '/admin/settings', { dailyLimitUsd: 10 })
    const put = await admin('PUT', `/admin/models/${MODEL_ID}`, hetznerModel())
    assert.equal(put.statusCode, 200, put.body)
    client = (await admin('POST', '/admin/client-tokens', { name: 'agent', models: null })).json().token
  })

  const admin = (method: 'GET' | 'POST' | 'PUT' | 'PATCH', url: string, payload?: unknown) =>
    s.app.inject({ method, url, headers: { authorization: `Bearer ${device}` }, ...(payload === undefined ? {} : { payload: payload as object }) })
  const agent = (url: string, payload: object) =>
    s.app.inject({ method: 'POST', url, headers: { authorization: `Bearer ${client}` }, payload })
  const settle = () => new Promise((resolve) => setTimeout(resolve, 20))

  test('a Hetzner token is checked, stored write-only, and the catalog follows what it may use', async () => {
    assert.equal((await admin('POST', '/admin/settings/verify/hetzner', { apiKey: 'nope' })).json().result, 'invalid')
    assert.equal((await admin('POST', '/admin/settings/verify/hetzner', { apiKey: 'hetzner-token' })).json().result, 'valid')
    assert.equal((await admin('POST', '/admin/settings/verify/runpod', {})).statusCode, 404)
    await admin('PATCH', '/admin/settings', { hetznerApiKey: 'hetzner-token', providerMonthlyLimits: { hetzner: 10 } })
    const settings = (await admin('GET', '/admin/settings')).json()
    assert.equal(settings.hasHetznerKey, true)
    assert.equal(JSON.stringify(settings).includes('hetzner-token'), false)
    const catalog = (await admin('GET', '/admin/catalog/hetzner')).json()
    assert.deepEqual(catalog.models.map((m: { providerModelId: string }) => m.providerModelId), ['zai-org/GLM-5.3', 'BAAI/bge-m3', 'Example/Neu-2'])
    assert.deepEqual(catalog.models.at(-1).traits, ['eu', 'unpriced'])
    // A list that cannot be read is said, not covered up with the bundled one.
    hetzner.modelsDown = true
    const down = await admin('GET', '/admin/catalog/hetzner')
    hetzner.modelsDown = false
    assert.equal(down.statusCode, 502)
    assert.equal(down.json().error.code, 'provider_unreachable')
    const state = (await admin('GET', '/admin/state')).json()
    assert.deepEqual(state.accounts.hetzner.balances, [{ currency: 'EUR', amount: 10 }])
  })

  test('published prices reach the catalog and the models without an update', async () => {
    await admin('PATCH', '/admin/settings', { hetznerApiKey: 'hetzner-token' })
    const input = async (): Promise<Record<string, number>> => Object.fromEntries((await admin('GET', '/admin/catalog/hetzner')).json()
      .models.map((m: { providerModelId: string; pricing: { input: number } }) => [m.providerModelId, m.pricing.input]))
    const model = async () => (await admin('GET', '/admin/state')).json().models.find((m: { id: string }) => m.id.toUpperCase() === MODEL_ID).api
    assert.deepEqual(await input(), { 'zai-org/GLM-5.3': 0.63, 'BAAI/bge-m3': 0.01, 'Example/Neu-2': 0 })
    assert.ok(hetzner.requests.filter((r) => r.path === '/prices.json').every((r) => r.auth === ''), 'the token stays away from modlight.ai')

    hetzner.priceList = structuredClone(bundled)
    hetzner.priceList.pricedAt = '2099-01-01'
    hetzner.priceList.models[0].pricing.input = 0.5
    hetzner.priceList.models.push({ id: 'Example/Neu-2', contextTokens: 262144, pricing: { input: 0.2, output: 0.8 } })
    assert.equal((await input())['zai-org/GLM-5.3'], 0.63, 'a failure is not repeated at once')
    clock = new Date(clock.getTime() + 6 * 60_000)
    assert.deepEqual(await input(), { 'zai-org/GLM-5.3': 0.5, 'BAAI/bge-m3': 0.01, 'Example/Neu-2': 0.2 })
    await input()
    assert.equal(hetzner.requests.filter((r) => r.path === '/prices.json').length, 2, 'then once an hour')

    // Hetzner down: the model keeps its price and is asked again next time.
    hetzner.modelsDown = true
    await s.manager.refreshPrices()
    hetzner.modelsDown = false
    assert.equal((await model()).pricing.input, 0.63)
    await s.manager.refreshPrices()
    assert.equal((await model()).pricing.input, 0.5)
    const asked = hetzner.requests.length
    await s.manager.refreshPrices()
    assert.equal(hetzner.requests.length, asked, 'once a day is enough')

    // modlight.ai down: the last download stays.
    hetzner.priceList = null
    clock = new Date(clock.getTime() + 25 * 3600_000)
    await s.manager.refreshPrices()
    assert.equal((await model()).pricing.input, 0.5)
  })

  test('requests use the token, are counted in euros, booked in dollars, and errors answer like Modlight', async () => {
    const missing = await agent('/v1/chat/completions', { model: 'glm', messages: [{ role: 'user', content: 'Hi' }] })
    assert.equal(missing.json().error.code, 'setup_incomplete')
    await admin('PATCH', '/admin/settings', { hetznerApiKey: 'hetzner-token', providerMonthlyLimits: { hetzner: 10 } })

    const r = await agent('/v1/chat/completions', { model: 'glm', messages: [{ role: 'system', content: 'Agent.' }, { role: 'user', content: 'Hi' }] })
    assert.equal(r.statusCode, 200, r.body)
    const sent = hetzner.requests.at(-1)!
    assert.equal(sent.path, '/v1/chat/completions')
    assert.equal(sent.auth, 'Bearer hetzner-token')
    assert.equal(sent.body.model, 'zai-org/GLM-5.3')
    assert.equal(sent.body.venice_parameters, undefined)
    assert.equal(sent.body.prompt_cache_key, undefined)
    await settle()

    // 800 000 plain + 200 000 cached in, 100 000 out: 0.7876 € = 0.86636 $ at 1.10.
    const state = (await admin('GET', '/admin/state')).json()
    const today = Object.keys(state.spendByDay)[0]!
    assert.ok(Math.abs(state.spendByDay[today] - 0.86636) < 1e-9)
    assert.ok(Math.abs(state.accounts.hetzner.spentThisMonth.amount - 0.7876) < 1e-9)
    assert.ok(Math.abs(state.accounts.hetzner.balances[0].amount - (10 - 0.7876)) < 1e-9)

    const limit = await agent('/v1/chat/completions', { model: 'glm', messages: [{ role: 'user', content: 'limit' }] })
    assert.equal(limit.statusCode, 402)
    assert.equal(limit.json().error.code, 'provider_key_limit')
    assert.equal((await agent('/v1/completions', { model: 'glm', prompt: 'Hi' })).statusCode, 404)
  })

  test('a new currency converts the limits; limits in euros are compared at the rate', async () => {
    await admin('PATCH', '/admin/settings', { hetznerApiKey: 'hetzner-token', dailyLimitUsd: 11, monthlyLimitUsd: 110 })
    const eur = (await admin('PATCH', '/admin/settings', { currency: 'EUR' })).json()
    assert.equal(eur.currency, 'EUR')
    assert.equal(eur.dailyLimitUsd, 10)
    assert.equal(eur.monthlyLimitUsd, 100)
    const spend = (await admin('GET', '/admin/state')).json().spend
    assert.ok(Math.abs(spend.dailyLimitUsd - 11) < 1e-9, 'the snapshot keeps dollars')

    await admin('PATCH', '/admin/settings', { dailyLimitUsd: 0.5 })
    await agent('/v1/chat/completions', { model: 'glm', messages: [{ role: 'user', content: 'Hi' }] })
    await settle()
    const refused = await agent('/v1/chat/completions', { model: 'glm', messages: [{ role: 'user', content: 'Hi' }] })
    assert.equal(refused.statusCode, 429, '0.87 $ spent is more than 0.50 € = 0.55 $')
    assert.equal(refused.json().error.code, 'spend_limit')
  })
})

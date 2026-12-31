import { strict as assert } from 'node:assert'
import { randomBytes } from 'node:crypto'
import { beforeEach, describe, test } from 'node:test'
import { buildServer, type Server } from '../src/app.ts'
import { sealer } from '../src/crypto.ts'
import { modlightModel } from '../src/model.ts'
import { openDatabase } from '../src/store/db.ts'
import { VERSION } from '../src/version.ts'

const MODEL_ID = '6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0001'
const RUNPOD_KEY = 'rpa_SECRETSECRETSECRET'

describe('diagnostics for feedback', () => {
  let s: Server
  let device = ''
  const get = (token: string) => s.app.inject({ method: 'GET', url: '/admin/diagnostics', headers: { authorization: `Bearer ${token}` } })

  beforeEach(async () => {
    s = await buildServer({ db: openDatabase(':memory:'), sealer: sealer(randomBytes(32)), wrongKeyDelayMs: 0 })
    const paired = await s.app.inject({ method: 'POST', url: '/pair', payload: { code: s.pairing.issue().code, deviceName: 'Janes MacBook' } })
    device = paired.json().token
  })

  test('only a paired app may read them', async () => {
    assert.equal((await get('')).statusCode, 401)
    assert.equal((await get(s.tokens.issue('client', 'n8n', null).token)).statusCode, 401)
  })

  test('an empty server answers too', async () => {
    const reply = await get(device)
    assert.equal(reply.statusCode, 200)
    assert.equal(reply.json().version, VERSION)
    assert.match(reply.json().text, /Models: 0/)
  })

  test('versions, setup, model states and errors, but no keys, names or addresses', async () => {
    s.settings.update({ runpodApiKey: RUNPOD_KEY })
    const access = s.tokens.issue('client', 'Laptop of Jane', null).token
    s.store.saveModel(modlightModel.parse({
      id: MODEL_ID, name: 'client-smith', repoId: 'Qwen/Qwen3-8B-AWQ', format: 'awq', weightBytes: 6.1e9, contextTokens: 32768, keepDisk: true,
      schedule: { enabled: false, timezone: 'Europe/Berlin', weekdays: [1], startAt: '08:00', stopAt: '18:00', idleStopMinutes: 30, maxRuntimeHours: 12 },
    }))
    s.store.updateRun(MODEL_ID, (run) => {
      run.phase = 'failed'
      run.podId = 'abc123podid'
      run.lastReason = 'start-failed'
      run.lastMessage = `client-smith: https://abc123podid-8000.proxy.runpod.net refused ${access}`
    })
    await s.app.inject({ method: 'POST', url: `/admin/client-tokens`, headers: { authorization: `Bearer ${device}` }, payload: { name: 'Secret project' } })

    const { text } = (await get(device)).json() as { text: string }
    assert.match(text, /RunPod yes, Venice no/)
    assert.match(text, /Paired apps: 1, access keys: 2/)
    assert.match(text, /1\. runpod, Qwen\/Qwen3-8B-AWQ, awq, context 32768/)
    assert.match(text, /Last reason: start-failed/)
    assert.match(text, /Last message: <model 1>: <address> refused <key>/)
    assert.match(text, /client token created/)
    for (const hidden of [RUNPOD_KEY, access, device, 'client-smith', 'abc123podid', 'Jane', 'Secret project']) {
      assert.ok(!text.includes(hidden), `${hidden} must not be in the diagnostics`)
    }
  })
})

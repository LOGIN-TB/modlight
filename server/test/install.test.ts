import { strict as assert } from 'node:assert'
import { spawnSync } from 'node:child_process'
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { afterEach, beforeEach, describe, test } from 'node:test'

// install.sh from start to end with a stand-in for docker, which only answers what the script asks.
const DOCKER = `#!/bin/sh
case "$*" in
  "compose ps -q"*) [ -n "$FAKE_RUNNING" ] && echo abc; exit 0 ;;
  "compose port"*) grep -q '"8080:8080"' docker-compose.yml && p=8080 || p=$(sed -n 's/^MODLIGHT_PORT=//p' .env); echo "0.0.0.0:$p" ;;
  "ps --format"*) echo "$FAKE_PORTS" ;;
  "compose up"*) [ -z "$FAKE_UP_FAILS" ] ;;
  *modlight-info*) echo "BOX $*" ;;
esac
`
// Nothing listens here, whatever the machine running the tests does.
const SS = '#!/bin/sh\nexit 0\n'

const OLD_COMPOSE = `services:
  modlight:
    image: ghcr.io/login-tb/modlight-server:latest
    environment:
      - MODLIGHT_LANG=\${MODLIGHT_LANG:-en}
    ports:
      - "8080:8080"
`

describe('install.sh', () => {
  let dir = ''
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'modlight-install-'))
    mkdirSync(join(dir, 'bin'))
    for (const [name, text] of [['docker', DOCKER], ['ss', SS]] as const) {
      writeFileSync(join(dir, 'bin', name), text)
      chmodSync(join(dir, 'bin', name), 0o755)
    }
  })
  afterEach(() => rmSync(dir, { recursive: true, force: true }))

  const run = (env: Record<string, string> = {}): { out: string; status: number | null } => {
    const r = spawnSync('sh', [resolve('install.sh')], {
      cwd: dir, encoding: 'utf8',
      env: { PATH: `${join(dir, 'bin')}:${process.env.PATH}`, MODLIGHT_DIR: '.', MODLIGHT_RAW: `file://${resolve('.')}`, HOST_IP: '10.0.0.5', ...env },
    })
    return { out: r.stdout + r.stderr, status: r.status }
  }
  const file = (name: string): string => readFileSync(join(dir, name), 'utf8')

  test('a new server gets port 7636; an English machine leaves the language open', () => {
    const { out, status } = run({ LANG: 'C.UTF-8' })
    assert.equal(status, 0, out)
    assert.match(file('.env'), /^MODLIGHT_PORT=7636$/m)
    assert.doesNotMatch(file('.env'), /MODLIGHT_LANG/)
    assert.match(out, /BOX .*-e MODLIGHT_LANG= .*HOST_PORT=7636/)
  })

  test('a taken port: the next free one, in German on a German machine', () => {
    const { out } = run({ LANG: 'de_DE.UTF-8', FAKE_PORTS: '0.0.0.0:7636->80/tcp, [::]:7637->1/tcp' })
    assert.match(out, /Port 7636 ist auf diesem Rechner belegt, der Server bekommt 7638/)
    assert.match(file('.env'), /^MODLIGHT_LANG=de$/m)
    // An update keeps the port, and a language given now replaces the earlier one.
    const again = run({ MODLIGHT_LANG: 'en', FAKE_RUNNING: '1', FAKE_PORTS: '0.0.0.0:7638->8080/tcp' })
    assert.match(again.out, /HOST_PORT=7638/)
    assert.match(file('.env'), /^MODLIGHT_LANG=en$/m)
    assert.equal(file('.env').match(/MODLIGHT_/g)?.length, 2)
  })

  test('a server from before 0.17 stays on 8080 until MODLIGHT_PORT moves it', () => {
    writeFileSync(join(dir, 'docker-compose.yml'), OLD_COMPOSE)
    const stays = run({ FAKE_RUNNING: '1' })
    assert.match(stays.out, /stays on port 8080/)
    assert.match(stays.out, /HOST_PORT=8080/)
    assert.equal(file('docker-compose.yml'), OLD_COMPOSE)
    const moved = run({ FAKE_RUNNING: '1', MODLIGHT_PORT: '7636' })
    assert.match(moved.out, /HOST_PORT=7636/)
    assert.ok(file('docker-compose.yml').includes('- "${MODLIGHT_PORT:-7636}:8080"'))
    assert.ok(file('docker-compose.yml').includes('- HOST_PORT=${MODLIGHT_PORT:-7636}'))
  })

  test('docker refuses, or the port is no number: says what to do', () => {
    assert.match(run({ FAKE_UP_FAILS: '1' }).out, /choose another: MODLIGHT_PORT=/)
    const wrong = run({ MODLIGHT_PORT: 'abc' })
    assert.equal(wrong.status, 1)
    assert.match(wrong.out, /must be a number/)
  })
})

// Stands in for wireproxy in the tunnel tests: reads -c and -i like it, answers /metrics with a
// fresh handshake, and records the configuration it was given. FAKE_WIREPROXY_EXIT makes it fail.
import { readFileSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'

const arg = (flag) => process.argv[process.argv.indexOf(flag) + 1]
const config = readFileSync(arg('-c'), 'utf8')
if (process.env.FAKE_WIREPROXY_RECORD) writeFileSync(process.env.FAKE_WIREPROXY_RECORD, config)
if (process.env.FAKE_WIREPROXY_EXIT) {
  console.error('peer endpoint could not be resolved')
  process.exit(1)
}
const [host, port] = arg('-i').split(':')
createServer((req, res) => {
  console.log(`Health metric request: ${req.url}`)
  if (req.url !== '/metrics') { res.writeHead(404); res.end(); return }
  res.end(`private_key=REDACTED\npublic_key=abc\nlast_handshake_time_sec=${Math.floor(Date.now() / 1000)}\nlast_handshake_time_nsec=0\n`)
}).listen(Number(port), host)
process.on('SIGTERM', () => process.exit(0))

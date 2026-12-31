import { arch, release, type } from 'node:os'
import type { TokenStore } from './auth/tokens.ts'
import type { CloudService } from './cloud/service.ts'
import { isPod } from './model.ts'
import type { Db } from './store/db.ts'
import type { SettingsStore } from './store/settings.ts'
import type { StateStore } from './store/state.ts'
import { VERSION } from './version.ts'

// What the app offers to attach to feedback about this server ("Send Feedback…"). The user reads
// the text before it leaves the Mac, and it goes out only with their consent. It must never hold
// keys, addresses, prompts or the names the user gave models, access keys and devices.

/**
 * Takes addresses, keys and given names out of a message. The same rules run in the app
 * (Feedback.swift); spec/cases/feedback.json holds both to them.
 */
export function redact(text: string, names: string[] = []): string {
  let out = text
  const numbered = names.map((name, i) => ({ name, label: `<model ${i + 1}>` })).filter((n) => n.name.length >= 3)
  // Longest first, so "coder-30b" is not cut up by "coder".
  for (const { name, label } of numbered.sort((a, b) => b.name.length - a.name.length)) out = out.replaceAll(name, label)
  return out
    .replace(/https?:\/\/[^\s"'<>)]+/gi, '<address>')
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/g, '<email>')
    .replace(/\b(?:[A-Za-z0-9-]+\.)+(?:local|modlight\.cloud|runpod\.net)\b/gi, '<address>')
    .replace(/\b\d{1,3}(?:\.\d{1,3}){3}\b/g, '<ip>')
    .replace(/\bBearer\s+[^\s"']+/gi, 'Bearer <key>')
    .replace(/\b(?:rpa_|hf_|sk-|mld-|ml-|MLC-|VENICE)[A-Za-z0-9_-]{8,}/g, '<key>')
    .replace(/\b[A-Za-z0-9_]{32,}\b/g, '<key>')
    .replace(/\/(Users|home)\/[^\s/"']+/g, '/$1/<user>')
}

export interface Diagnostics { version: string; os: string; text: string }

interface Sources { db: Db; tokens: TokenStore; settings: SettingsStore; store: StateStore; cloud: CloudService }

const yes = (value: boolean): string => (value ? 'yes' : 'no')

export function diagnostics(d: Sources, now = new Date()): Diagnostics {
  const os = `${type()} ${release()} ${arch()}`
  const settings = d.settings.read()
  const models = d.store.models()
  const names = models.map((m) => m.name)
  const cloud = d.cloud.info()
  const lines = [
    `ModLight server ${VERSION}`,
    `Created: ${now.toISOString()}`,
    `System: ${os}, Node ${process.version}, up ${Math.round(process.uptime() / 60)} min`,
    '',
    'Setup',
    `  Keys stored: RunPod ${yes(d.settings.secret('runpodApiKey') !== null)}, Venice ${yes(d.settings.secret('veniceApiKey') !== null)}, Hetzner ${yes(d.settings.secret('hetznerApiKey') !== null)}, Hugging Face ${yes(d.settings.secret('huggingFaceToken') !== null)}`,
    `  Paired apps: ${d.tokens.activeDevices()}, access keys: ${d.tokens.list('client').filter((t) => t.revokedAt === null).length}`,
    `  Region: ${settings.hostingRegion}, Secure Cloud only: ${yes(settings.secureCloudOnly)}, wake on request: ${yes(settings.wakeOnRequest)}`,
    `  Safety stop: ${settings.heartbeatMinutes} min, wait for a start: ${settings.wakeWaitSeconds} s, replacement card: +${settings.fallbackPriceStepPercent} %`,
    `  Limits set: day ${yes(settings.dailyLimitUsd !== null)}, month ${yes(settings.monthlyLimitUsd !== null)}, currency ${settings.currency}, time zone ${settings.timezone}`,
    `  ModLight Cloud: ${cloud.activated ? `${cloud.status}, tunnel ${cloud.tunnel}` : 'not activated'}`,
    ...(cloud.lastError ? [`    Last error: ${redact(cloud.lastError, names)}`] : []),
    '',
    `Models: ${models.length}`,
  ]
  models.forEach((model, i) => {
    const run = d.store.run(model.id)
    lines.push(`  ${i + 1}. ${model.provider}, ${model.api?.providerModelId ?? model.repoId}, ${model.format}, context ${model.contextTokens}, concurrency ${model.concurrency}`)
    if (!isPod(model)) return
    lines.push(`     ${run.phase}, pod ${run.podStatus ?? 'none'}, card ${run.gpuName ?? model.preferredGPUName ?? model.preferredGPU?.gpuId ?? 'not chosen'}, data center ${run.dataCenterId ?? 'unknown'}, keeps its disk: ${yes(model.keepDisk)}`)
    if (run.lastReason) lines.push(`     Last reason: ${run.lastReason}`)
    if (run.lastMessage) lines.push(`     Last message: ${redact(run.lastMessage, names)}`)
  })
  // Only what was done and when: the details name models, devices and keys.
  const actions = d.db.prepare('SELECT at, action FROM audit_log ORDER BY id DESC LIMIT 20').all() as Array<{ at: string; action: string }>
  lines.push('', 'Last actions', ...(actions.length > 0 ? actions.map((a) => `  ${a.at} ${a.action}`) : ['  none']))
  return { version: VERSION, os, text: `${lines.join('\n')}\n` }
}

import { readFileSync } from 'node:fs'
import type { ModlightModel } from '../model.ts'
import { providerName } from '../providers/api.ts'
import { specPath } from '../spec.ts'

// The model list in Codex's own format. Codex asks an https gateway for `/models?client_version=…`
// at the start and shows what it finds under `/model` (codex-rs/protocol, ModelInfo). The same
// answer as Codex's own stand-in for an unknown model, plus the real context, held to
// spec/cases/codex-models.json. Port of CodexModels.swift.

/** Codex reads at most 1 MiB; each model carries the 21 KB of instructions. */
const MOST_MODELS = 40

export function codexModels(models: ModlightModel[]): Record<string, unknown>[] {
  return models.slice(0, MOST_MODELS).map((model, index) => {
    const pod = model.provider === 'runpod'
    return {
      slug: model.name, display_name: model.name,
      description: pod ? 'On your own graphics card. If it is stopped, the first request starts it.' : `Served by ${providerName(model.provider)}.`,
      supported_reasoning_levels: [], shell_type: 'unified_exec', visibility: 'list', supported_in_api: true, priority: index,
      availability_nux: null, upgrade: null, support_verbosity: false, default_verbosity: null, apply_patch_tool_type: null,
      truncation_policy: { mode: 'bytes', limit: 10_000 }, context_window: model.contextTokens, max_context_window: model.contextTokens,
      experimental_supported_tools: [], input_modalities: !pod && model.api?.capabilities.includes('vision') ? ['text', 'image'] : ['text'],
      // Required by older versions of Codex.
      supports_reasoning_summaries: false, supports_parallel_tool_calls: false,
    }
  })
}

let instructions: string | null = null

/** With the instructions Codex requires for every model: its own ones for unknown models. */
export function codexCatalog(models: ModlightModel[]): Record<string, unknown>[] {
  instructions ??= readFileSync(specPath('data/codex-instructions.md'), 'utf8')
  return codexModels(models).map((m) => ({ ...m, base_instructions: instructions }))
}

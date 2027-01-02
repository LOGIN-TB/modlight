import { readFileSync } from 'node:fs'
import type { InferenceEngine, ModlightModel } from '../model.ts'
import { specPath } from '../spec.ts'

// Strata and Basalt: which models and cards they serve, and which version a pod gets. Port of
// EngineCatalog.swift; both read spec/data/engines.json.

interface Engine { image: string; minCudaVersion: string; cards: string; diskFactor: number; env: Record<string, string> }
interface EngineModel {
  engine: InferenceEngine
  repoIds: string[]
  /** Missing: every quantisation, because the engine loads a file of its own. */
  quants?: string[]
  weightBytes?: number
  cardBytes?: number
  env: Record<string, string>
}
const catalog = JSON.parse(readFileSync(specPath('data/engines.json'), 'utf8')) as { engines: Record<string, Engine>; models: EngineModel[] }

export const engineEntry = (engine: InferenceEngine): Engine | undefined => catalog.engines[engine]

export type EngineInput = Pick<ModlightModel, 'format' | 'repoId' | 'quant' | 'engineChoice' | 'weightBytes'>

const find = (engine: InferenceEngine, model: EngineInput): EngineModel | undefined =>
  catalog.models.find((m) => m.engine === engine && m.repoIds.some((id) => id.toLowerCase() === model.repoId.toLowerCase())
    && (!m.quants || (model.quant != null && m.quants.includes(model.quant))))

/** The user's choice where the catalog has this model for it, else the usual engine for the format. */
export function engineOf(model: EngineInput): InferenceEngine {
  const choice = model.engineChoice
  if ((choice === 'strata' || choice === 'basalt') && find(choice, model)) return choice
  return model.format === 'gguf' ? 'llamaCpp' : 'vllm'
}

export const engineModel = (model: EngineInput): EngineModel | undefined => find(engineOf(model), model)
/** What a pod downloads, and what of it the card holds. */
export const downloadBytes = (model: EngineInput): number => engineModel(model)?.weightBytes ?? model.weightBytes
export const cardBytes = (model: EngineInput): number => engineModel(model)?.cardBytes ?? downloadBytes(model)
export const isExperimental = (engine: InferenceEngine): boolean => engineEntry(engine) !== undefined

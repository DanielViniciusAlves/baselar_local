import { EMBEDDING_MODEL, GeminiError, requestGemini } from './client'

export const EMBEDDING_PROFILE = Object.freeze({
  model: EMBEDDING_MODEL,
  dimensions: 768,
  formatRevision: 'asymmetric-search-v1',
})

const MAX_INPUT_BYTES = 12_000
const MAX_CONCURRENT_EMBEDDINGS = 4
let activeEmbeddings = 0

async function embed(text: string, prefix: string): Promise<number[]> {
  if (!text.trim() || Buffer.byteLength(text) > MAX_INPUT_BYTES) {
    throw new GeminiError('invalid-input')
  }
  if (activeEmbeddings >= MAX_CONCURRENT_EMBEDDINGS) throw new GeminiError('gemini-busy')

  activeEmbeddings++
  try {
    const response = (await requestGemini('embedding', {
      content: { parts: [{ text: prefix + text }] },
      output_dimensionality: EMBEDDING_PROFILE.dimensions,
    })) as { embedding?: { values?: unknown } } | null
    const values = response?.embedding?.values
    if (
      !Array.isArray(values) ||
      values.length !== EMBEDDING_PROFILE.dimensions ||
      !values.every((value) => typeof value === 'number' && Number.isFinite(Math.fround(value))) ||
      !values.some((value) => Math.fround(value) !== 0)
    ) {
      throw new GeminiError('gemini-invalid-response')
    }
    return values
  } finally {
    activeEmbeddings--
  }
}

export function embedPassage(text: string): Promise<number[]> {
  return embed(text, 'title: none | text: ')
}

export function embedQuery(text: string): Promise<number[]> {
  return embed(text, 'task: search result | query: ')
}

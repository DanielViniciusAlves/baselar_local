import { readFile } from 'node:fs/promises'

const API_KEY_PATH = '/run/baselar/gemini-api-key'
const API_ORIGIN = 'https://generativelanguage.googleapis.com'

export const EMBEDDING_MODEL = 'gemini-embedding-2'

const operations = {
  embedding: {
    path: `/v1beta/models/${EMBEDDING_MODEL}:embedContent`,
    timeout: 15_000,
    bytes: 32_768,
  },
  speech: { path: '/v1beta/interactions', timeout: 30_000, bytes: 4 * 1024 * 1024 },
} as const

const failures = {
  'gemini-key-missing': [503, 'Add a Gemini API key in Settings to use AI features.', false],
  'gemini-key-rejected': [
    503,
    'Check that your Gemini API key is valid and has model access.',
    false,
  ],
  'gemini-billing-required': [
    402,
    'Gemini billing is blocking this request. Check the API project’s billing and credits in Google AI Studio, then retry.',
    false,
  ],
  'gemini-quota': [
    429,
    'Gemini quota was exceeded. Wait or check your Gemini quota and billing.',
    true,
  ],
  'gemini-unavailable': [503, 'Gemini is temporarily unavailable. Try again shortly.', true],
  'gemini-timeout': [503, 'Gemini took too long to respond. Try again.', true],
  'gemini-busy': [503, 'Gemini requests are busy. Try again shortly.', true],
  'gemini-request-rejected': [
    422,
    'Gemini rejected the request. Try a different or shorter text.',
    false,
  ],
  'gemini-invalid-response': [503, 'Gemini returned an unusable response. Try again.', true],
  'invalid-input': [400, 'Provide nonblank text within the allowed length.', false],
} as const

export class GeminiError extends Error {
  readonly statusCode: number
  readonly retryable: boolean

  constructor(readonly code: keyof typeof failures) {
    const [statusCode, message, retryable] = failures[code]
    super(message)
    this.name = 'GeminiError'
    this.statusCode = statusCode
    this.retryable = retryable
  }
}

async function readKey(): Promise<string | undefined> {
  try {
    const key = (await readFile(API_KEY_PATH, 'utf8')).trim()
    return /^[!-~]{1,512}$/.test(key) ? key : undefined
  } catch {
    return undefined
  }
}

export async function configured(): Promise<boolean> {
  return Boolean(await readKey())
}

async function readJson(response: Response, maxBytes: number): Promise<unknown> {
  if (!response.body) throw new GeminiError('gemini-invalid-response')
  const reader = response.body.getReader()
  const chunks: Uint8Array[] = []
  let bytes = 0
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      bytes += value.byteLength
      if (bytes > maxBytes) throw new GeminiError('gemini-invalid-response')
      chunks.push(value)
    }
  } finally {
    void reader.cancel().catch(() => {})
    reader.releaseLock()
  }

  try {
    return JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'))
  } catch {
    throw new GeminiError('gemini-invalid-response')
  }
}

async function responseError(response: Response): Promise<GeminiError> {
  if (response.status === 400) {
    const body = (await readJson(response, 8192).catch(() => undefined)) as
      { error?: { details?: { reason?: unknown }[] } } | undefined
    const details = body?.error?.details
    if (Array.isArray(details) && details.some((detail) => detail?.reason === 'API_KEY_INVALID')) {
      return new GeminiError('gemini-key-rejected')
    }
    return new GeminiError('gemini-request-rejected')
  }

  void response.body?.cancel().catch(() => {})
  if (response.status === 401 || response.status === 403)
    return new GeminiError('gemini-key-rejected')
  if (response.status === 402) return new GeminiError('gemini-billing-required')
  if (response.status === 429) return new GeminiError('gemini-quota')
  if (response.status === 408 || response.status === 504) return new GeminiError('gemini-timeout')
  if (response.status === 422) return new GeminiError('gemini-request-rejected')
  return new GeminiError('gemini-unavailable')
}

export async function requestGemini(
  operation: keyof typeof operations,
  payload: object,
  signal?: AbortSignal,
): Promise<unknown> {
  const key = await readKey()
  if (!key) throw new GeminiError('gemini-key-missing')

  const { path, timeout, bytes } = operations[operation]
  const deadline = AbortSignal.timeout(timeout)
  try {
    const response = await fetch(API_ORIGIN + path, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-goog-api-key': key },
      body: JSON.stringify(payload),
      redirect: 'error',
      signal: signal ? AbortSignal.any([signal, deadline]) : deadline,
    })

    if (!response.ok) throw await responseError(response)
    return await readJson(response, bytes)
  } catch (error) {
    if (deadline.aborted) throw new GeminiError('gemini-timeout')
    if (error instanceof GeminiError) throw error
    throw new GeminiError('gemini-unavailable')
  }
}

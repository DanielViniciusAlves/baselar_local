import { readFile } from 'node:fs/promises'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { configured } from './client'
import { embedPassage, embedQuery } from './embeddings'
import { synthesizeSegment } from './speech'

vi.mock('node:fs/promises', () => ({ readFile: vi.fn() }))

const fetchGemini = vi.fn<typeof fetch>()
const values = Array.from({ length: 768 }, (_, index) => index / 768)

beforeEach(() => {
  vi.mocked(readFile).mockResolvedValue(' test-key\n')
  fetchGemini.mockReset()
  vi.stubGlobal('fetch', fetchGemini)
})

afterEach(() => vi.unstubAllGlobals())

describe('Gemini transport', () => {
  it('uses the mounted credential and skips Gemini when it is absent', async () => {
    expect(await configured()).toBe(true)
    expect(readFile).toHaveBeenCalledWith('/run/baselar/gemini-api-key', 'utf8')
    vi.mocked(readFile).mockRejectedValueOnce(new Error('missing'))
    await expect(embedQuery('test')).rejects.toMatchObject({ code: 'gemini-key-missing' })
    expect(fetchGemini).not.toHaveBeenCalled()
  })

  it('classifies rejected credentials and quota with sanitized errors', async () => {
    fetchGemini
      .mockResolvedValueOnce(
        Response.json(
          { error: { message: 'secret provider data', details: [{ reason: 'API_KEY_INVALID' }] } },
          { status: 400 },
        ),
      )
      .mockResolvedValueOnce(new Response('secret provider data', { status: 429 }))
    await expect(embedQuery('test')).rejects.toMatchObject({
      code: 'gemini-key-rejected',
      statusCode: 503,
      retryable: false,
    })
    await expect(embedQuery('test')).rejects.toMatchObject({
      code: 'gemini-quota',
      statusCode: 429,
      retryable: true,
    })
  })

  it('requests independently formatted and validated passage and query vectors', async () => {
    fetchGemini.mockImplementation(async () => Response.json({ embedding: { values } }))

    await expect(embedPassage('São Paulo')).resolves.toEqual(values)
    await expect(embedQuery('São Paulo')).resolves.toEqual(values)
    expect(fetchGemini).toHaveBeenCalledTimes(2)
    const prefixes = ['title: none | text: ', 'task: search result | query: ']
    for (const [index, prefix] of prefixes.entries()) {
      expect(fetchGemini).toHaveBeenNthCalledWith(
        index + 1,
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-embedding-2:embedContent',
        expect.objectContaining({
          redirect: 'error',
          headers: expect.objectContaining({ 'x-goog-api-key': 'test-key' }),
          body: JSON.stringify({
            content: { parts: [{ text: prefix + 'São Paulo' }] },
            output_dimensionality: 768,
          }),
        }),
      )
    }
  })

  it.each([[[]], [Array(768).fill(0)], [[...values.slice(1), 1e100]]])(
    'rejects invalid vectors',
    async (invalidValues) => {
      fetchGemini.mockResolvedValueOnce(Response.json({ embedding: { values: invalidValues } }))
      await expect(embedPassage('test')).rejects.toMatchObject({ code: 'gemini-invalid-response' })
    },
  )
})

function speechResponse(wav: Buffer) {
  return Response.json({
    status: 'completed',
    steps: [
      {
        type: 'model_output',
        content: [{ type: 'audio', mime_type: 'audio/wav', data: wav.toString('base64') }],
      },
    ],
  })
}

describe('Gemini speech', () => {
  it('returns validated WAV bytes and sends the source as a verbatim transcript', async () => {
    const wav = Buffer.from(
      '524946462600000057415645666d74201000000001000100c05d000080bb00000200100064617461020000000100',
      'hex',
    )
    fetchGemini.mockResolvedValueOnce(speechResponse(wav))
    await expect(synthesizeSegment('Olá, São Paulo!')).resolves.toEqual(wav)
    const [url, request] = fetchGemini.mock.calls[0] ?? []
    expect(url).toBe('https://generativelanguage.googleapis.com/v1beta/interactions')
    expect(JSON.parse(String(request?.body))).toMatchObject({
      model: 'gemini-3.8-flash-tts',
      input: [{ type: 'user_input', content: [{ type: 'text', text: 'Olá, São Paulo!' }] }],
      response_format: { type: 'audio', mime_type: 'audio/wav' },
      store: false,
    })
  })

  it('rejects malformed audio and oversized text', async () => {
    fetchGemini.mockResolvedValueOnce(speechResponse(Buffer.from('invalid')))
    await expect(synthesizeSegment('test')).rejects.toMatchObject({
      code: 'gemini-invalid-response',
    })
    await expect(synthesizeSegment('a'.repeat(501))).rejects.toMatchObject({
      code: 'invalid-input',
    })
    expect(fetchGemini).toHaveBeenCalledTimes(1)
  })
})

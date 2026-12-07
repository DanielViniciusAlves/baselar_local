import { GeminiError, requestGemini } from './client'

export const MAX_SPEECH_SEGMENT_LENGTH = 500
const MAX_WAV_BYTES = 2 * 1024 * 1024
const MAX_CONCURRENT_SEGMENTS = 2
let activeSegments = 0

interface SpeechResponse {
  status?: string
  steps?: {
    type?: string
    content?: { type?: string; mime_type?: string; data?: string }[]
  }[]
}

export function isSpeechSegment(text: unknown): text is string {
  return (
    typeof text === 'string' && text.length <= MAX_SPEECH_SEGMENT_LENGTH && Boolean(text.trim())
  )
}

function validatedWav(data: string): Buffer {
  if (
    data.length > Math.ceil(MAX_WAV_BYTES / 3) * 4 ||
    data.length % 4 !== 0 ||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(data)
  )
    throw new GeminiError('gemini-invalid-response')

  const wav = Buffer.from(data, 'base64')
  if (
    wav.length < 46 ||
    wav.length > MAX_WAV_BYTES ||
    wav.toString('ascii', 0, 4) !== 'RIFF' ||
    wav.readUInt32LE(4) !== wav.length - 8 ||
    wav.toString('ascii', 8, 12) !== 'WAVE'
  )
    throw new GeminiError('gemini-invalid-response')

  let pcmFormat = false
  let audioData = false
  let offset = 12
  while (offset + 8 <= wav.length) {
    const id = wav.toString('ascii', offset, offset + 4)
    const size = wav.readUInt32LE(offset + 4)
    const start = offset + 8
    offset = start + size + (size % 2)
    if (offset > wav.length) throw new GeminiError('gemini-invalid-response')

    if (id === 'fmt ') {
      if (
        pcmFormat ||
        size < 16 ||
        wav.readUInt16LE(start) !== 1 ||
        wav.readUInt16LE(start + 2) !== 1 ||
        wav.readUInt32LE(start + 4) !== 24_000 ||
        wav.readUInt32LE(start + 8) !== 48_000 ||
        wav.readUInt16LE(start + 12) !== 2 ||
        wav.readUInt16LE(start + 14) !== 16
      )
        throw new GeminiError('gemini-invalid-response')
      pcmFormat = true
    } else if (id === 'data') {
      if (!pcmFormat || audioData || !size || size % 2 !== 0) {
        throw new GeminiError('gemini-invalid-response')
      }
      audioData = true
    }
  }

  if (!audioData || offset !== wav.length) throw new GeminiError('gemini-invalid-response')
  return wav
}

export async function synthesizeSegment(text: string, signal?: AbortSignal): Promise<Buffer> {
  if (!isSpeechSegment(text)) throw new GeminiError('invalid-input')
  if (activeSegments >= MAX_CONCURRENT_SEGMENTS) throw new GeminiError('gemini-busy')

  activeSegments++
  try {
    const response = (await requestGemini(
      'speech',
      {
        model: 'gemini-3.8-flash-tts',
        input: [{ type: 'user_input', content: [{ type: 'text', text }] }],
        response_format: { type: 'audio', mime_type: 'audio/wav' },
        generation_config: { speech_config: [{ voice: 'Kore' }] },
        store: false,
      },
      signal,
    )) as SpeechResponse | null

    if (response?.status !== 'completed' || !Array.isArray(response.steps)) {
      throw new GeminiError('gemini-invalid-response')
    }
    const clips = response.steps
      .filter((step) => step?.type === 'model_output' && Array.isArray(step.content))
      .flatMap((step) => step.content ?? [])
      .filter((part) => part?.type === 'audio')
    const clip = clips[0]
    if (clips.length !== 1 || clip?.mime_type !== 'audio/wav' || typeof clip.data !== 'string') {
      throw new GeminiError('gemini-invalid-response')
    }
    return validatedWav(clip.data)
  } finally {
    activeSegments--
  }
}

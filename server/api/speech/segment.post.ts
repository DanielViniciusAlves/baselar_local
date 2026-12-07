import { GeminiError } from '../../services/gemini/client'
import { isSpeechSegment, synthesizeSegment } from '../../services/gemini/speech'

const MAX_BODY_BYTES = 4096

export default defineEventHandler(async (event) => {
  setHeader(event, 'Cache-Control', 'private, no-store')
  const request = event.node.req
  const response = event.node.res
  const controller = new AbortController()
  const abort = () => controller.abort()
  response.once('close', abort)

  try {
    const chunks: Buffer[] = []
    let bytes = 0
    for await (const chunk of request.iterator({ destroyOnReturn: false })) {
      bytes += chunk.length
      if (bytes > MAX_BODY_BYTES) throw new GeminiError('invalid-input')
      chunks.push(chunk)
    }

    let body: { text?: unknown } | null
    try {
      body = JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'))
    } catch {
      throw new GeminiError('invalid-input')
    }
    if (!isSpeechSegment(body?.text)) throw new GeminiError('invalid-input')

    const wav = await synthesizeSegment(body.text, controller.signal)
    setHeader(event, 'Content-Type', 'audio/wav')
    return wav
  } catch (error) {
    const failure = error instanceof GeminiError ? error : new GeminiError('gemini-unavailable')
    setResponseStatus(event, failure.statusCode)
    return { error: { code: failure.code, message: failure.message, retryable: failure.retryable } }
  } finally {
    response.off('close', abort)
  }
})

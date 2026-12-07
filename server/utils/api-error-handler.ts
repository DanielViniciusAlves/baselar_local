import type { H3Error, H3Event } from 'h3'

export default function apiErrorHandler(error: H3Error, event: H3Event) {
  const statusCode = error.statusCode || 500
  const failure = (
    error.data as { error?: { code?: string; message?: string; retryable?: boolean } } | undefined
  )?.error
  const generic =
    statusCode >= 500
      ? 'A local service is unavailable. Check the service status and try again.'
      : 'Check the request and try again.'
  const safe = failure && typeof failure.code === 'string' && failure.code.startsWith('gemini-')
  setResponseStatus(event, statusCode)
  setResponseHeaders(event, { 'content-type': 'application/json', 'cache-control': 'no-store' })
  return send(
    event,
    JSON.stringify({
      error: {
        code: safe ? failure.code : statusCode >= 500 ? 'service-unavailable' : 'invalid-request',
        message: safe
          ? failure.message
          : statusCode < 500
            ? error.statusMessage || generic
            : generic,
        retryable: safe ? failure.retryable : statusCode >= 500,
      },
    }),
  )
}

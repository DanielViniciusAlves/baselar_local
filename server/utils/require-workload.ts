import type { H3Event } from 'h3'
import { verifyWorkloadToken } from './workload-identity'
import { unauthorized } from './api-error'

export async function requireWorkload(event: H3Event) {
  const config = useRuntimeConfig(event)
  try {
    const authorization = getRequestHeader(event, 'authorization') ?? ''
    if (!authorization.startsWith('Bearer ')) throw new Error('missing workload token')
    await verifyWorkloadToken(authorization.slice(7), {
      audience: config.pdfWorkerAudience,
      subjects: (Array.isArray(config.pdfWorkerSubjects) ? config.pdfWorkerSubjects : [])
        .map((value) => value.trim())
        .filter(Boolean),
      jwks: config.pdfWorkerJwks
        ? typeof config.pdfWorkerJwks === 'string'
          ? JSON.parse(config.pdfWorkerJwks)
          : config.pdfWorkerJwks
        : undefined,
    })
  } catch {
    throw createError(unauthorized())
  }
}

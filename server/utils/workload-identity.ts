import { createPublicKey, verify } from 'node:crypto'

type KeySet = { keys: (JsonWebKey & { kid?: string; alg?: string })[] }
export type WorkloadIdentityConfig = { audience: string; subjects: string[]; jwks?: KeySet }
let googleKeys: { expires: number; value: KeySet } | undefined
async function resolveKeys() {
  if (googleKeys && googleKeys.expires > Date.now()) return googleKeys.value
  const response = await fetch('https://www.googleapis.com/oauth2/v3/certs', {
    signal: AbortSignal.timeout(5000),
  })
  if (!response.ok) throw new Error('identity keys unavailable')
  const value = (await response.json()) as KeySet
  googleKeys = { expires: Date.now() + 300_000, value }
  return value
}

/** Local integration injects public keys; every token still requires an RSA signature. */
export async function verifyWorkloadToken(token: string, config: WorkloadIdentityConfig) {
  if (!config.audience || !config.subjects.length || token.length > 16384)
    throw new Error('unauthorized workload')
  const parts = token.split('.')
  if (parts.length !== 3) throw new Error('unauthorized workload')
  const header = JSON.parse(Buffer.from(parts[0]!, 'base64url').toString())
  const claims = JSON.parse(Buffer.from(parts[1]!, 'base64url').toString())
  if (header.alg !== 'RS256' || typeof header.kid !== 'string')
    throw new Error('unauthorized workload')
  const keys = config.jwks ?? (await resolveKeys())
  const key = keys.keys.find((key) => key.kid === header.kid && key.kty === 'RSA')
  if (
    !key ||
    !verify(
      'RSA-SHA256',
      Buffer.from(`${parts[0]}.${parts[1]}`),
      createPublicKey({ key, format: 'jwk' }),
      Buffer.from(parts[2]!, 'base64url'),
    )
  )
    throw new Error('unauthorized workload')
  const now = Math.floor(Date.now() / 1000)
  if (
    !['accounts.google.com', 'https://accounts.google.com'].includes(claims.iss) ||
    claims.aud !== config.audience ||
    typeof claims.exp !== 'number' ||
    claims.exp <= now ||
    (claims.nbf !== undefined && claims.nbf > now) ||
    !config.subjects.includes(claims.sub)
  )
    throw new Error('unauthorized workload')
}

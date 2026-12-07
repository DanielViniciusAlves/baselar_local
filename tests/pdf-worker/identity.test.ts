import { generateKeyPairSync, sign } from 'node:crypto'
import { expect, test } from 'vitest'
import { verifyWorkloadToken } from '../../server/utils/workload-identity'

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
const key = { ...publicKey.export({ format: 'jwk' }), kid: 'local', alg: 'RS256' }
const config = { audience: 'baselar-control', subjects: ['worker-123'], jwks: { keys: [key] } }
function token(overrides = {}) {
  const header = Buffer.from(JSON.stringify({ alg: 'RS256', kid: 'local' })).toString('base64url')
  const body = Buffer.from(
    JSON.stringify({
      iss: 'https://accounts.google.com',
      aud: config.audience,
      sub: 'worker-123',
      exp: Math.floor(Date.now() / 1000) + 60,
      ...overrides,
    }),
  ).toString('base64url')
  return `${header}.${body}.${sign('RSA-SHA256', Buffer.from(`${header}.${body}`), privateKey).toString('base64url')}`
}
test('only a signed, current Google token for the configured workload and audience authorizes control', async () => {
  await expect(verifyWorkloadToken(token(), config)).resolves.toBeUndefined()
  for (const overrides of [{ aud: 'other' }, { sub: 'other' }, { exp: 1 }, { iss: 'other' }]) {
    await expect(verifyWorkloadToken(token(overrides), config)).rejects.toThrow()
  }
  await expect(verifyWorkloadToken(`${token()}x`, config)).rejects.toThrow()
  await expect(verifyWorkloadToken('', config)).rejects.toThrow()
})

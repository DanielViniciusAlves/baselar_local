import { createHash } from 'node:crypto'

export function contentHash(data: Uint8Array) {
  return `sha256:${createHash('sha256').update(data).digest('hex')}`
}

import { readdir } from 'node:fs/promises'
import { join, relative } from 'node:path'
import { describe, expect, it } from 'vitest'

async function collectRouteFiles(directory: string): Promise<string[]> {
  const entries = await readdir(directory, { withFileTypes: true })
  const files: string[] = []
  for (const entry of entries) {
    const path = join(directory, entry.name)
    if (entry.isDirectory()) files.push(...(await collectRouteFiles(path)))
    else if (entry.name.endsWith('.ts')) files.push(path)
  }
  return files
}

function routeFromFile(root: string, file: string, prefix: string) {
  return `/${prefix}${relative(root, file)
    .replaceAll('\\', '/')
    .replace(/\.ts$/, '')
    .replace(/\.(get|post|put|patch|delete|head|options)$/, '')
    .replace(/\/index$/, '')}`
}

describe('server route inventory', () => {
  it('exposes only the local study routes', async () => {
    const serverRoot = join(process.cwd(), 'server')
    const [apiFiles, pageRouteFiles] = await Promise.all([
      collectRouteFiles(join(serverRoot, 'api')),
      collectRouteFiles(join(serverRoot, 'routes')).catch((error) => {
        if (error.code === 'ENOENT') return []
        throw error
      }),
    ])
    const discovered = [
      ...apiFiles.map((file) => routeFromFile(join(serverRoot, 'api'), file, 'api/')),
      ...pageRouteFiles.map((file) => routeFromFile(join(serverRoot, 'routes'), file, '')),
    ].sort()

    expect(discovered).toEqual([
      '/api/documents',
      '/api/documents/[id]/file',
      '/api/documents/[id]/reader',
      '/api/documents/[id]/retry',
      '/api/documents/upload',
      '/api/health',
      '/api/search',
      '/api/settings/status',
      '/api/speech/segment',
    ])
  })
})

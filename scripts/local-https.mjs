import { execFileSync } from 'node:child_process'
import { mkdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'

const root = process.cwd()
const composeFile = join(root, 'docker-compose.local-https.yml')
const project = 'baselar-local-https'
const dataDir = join(root, '.data', 'local-https')
const exportedRoot = join(dataDir, 'root.crt')
const containerRoot = '/data/caddy/pki/authorities/local/root.crt'

function docker(args, options = {}) {
  return execFileSync('docker', args, {
    cwd: root,
    encoding: 'utf8',
    stdio: 'pipe',
    ...options,
  }).trim()
}

function compose(args) {
  return docker(['compose', '--project-name', project, '--file', composeFile, ...args])
}

const command = process.argv[2] ?? 'check'
await mkdir(dataDir, { recursive: true })

if (command === 'up') {
  compose(['up', '--detach'])
  docker(['cp', `baselar-local-https:${containerRoot}`, exportedRoot])
  console.log(`Local HTTPS is running; CA exported to ${exportedRoot}`)
} else if (command === 'down') {
  compose(['down'])
  console.log('Local HTTPS is stopped; its CA data remains in .data/local-https.')
} else if (command === 'check') {
  try {
    const services = compose(['ps', '--status', 'running', '--services'])
    if (!services.split('\n').includes('baselar-local-https'))
      throw new Error('service is not running')
  } catch {
    throw new Error('Local HTTPS is not running. Start it with pnpm local:https:up.')
  }
  if (!(await readFile(exportedRoot).catch(() => null))) {
    docker(['cp', `baselar-local-https:${containerRoot}`, exportedRoot])
  }
  execFileSync(
    'curl',
    [
      '--fail',
      '--silent',
      '--show-error',
      '--cacert',
      exportedRoot,
      'https://localhost/auth/v1/health',
    ],
    { stdio: 'pipe' },
  )
  console.log(`Local HTTPS is healthy; CA: ${exportedRoot}`)
} else {
  throw new Error(`Unknown local HTTPS command: ${command}`)
}

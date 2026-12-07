import { runIngestion } from '../services/ingestion-runner'

export default defineNitroPlugin((app) => {
  if (!process.env.DATABASE_URL) return
  let stopped = false
  let timer: ReturnType<typeof setTimeout> | undefined
  async function poll() {
    if (stopped) return
    try {
      await runIngestion(() => stopped)
    } catch {
      console.warn('Baselar ingestion poll could not complete')
    } finally {
      if (!stopped) timer = setTimeout(poll, 1500)
    }
  }
  timer = setTimeout(poll, 1500)
  app.hooks.hook('close', () => {
    stopped = true
    clearTimeout(timer)
  })
})

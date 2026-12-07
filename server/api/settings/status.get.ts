import { configured } from '../../services/gemini/client'

export default defineEventHandler(async () => ({ data: { configured: await configured() } }))

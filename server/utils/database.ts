import postgres from 'postgres'

let connection: ReturnType<typeof postgres> | undefined

export function database() {
  connection ??= postgres(process.env.DATABASE_URL ?? '', { max: 6, connect_timeout: 5 })
  return connection
}

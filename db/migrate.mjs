import { readdir, readFile } from 'node:fs/promises'
import postgres from 'postgres'

const sql = postgres(process.env.DATABASE_URL, { max: 1 })
const directory = new URL('./migrations/', import.meta.url)
try {
  await sql.begin(async (tx) => {
    await tx`select pg_advisory_xact_lock(41310)`
    await tx`create table if not exists baselar_migrations (filename text primary key)`
    for (const filename of (await readdir(directory))
      .filter((name) => name.endsWith('.sql'))
      .sort()) {
      const [applied] = await tx`select 1 from baselar_migrations where filename = ${filename}`
      if (applied) continue
      await tx.unsafe(await readFile(new URL(filename, directory), 'utf8'))
      await tx`insert into baselar_migrations values (${filename})`
    }
  })
} finally {
  await sql.end()
}

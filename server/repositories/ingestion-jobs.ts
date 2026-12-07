import type { TransactionSql } from 'postgres'
import { database } from '../utils/database'

export interface Claim {
  id: string
  token: string
  attempts: number
}

export async function claimJob(): Promise<Claim | undefined> {
  const [claim] = await database()<Claim[]>`
    update ingestion_jobs set status = 'processing', attempts = attempts + 1,
      token = gen_random_uuid(), lease_until = now() + interval '3 minutes'
    where document_id = (
      select document_id from ingestion_jobs
      where (status = 'queued' and due_at <= now()) or (status = 'processing' and lease_until <= now())
      order by due_at, document_id limit 1 for update skip locked
    )
    returning document_id as id, token, attempts
  `
  return claim
}

export async function withLease(claim: Claim, write: (tx: TransactionSql) => Promise<void>) {
  return await database().begin(async (tx) => {
    const [lease] = await tx`
      update ingestion_jobs set lease_until = now() + interval '3 minutes'
      where document_id = ${claim.id} and token = ${claim.token} and lease_until > now()
      returning document_id
    `
    if (!lease) throw new Error('Ingestion lease lost')
    await write(tx)
  })
}

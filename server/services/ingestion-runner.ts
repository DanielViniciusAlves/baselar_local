import { claimJob, withLease } from '../repositories/ingestion-jobs'
import type { Claim } from '../repositories/ingestion-jobs'
import { hashContent } from '../repositories/local-documents'
import { database } from '../utils/database'
import { GeminiError } from './gemini/client'
import { EMBEDDING_PROFILE, embedPassage } from './gemini/embeddings'

export const profile = JSON.stringify({ ...EMBEDDING_PROFILE, chunking: 'native-page-v1' })

interface PageText {
  page: number
  text: string
}

class ExtractionFailure extends Error {
  constructor(
    readonly code: string,
    readonly retryable: boolean,
  ) {
    super(code)
  }
}

function isPage(value: unknown): value is PageText {
  if (!value || typeof value !== 'object') return false
  const item = value as Partial<PageText>
  return (
    typeof item.page === 'number' &&
    Number.isInteger(item.page) &&
    item.page > 0 &&
    item.page <= 300 &&
    typeof item.text === 'string'
  )
}

async function extract(claim: Claim) {
  const sql = database()
  const [existing] = await sql`select 1 from extraction_snapshots where document_id = ${claim.id}`
  if (existing) return

  const [source] = await sql<{ bytes: Buffer; source_hash: string }[]>`
    select f.bytes, d.source_hash from document_files f join documents d on d.id = f.document_id
    where d.id = ${claim.id}
  `
  if (!source) throw new ExtractionFailure('source-missing', false)
  const response = await fetch(`${process.env.PDF_URL ?? 'http://pdf:8000'}/extract`, {
    method: 'POST',
    headers: { 'content-type': 'application/pdf', 'x-source-sha256': source.source_hash },
    body: new Uint8Array(source.bytes),
    signal: AbortSignal.timeout(150_000),
  })
  if (!response.ok) {
    const payload = await response.json().catch(() => null)
    const code = payload?.error?.code ?? payload?.code
    throw new ExtractionFailure(
      typeof code === 'string' && /^[a-z-]{1,64}$/.test(code) ? code : 'extraction-unavailable',
      response.status >= 500 || response.status === 429,
    )
  }

  const result = await response.json()
  if (
    result.version !== 1 ||
    result.sourceHash !== `sha256:${source.source_hash}` ||
    !Array.isArray(result.pages) ||
    !result.pages.every(isPage) ||
    !Array.isArray(result.passages) ||
    !result.passages.length ||
    !result.passages.every(isPage)
  ) {
    throw new ExtractionFailure('invalid-extraction', false)
  }
  const pages: PageText[] = result.pages
  const passages: PageText[] = result.passages
  await withLease(claim, async (tx) => {
    await tx`insert into extraction_snapshots values (${claim.id}, ${String(result.version)})`
    await tx`insert into page_text ${tx(pages.map((page) => ({ document_id: claim.id, ...page })))}`
    const entries = passages.flatMap(({ page, text }) =>
      (text.trim().match(/[\s\S]{1,1500}/gu) ?? [])
        .map((part) => ({ page, text: part.trim() }))
        .filter((part) => part.text),
    )
    if (!entries.length) throw new ExtractionFailure('no-extractable-text', false)
    await tx`insert into passages ${tx(entries.map((entry, ordinal) => ({ document_id: claim.id, ordinal, ...entry })))}`
  })
}

async function index(claim: Claim, stopped: () => boolean) {
  const sql = database()
  const pending = await sql<{ ordinal: number; text: string }[]>`
    select p.ordinal, p.text from passages p
    left join passage_embeddings e on e.document_id = p.document_id and e.ordinal = p.ordinal
      and e.profile = ${profile}
    where p.document_id = ${claim.id} and e.ordinal is null order by p.ordinal
  `
  for (const passage of pending) {
    if (stopped()) return
    await withLease(claim, async () => {})
    const vector = await embedPassage(passage.text)
    await withLease(claim, async (tx) => {
      await tx`
        insert into passage_embeddings values
        (${claim.id}, ${passage.ordinal}, ${profile}, ${hashContent(passage.text)}, ${JSON.stringify(vector)}::vector)
        on conflict (document_id, ordinal, profile) do nothing
      `
    })
  }
  await withLease(claim, async (tx) => {
    const [counts] = await tx`
      select count(*)::int as passages, count(e.ordinal)::int as vectors
      from passages p left join passage_embeddings e on e.document_id = p.document_id
        and e.ordinal = p.ordinal and e.profile = ${profile}
      where p.document_id = ${claim.id}
    `
    if (!counts?.passages || counts.passages !== counts.vectors) {
      throw new ExtractionFailure('incomplete-index', true)
    }
    await tx`
      update ingestion_jobs set status = 'ready', lease_until = null, token = null, failure_code = null
      where document_id = ${claim.id}
    `
  })
}

export async function runIngestion(stopped: () => boolean) {
  const claim = await claimJob()
  if (!claim) return
  try {
    await extract(claim)
    if (!stopped()) await index(claim, stopped)
  } catch (error) {
    const known = error instanceof GeminiError || error instanceof ExtractionFailure
    const code = known ? error.code : 'processing-unavailable'
    const retryable = !known || error.retryable
    const retry = retryable && claim.attempts < 3
    await withLease(claim, async (tx) => {
      await tx`
        update ingestion_jobs set status = ${retry ? 'queued' : 'failed'},
          due_at = now() + (${5 * 2 ** Math.min(claim.attempts, 4)} * interval '1 second'),
          token = null, lease_until = null, failure_code = ${code},
          retryable = ${retryable || code === 'gemini-key-missing' || code === 'gemini-key-rejected' || code === 'gemini-billing-required'}
        where document_id = ${claim.id}
      `
    })
  }
}

import type { SupabaseClient } from '@supabase/supabase-js'
import type {
  DispatchOutboxRepository,
  IngestionDispatchStage,
} from '../services/ingestion-dispatcher'

type OutboxRow = {
  id: string
  dispatch_id: string
  stage: IngestionDispatchStage
  idempotency_key: string
  attempts: number
  lease_token: string
}

export function createIngestionDispatchOutboxRepository(
  client: SupabaseClient,
): DispatchOutboxRepository & {
  createExtractionDispatch(
    jobId: string,
    extractorRelease: string,
    optionsHash: string,
  ): Promise<string>
} {
  return {
    async createExtractionDispatch(jobId, extractorRelease, optionsHash) {
      const { data, error } = await client.rpc('create_ingestion_dispatch', {
        p_job_id: jobId,
        p_extractor_release: extractorRelease,
        p_options_hash: optionsHash,
      })
      if (error || typeof data !== 'string') throw new Error('ingestion dispatch unavailable')
      return data
    },

    async claimDue(limit, leaseSeconds) {
      const { data, error } = await client.rpc('claim_ingestion_dispatch_outbox', {
        p_limit: limit,
        p_lease_seconds: leaseSeconds,
      })
      if (error || !Array.isArray(data)) throw new Error('dispatch outbox unavailable')
      return (data as OutboxRow[]).map((row) => ({
        id: row.id,
        dispatchId: row.dispatch_id,
        stage: row.stage,
        idempotencyKey: row.idempotency_key,
        attempts: row.attempts,
        leaseToken: row.lease_token,
      }))
    },

    async markDelivered(id, leaseToken) {
      const { error } = await client.rpc('complete_ingestion_dispatch_outbox', {
        p_outbox_id: id,
        p_lease_token: leaseToken,
      })
      if (error) throw new Error('dispatch acknowledgement unavailable')
    },

    async reschedule(id, leaseToken, errorMessage, retryAt) {
      // Retry timing is calculated by the database from the durable attempt count.
      // retryAt is retained in the interface for deterministic queue adapters.
      void retryAt
      const { data, error } = await client.rpc('fail_ingestion_dispatch_outbox', {
        p_outbox_id: id,
        p_lease_token: leaseToken,
        p_error: errorMessage,
      })
      if (error || !data?.kind) throw new Error('dispatch retry unavailable')
      return data.kind === 'failed' ? 'failed' : 'retrying'
    },
  }
}

import type { SupabaseClient } from '@supabase/supabase-js'
import type {
  AcceptedOutcome,
  ExtractionDispatchClaim,
  WorkerOutcome,
} from '../services/pdf-worker-contract'

export function createPdfWorkerControlRepository(client: SupabaseClient) {
  return {
    async claim(dispatchId: string, leaseSeconds: number): Promise<ExtractionDispatchClaim> {
      const { data, error } = await client.rpc('claim_extraction_dispatch', {
        p_dispatch_id: dispatchId,
        p_lease_seconds: leaseSeconds,
      })
      if (error || !data) throw new Error('extraction claim unavailable')
      return data as ExtractionDispatchClaim
    },
    async createSourceCapability(
      bucket: string,
      path: string,
      lifetimeSeconds: number,
    ): Promise<string> {
      const { data, error } = await client.storage
        .from(bucket)
        .createSignedUrl(path, lifetimeSeconds)
      if (error || !data?.signedUrl) throw new Error('source capability unavailable')
      return data.signedUrl
    },
    async report(outcome: WorkerOutcome): Promise<AcceptedOutcome> {
      const { data, error } = await client.rpc('report_extraction_outcome', {
        p_dispatch_id: outcome.dispatch_id,
        p_execution_id: outcome.execution_id,
        p_lease_token: outcome.lease_token,
        p_snapshot_id: outcome.kind === 'succeeded' ? outcome.snapshot_id : null,
        p_result_hash: outcome.kind === 'succeeded' ? outcome.result_hash : null,
        p_failure_category: outcome.kind === 'failed' ? outcome.failure_category : null,
      })
      if (error || !data) throw new Error('extraction outcome unavailable')
      return data as AcceptedOutcome
    },
  }
}

import { failureCategories, isUuid, type WorkerOutcome } from '../services/pdf-worker-contract'

export function parseWorkerOutcome(input: unknown): WorkerOutcome | null {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return null
  const body = input as Record<string, unknown>
  const common = ['kind', 'dispatch_id', 'execution_id', 'lease_token']
  const keys =
    body.kind === 'succeeded'
      ? [...common, 'snapshot_id', 'result_hash']
      : [...common, 'failure_category']
  if (
    Object.keys(body).length !== keys.length ||
    Object.keys(body).some((key) => !keys.includes(key)) ||
    !isUuid(body.dispatch_id) ||
    !isUuid(body.execution_id) ||
    !isUuid(body.lease_token)
  )
    return null
  const identity = {
    dispatch_id: body.dispatch_id,
    execution_id: body.execution_id,
    lease_token: body.lease_token,
  }
  if (
    body.kind === 'succeeded' &&
    isUuid(body.snapshot_id) &&
    typeof body.result_hash === 'string' &&
    /^sha256:[0-9a-f]{64}$/.test(body.result_hash)
  ) {
    return {
      ...identity,
      kind: 'succeeded',
      snapshot_id: body.snapshot_id,
      result_hash: body.result_hash,
    }
  }
  const failure = failureCategories.find((category) => category === body.failure_category)
  return body.kind === 'failed' && failure
    ? { ...identity, kind: 'failed', failure_category: failure }
    : null
}

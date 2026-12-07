export type IngestionDispatchStage = 'extraction' | 'indexing'

export type DispatchOutboxItem = {
  id: string
  dispatchId: string
  stage: IngestionDispatchStage
  idempotencyKey: string
  attempts: number
  leaseToken: string
}

export type DispatchQueueMessage = {
  dispatch_id: string
  stage: IngestionDispatchStage
  idempotency_key: string
}

export type DispatchOutboxRepository = {
  claimDue(limit: number, leaseSeconds: number): Promise<DispatchOutboxItem[]>
  markDelivered(id: string, leaseToken: string): Promise<void>
  reschedule(
    id: string,
    leaseToken: string,
    error: string,
    retryAt: Date,
  ): Promise<'retrying' | 'failed'>
}

export type DispatchQueue = {
  enqueue(message: DispatchQueueMessage): Promise<void>
}

export type DispatchRunResult = {
  delivered: number
  retrying: number
  failed: number
}

export const dispatchRetryDelaySeconds = (attempts: number) =>
  Math.min(3600, 30 * 2 ** Math.max(attempts - 1, 0))

export async function dispatchDueOutbox(
  repository: DispatchOutboxRepository,
  queue: DispatchQueue,
  options: { limit?: number; leaseSeconds?: number; now?: () => Date } = {},
): Promise<DispatchRunResult> {
  const now = options.now ?? (() => new Date())
  const items = await repository.claimDue(options.limit ?? 20, options.leaseSeconds ?? 60)
  const result: DispatchRunResult = { delivered: 0, retrying: 0, failed: 0 }

  for (const item of items) {
    try {
      await queue.enqueue({
        dispatch_id: item.dispatchId,
        stage: item.stage,
        idempotency_key: item.idempotencyKey,
      })
      await repository.markDelivered(item.id, item.leaseToken)
      result.delivered += 1
    } catch (error) {
      const retryAt = new Date(now().getTime() + dispatchRetryDelaySeconds(item.attempts) * 1000)
      const state = await repository.reschedule(
        item.id,
        item.leaseToken,
        error instanceof Error ? error.message : 'queue delivery failed',
        retryAt,
      )
      result[state] += 1
    }
  }

  return result
}

import { describe, expect, it } from 'vitest'
import {
  dispatchDueOutbox,
  dispatchRetryDelaySeconds,
  type DispatchOutboxItem,
  type DispatchOutboxRepository,
} from '../server/services/ingestion-dispatcher'

function item(overrides: Partial<DispatchOutboxItem> = {}): DispatchOutboxItem {
  return {
    id: 'outbox-1',
    dispatchId: 'dispatch-1',
    stage: 'extraction',
    idempotencyKey: 'baselar:extraction:dispatch-1',
    attempts: 1,
    leaseToken: 'lease-1',
    ...overrides,
  }
}

function repository(items: DispatchOutboxItem[]): DispatchOutboxRepository & {
  delivered: string[]
  rescheduled: Array<{ id: string; retryAt: Date }>
} {
  const state = {
    delivered: [] as string[],
    rescheduled: [] as Array<{ id: string; retryAt: Date }>,
  }
  return {
    ...state,
    async claimDue() {
      return items
    },
    async markDelivered(id) {
      state.delivered.push(id)
    },
    async reschedule(id, _leaseToken, _error, retryAt) {
      state.rescheduled.push({ id, retryAt })
      return 'retrying'
    },
  }
}

describe('ingestion dispatch delivery', () => {
  it('publishes identifier-only messages and acknowledges them', async () => {
    const store = repository([item()])
    const messages: unknown[] = []

    const result = await dispatchDueOutbox(store, {
      async enqueue(message) {
        messages.push(message)
      },
    })

    expect(result).toEqual({ delivered: 1, retrying: 0, failed: 0 })
    expect(store.delivered).toEqual(['outbox-1'])
    expect(messages).toEqual([
      {
        dispatch_id: 'dispatch-1',
        stage: 'extraction',
        idempotency_key: 'baselar:extraction:dispatch-1',
      },
    ])
  })

  it('reschedules queue failures with bounded exponential backoff', async () => {
    const now = new Date('2026-12-05T12:00:00.000Z')
    const store = repository([item({ attempts: 3 })])
    const result = await dispatchDueOutbox(
      store,
      {
        async enqueue() {
          throw new Error('queue unavailable')
        },
      },
      { now: () => now },
    )

    expect(result).toEqual({ delivered: 0, retrying: 1, failed: 0 })
    expect(store.rescheduled[0]?.retryAt).toEqual(new Date('2026-12-05T12:02:00.000Z'))
    expect(dispatchRetryDelaySeconds(99)).toBe(3600)
  })
})

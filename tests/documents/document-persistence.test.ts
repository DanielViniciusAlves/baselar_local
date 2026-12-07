import { describe, expect, it } from 'vitest'
import {
  documentStoragePath,
  persistDocument,
  type DocumentPersistenceInput,
  type DocumentPersistenceRepository,
} from '../../server/services/document-persistence'

const input: DocumentPersistenceInput = {
  ownerId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  examId: '11111111-1111-4111-8111-111111111111',
  examContextId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaa0001',
  filename: 'My notes.md',
  format: 'markdown',
  mimeType: 'text/markdown',
  byteLength: 12,
  contentHash: 'sha256:abc123',
  data: new TextEncoder().encode('# Notes'),
}

function repository(overrides: Partial<DocumentPersistenceRepository> = {}) {
  const calls: string[] = []
  const base: DocumentPersistenceRepository = {
    findByContentHash: async () => null,
    uploadObject: async () => {
      calls.push('upload')
      return { created: true }
    },
    insertDocument: async () => {
      calls.push('document')
      return { id: 'doc-1', status: 'queued' }
    },
    insertJob: async () => {
      calls.push('job')
      return { id: 'job-1', status: 'queued' }
    },
    deleteDocument: async () => {
      calls.push('delete-document')
    },
    deleteObject: async () => {
      calls.push('delete-object')
    },
    ...overrides,
  }
  return { base, calls }
}

describe('document persistence contract', () => {
  it('uses an owner and content-addressed path without exposing the filename', () => {
    expect(
      documentStoragePath(input.ownerId, input.examContextId, input.contentHash, input.format),
    ).toBe(`${input.ownerId}/${input.examContextId}/abc123/content.md`)
  })

  it('persists storage, metadata, and the initial queued job', async () => {
    const { base, calls } = repository()
    await expect(persistDocument(input, base)).resolves.toEqual({
      id: 'doc-1',
      status: 'queued',
      jobId: 'job-1',
      storagePath: `${input.ownerId}/${input.examContextId}/abc123/content.md`,
    })
    expect(calls).toEqual(['document', 'upload', 'job'])
  })

  it('does not create storage when metadata persistence fails', async () => {
    const { base, calls } = repository({
      insertDocument: async () => {
        throw new Error('database unavailable')
      },
    })
    await expect(persistDocument(input, base)).rejects.toThrow('database unavailable')
    expect(calls).toEqual([])
  })

  it('cleans up metadata when storage fails', async () => {
    const { base, calls } = repository({
      uploadObject: async () => {
        calls.push('upload')
        throw new Error('storage unavailable')
      },
    })
    await expect(persistDocument(input, base)).rejects.toThrow('storage unavailable')
    expect(calls).toEqual(['document', 'upload', 'delete-document', 'delete-object'])
  })

  it('cleans up metadata and the file when job persistence fails', async () => {
    const { base, calls } = repository({
      insertJob: async () => {
        calls.push('job')
        throw new Error('job unavailable')
      },
    })
    await expect(persistDocument(input, base)).rejects.toThrow('job unavailable')
    expect(calls).toEqual(['document', 'upload', 'job', 'delete-document', 'delete-object'])
  })

  it('returns an existing owner document for deterministic retries', async () => {
    const { base, calls } = repository({
      findByContentHash: async () => ({
        id: 'doc-existing',
        status: 'queued',
        jobId: 'job-existing',
        storagePath: 'owner/hash/content.md',
      }),
    })
    await expect(persistDocument(input, base)).resolves.toMatchObject({
      id: 'doc-existing',
      jobId: 'job-existing',
    })
    expect(calls).toEqual([])
  })
})

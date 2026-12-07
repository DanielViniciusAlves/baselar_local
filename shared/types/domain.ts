/** Stable product contracts shared by Nuxt app and server code. */

export type ISODateString = string

export type UserScope = {
  userId: string
  workspaceId: string
}

export type ExamContext = {
  id: string
  examId: string
  userScope: UserScope
  selectedAt: ISODateString
}

export type SourceDocumentFormat = 'pdf' | 'text' | 'markdown'
export type SourceVisibility = 'baseline' | 'owner-private'

export type SourceLicense = {
  name: string
  url?: string
  attribution?: string
}

export type SourceProvenance =
  | {
      origin: 'platform' | 'public'
      publisher?: string
      sourceUrl?: string
      license: SourceLicense
    }
  | {
      origin: 'user-upload'
      publisher?: string
      sourceUrl?: string
      license?: SourceLicense
    }

export type VectorIndexMetadata = {
  model: string
  dimensions: number
  indexedAt: ISODateString
}

type SourceDocumentBase = {
  id: string
  examId: string
  title: string
  format: SourceDocumentFormat
  provenance: SourceProvenance
  vectorIndex?: VectorIndexMetadata
  createdAt: ISODateString
  updatedAt: ISODateString
}

export type SourceDocument =
  | (SourceDocumentBase & {
      visibility: 'baseline'
      ownerId?: never
    })
  | (SourceDocumentBase & {
      visibility: 'owner-private'
      ownerId: string
    })

export type IngestionStatus = 'queued' | 'processing' | 'ready' | 'failed' | 'removed'

export type IngestionTransitionEvent =
  | 'queued'
  | 'processing-started'
  | 'processing-completed'
  | 'processing-failed'
  | 'retry-requested'
  | 'removed'

export type IngestionFailureCode =
  | 'unsupported-format'
  | 'extraction-failed'
  | 'embedding-failed'
  | 'dependency-timeout'
  | 'dependency-rate-limit'
  | 'unknown'

export type IngestionStatusTransition = {
  event: IngestionTransitionEvent
  from: IngestionStatus | null
  to: IngestionStatus
  occurredAt: ISODateString
  reason?: string
}

export type IngestionJob = {
  id: string
  sourceDocumentId: string
  status: IngestionStatus
  failure?: {
    code: IngestionFailureCode
    message: string
  }
  transitions: IngestionStatusTransition[]
  createdAt: ISODateString
  updatedAt: ISODateString
}

export type DocumentChunk = {
  id: string
  sourceDocumentId: string
  text: string
  ordinal: number
  location?: {
    page?: number
    section?: string
    startOffset?: number
    endOffset?: number
  }
  provenance: SourceProvenance
}

export type PaginationLimit = 1 | 10 | 25 | 50 | 100

export type PaginationRequest = {
  limit?: PaginationLimit
  cursor?: string
}

export type Pagination = {
  limit: PaginationLimit
  nextCursor?: string
  hasMore: boolean
}

export type SearchResult = {
  chunkId: string
  sourceDocumentId: string
  sourceTitle: string
  excerpt: string
  score: number
  provenance: SourceProvenance
  location?: DocumentChunk['location']
}

export type SearchResultPage = {
  items: SearchResult[]
  pagination: Pagination
}

export type PlaybackSegment = {
  id: string
  ordinal: number
  text: string
  startTimeMs?: number
  endTimeMs?: number
}

export type AudioDelivery =
  | {
      kind: 'url'
      contentType: string
      url: string
      durationMs?: number
      expiresAt?: ISODateString
    }
  | {
      kind: 'stream'
      contentType: string
      durationMs?: number
      expiresAt?: ISODateString
    }

export type PlaybackAudio = {
  delivery: AudioDelivery
  timing: 'supported' | 'unsupported'
}

export type PlaybackDocument = {
  id: string
  sourceDocumentId?: string
  title?: string
  text: string
  segments: PlaybackSegment[]
  audio?: PlaybackAudio
}

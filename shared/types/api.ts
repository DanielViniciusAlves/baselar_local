import type { Pagination, PaginationRequest } from './domain'
import type { API_ERROR_DEFINITIONS } from '../constants/api-errors'

export type ApiErrorCategory = keyof typeof API_ERROR_DEFINITIONS

type ApiErrorBase = {
  message: string
  field?: string
  retryable?: boolean
}

type ApiErrorForCategory<Category extends ApiErrorCategory> = {
  [Code in keyof (typeof API_ERROR_DEFINITIONS)[Category]['messages']]: ApiErrorBase & {
    category: Category
    code: Code
  }
}[keyof (typeof API_ERROR_DEFINITIONS)[Category]['messages']]

export type ApiError = {
  [Category in ApiErrorCategory]: ApiErrorForCategory<Category>
}[ApiErrorCategory]

export type ApiErrorResponse = {
  error: ApiError
}

export type ApiSuccess<T> = {
  data: T
}

export type ApiResponse<T> = ApiSuccess<T> | ApiErrorResponse

export type PaginatedResponse<T> = {
  data: T[]
  pagination: Pagination
}

export type PaginatedRequest = PaginationRequest

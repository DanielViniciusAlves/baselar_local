import type { ApiError } from '#shared/types/api'
import { API_ERROR_DEFINITIONS } from '../../shared/constants/api-errors'
import type { getAuthenticatedUser } from './supabase'

export function unauthorized() {
  const definition = API_ERROR_DEFINITIONS.unauthorized
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'unauthorized',
        code: 'unauthorized',
        message: definition.messages.unauthorized,
      } satisfies ApiError,
    },
  }
}

export function forbidden() {
  const definition = API_ERROR_DEFINITIONS.forbidden
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'forbidden',
        code: 'forbidden',
        message: definition.messages.forbidden,
      } satisfies ApiError,
    },
  }
}

export function invalidInput(
  code: keyof (typeof API_ERROR_DEFINITIONS)['invalid-input']['messages'] = 'invalid-input',
) {
  const definition = API_ERROR_DEFINITIONS['invalid-input']
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'invalid-input',
        code,
        message: definition.messages[code],
      } satisfies ApiError,
    },
  }
}

export function notFound() {
  const definition = API_ERROR_DEFINITIONS['not-found']
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'not-found',
        code: 'not-found',
        message: definition.messages['not-found'],
      } satisfies ApiError,
    },
  }
}

export function dependencyUnavailable() {
  const definition = API_ERROR_DEFINITIONS['dependency-failure']
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'dependency-failure',
        code: 'dependency-unavailable',
        message: definition.messages['dependency-unavailable'],
      } satisfies ApiError,
    },
  }
}

export function processingFailure() {
  const definition = API_ERROR_DEFINITIONS['processing-failure']
  return {
    statusCode: definition.statusCode,
    data: {
      error: {
        category: 'processing-failure',
        code: 'processing-failure',
        message: definition.messages['processing-failure'],
      } satisfies ApiError,
    },
  }
}

export async function requireUser(event: Parameters<typeof getAuthenticatedUser>[0]) {
  const { getAuthenticatedUser: resolveUser } = await import('./supabase')
  const user = await resolveUser(event)
  if (!user) throw createError(unauthorized())
  return user
}

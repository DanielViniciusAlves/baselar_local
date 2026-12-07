import { describe, expect, it } from 'vitest'
import { forbidden, unauthorized } from '../../server/utils/api-error'
import {
  getApiErrorDefinition,
  getAuthErrorDefinitionForStatus,
} from '../../shared/constants/api-errors'

describe('protected route API errors', () => {
  it('builds stable unauthorized and forbidden errors', () => {
    expect(unauthorized()).toEqual({
      statusCode: 401,
      data: {
        error: {
          category: 'unauthorized',
          code: 'unauthorized',
          message: 'Authentication required.',
        },
      },
    })
    expect(forbidden()).toEqual({
      statusCode: 403,
      data: { error: { category: 'forbidden', code: 'forbidden', message: 'Forbidden.' } },
    })
  })

  it('uses one runtime contract for valid codes and auth status fallbacks', () => {
    expect(getApiErrorDefinition('dependency-failure', 'dependency-timeout')).toEqual({
      category: 'dependency-failure',
      code: 'dependency-timeout',
      message: 'Request failed.',
      statusCode: 503,
    })
    expect(getApiErrorDefinition('dependency-failure', 'unauthorized')).toBeNull()
    expect(getAuthErrorDefinitionForStatus(401)).toEqual({
      category: 'unauthorized',
      code: 'unauthorized',
      message: 'Authentication required.',
      statusCode: 401,
    })
    expect(getAuthErrorDefinitionForStatus(403)).toEqual({
      category: 'forbidden',
      code: 'forbidden',
      message: 'Forbidden.',
      statusCode: 403,
    })
  })
})

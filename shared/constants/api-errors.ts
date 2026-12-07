export const API_ERROR_DEFINITIONS = {
  unauthorized: {
    statusCode: 401,
    messages: {
      unauthorized: 'Authentication required.',
    },
  },
  forbidden: {
    statusCode: 403,
    messages: {
      forbidden: 'Forbidden.',
    },
  },
  'invalid-input': {
    statusCode: 400,
    messages: {
      'invalid-input': 'Invalid request.',
      'invalid-upload': 'Upload could not be validated.',
      'request-too-large': 'The upload request is too large.',
      'invalid-filename': 'Use a filename with a supported extension and no path characters.',
      'unsupported-format': 'Only PDF, plain text, and Markdown files are supported.',
      'invalid-mime-type': 'The file type does not match its supported format.',
      'invalid-content': 'The file content does not match its declared format.',
      'empty-file': 'The file must contain readable content.',
      'file-too-large': 'The file exceeds the 10 MiB upload limit.',
      'resource-limit': 'The file exceeds the processing resource limits.',
      'password-protected': 'This PDF is password protected. Upload an unlocked copy.',
      'invalid-pdf': 'This PDF could not be read. Upload a complete, uncorrupted file.',
      'no-extractable-text':
        'This PDF has no selectable text. Upload a text-based PDF; OCR is not available yet.',
      'missing-exam-context': 'Select an exam context before uploading a document.',
    },
  },
  'not-found': {
    statusCode: 404,
    messages: {
      'not-found': 'Not found.',
    },
  },
  'dependency-failure': {
    statusCode: 503,
    messages: {
      'dependency-unavailable': 'Request failed.',
      'dependency-timeout': 'Request failed.',
      'dependency-rate-limit': 'Request failed.',
    },
  },
  'processing-failure': {
    statusCode: 500,
    messages: {
      'processing-failure': 'Request failed.',
      'unsupported-timing': 'Request failed.',
      'unsupported-audio': 'Request failed.',
      'unavailable-processing': 'Request failed.',
    },
  },
} as const

export type ApiErrorCategory = keyof typeof API_ERROR_DEFINITIONS

export type ApiErrorDefinition = {
  [Category in ApiErrorCategory]: {
    [Code in keyof (typeof API_ERROR_DEFINITIONS)[Category]['messages']]: {
      category: Category
      code: Code
      message: (typeof API_ERROR_DEFINITIONS)[Category]['messages'][Code]
      statusCode: (typeof API_ERROR_DEFINITIONS)[Category]['statusCode']
    }
  }[keyof (typeof API_ERROR_DEFINITIONS)[Category]['messages']]
}[ApiErrorCategory]

export function getApiErrorDefinition(category: unknown, code: unknown): ApiErrorDefinition | null {
  if (
    typeof category !== 'string' ||
    typeof code !== 'string' ||
    !Object.hasOwn(API_ERROR_DEFINITIONS, category)
  )
    return null

  const categoryDefinition = API_ERROR_DEFINITIONS[category as ApiErrorCategory]
  if (!Object.hasOwn(categoryDefinition.messages, code)) return null

  return {
    category: category as ApiErrorCategory,
    code,
    message: categoryDefinition.messages[code as keyof typeof categoryDefinition.messages],
    statusCode: categoryDefinition.statusCode,
  } as ApiErrorDefinition
}

export function getAuthErrorDefinitionForStatus(statusCode: number) {
  if (statusCode === 401) return getApiErrorDefinition('unauthorized', 'unauthorized')
  if (statusCode === 403) return getApiErrorDefinition('forbidden', 'forbidden')
  return null
}

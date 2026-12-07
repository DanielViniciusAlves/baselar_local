import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { expect, test } from 'vitest'
import { failureCategories } from '../../server/services/pdf-worker-contract'

function categoriesIn(source: string) {
  const matches = [...source.matchAll(/['"]([a-z-]+)['"]/g)]
    .map((match) => match[1])
    .filter((value): value is string => failureCategories.includes(value as never))
  return [...new Set(matches)]
}

test('worker failure categories stay aligned across runtime contracts', () => {
  const root = resolve(import.meta.dirname, '../..')
  const python = readFileSync(resolve(root, 'pdf_service/src/pdf_service/contracts.py'), 'utf8')
  const sql = readFileSync(
    resolve(root, 'supabase/migrations/20261108070000_add_ingestion_stages.sql'),
    'utf8',
  )

  expect(categoriesIn(python)).toEqual(failureCategories)
  expect(categoriesIn(sql)).toEqual(failureCategories)
})

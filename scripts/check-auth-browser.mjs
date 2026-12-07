import { existsSync } from 'node:fs'
import { chromium } from 'playwright'

const appUrl = process.env.BASE_URL ?? 'http://localhost:3000'
const executablePath =
  process.env.CHROMIUM_PATH ?? (existsSync('/usr/bin/chromium') ? '/usr/bin/chromium' : undefined)

const browser = await chromium.launch({
  headless: true,
  executablePath,
  args: executablePath ? ['--no-sandbox'] : undefined,
})
const context = await browser.newContext()
const page = await context.newPage()
const consoleErrors = []

page.on('console', (message) => {
  if (message.type() === 'warning' && /hydration/i.test(message.text())) {
    consoleErrors.push(message.text())
  }
})

try {
  await page.goto(`${appUrl}/auth?next=%2F`, { waitUntil: 'networkidle' })
  await page.getByRole('button', { name: 'Sign in' }).waitFor()
  if (!(await page.getByRole('button', { name: 'Sign in' }).isEnabled())) {
    throw new Error('Signed-out sign-in control is disabled.')
  }
  if (!(await page.getByRole('button', { name: 'Create an account' }).isEnabled())) {
    throw new Error('Signed-out registration control is disabled.')
  }

  if (consoleErrors.length) {
    throw new Error(`Hydration warnings detected: ${consoleErrors.join(' | ')}`)
  }

  await page.getByRole('button', { name: 'Create an account' }).click()
  await page.getByLabel('Email').fill(`auth-browser-${crypto.randomUUID()}@example.test`)
  await page.getByLabel('Password').fill('Passw0rd!auth-browser')
  await page.getByRole('button', { name: 'Create account' }).click()
  await page.waitForURL(`${appUrl}/`)
  await page.getByText('Choose your exam').waitFor()

  const examSelector = page.getByRole('combobox', { name: 'Active exam' })
  await examSelector.click()
  await page.getByRole('option', { name: 'Federal Administrative Agent' }).click()
  await page.getByText('Exam context changed and saved.', { exact: true }).waitFor()

  const authenticated = await page.evaluate(async () => {
    const response = await fetch('/api/auth/session')
    const body = await response.json()
    return response.ok && Boolean(body.data?.id)
  })
  if (!authenticated) throw new Error('Browser session was not resolved by the server.')

  await page.reload({ waitUntil: 'networkidle' })
  if (
    !(await page.evaluate(async () =>
      Boolean((await (await fetch('/api/auth/session')).json()).data?.id),
    ))
  ) {
    throw new Error('Browser session was not restored after refresh.')
  }

  await page.getByRole('button', { name: 'Sign out' }).click()
  await page.waitForURL(`${appUrl}/auth`)
  const signedOut = await page.evaluate(
    async () => (await (await fetch('/api/auth/session')).json()).data === null,
  )
  if (!signedOut) throw new Error('Browser session remained after sign-out.')

  await page.getByRole('button', { name: 'Create an account' }).click()
  await page.getByLabel('Email').fill(`auth-browser-second-${crypto.randomUUID()}@example.test`)
  await page.getByLabel('Password').fill('Passw0rd!auth-browser')
  await page.getByRole('button', { name: 'Create account' }).click()
  await page.waitForURL(`${appUrl}/`)
  await page.getByText('Choose your exam').waitFor()
  const secondUserSelector = page.getByRole('combobox', { name: 'Active exam' })
  if (!(await secondUserSelector.textContent()).includes('Select an exam')) {
    throw new Error('Exam context state leaked across browser users.')
  }

  console.log(
    'Auth browser smoke check passed: hydration, controls, sign-in, catalog selection, refresh, identity, and sign-out are correct.',
  )
} finally {
  await browser.close()
}

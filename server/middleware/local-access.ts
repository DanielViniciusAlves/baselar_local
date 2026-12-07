export default defineEventHandler((event) => {
  if (getRequestHeader(event, 'host') !== '127.0.0.1:3000') {
    throw createError({ statusCode: 403, statusMessage: 'Open Baselar at http://127.0.0.1:3000' })
  }
  if (event.method === 'POST' && getRequestHeader(event, 'origin') !== 'http://127.0.0.1:3000') {
    throw createError({ statusCode: 403, statusMessage: 'Workspace origin required' })
  }
})

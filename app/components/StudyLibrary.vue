<script setup lang="ts">
import type { Envelope, StudyDocument } from '~/utils/study-api'

defineProps<{ selectedId?: string }>()
const emit = defineEmits<{
  open: [document: StudyDocument]
  documents: [documents: StudyDocument[]]
}>()

const pageSize = 100
const statuses = {
  queued: { label: 'Queued', color: 'neutral' },
  processing: { label: 'Processing', color: 'info' },
  ready: { label: 'Ready', color: 'success' },
  failed: { label: 'Failed', color: 'error' },
} as const

const documents = ref<StudyDocument[]>([])
const page = ref(1)
const hasMore = ref(false)
const loading = ref(true)
const listError = ref('')
const actionError = ref('')
const notice = ref('')
const uploading = ref(false)
const retrying = ref('')
const fileInput = useTemplateRef('fileInput')
let poll: ReturnType<typeof setTimeout> | undefined
let listRequest: AbortController | undefined

async function load(nextPage = page.value, background = false) {
  clearTimeout(poll)
  listRequest?.abort()
  const request = new AbortController()
  listRequest = request
  loading.value = !background

  try {
    const { data } = await $fetch<Envelope<{ documents: StudyDocument[]; hasMore?: boolean }>>(
      '/api/documents',
      { query: { page: nextPage }, signal: request.signal, timeout: 10_000 },
    )
    if (request.signal.aborted) return
    documents.value = data.documents
    page.value = nextPage
    hasMore.value = data.hasMore ?? data.documents.length === pageSize
    listError.value = ''
    emit('documents', data.documents)
  } catch (error) {
    if (!request.signal.aborted) {
      listError.value = studyError(
        error,
        'Could not load the library. Check the local service and refresh.',
      )
    }
  } finally {
    if (!request.signal.aborted) {
      loading.value = false
      if (documents.value.some(({ status }) => status === 'queued' || status === 'processing')) {
        poll = setTimeout(() => void load(page.value, true), 2500)
      }
    }
  }
}

async function upload() {
  const file = fileInput.value?.files?.[0]
  if (!file || uploading.value) return
  notice.value = ''
  actionError.value = ''
  if (!/\.pdf$/i.test(file.name) || !file.size || file.size > 25 * 1024 * 1024) {
    actionError.value = 'Choose a PDF file between 1 byte and 25 MiB.'
    return
  }

  uploading.value = true
  try {
    const form = new FormData()
    form.append('file', file)
    const response = await $fetch.raw('/api/documents/upload', {
      method: 'POST',
      body: form,
      timeout: 30_000,
    })
    notice.value =
      response.status === 202 ? 'PDF added to the queue.' : 'This PDF is already in the library.'
    if (fileInput.value) fileInput.value.value = ''
    await load(1)
  } catch (error) {
    actionError.value = studyError(
      error,
      'Could not import this PDF. Choose a readable text-based PDF up to 25 MiB and try again.',
    )
  } finally {
    uploading.value = false
  }
}

async function retry(document: StudyDocument) {
  if (retrying.value) return
  retrying.value = document.id
  actionError.value = ''
  notice.value = ''
  try {
    await $fetch(`${documentPath(document.id)}/retry`, { method: 'POST', timeout: 10_000 })
    notice.value = 'Import retry requested.'
    await load()
  } catch (error) {
    actionError.value = studyError(
      error,
      'Could not retry the import. Refresh the library and try again.',
    )
  } finally {
    retrying.value = ''
  }
}

onMounted(() => void load())
onBeforeUnmount(() => {
  clearTimeout(poll)
  listRequest?.abort()
})
</script>

<template>
  <UCard as="section" aria-labelledby="library-heading">
    <template #header>
      <div class="flex items-center justify-between gap-3">
        <h2 id="library-heading" class="text-lg font-semibold">Study library</h2>
        <UButton
          color="neutral"
          variant="ghost"
          icon="i-lucide-refresh-cw"
          label="Refresh"
          :loading="loading"
          @click="load()"
        />
      </div>
    </template>

    <form class="space-y-2" @submit.prevent="upload">
      <label for="library-pdf" class="block text-sm font-medium">Import a PDF</label>
      <input
        id="library-pdf"
        ref="fileInput"
        type="file"
        accept=".pdf,application/pdf"
        required
        :disabled="uploading"
        class="block w-full text-sm file:me-2 file:rounded-md file:border-0 file:bg-elevated file:px-3 file:py-2 file:text-default"
      />
      <UButton type="submit" label="Import PDF" icon="i-lucide-upload" :loading="uploading" />
    </form>
    <p v-if="notice" role="status" class="mt-3 text-sm text-success">{{ notice }}</p>
    <UAlert
      v-if="actionError"
      role="alert"
      color="error"
      variant="soft"
      :description="actionError"
      class="mt-3"
    />
    <UAlert
      v-if="listError"
      role="alert"
      color="error"
      variant="soft"
      :description="listError"
      class="mt-3"
    />
    <p v-else-if="loading && !documents.length" role="status" class="mt-4 text-sm text-muted">
      Loading PDFs…
    </p>
    <p v-else-if="!documents.length" class="mt-4 text-sm text-muted">
      {{ page > 1 ? 'No more documents on this page.' : 'Your imported PDFs will appear here.' }}
    </p>
    <ul v-if="documents.length" class="mt-4 divide-y divide-default border-t border-default">
      <li v-for="document in documents" :key="document.id" class="space-y-2 py-3">
        <p class="text-sm font-medium wrap-anywhere">{{ document.filename }}</p>
        <UBadge :color="statuses[document.status].color" variant="soft" role="status">
          {{ statuses[document.status].label }}
        </UBadge>
        <p v-if="document.status === 'failed'" class="text-sm text-muted">
          {{ importFailure(document.failureCode) }}
        </p>
        <div class="flex flex-wrap gap-2">
          <UButton
            label="Open reader"
            size="sm"
            color="neutral"
            :variant="selectedId === document.id ? 'soft' : 'outline'"
            @click="emit('open', document)"
          />
          <UButton
            :href="documentPath(document.id) + '/file'"
            download
            label="Download PDF"
            size="sm"
            color="neutral"
            variant="ghost"
          />
          <UButton
            v-if="document.status === 'failed' && canRetry(document)"
            label="Retry import"
            size="sm"
            variant="soft"
            :loading="retrying === document.id"
            :disabled="Boolean(retrying) && retrying !== document.id"
            @click="retry(document)"
          />
        </div>
      </li>
    </ul>
    <div v-if="page > 1 || hasMore" class="mt-3 flex justify-between gap-2">
      <UButton
        label="Previous"
        variant="outline"
        color="neutral"
        :disabled="page <= 1 || loading"
        @click="load(page - 1)"
      />
      <UButton
        label="Next"
        variant="outline"
        color="neutral"
        :disabled="!hasMore || loading"
        @click="load(page + 1)"
      />
    </div>
  </UCard>
</template>

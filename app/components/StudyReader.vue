<script setup lang="ts">
import type { Envelope, ReaderPage, StudyDocument } from '~/utils/study-api'

const props = defineProps<{
  document: StudyDocument
  page: number
  revision: number
}>()
const emit = defineEmits<{ listen: [text: string, source: string] }>()
const currentPage = ref(props.page)
const pageInput = ref(props.page)
const pages = ref<ReaderPage[]>([])
const pending = ref(false)
const errorMessage = ref('')
const selectionHint = ref('')
const region = useTemplateRef('region')
let request: AbortController | undefined

async function load(page: number) {
  request?.abort()
  const active = new AbortController()
  request = active
  currentPage.value = page
  pageInput.value = page
  pages.value = []
  selectionHint.value = ''
  pending.value = true
  errorMessage.value = ''
  try {
    const { data } = await $fetch<Envelope<{ pages?: ReaderPage[] }>>(
      `${documentPath(props.document.id)}/reader`,
      { query: { page }, signal: active.signal, timeout: 10_000 },
    )
    if (!active.signal.aborted) pages.value = data.pages ?? []
  } catch (error) {
    if (!active.signal.aborted) {
      errorMessage.value = studyError(
        error,
        'Could not open that page. Check the page number or download the original PDF.',
      )
    }
  } finally {
    if (!active.signal.aborted) pending.value = false
  }
}

watch(
  () => [props.page, props.revision] as const,
  ([page]) => {
    region.value?.focus()
    void load(page)
  },
)
watch(
  () => props.document.status,
  () => void load(currentPage.value),
)
onMounted(() => {
  region.value?.focus()
  void load(props.page)
})
onBeforeUnmount(() => request?.abort())

function listen(event: MouseEvent, page: ReaderPage, selectedOnly: boolean) {
  const selection = window.getSelection()
  const text = (event.currentTarget as HTMLElement)
    .closest('article')
    ?.querySelector('[data-page-text]')
  const selected =
    selection && text?.contains(selection.anchorNode) && text.contains(selection.focusNode)
      ? selection.toString().trim()
      : ''
  selectionHint.value =
    selectedOnly && !selected
      ? 'Select text within that page before choosing Listen to selection.'
      : ''
  if (!selectionHint.value)
    emit(
      'listen',
      selectedOnly ? selected : page.text,
      `${props.document.filename} · Page ${page.page}`,
    )
}
</script>

<template>
  <section ref="region" tabindex="-1" aria-labelledby="reader-heading">
    <UCard>
      <template #header>
        <h2 id="reader-heading" class="text-lg font-semibold wrap-anywhere">
          {{ document.filename }}
        </h2>
      </template>
      <div class="flex flex-wrap items-end gap-2">
        <form class="flex items-end gap-2" @submit.prevent="load(pageInput)">
          <UFormField label="PDF page">
            <UInput
              v-model.number="pageInput"
              type="number"
              :min="1"
              :max="300"
              required
              class="w-24"
            />
          </UFormField>
          <UButton type="submit" label="Go" :loading="pending" />
        </form>
        <UButton
          label="Previous page"
          color="neutral"
          variant="outline"
          :disabled="pending || currentPage <= 1"
          @click="load(currentPage - 1)"
        />
        <UButton
          label="Next page"
          color="neutral"
          variant="outline"
          :disabled="pending || currentPage >= 300"
          @click="load(currentPage + 1)"
        />
        <UButton
          :href="documentPath(document.id) + '/file'"
          download
          label="Download PDF"
          color="neutral"
          variant="ghost"
        />
      </div>

      <p v-if="pending" role="status" class="mt-4 text-sm text-muted">Loading extracted text…</p>
      <UAlert
        v-else-if="errorMessage"
        role="alert"
        color="error"
        variant="soft"
        :description="errorMessage"
        class="mt-4"
      />
      <p v-else-if="!pages.length" role="status" class="mt-4 text-sm text-muted">
        <template v-if="document.status === 'failed'">{{
          importFailure(document.failureCode)
        }}</template>
        <template v-else-if="document.status === 'ready'"
          >No extracted text is available for this page.</template
        >
        <template v-else>Extracted text will appear here when it becomes available.</template>
      </p>
      <p v-if="selectionHint" role="status" class="mt-4 text-sm text-muted">{{ selectionHint }}</p>
      <article
        v-for="entry in pages"
        :key="entry.page"
        class="mt-4 space-y-3 border-t border-default pt-4"
      >
        <h3 class="text-sm font-semibold">Page {{ entry.page }}</h3>
        <p data-page-text class="text-sm leading-relaxed wrap-anywhere whitespace-pre-wrap">
          {{ entry.text }}
        </p>
        <div v-if="entry.text.trim()" class="flex flex-wrap gap-2">
          <UButton
            label="Listen to page"
            icon="i-lucide-headphones"
            variant="soft"
            @click="listen($event, entry, false)"
          />
          <UButton
            label="Listen to selection"
            color="neutral"
            variant="outline"
            @mousedown.prevent
            @click="listen($event, entry, true)"
          />
        </div>
      </article>
    </UCard>
  </section>
</template>

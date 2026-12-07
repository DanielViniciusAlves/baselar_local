<script setup lang="ts">
import type { Envelope, Passage, StudyDocument } from '~/utils/study-api'

const props = defineProps<{ document?: StudyDocument }>()
const emit = defineEmits<{ open: [passage: Passage]; listen: [text: string, source: string] }>()
const query = ref('')
const scopeToDocument = ref(false)
const pending = ref(false)
const results = ref<Passage[]>()
const errorMessage = ref('')
let request: AbortController | undefined

watch(
  () => props.document?.id,
  () => {
    scopeToDocument.value = false
  },
)
onBeforeUnmount(() => request?.abort())

async function search() {
  if (pending.value) return
  const text = query.value.trim()
  results.value = undefined
  errorMessage.value = ''
  if (!text) {
    errorMessage.value = 'Enter a question or topic to search.'
    return
  }
  const documentId =
    scopeToDocument.value && props.document?.status === 'ready' ? props.document.id : undefined
  const active = new AbortController()
  request = active
  pending.value = true
  try {
    const { data } = await $fetch<Envelope<{ passages: Passage[] }>>('/api/search', {
      method: 'POST',
      body: { query: text, documentId },
      signal: active.signal,
      timeout: 30_000,
    })
    if (!active.signal.aborted) results.value = data.passages
  } catch (error) {
    if (!active.signal.aborted) {
      errorMessage.value = studyError(
        error,
        'Search is unavailable. Check Gemini and the local service, then try again.',
      )
    }
  } finally {
    if (!active.signal.aborted) pending.value = false
  }
}
</script>

<template>
  <UCard as="section" aria-labelledby="search-heading">
    <template #header>
      <h2 id="search-heading" class="text-lg font-semibold">Search passages</h2>
    </template>
    <form class="space-y-3" @submit.prevent="search">
      <UFormField label="Question or topic">
        <UInput
          v-model="query"
          placeholder="Ask in your own words"
          :maxlength="1500"
          :disabled="pending"
          class="w-full"
        />
      </UFormField>
      <UCheckbox
        v-if="document?.status === 'ready'"
        v-model="scopeToDocument"
        :disabled="pending"
        :label="`Only search ${document.filename}`"
      />
      <UButton type="submit" label="Search" icon="i-lucide-search" :loading="pending" />
    </form>
    <UAlert
      v-if="errorMessage"
      role="alert"
      color="error"
      variant="soft"
      :description="errorMessage"
      class="mt-4"
    />
    <p v-if="results" role="status" class="mt-4 text-sm text-muted">
      {{
        results.length
          ? `${results.length} matching passages`
          : 'No matching passages. Try another query or import a study PDF.'
      }}
    </p>
    <ol v-if="results?.length" class="mt-2 divide-y divide-default">
      <li v-for="(passage, index) in results" :key="index" class="space-y-2 py-4">
        <h3 class="text-sm font-semibold wrap-anywhere">
          {{ passage.filename }} · Page {{ passage.page }}
        </h3>
        <p class="text-sm leading-relaxed wrap-anywhere whitespace-pre-wrap">{{ passage.text }}</p>
        <div class="flex flex-wrap gap-2">
          <UButton
            label="Open source page"
            color="neutral"
            variant="outline"
            size="sm"
            @click="emit('open', passage)"
          />
          <UButton
            label="Listen to passage"
            icon="i-lucide-headphones"
            variant="soft"
            size="sm"
            @click="emit('listen', passage.text, `${passage.filename} · Page ${passage.page}`)"
          />
        </div>
      </li>
    </ol>
  </UCard>
</template>

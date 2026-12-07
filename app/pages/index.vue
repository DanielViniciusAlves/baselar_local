<script setup lang="ts">
import type { Envelope, Passage, StudyDocument } from '~/utils/study-api'

const playback = useTemplateRef('playback')
const selected = ref<StudyDocument>()
const selectedPage = ref(1)
const readerRevision = ref(0)
const latestDocuments = ref<StudyDocument[]>([])

const {
  data: settings,
  status: settingsStatus,
  refresh: refreshSettings,
} = useFetch<Envelope<{ configured: boolean }>>('/api/settings/status', {
  server: false,
  timeout: 10_000,
})

function openDocument(document: StudyDocument, page = 1) {
  selected.value = document
  selectedPage.value = page
  readerRevision.value++
}

function openPassage(passage: Passage) {
  const document = latestDocuments.value.find(({ id }) => id === passage.documentId)
  openDocument(
    document ?? { id: passage.documentId, filename: passage.filename, status: 'ready' },
    passage.page,
  )
}

function updateDocuments(documents: StudyDocument[]) {
  latestDocuments.value = documents
  const match = documents.find(({ id }) => id === selected.value?.id)
  if (match) selected.value = match
}
</script>

<template>
  <UContainer class="space-y-6 py-8 sm:py-12">
    <h1 class="text-3xl font-bold tracking-tight text-highlighted">Study workspace</h1>
    <UCard as="section" aria-labelledby="gemini-heading" variant="subtle">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <h2 id="gemini-heading" class="text-sm font-semibold">Gemini settings</h2>
        <UBadge
          v-if="settingsStatus === 'success'"
          :color="settings?.data.configured ? 'success' : 'warning'"
          variant="soft"
        >
          {{ settings?.data.configured ? 'Key configured' : 'Key missing' }}
        </UBadge>
      </div>
      <p v-if="settingsStatus === 'error'" role="alert" class="mt-2 text-sm text-error">
        Could not check Gemini configuration.
      </p>
      <p class="mt-2 text-sm text-muted">
        Add or replace your key in <code>.local/gemini-api-key</code>, then run
        <code>docker compose up -d --force-recreate app</code>.
      </p>
      <UButton
        label="Check configuration"
        color="neutral"
        variant="ghost"
        size="sm"
        class="mt-1"
        :loading="settingsStatus === 'pending'"
        @click="refreshSettings()"
      />
    </UCard>
    <div class="grid items-start gap-6 lg:grid-cols-[minmax(17rem,1fr)_minmax(0,2fr)]">
      <StudyLibrary :selected-id="selected?.id" @open="openDocument" @documents="updateDocuments" />
      <div class="min-w-0 space-y-6">
        <PassageSearch
          :document="selected"
          @open="openPassage"
          @listen="(text, source) => playback?.loadSource(text, source)"
        />
        <StudyReader
          v-if="selected"
          :key="selected.id"
          :document="selected"
          :page="selectedPage"
          :revision="readerRevision"
          @listen="(text, source) => playback?.loadSource(text, source)"
        />
        <StudyPlayback ref="playback" />
      </div>
    </div>
  </UContainer>
</template>

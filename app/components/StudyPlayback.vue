<script setup lang="ts">
import { maxSpeechTextLength } from '~/composables/useSpeechPlayback'

const text = ref('')
const source = ref('')
const region = useTemplateRef('region')
const transcript = useTemplateRef('transcript')
const activeText = useTemplateRef('activeText')
const { status, errorMessage, highlight, speed, speeds, play, pause, stop } =
  useSpeechPlayback(text)

watch(
  highlight,
  () => {
    if (transcript.value && activeText.value) {
      transcript.value.scrollTop = Math.max(0, activeText.value.offsetTop - 12)
    }
  },
  { flush: 'post' },
)

function loadSource(passage: string, citation: string) {
  stop()
  text.value = passage
  source.value = citation
  region.value?.focus()
}

defineExpose({ loadSource })
</script>

<template>
  <section ref="region" tabindex="-1" aria-labelledby="listen-heading">
    <UCard>
      <template #header>
        <h2 id="listen-heading" class="text-lg font-semibold">Read aloud</h2>
      </template>
      <div class="space-y-3">
        <UFormField
          label="Text to read"
          :description="source || 'Paste notes or choose text from a PDF.'"
        >
          <UTextarea
            v-model="text"
            :rows="4"
            :aria-invalid="text.length > maxSpeechTextLength"
            class="w-full"
            @update:model-value="source = ''"
          />
        </UFormField>
        <div class="flex flex-wrap items-end gap-2">
          <UButton v-if="status === 'playing'" label="Pause" icon="i-lucide-pause" @click="pause" />
          <UButton
            v-else
            :label="status === 'paused' ? 'Resume' : status === 'error' ? 'Retry speech' : 'Play'"
            icon="i-lucide-play"
            :loading="status === 'loading'"
            @click="play"
          />
          <UButton
            v-if="status !== 'idle'"
            label="Stop"
            color="neutral"
            variant="outline"
            @click="stop"
          />
          <UFormField label="Playback speed">
            <USelect
              v-model="speed"
              :items="speeds.map((rate) => ({ label: `${rate}×`, value: rate }))"
            />
          </UFormField>
        </div>
        <p v-if="status === 'loading'" role="status" class="text-sm text-muted">Preparing audio…</p>
        <p v-else-if="status === 'finished'" role="status" class="text-sm text-muted">
          Playback finished.
        </p>
        <UAlert
          v-if="errorMessage"
          role="alert"
          color="error"
          variant="soft"
          :description="errorMessage"
        />
        <p
          v-if="highlight"
          ref="transcript"
          class="relative max-h-72 overflow-auto rounded-md bg-muted p-3 text-sm leading-relaxed wrap-anywhere whitespace-pre-wrap"
          aria-label="Playback transcript"
        >
          {{ text.slice(0, highlight.start)
          }}<mark ref="activeText" class="bg-primary/20 text-highlighted">{{
            text.slice(highlight.start, highlight.end)
          }}</mark
          >{{ text.slice(highlight.end) }}
        </p>
      </div>
    </UCard>
  </section>
</template>

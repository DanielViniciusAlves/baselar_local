import { studyError } from '~/utils/study-api'

interface SpeechSegment {
  start: number
  end: number
}

const segmentLength = 500
export const maxSpeechTextLength = 20_000

function splitSpeech(text: string): SpeechSegment[] {
  const sentences = new Intl.Segmenter(undefined, { granularity: 'sentence' })
  const segments: SpeechSegment[] = []
  for (const { segment, index } of sentences.segment(text)) {
    let start = 0
    while (start < segment.length) {
      let end = Math.min(start + segmentLength, segment.length)
      if (end < segment.length) {
        const space = segment.slice(start, end).search(/\s+\S*$/u)
        if (space > 0) end = start + space + 1
        else if (/[\uD800-\uDBFF]/.test(segment[end - 1] ?? '')) end--
      }
      if (segment.slice(start, end).trim())
        segments.push({ start: index + start, end: index + end })
      start = end
    }
  }
  return segments
}

export function useSpeechPlayback(text: Ref<string>) {
  const status = ref<'idle' | 'loading' | 'playing' | 'paused' | 'error' | 'finished'>('idle')
  const errorMessage = ref('')
  const speeds = [0.75, 1, 1.25, 1.5, 2]
  const speed = ref(1)
  const highlight = shallowRef<SpeechSegment>()
  let segments: SpeechSegment[] = []
  let index = 0
  let audio: HTMLAudioElement | undefined
  let url: string | undefined
  let request: AbortController | undefined

  function releaseClip() {
    request?.abort()
    request = undefined
    if (audio) {
      const clip = audio
      audio = undefined
      clip.pause()
      clip.removeAttribute('src')
      clip.load()
    }
    if (url) URL.revokeObjectURL(url)
    url = undefined
  }

  function stop() {
    releaseClip()
    segments = []
    index = 0
    highlight.value = undefined
    status.value = 'idle'
    errorMessage.value = ''
  }

  function fail(message: string) {
    releaseClip()
    highlight.value = undefined
    status.value = 'error'
    errorMessage.value = message
  }

  async function playClip(clip: HTMLAudioElement, segment: SpeechSegment) {
    status.value = 'loading'
    try {
      await clip.play()
      if (audio !== clip) return
      highlight.value = segment
      status.value = 'playing'
    } catch {
      if (audio === clip) fail('The browser could not play this clip. Retry the current segment.')
    }
  }

  async function loadSegment() {
    releaseClip()
    const segment = segments[index]
    if (!segment) {
      status.value = 'finished'
      highlight.value = undefined
      return
    }
    const active = new AbortController()
    request = active
    status.value = 'loading'
    highlight.value = undefined
    errorMessage.value = ''
    try {
      const wav = await $fetch<Blob>('/api/speech/segment', {
        method: 'POST',
        body: { text: text.value.slice(segment.start, segment.end).trim() },
        signal: active.signal,
        timeout: 45_000,
      })
      if (active.signal.aborted) return
      const header = await wav.slice(0, 12).text()
      if (active.signal.aborted) return
      if (!header.startsWith('RIFF') || header.slice(8) !== 'WAVE') {
        fail('The speech service returned unreadable audio. Retry the current segment.')
        return
      }

      url = URL.createObjectURL(wav)
      const clip = new Audio(url)
      audio = clip
      clip.playbackRate = speed.value
      clip.onended = () => {
        if (audio !== clip) return
        index++
        void loadSegment()
      }
      clip.onerror = () => {
        if (audio === clip) fail('This audio clip could not be decoded. Retry the current segment.')
      }
      await playClip(clip, segment)
    } catch (error) {
      if (!active.signal.aborted) {
        fail(
          studyError(
            error,
            'Could not generate speech. Check Gemini and retry the current segment.',
          ),
        )
      }
    }
  }

  async function play() {
    if (status.value === 'loading' || status.value === 'playing') return
    const segment = segments[index]
    if (audio && segment) {
      await playClip(audio, segment)
      return
    }

    if (!segments.length || status.value === 'finished') {
      if (!text.value.trim()) return fail('Enter notes or choose a PDF passage to listen to.')
      if (text.value.length > maxSpeechTextLength)
        return fail('Choose up to 20,000 characters to listen to at a time.')
      index = 0
      segments = splitSpeech(text.value)
      if (segments.length > 120) {
        segments = []
        return fail('Choose a shorter excerpt with at most 120 speech segments.')
      }
    }
    await loadSegment()
  }

  function pause() {
    if (status.value !== 'playing') return
    audio?.pause()
    status.value = 'paused'
  }

  watch(speed, (rate) => {
    if (audio) audio.playbackRate = rate
  })
  watch(text, stop, { flush: 'sync' })
  onBeforeUnmount(stop)

  return { status, errorMessage, highlight, speed, speeds, play, pause, stop }
}

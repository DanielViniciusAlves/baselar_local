<script setup lang="ts">
useHead({ htmlAttrs: { lang: 'en' } })
useSeoMeta({
  title: 'Baselar | Study workspace',
  description: 'Import study PDFs, find source passages, and listen to your notes.',
})
</script>

<template>
  <UApp>
    <header class="border-b border-default">
      <UContainer class="flex items-center justify-between py-4">
        <NuxtLink to="/" class="flex items-center gap-2 text-lg font-semibold text-highlighted">
          <UIcon name="i-lucide-book-open" class="size-6 text-primary" />
          Baselar
        </NuxtLink>
        <UColorModeButton />
      </UContainer>
    </header>
    <UMain>
      <NuxtPage />
    </UMain>
  </UApp>
</template>

// https://nuxt.com/docs/api/configuration/nuxt-config
export default defineNuxtConfig({
  modules: ['@nuxt/eslint', '@nuxt/ui'],

  devtools: {
    enabled: false,
  },

  css: ['~/assets/css/main.css'],

  runtimeConfig: {
    pdfWorkerAudience: '',
    pdfWorkerSubjects: [] as string[],
    pdfWorkerJwks: '',
    pdfWorkerRelease: '',
    pdfWorkerOptionHash: '',
    supabaseDbUrl: '',
    supabaseServiceRoleKey: '',
    public: {
      supabaseUrl: '',
      supabaseAnonKey: '',
    },
  },
  buildDir: process.env.BASELAR_NUXT_BUILD_DIR ?? '.nuxt',

  routeRules: {
    '/**': { headers: { 'Cache-Control': 'private, no-store' } },
  },

  compatibilityDate: '2026-06-30',

  nitro: {
    errorHandler: 'server/utils/api-error-handler.ts',
  },

  eslint: {
    config: {
      stylistic: {
        commaDangle: 'never',
        braceStyle: '1tbs',
      },
    },
  },

  fonts: false,
  icon: {
    provider: 'none',
    fallbackToApi: false,
    clientBundle: {
      scan: true,
      icons: [
        'lucide:book-open',
        'lucide:headphones',
        'lucide:pause',
        'lucide:play',
        'lucide:refresh-cw',
        'lucide:search',
        'lucide:upload',
      ],
    },
  },
})

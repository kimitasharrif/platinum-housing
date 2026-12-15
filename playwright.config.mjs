import { defineConfig, devices } from '@playwright/test'

const localUrl = process.env.PHS_LOCAL_TEST_URL ?? ''
if (!/^http:\/\/(?:localhost|127\.0\.0\.1):54321\/?$/.test(localUrl)) {
  throw new Error('Browser acceptance must use the disposable local Supabase gateway.')
}

export default defineConfig({
  testDir: './supabase/browser',
  timeout: 300_000,
  expect: { timeout: 20_000 },
  workers: 1,
  use: { channel: 'chrome', baseURL: 'http://127.0.0.1:5173', trace: 'off', actionTimeout: 20_000, navigationTimeout: 35_000 },
  projects: [
    { name: 'desktop', use: { ...devices['Desktop Chrome'], viewport: { width: 1440, height: 1000 } } },
    { name: 'mobile', use: { ...devices['Pixel 7'], viewport: { width: 390, height: 844 } } },
  ],
  webServer: {
    command: 'npm --prefix frontend run dev -- --mode acceptance --host 127.0.0.1 --port 5173 --strictPort',
    timeout: 90_000,
    url: 'http://127.0.0.1:5173',
    env: {
      VITE_SUPABASE_URL: localUrl,
      VITE_SUPABASE_PUBLISHABLE_KEY: process.env.PHS_LOCAL_TEST_PUBLISHABLE_KEY,
      VITE_SCREENING_LIVE: 'true',
      VITE_EXPRESS_HOUSING: process.env.VITE_EXPRESS_HOUSING ?? 'false',
      VITE_CAPTCHA_SITE_KEY: 'local-browser-fixture',
      VITE_SCREENING_NOTICE_VERSION: 'local-browser-fixture',
      VITE_SCREENING_PRIVACY_URL: '/#faq',
    },
  },
})

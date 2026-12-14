import { test, expect } from '@playwright/test'

test('supervisor can review roles while invitation delivery is paused', async ({ page }) => {
  const sends = []
  await page.addInitScript(() => {
    localStorage.setItem('sb-127-auth-token', JSON.stringify({
      access_token: 'synthetic', refresh_token: 'synthetic', expires_at: Math.floor(Date.now() / 1000) + 3600,
      user: { id: 'synthetic', email: 'supervisor@example.test' },
    }))
  })
  await page.route('http://127.0.0.1:54321/**', route => {
    const path = new URL(route.request().url()).pathname
    if (path.includes('/functions/')) sends.push(path)
    if (path.endsWith('/admin_access')) return route.fulfill({ json: {
      staff: true, aal: 'aal2', displayName: 'Supervisor', permissions: ['staff.manage', 'settings.manage'],
    } })
    if (path.endsWith('/staff_directory_read')) return route.fulfill({ json: {
      items: [], counts: { total: 0, active: 0, pending: 0, suspended: 0 },
      roles: [
        { code: 'super_admin', label: 'Super administrator', permissions: [] },
        { code: 'admin', label: 'Operations administrator', permissions: [{ code: 'cases.manage', description: 'Manage scoped cases' }] },
      ],
    } })
    return route.fulfill({ status: 403, json: {} })
  })
  await page.goto('/admin/users')
  await page.getByRole('button', { name: 'Add staff member' }).click()
  const dialog = page.getByRole('dialog')
  await expect(dialog.getByText(/Gmail SMTP/)).toBeVisible()
  await expect(dialog.getByRole('link', { name: 'Open integration settings' })).toHaveAttribute('href', '/admin/settings#integrations')
  await expect(dialog.locator('option[value="super_admin"]')).toHaveCount(0)
  await dialog.getByRole('combobox').selectOption('admin')
  await dialog.getByText(/Review permissions/).click()
  await expect(dialog.getByText('Manage scoped cases')).toBeVisible()
  await expect(dialog.getByRole('button', { name: 'Invite staff member' })).toBeDisabled()
  await dialog.getByRole('link', { name: 'Open integration settings' }).click()
  await expect(page).toHaveURL(/\/admin\/settings#integrations$/)
  await expect(page.getByRole('heading', { name: 'Integrations' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'Open Supabase SMTP settings' })).toHaveAttribute('href', /\/auth\/smtp$/)
  expect(sends).toEqual([])
})

test('quotation estimate follows the selected services in USD', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('sb-127-auth-token', JSON.stringify({
      access_token: 'synthetic', refresh_token: 'synthetic', expires_at: Math.floor(Date.now() / 1000) + 3600,
      user: { id: 'synthetic', email: 'operator@example.test' },
    }))
  })
  const base = 'aa000000-0000-4000-8000-000000000001'
  await page.route('http://127.0.0.1:54321/**', async route => {
    const path = new URL(route.request().url()).pathname
    if (path.endsWith('/admin_access')) return route.fulfill({ json: {
      staff: true, aal: 'aal2', displayName: 'Operator', permissions: ['quotes.manage'],
    } })
    if (path.endsWith('/billing_list')) return route.fulfill({ json: {
      items: route.request().postDataJSON().p_kind === 'catalog' ? [
        { id: base, label: 'Base assistance', kind: 'base', unit_cents: 22500, active: true },
        { id: 'aa000000-0000-4000-8000-000000000002', label: 'Optional assistance', kind: 'addon', unit_cents: 7500, active: true },
      ] : [],
    } })
    return route.fulfill({ status: 403, json: {} })
  })
  await page.goto('/admin/quotes?case=aa000000-0000-4000-8000-000000000003&match=aa000000-0000-4000-8000-000000000004')
  await page.getByRole('button', { name: 'Create draft' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.getByLabel('Base service').selectOption(base)
  await expect(dialog.getByText('Estimated service total $225.00')).toBeVisible()
  await dialog.getByLabel('Optional assistance').check()
  await expect(dialog.getByText('Estimated service total $300.00')).toBeVisible()
  await dialog.getByLabel('Optional assistance').uncheck()
  await expect(dialog.getByText('Estimated service total $225.00')).toBeVisible()
})

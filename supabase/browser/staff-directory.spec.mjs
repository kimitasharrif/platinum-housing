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
      staff: true, aal: 'aal2', displayName: 'Supervisor', permissions: ['staff.manage'],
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
  await expect(dialog.locator('option[value="super_admin"]')).toHaveCount(0)
  await dialog.getByRole('combobox').selectOption('admin')
  await dialog.getByText(/Review permissions/).click()
  await expect(dialog.getByText('Manage scoped cases')).toBeVisible()
  await expect(dialog.getByRole('button', { name: 'Invite staff member' })).toBeDisabled()
  expect(sends).toEqual([])
})

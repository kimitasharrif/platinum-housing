export type AdminAccess = {
  staff: boolean
  aal: 'aal1' | 'aal2'
  displayName: string | null
  permissions: string[]
}

export type AuthStage = 'unconfigured' | 'loading' | 'guest' | 'denied' | 'mfa' | 'ready' | 'error'

export function authStage(configured: boolean, initialized: boolean, signedIn: boolean, access?: AdminAccess | null): AuthStage {
  if (!configured) return 'unconfigured'
  if (!initialized) return 'loading'
  if (!signedIn) return 'guest'
  if (access === undefined) return 'loading'
  if (!access) return 'error'
  if (!access.staff) return 'denied'
  if (access.aal !== 'aal2') return 'mfa'
  return access.permissions.length > 0 ? 'ready' : 'denied'
}

export function staffHome(access?: AdminAccess | null) {
  const permissions = access?.permissions ?? []
  if (!permissions.includes('dashboard.read') && (permissions.includes('payments.record') || permissions.includes('payments.verify'))) {
    return '/admin/payments'
  }
  return '/admin/dashboard'
}

export function protectedDestination(stage: AuthStage, permitted: boolean) {
  if (stage === 'guest') return '/admin/login'
  if (stage === 'mfa') return '/admin/mfa'
  return stage === 'ready' && permitted ? 'allow' : 'block'
}

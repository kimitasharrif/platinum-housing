export type AdminAccess = {
  staff: boolean
  aal: 'aal1' | 'aal2'
  displayName: string | null
  permissions: string[]
  workspace?: string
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

export function staffHome(access?: AdminAccess | null, options = { applications: false, reports: false }) {
  const permissions = access?.permissions ?? []
  const pages: [string, string[]][] = [
    ['dashboard',['dashboard.read']], ['screening',['screening.read']], ['customers',['customers.manage']],
    ['cases',['cases.manage']], ['payments',['payments.record','payments.verify']], ['properties',['inventory.manage']],
    ['matches',['matches.manage']], ['quotes',['quotes.manage']], ['catalog',['catalog.manage']],
    ...(options.applications ? [['applications',['applications.manage']] as [string,string[]]] : []),
    ...(options.reports ? [['reports',['reports.read']] as [string,string[]]] : []),
    ['users',['staff.manage']], ['settings',['settings.manage']], ['audit',['audit.read']],
  ]
  const page = pages.find(([, required]) => required.some(permission => permissions.includes(permission)))
  return page ? '/admin/' + page[0] : '/admin/account'
}

export function protectedDestination(stage: AuthStage, permitted: boolean) {
  if (stage === 'guest') return '/admin/login'
  if (stage === 'mfa') return '/admin/mfa'
  return stage === 'ready' && permitted ? 'allow' : 'block'
}

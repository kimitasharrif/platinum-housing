import { rentalApplicationsEnabled, releaseOperationsEnabled } from '../../lib/supabase'
import { staffHome } from './auth-state'
import type { AdminAccess } from './auth-state'

export function adminHome(access?: AdminAccess | null) {
  return staffHome(access, { applications: rentalApplicationsEnabled, reports: releaseOperationsEnabled })
}

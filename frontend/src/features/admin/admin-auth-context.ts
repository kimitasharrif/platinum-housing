import { createContext, useContext } from 'react'
import type { AdminAccess, AuthStage } from './auth-state'

export const AdminAuthContext = createContext<{
  stage: AuthStage; access?: AdminAccess | null; email?: string; refresh: () => void; signOut: () => Promise<void>
} | null>(null)

export function useAdminAuth() {
  const context = useContext(AdminAuthContext)
  if (!context) throw new Error('Administrator Auth context is unavailable.')
  return context
}

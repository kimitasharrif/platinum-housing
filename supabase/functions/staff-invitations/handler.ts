import { createProtectedInvitationHandler } from '../customer-invitations/handler.ts'

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
type Profile = { name: string; email: string; role: string; phone?: string; title?: string; department?: string }
type Input = { request: string; staff?: string; reuseIdentity?: true; profile?: Profile }

function parse(input: unknown): Input | null {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return null
  const { request, staff, profile, reuseIdentity, ...extra } = input as Record<string, unknown>
  if (Object.keys(extra).length || typeof request !== 'string' || !uuid.test(request)) return null
  if (typeof staff === 'string' && uuid.test(staff) && profile === undefined && reuseIdentity === undefined) return { request, staff }
  if (staff !== undefined || !profile || typeof profile !== 'object' || Array.isArray(profile)) return null
  if (reuseIdentity !== undefined && reuseIdentity !== true) return null
  const { name, email, role, phone, title, department, ...profileExtra } = profile as Record<string, unknown>
  if (Object.keys(profileExtra).length || typeof name !== 'string' || !name.trim() || name.length > 120 ||
    typeof email !== 'string' || email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim()) ||
    typeof role !== 'string' || !/^[a-z_]{1,40}$/.test(role) || role === 'super_admin' ||
    (phone !== undefined && (typeof phone !== 'string' || !/^\+[1-9][0-9]{7,14}$/.test(phone.trim()))) ||
    [title, department].some(value => value !== undefined && (typeof value !== 'string' || value.length > 100))) return null
  return { request, ...(reuseIdentity === true ? { reuseIdentity } : {}),
    profile: { ...profile, email: email.trim().toLowerCase() } as Profile }
}

type Dependencies = Parameters<typeof createProtectedInvitationHandler<Input>>[0]

export function createStaffInvitationHandler(deps: Dependencies) {
  return createProtectedInvitationHandler(deps, parse)
}

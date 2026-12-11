export function inviteToken() {
  const fragment = new URLSearchParams(location.hash.slice(1))
  const value = fragment.get('token')
  const type = fragment.get('type') === 'invite' ? 'invite' as const : 'email' as const
  return value && /^[A-Za-z0-9_-]{20,256}$/.test(value) ? { value,type } : null
}

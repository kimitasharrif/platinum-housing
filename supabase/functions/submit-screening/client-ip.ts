import { isIP } from 'node:net'

export function readClientIp(headers: Headers, name: string): string | null {
  const address = headers.get(name)?.trim() ?? ''
  const family = isIP(address)
  if (family === 4) return address === '0.0.0.0' ? null : address
  if (family !== 6 || address.includes('%')) return null

  const normalized = new URL('http://[' + address + ']/').hostname.slice(1, -1)
  if (normalized === '::' || normalized === '::ffff:0:0') return null
  const mapped = /^::ffff:([a-f\d]{1,4}):([a-f\d]{1,4})$/.exec(normalized)
  if (!mapped) return normalized
  const high = Number.parseInt(mapped[1], 16)
  const low = Number.parseInt(mapped[2], 16)
  return [high >> 8, high & 255, low >> 8, low & 255].join('.')
}

const hex = (bytes: Uint8Array) => Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('')

export const offerTokenPattern = /^[0-9a-f]{64}$/

export function createOfferToken() {
  return hex(crypto.getRandomValues(new Uint8Array(32)))
}

export async function hashOfferToken(token: string) {
  if (!offerTokenPattern.test(token)) throw new Error('Invalid offer link')
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token))))
}

export function createRelayVerifier(secret: string) {
  const encoder = new TextEncoder()
  const signingKey = crypto.subtle.importKey('raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify'])
  return async (headers: Headers, body: string, origin: string, key: string) => {
    const source = headers.get('X-PHS-Relay-Source') ?? ''
    const timestamp = headers.get('X-PHS-Relay-Time') ?? ''
    const signature = headers.get('X-PHS-Relay-Signature') ?? ''
    if (!/^[a-f0-9]{64}$/.test(source) || !/^[a-f0-9]{64}$/.test(signature) || !/^\d{10}$/.test(timestamp) ||
      Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp)) > 30) return null

    const bytes = new Uint8Array(32)
    for (let index = 0; index < bytes.length; index++) {
      bytes[index] = Number.parseInt(signature.slice(index * 2, index * 2 + 2), 16)
    }
    const message = encoder.encode(JSON.stringify(['screening-relay-v1', timestamp, source, origin, key, body]))
    return await crypto.subtle.verify('HMAC', await signingKey, bytes, message) ? source : null
  }
}

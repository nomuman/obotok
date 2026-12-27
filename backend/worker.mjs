import { page } from './pages.mjs'

const headers = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
}

function reply(status, body = null, type = 'text/plain') {
  return new Response(body, { status, headers: { ...headers, 'Content-Type': type } })
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

async function recoveryId(requestId, bytes) {
  const input = new Uint8Array(36 + bytes.byteLength)
  input.set(new TextEncoder().encode(requestId))
  input.set(new Uint8Array(bytes), 36)
  const id = new Uint8Array(await crypto.subtle.digest('SHA-256', input), 0, 16)
  id[6] = (id[6] & 0x0f) | 0x40
  id[8] = (id[8] & 0x3f) | 0x80
  const hex = Array.from(id, b => b.toString(16).padStart(2, '0')).join('')
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-')
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url)
    if (url.protocol !== 'https:' || url.search) return reply(400)
    if (request.method === 'GET') {
      const html = page(url.pathname)
      return html ? reply(200, html, 'text/html; charset=utf-8') : reply(404)
    }
    if (request.method !== 'POST' || request.headers.has('Origin')) return reply(403)
    const write = url.pathname === '/v1/send'
    if (!write && url.pathname !== '/v1/receive') return reply(404)
    const requestId = request.headers.get('Obotok-Request')
    if (requestId !== null && (!write || !uuid.test(requestId))) return reply(400)
    if (request.headers.get('Content-Type') !== 'application/octet-stream' || request.headers.has('Content-Encoding')) return reply(415)
    const length = Number(request.headers.get('Content-Length'))
    if (!Number.isSafeInteger(length) || (write ? length < 29 || length > 800000 : length !== 36)) return reply(413)
    try {
      const limiter = write ? env.UPLOADS : env.READS
      const key = request.headers.get('CF-Connecting-IP') || 'unknown'
      if (!(await limiter.limit({ key })).success) return reply(429)
      const bytes = await request.arrayBuffer()
      if (bytes.byteLength !== length) return reply(400)
      if (write) {
        const id = requestId ? await recoveryId(requestId, bytes) : crypto.randomUUID()
        if (requestId && await env.PHOTOS.get(id, 'arrayBuffer')) return reply(200, id)
        await env.PHOTOS.put(id, bytes, { expirationTtl: 86400 })
        return reply(201, id)
      }
      const id = new TextDecoder().decode(bytes)
      if (!uuid.test(id)) return reply(400)
      const data = await env.PHOTOS.get(id, 'arrayBuffer')
      return data ? reply(200, data, 'application/octet-stream') : reply(404)
    } catch {
      return reply(503)
    }
  }
}

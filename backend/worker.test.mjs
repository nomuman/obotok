import test from 'node:test'
import assert from 'node:assert/strict'
import worker from './worker.mjs'

function service() {
  const db = new Map()
  const allow = { limit: async () => ({success: true}) }
  const env = {
    UPLOADS: allow, READS: allow,
    PHOTOS: {
      put(id, bytes, options) { assert.equal(options.expirationTtl, 86400); db.set(id, bytes) },
      get(id) { return db.get(id) }
    }
  }
  function post(path, body, headers = {}) {
    const request = new Request('https://test.invalid/v1/' + path, {
      method: 'POST', body,
      headers: {'Content-Type':'application/octet-stream','Content-Length': String(body.length), ...headers}
    })
    return worker.fetch(request, env)
  }
  return {env, post, db}
}

test('ciphertext round trip and expiration', async () => {
  const {db,post} = service()
  const data = crypto.getRandomValues(new Uint8Array(300))
  const upload = await post('send',data)
  assert.equal(upload.status,201)
  const id = await upload.text()
  assert.equal(id.length,36)
  const read = await post('receive',id)
  assert.equal(read.status,200)
  assert.match(read.headers.get('Cache-Control'),/no-store/)
  assert.deepEqual(new Uint8Array(await read.arrayBuffer()),data)
  db.clear()
  assert.equal((await post('receive',id)).status,404)
})

test('the iOS recovery identifier finds an upload after a lost reply without another write', async () => {
  const {db, post, env} = service()
  const headers = {'Obotok-Request': '01234567-89ab-4def-8012-3456789abcde'}
  const bytes = Uint8Array.from({length: 32}, (_, i) => i)
  const id = '42115912-6489-49f1-bdeb-82e2624918cf'
  const upload = await post('send', bytes, headers)
  assert.equal(upload.status, 201)
  assert.equal(await upload.text(), id)
  let writes = 0
  env.PHOTOS.put = () => { writes++ }
  const read = await post('receive', id)
  assert.equal(read.status, 200)
  assert.deepEqual(new Uint8Array(await read.arrayBuffer()), bytes)
  const replay = await post('send', bytes, headers)
  assert.equal(replay.status, 200)
  assert.equal(await replay.text(), id)
  assert.equal(writes, 0)
  db.clear()
  assert.equal((await post('receive', id)).status, 404)
  assert.equal(writes, 0)
})

test('one-time request, payload and legacy uploads have separate storage keys', async () => {
  const {post, db} = service()
  const bytes = new Uint8Array(800000)
  const headers = {'Obotok-Request': crypto.randomUUID()}
  const first = await (await post('send', bytes, headers)).text()
  const second = await (await post('send', bytes, {'Obotok-Request': crypto.randomUUID()})).text()
  const legacy = await (await post('send', bytes)).text()
  bytes[0] = 1
  const changed = await (await post('send', bytes, headers)).text()
  assert.equal(new Set([first, second, legacy, changed]).size, 4)
  assert.equal(db.size, 4)
  assert.equal(new Uint8Array(db.get(first))[0], 0)
  assert.equal(new Uint8Array(db.get(changed))[0], 1)
})

test('malformed, unrelated and throttled upload requests cannot write or refresh a photo', async () => {
  const {post, db, env} = service()
  const bytes = new Uint8Array(64)
  for (const value of ['', 'x'.repeat(36), '0'.repeat(36), crypto.randomUUID() + ', ' + crypto.randomUUID()]) {
    assert.equal((await post('send', bytes, {'Obotok-Request': value})).status, 400)
  }
  const headers = {'Obotok-Request': crypto.randomUUID()}
  assert.equal((await post('receive', crypto.randomUUID(), headers)).status, 400)
  env.PHOTOS.get = () => { throw new Error('unavailable') }
  assert.equal((await post('send', bytes, headers)).status, 503)
  env.UPLOADS = {limit: async () => ({success:false})}
  assert.equal((await post('send', bytes, headers)).status, 429)
  assert.equal(db.size, 0)
})

test('reject unintended and over-limit traffic before writing', async () => {
  const {env,post,db} = service()
  const bytes = new Uint8Array(42)
  assert.equal((await post('send',new Uint8Array(800001))).status,413)
  assert.equal((await post('send',new Uint8Array(28))).status,413)
  assert.equal((await post('send',bytes,{Origin:'https://example.com'})).status,403)
  assert.equal((await post('send',bytes,{'Content-Type':'image/jpeg'})).status,415)
  assert.equal((await post('send',bytes,{'Content-Length':'50'})).status,400)
  assert.equal((await post('send',bytes,{'Content-Length':'invalid'})).status,413)
  assert.equal((await post('send',bytes,{'Content-Encoding':'gzip'})).status,415)
  assert.equal((await post('receive','0'.repeat(36))).status,400)
  assert.equal((await post('list',bytes)).status,404)
  env.UPLOADS = {limit:async () => ({success:false})}
  assert.equal((await post('send',bytes)).status,429)
  assert.equal(db.size,0)
})

test('support and privacy are public, stored objects have no public GET route', async () => {
  for (const path of ['/privacy','/support','/v1/receive','/v1/send']) {
    const result = await worker.fetch(new Request('https://test.invalid'+path),{})
    assert.equal(result.status,path.startsWith('/v1') ? 404 : 200)
    assert.equal(result.headers.get('Referrer-Policy'),'no-referrer')
  }
})

test('the maximum payload fits and the send and receive quotas are independent', async () => {
  const {env,post,db} = service()
  const data = new Uint8Array(800000)
  const first = await post('send',data)
  assert.equal(first.status,201)
  const id = await first.text()
  env.UPLOADS = {limit:async () => ({success:false})}
  assert.equal((await post('send',data)).status,429)
  assert.equal((await post('receive',id)).status,200)
  env.READS = {limit:async () => ({success:false})}
  assert.equal((await post('receive',id)).status,429)
  assert.equal(db.size,1)
})

test('no identifier on storage failure and no internal error details in the response', async () => {
  const {env,post} = service()
  const fail = async () => { throw new Error('storage failure') }
  env.PHOTOS = {put:fail, get:fail}
  for (const response of [await post('send',new Uint8Array(64)), await post('receive',crypto.randomUUID())]) {
    assert.equal(response.status,503)
    assert.equal(await response.text(),'')
    assert.match(response.headers.get('Cache-Control'),/no-store/)
  }
})

test('the service refuses insecure and query-string transport', async () => {
  for (const url of ['http://test.invalid/v1/send','https://test.invalid/v1/receive?photo=1']) {
    assert.equal((await worker.fetch(new Request(url, {method:'POST'}),{})).status,400)
  }
})

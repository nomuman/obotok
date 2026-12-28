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

test('public guidance distinguishes restoration, unencrypted copies and uncertain sends', async () => {
  const read = async path => (await worker.fetch(new Request('https://test.invalid/' + path), {})).text()
  const support = await read('support')
  const privacy = await read('privacy')
  assert.match(support, /ファイルごとに別の記録/)
  assert.match(support, /「未予約」[^<]*「この日時で予約」/)
  assert.match(support, /「別の日時を選ぶ」[^<]*「通知の日時を選ぶ」/)
  assert.match(support, /「次回の候補にも使う」[^<]*同じ準備/)
  assert.match(support, /「予約を確認できません」[^<]*「同じ日時でもう一度予約」/)
  assert.match(support, /「未予約（上限）」/)
  assert.match(support, /「家族グループを作る」/)
  assert.match(support, /「復帰コードを発行」/)
  assert.match(support, /検索結果にない写真も含まれるとき[^<]*「2枚を確認」[^<]*「キャンセル」/)
  assert.match(support, /「キャンセル」[^<]*写真を送らずに戻れます/)
  assert.match(support, /「同意してコードを作る」[^<]*24時間[^<]*取り消せません/)
  assert.match(support, /送信結果を確認/)
  assert.match(support, /「共有コードを送る」/)
  assert.match(support, /「写真を確認する」.*「自分のObotokに保存」/)
  for (const page of [support, privacy]) {
    assert.match(page, /「写真を暗号化せずに保存」[^<]*暗号化されず[^<]*位置情報や撮影日時/)
    assert.match(page, /復帰コード、確認番号、復元キーは掲載しないでください/)
    assert.match(page, /共有アルバム/)
  }
  assert.match(support, /「OB1」で始まる共有コード/)
  assert.match(support, /「OF1」で始まる招待コード/)
  assert.match(support, /「OR1」で始まる復帰コード/)
  assert.match(support, /「グループから抜ける」[^<]*自分が追加した写真はグループに残ります/)
  assert.match(support, /「家族グループを削除」[^<]*Appleの契約は続きます/)
  assert.match(support, /「家族の写真に追加」/)
  assert.match(support, /「家族の写真」→「まとめて保存」/)
  assert.match(support, /「確認番号を表示」[^<]*8桁/)
  assert.match(support, /「作成者の新しいiPhoneを承認」[^<]*「復帰を完了」/)
  assert.match(support, /「家族を招待」[^<]*招待コードは最長24時間、1回/)
  assert.match(support, /復帰コードは最長15分、1回/)
  assert.match(support, /紙のまま残し、縮小前の写真/)
  assert.match(privacy, /アプリのメモリに一時的に保持/)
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

async function withDeadlines(run) {
  const {env, post, db} = service()
  const initial = 1800000000
  const deadline = initial + 86400
  const current = {seconds: initial, visible: true}
  const writes = []
  const expirations = new Map()
  const realClock = Date.now
  Date.now = () => current.seconds * 1000
  env.PHOTOS = {
    async put(id, bytes, options) {
      writes.push(options)
      db.set(id, bytes)
      expirations.set(id, options.expiration ?? current.seconds + options.expirationTtl)
    },
    async get(id) {
      if (!current.visible || current.seconds >= expirations.get(id)) return null
      return db.get(id)
    }
  }
  const bytes = Uint8Array.from({length: 32}, (_, index) => index)
  const headers = {'Obotok-Request': '01234567-89ab-4def-8012-3456789abcde', 'Obotok-Expires': String(deadline)}
  try {
    await run({env, post, db, current, deadline, writes, bytes, headers})
  } finally {
    Date.now = realClock
  }
}

test('the deadline and iOS recovery ID survive an invisible first write and repeated delivery', async () => {
  await withDeadlines(async ({post, db, current, deadline, writes, bytes, headers}) => {
    const first = await post('send', bytes, headers)
    assert.equal(first.status, 201)
    const id = await first.text()
    assert.equal(id, 'ae0b8f63-de10-40c3-8e85-5c5484226e36')
    current.visible = false
    current.seconds += 30
    assert.equal((await post('receive', id)).status, 404)
    assert.equal(writes.length, 1)
    const repeated = await post('send', bytes, headers)
    assert.equal(repeated.status, 201)
    assert.equal(await repeated.text(), id)
    assert.equal(db.size, 1)
    assert.deepEqual(writes, [{expiration: deadline}, {expiration: deadline}])
    current.visible = true
    assert.equal((await post('send', bytes, headers)).status, 200)
    current.seconds = deadline - 1
    const recovered = await post('receive', id)
    assert.equal(recovered.status, 200)
    assert.deepEqual(new Uint8Array(await recovered.arrayBuffer()), bytes)
    current.seconds = deadline
    assert.equal((await post('receive', id)).status, 404)
    assert.equal((await post('send', bytes, headers)).status, 422)
    assert.equal(writes.length, 2)
  })
})

test('deadline participates in the new ID without changing either old upload format', async () => {
  await withDeadlines(async ({post, db, writes, bytes, headers, deadline}) => {
    const older = {'Obotok-Request': headers['Obotok-Request']}
    const legacy = await post('send', bytes)
    const old = await post('send', bytes, older)
    const current = await post('send', bytes, headers)
    const shifted = await post('send', bytes, {...headers, 'Obotok-Expires': String(deadline - 1)})
    assert.equal(await old.text(), '42115912-6489-49f1-bdeb-82e2624918cf')
    for (const response of [legacy, current, shifted]) {
      assert.equal(response.status, 201)
      assert.equal((await post('receive', await response.text())).status, 200)
    }
    assert.equal(db.size, 4)
    assert.deepEqual(writes, [{expirationTtl:86400},{expirationTtl:86400},{expiration:deadline},{expiration:deadline-1}])
  })
})

test('ordinary device clock drift cannot set a later deadline than server time plus one day', async () => {
  await withDeadlines(async ({post, db, writes, bytes, headers, deadline}) => {
    for (const shift of [-300, 300, 7200]) {
      const response = await post('send', bytes, {...headers, 'Obotok-Expires':String(deadline+shift)})
      assert.equal(response.status, 201)
      assert.equal((await post('receive', await response.text())).status, 200)
    }
    assert.equal(db.size, 3)
    assert.deepEqual(writes, [{expiration:deadline-300},{expiration:deadline},{expiration:deadline}])
  })
})

test('malformed, unsupported and elapsed deadlines never write a photo', async () => {
  await withDeadlines(async ({post, env, writes, bytes, headers, current}) => {
    const key = 'Obotok-Expires'
    for (const value of ['', '0000000000', 'invalid', '1.8e9', '1800086400000', '1800086400, 1800086401']) {
      assert.equal((await post('send', bytes, {...headers,[key]:value})).status, 400)
    }
    assert.equal((await post('send',bytes,{[key]:headers[key]})).status,400)
    assert.equal((await post('receive',crypto.randomUUID(),headers)).status,400)
    for (const offset of [-1,0,60]) {
      assert.equal((await post('send',bytes,{...headers,[key]:String(current.seconds+offset)})).status,422)
    }
    env.UPLOADS = {limit:async () => ({success:false})}
    assert.equal((await post('send',bytes,headers)).status,429)
    assert.equal(writes.length,0)
  })
})
